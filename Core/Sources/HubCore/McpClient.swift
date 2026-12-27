import Foundation

// The little of MCP's streamable HTTP transport (rules of revision 2025-11-25, read 26 Dec 2026) that one read
// of the holdings needs: initialize, the initialized notification, tools/call, and ending the session. A reply
// is one JSON object or a server-sent event stream that ends after the answer. There is deliberately no way to
// name a tool from outside: `networth_holdings` is the only one this client can call.

/// One HTTP exchange. The default is URLSessionIndmoneyTransport; tests and the demo answer from memory.
public protocol IndmoneyTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Ephemeral, with no cache, cookie or credential store, and only ever for https://mcp.indmoney.com.
public final class URLSessionIndmoneyTransport: IndmoneyTransport {
    private let session: URLSession
    /// A copy of the session's settings, for tests.
    var configuration: URLSessionConfiguration { session.configuration }

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = IndmoneyAuth.timeout
        configuration.timeoutIntervalForResource = IndmoneyAuth.timeout * 3
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: IndmoneyRedirectGuard(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard IndmoneyAuth.allows(request.url) else { throw IndmoneyError.blockedAddress }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw IndmoneyError.unreadableReply }
        return (data, http)
    }
}

/// A 307 or 308 repeats the method and body, so a redirect off INDmoney's host is refused and its own
/// answer comes back as an HTTP error.
final class IndmoneyRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        IndmoneyAuth.allows(request.url) ? request : nil
    }
}

/// Every transport failure as an IndmoneyError; a cancellation stays a cancellation.
func indmoneySend(_ request: URLRequest, on transport: any IndmoneyTransport) async throws -> (Data, HTTPURLResponse) {
    do {
        return try await transport.send(request)
    } catch let error as IndmoneyError {
        throw error
    } catch is CancellationError {
        throw IndmoneyError.cancelled
    } catch let error as URLError where error.code == .cancelled {
        throw IndmoneyError.cancelled
    } catch {
        throw IndmoneyError.offline
    }
}

struct McpClient {
    static let protocolVersion = "2025-11-25"
    static let responseLimit = 5_000_000

    private let transport: any IndmoneyTransport
    private let token: IndmoneySecret
    private var sessionID: String?
    /// What the server answered initialize with; sent on every later request.
    private var negotiated: String?
    private var lastID = 0

    init(transport: any IndmoneyTransport, token: IndmoneySecret) {
        self.transport = transport
        self.token = token
    }

    mutating func start() async throws {
        let params = JSONValue.object([
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Hub"), "version": .string("1")]),
        ])
        guard case .object(let result) = try await call("initialize", params: params) else { throw IndmoneyError.unreadableReply }
        if case .string(let version) = result["protocolVersion"], version.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil {
            negotiated = version
        } else {
            negotiated = Self.protocolVersion
        }
        _ = try await post(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")])
    }

    /// The tool's result, or nil when INDmoney answered that it will not give this one.
    mutating func networthHoldings(_ type: IndmoneyAssetType) async throws -> JSONValue? {
        let params = JSONValue.object([
            "name": .string("networth_holdings"),
            "arguments": .object(["asset_type": .string(type.rawValue)]),
        ])
        guard let result = try await call("tools/call", params: params) else { return nil }
        if case .object(let object) = result, object["isError"] == .bool(true) { return nil }
        return result
    }

    /// Best effort: the server may not let a client end a session, and the token is revoked next anyway.
    func end() async {
        guard sessionID != nil, var request = try? request(method: "DELETE") else { return }
        request.timeoutInterval = 10
        _ = try? await transport.send(request)
    }

    /// The `result` of a JSON-RPC request, or nil when the answer is a JSON-RPC error.
    private mutating func call(_ method: String, params: JSONValue) async throws -> JSONValue? {
        lastID += 1
        let id = lastID
        let (data, response) = try await post(["jsonrpc": .string("2.0"), "id": .number(Double(id)),
                                               "method": .string(method), "params": params])
        if method == "initialize", let session = response.value(forHTTPHeaderField: "Mcp-Session-Id"),
           !session.isEmpty, session.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) {
            sessionID = session
        }
        let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let messages = type.hasPrefix("text/event-stream") ? Self.events(data) : [data]
        for message in messages {
            guard case .object(let object) = try? JSONDecoder().decode(JSONValue.self, from: message),
                  object["id"] == .number(Double(id)) else { continue }
            if let result = object["result"] { return result }
            if object["error"] != nil { return nil }
        }
        throw IndmoneyError.unreadableReply
    }

    private func post(_ message: [String: JSONValue]) async throws -> (Data, HTTPURLResponse) {
        var request = try request(method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(JSONValue.object(message))
        let (data, response) = try await indmoneySend(request, on: transport)
        switch response.statusCode {
        case 200...299: break
        case 401, 403: throw IndmoneyError.accessRefused
        default: throw IndmoneyError.server(response.statusCode)
        }
        guard data.count <= Self.responseLimit else { throw IndmoneyError.unreadableReply }
        return (data, response)
    }

    private func request(method: String) throws -> URLRequest {
        // A token that could not sit in a header is never put in one.
        guard let value = token.value, value.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else {
            throw IndmoneyError.unreadableReply
        }
        var request = URLRequest(url: IndmoneyAuth.mcpEndpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: IndmoneyAuth.timeout)
        request.httpMethod = method
        request.setValue("Bearer \(value)", forHTTPHeaderField: "Authorization")
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if let negotiated { request.setValue(negotiated, forHTTPHeaderField: "MCP-Protocol-Version") }
        return request
    }

    /// The data of each server-sent event: consecutive `data:` lines joined, a blank line ending the event.
    private static func events(_ data: Data) -> [Data] {
        var events: [Data] = []
        var lines: [Substring] = []
        func close() {
            if !lines.isEmpty { events.append(Data(lines.joined(separator: "\n").utf8)) }
            lines = []
        }
        // "\r\n" is one Character, so splitting on newlines handles both line endings.
        for line in String(decoding: data, as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.isEmpty { close(); continue }
            guard line.hasPrefix("data:") else { continue }
            var value = line.dropFirst(5)
            if value.first == " " { value = value.dropFirst() }
            lines.append(value)
        }
        close()
        return events
    }
}
