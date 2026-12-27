import CryptoKit
import Foundation

// Signing in to INDmoney for one read of the holdings. The phone talks to https://mcp.indmoney.com itself, so
// no token ever reaches the hub, the plan, the Keychain, UserDefaults or a log. Endpoints were read from the
// server's published metadata on 26 Dec 2026 and are fixed here: nothing is fetched and then trusted.
//
// Measured 26 Dec 2026: registration accepts a public client with this custom-scheme callback and refuses an
// https one. Not measured: whether authorize, token and revoke then work for a public client (the metadata
// lists only client_secret_post and client_secret_basic).

/// What went wrong, in words the owner can read. No case carries text from the server, which could echo a token.
public enum IndmoneyError: Error, Equatable, LocalizedError, Sendable {
    case cancelled
    case offline
    case signInDeclined
    case signInFailed
    case registrationRefused
    case tokenRefused
    case accessRefused
    case server(Int)
    case blockedAddress
    case unreadableReply

    public var errorDescription: String? {
        switch self {
        case .cancelled: "Stopped before the holdings were read."
        case .offline: "INDmoney could not be reached. Check the connection and try again."
        case .signInDeclined: "INDmoney says access was not allowed."
        case .signInFailed: "The sign-in did not finish. Try again."
        case .registrationRefused: "INDmoney did not let Hub ask to sign in."
        case .tokenRefused: "INDmoney signed you in but did not give Hub access."
        case .accessRefused: "INDmoney did not accept Hub's access."
        case .server(let code): "INDmoney had a problem (HTTP \(code)). Try again later."
        case .blockedAddress: "Hub stopped a request to an address that is not INDmoney's."
        case .unreadableReply: "INDmoney's reply could not be read."
        }
    }
}

