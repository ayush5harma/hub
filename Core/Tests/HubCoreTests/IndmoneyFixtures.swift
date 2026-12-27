import Foundation
@testable import HubCore

/// Every name, figure and credential here is invented. The reply shapes follow the field names in the
/// tool's description (26 Dec 2026); no reply was captured from a real account.
enum IndmoneyFixture {
    static let accessToken = "fake-access-token-7Q"
    static let refreshToken = "fake-refresh-token-7Q"
    static let clientSecret = "fake-client-secret-7Q"
    static let code = "fake-code-7Q"
    static let secrets = [accessToken, refreshToken, clientSecret, code]

    static func holdings(_ rows: [String], total: String? = nil) -> String {
        let summary = total.map { "\"asset_summary\":{\"total_value\":\($0),\"invested\":1000}," } ?? ""
        return "{\(summary)\"holdings\":[\(rows.joined(separator: ","))]}"
    }

    static func row(_ name: String, value: Double, invested: Double? = nil, units: Double? = nil) -> String {
        var fields = ["\"name\":\"\(name)\"", "\"market_value\":\(value)"]
        if let invested { fields.append("\"invested_amount\":\(invested)") }
        if let units { fields.append("\"units\":\(units)") }
        return "{\(fields.joined(separator: ","))}"
    }

    static let mutualFunds = holdings([row("Example Flexi Cap Fund", value: 250_000, invested: 200_000, units: 1234.5678),
                                       row("Sample Index Fund", value: 100_000, invested: 90_000, units: 500)], total: "350000")
}

/// Answers like the server: register, token, MCP and revoke, each replaceable by a test.
final class StubIndmoneyTransport: IndmoneyTransport, @unchecked Sendable {
    struct Call: Sendable {
        let url: URL
        let method: String
        let headers: [String: String]
        let body: String
        /// The JSON-RPC method, for an MCP POST.
        var rpcMethod: String? { (Self.json(body)?["method"]) as? String }
        var params: [String: Any]? { Self.json(body)?["params"] as? [String: Any] }
        static func json(_ text: String) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        }
    }

    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = ""
        var error: URLError?
        static func json(_ body: String, status: Int = 200) -> Reply { Reply(status: status, body: body) }
        static func status(_ status: Int) -> Reply { Reply(status: status) }
        static func failure(_ code: URLError.Code) -> Reply { Reply(error: URLError(code)) }
    }

    /// A test's own answer for a call; nil falls through to the usual one.
    typealias Override = @Sendable (Call) async throws -> Reply?

    private let lock = NSLock()
    private var recorded: [Call] = []
    private let override: Override
    /// Tool reply text per asset type; a type not listed holds nothing.
    let tools: [String: String]

    init(tools: [String: String] = ["MF": IndmoneyFixture.mutualFunds], override: @escaping Override = { _ in nil }) {
        self.tools = tools
        self.override = override
    }

    var calls: [Call] { lock.withLock { recorded } }
    var revokes: [Call] { calls.filter { $0.url.path == "/revoke" } }
    var toolCalls: [Call] { calls.filter { $0.rpcMethod == "tools/call" } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // As URLSession does: a request made from a cancelled task never goes out.
        if Task.isCancelled { throw URLError(.cancelled) }
        let call = Call(url: request.url!, method: request.httpMethod ?? "GET", headers: request.allHTTPHeaderFields ?? [:],
                        body: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        lock.withLock { recorded.append(call) }
        let reply = try await override(call) ?? usual(call)
        if let error = reply.error { throw error }
        return (Data(reply.body.utf8),
                HTTPURLResponse(url: call.url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!)
    }

    func usual(_ call: Call) -> Reply {
        switch call.url.path {
        case "/register": .json(#"{"client_id":"fake-client-id","token_endpoint_auth_method":"none"}"#, status: 201)
        case "/token": .json(#"{"access_token":"\#(IndmoneyFixture.accessToken)","refresh_token":"\#(IndmoneyFixture.refreshToken)","token_type":"Bearer","expires_in":3600}"#)
        case "/revoke": .status(200)
        case "/mcp": mcp(call)
        default: .status(404)
        }
    }

    private func mcp(_ call: Call) -> Reply {
        if call.method == "DELETE" { return .status(200) }
        let id = (Call.json(call.body)?["id"] as? Int) ?? 0
        switch call.rpcMethod {
        case "initialize":
            var reply = Reply.json(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":"2025-06-18","capabilities":{},"serverInfo":{"name":"stub","version":"1"}}}"#)
            reply.headers["Mcp-Session-Id"] = "stub-session-1"
            return reply
        case "notifications/initialized": return .status(202)
        case "tools/call":
            let type = (call.params?["arguments"] as? [String: Any])?["asset_type"] as? String ?? ""
            return .json(Self.toolReply(id: id, text: tools[type] ?? #"{"holdings":[]}"#))
        default: return .status(400)
        }
    }

    static func toolReply(id: Int, text: String, isError: Bool = false) -> String {
        let quoted = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return #"{"jsonrpc":"2.0","id":\#(id),"result":{"content":[{"type":"text","text":\#(quoted)}],"isError":\#(isError)}}"#
    }
}

/// The sign-in page, as if the owner had approved: the callback carries the state it was asked with.
func approvedCallback(_ url: URL) -> URL {
    let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
    return URL(string: "hub-app://oauth/callback?code=\(IndmoneyFixture.code)&state=\(state)")!
}