/// A token or client secret, held in memory only. It never prints, and `wipe` zeroes this copy of its bytes.
/// Copies made into request headers and bodies cannot be zeroed from Swift; they are released with the request.
public final class IndmoneySecret: @unchecked Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let lock = NSLock()
    private var bytes: [UInt8]

    public init(_ text: String) { bytes = Array(text.utf8) }

    /// nil once wiped.
    var value: String? {
        lock.withLock { bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self) }
    }

    public func wipe() {
        lock.withLock {
            for index in bytes.indices { bytes[index] = 0 }
            bytes = []
        }
    }

    public var description: String { "<redacted>" }
    public var debugDescription: String { "<redacted>" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

struct IndmoneyPKCE: Sendable {
    let verifier: String

    var challenge: String { IndmoneyAuth.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func random() -> IndmoneyPKCE { IndmoneyPKCE(verifier: IndmoneyAuth.state()) }
}

/// The registration answer. A new one is asked for at every sign-in and forgotten with it.
struct IndmoneyClient: Sendable {
    let id: String
    let secret: IndmoneySecret?
}

struct IndmoneyTokens: Sendable {
    let access: IndmoneySecret?
    let refresh: IndmoneySecret?

    func wipe() { access?.wipe(); refresh?.wipe() }
}

enum IndmoneyTokenKind: String, Sendable {
    case access = "access_token"
    case refresh = "refresh_token"
}

/// Pure request builders and answer readers, so every step is tested without a network.
public enum IndmoneyAuth {
    static let host = "mcp.indmoney.com"
    static let authorizeEndpoint = URL(string: "https://mcp.indmoney.com/authorize")!
    static let tokenEndpoint = URL(string: "https://mcp.indmoney.com/token")!
    static let registerEndpoint = URL(string: "https://mcp.indmoney.com/register")!
    static let revokeEndpoint = URL(string: "https://mcp.indmoney.com/revoke")!
    static let mcpEndpoint = URL(string: "https://mcp.indmoney.com/mcp")!
    public static let callbackScheme = "hub-app"
    static let redirectURI = "hub-app://oauth/callback"
    /// Reading only; `market:read` and `insights:write` are never asked for.
    static let scope = "portfolio:read"
    static let timeout: TimeInterval = 30

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.host()?.lowercased() == host,
              url.port == nil || url.port == 443, url.user() == nil, url.password() == nil else { return false }
        return true
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// 32 bytes from the system's cryptographic generator, 43 URL-safe characters (RFC 7636 asks for 43 to 128).
    static func state() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    static func registerRequest() -> URLRequest {
        var request = post(registerEndpoint, type: "application/json")
        // Both grant types, though no refresh token is wanted: the common MCP server library refuses a
        // registration without them. A refresh token that is issued is revoked with the access token.
        let body = JSONValue.object([
            "client_name": .string("Hub"),
            "redirect_uris": .array([.string(redirectURI)]),
            "grant_types": .array([.string("authorization_code"), .string("refresh_token")]),
            "response_types": .array([.string("code")]),
            "token_endpoint_auth_method": .string("none"),
            "scope": .string(scope),
        ])
        request.httpBody = try? JSONEncoder().encode(body)
        return request
    }

    static func client(status: Int, data: Data) throws -> IndmoneyClient {
        guard (200...299).contains(status) else {
            throw status >= 500 ? IndmoneyError.server(status) : .registrationRefused
        }
        guard case .object(let answer) = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .string(let id) = answer["client_id"], !id.isEmpty else { throw IndmoneyError.unreadableReply }
        var secret: IndmoneySecret?
        if case .string(let text) = answer["client_secret"], !text.isEmpty { secret = IndmoneySecret(text) }
        return IndmoneyClient(id: id, secret: secret)
    }

    static func authorizeURL(client: IndmoneyClient, challenge: String, state: String) -> URL {
        var components = URLComponents(url: authorizeEndpoint, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = encoded([
            ("response_type", "code"), ("client_id", client.id), ("redirect_uri", redirectURI), ("scope", scope),
            ("state", state), ("code_challenge", challenge), ("code_challenge_method", "S256"),
            // RFC 8707, which the MCP authorization rules require: the token is for this server only.
            ("resource", mcpEndpoint.absoluteString),
        ])
        return components.url!
    }

    /// The state is checked before anything else, so a forged callback cannot even report an error.
    static func code(fromCallback url: URL, state: String) throws -> String {
        guard url.scheme?.lowercased() == callbackScheme, url.host() == "oauth", url.path() == "/callback",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw IndmoneyError.signInFailed
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw IndmoneyError.signInFailed }
        if let error = value("error") {
            throw error == "access_denied" ? IndmoneyError.signInDeclined : .signInFailed
        }
        guard let code = value("code"), !code.isEmpty else { throw IndmoneyError.signInFailed }
        return code
    }

    static func tokenRequest(code: String, verifier: String, client: IndmoneyClient) -> URLRequest {
        var fields = [("grant_type", "authorization_code"), ("code", code), ("code_verifier", verifier),
                      ("client_id", client.id), ("redirect_uri", redirectURI), ("resource", mcpEndpoint.absoluteString)]
        if let secret = client.secret?.value { fields.append(("client_secret", secret)) }
        var request = post(tokenEndpoint, type: "application/x-www-form-urlencoded")
        request.httpBody = Data(encoded(fields).utf8)
        return request
    }

    static func tokens(data: Data) throws -> IndmoneyTokens {
        guard case .object(let answer) = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw IndmoneyError.unreadableReply
        }
        func secret(_ name: String) -> IndmoneySecret? {
            guard case .string(let text) = answer[name], !text.isEmpty else { return nil }
            return IndmoneySecret(text)
        }
        let tokens = IndmoneyTokens(access: secret("access_token"), refresh: secret("refresh_token"))
        guard tokens.access != nil || tokens.refresh != nil else { throw IndmoneyError.unreadableReply }
        return tokens
    }

    /// RFC 7009. A public client sends an empty `client_secret`: RFC 6749 treats it as omitted, and the
    /// common MCP server library (read 26 Dec 2026) rejects a revoke with the field missing altogether.
    static func revokeRequest(token: String, kind: IndmoneyTokenKind, client: IndmoneyClient) -> URLRequest {
        var request = post(revokeEndpoint, type: "application/x-www-form-urlencoded")
        request.timeoutInterval = 15
        request.httpBody = Data(encoded([("token", token), ("token_type_hint", kind.rawValue), ("client_id", client.id),
                                         ("client_secret", client.secret?.value ?? "")]).utf8)
        return request
    }

    private static func post(_ url: URL, type: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func encoded(_ fields: [(String, String)]) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
        return fields.map { "\(escape($0.0))=\(escape($0.1))" }.joined(separator: "&")
    }
}
