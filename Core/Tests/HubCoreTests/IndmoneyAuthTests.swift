import Foundation
import Testing
@testable import HubCore

@Suite("INDmoney sign-in requests")
struct IndmoneyAuthTests {
    private func form(_ request: URLRequest) -> [String: String] {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            fields[parts[0]] = parts.count > 1 ? parts[1].removingPercentEncoding : ""
        }
        return fields
    }

    private let publicClient = IndmoneyClient(id: "fake-client-id", secret: nil)
    private let secretClient = IndmoneyClient(id: "fake-client-id", secret: IndmoneySecret(IndmoneyFixture.clientSecret))

    @Test("PKCE S256 matches the RFC 7636 appendix B vector")
    func rfcVector() {
        #expect(IndmoneyPKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test("A new verifier and state are long, URL-safe and different each time")
    func random() {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let values = [IndmoneyPKCE.random().verifier, IndmoneyPKCE.random().verifier, IndmoneyAuth.state(), IndmoneyAuth.state()]
        #expect(Set(values).count == values.count)
        for value in values {
            #expect((43...128).contains(value.count))
            #expect(value.unicodeScalars.allSatisfy(allowed.contains))
        }
    }

    @Test("Registration asks for a public client, the app's callback and reading only")
    func register() throws {
        let request = IndmoneyAuth.registerRequest()
        #expect(request.url?.absoluteString == "https://mcp.indmoney.com/register")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(body["scope"] as? String == "portfolio:read")
        #expect(body["token_endpoint_auth_method"] as? String == "none")
        #expect(body["redirect_uris"] as? [String] == ["hub-app://oauth/callback"])
        #expect(body["grant_types"] as? [String] == ["authorization_code", "refresh_token"])
        #expect(body["response_types"] as? [String] == ["code"])
    }

    @Test("The registration answer is used as it comes, secret or not")
    func registrationAnswer() throws {
        let plain = try IndmoneyAuth.client(status: 201, data: Data(#"{"client_id":"abc"}"#.utf8))
        #expect(plain.id == "abc")
        #expect(plain.secret == nil)
        let confidential = try IndmoneyAuth.client(status: 200, data: Data(#"{"client_id":"abc","client_secret":"s3","extra":1}"#.utf8))
        #expect(confidential.secret?.value == "s3")
        #expect(throws: IndmoneyError.registrationRefused) { try IndmoneyAuth.client(status: 400, data: Data(#"{"error":"x"}"#.utf8)) }
        #expect(throws: IndmoneyError.unreadableReply) { try IndmoneyAuth.client(status: 201, data: Data("<html>".utf8)) }
    }

    @Test("The sign-in address carries PKCE, state, the read scope and the MCP resource")
    func authorizeURL() throws {
        let url = IndmoneyAuth.authorizeURL(client: publicClient, challenge: "chal", state: "st")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "mcp.indmoney.com")
        #expect(components.path == "/authorize")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items == ["response_type": "code", "client_id": "fake-client-id", "redirect_uri": "hub-app://oauth/callback",
                          "scope": "portfolio:read", "state": "st", "code_challenge": "chal", "code_challenge_method": "S256",
                          "resource": "https://mcp.indmoney.com/mcp"])
    }

    @Test("The callback gives the code only when the state is the one sent")
    func callback() throws {
        func code(_ text: String) throws -> String { try IndmoneyAuth.code(fromCallback: URL(string: text)!, state: "st") }
        #expect(try code("hub-app://oauth/callback?code=abc&state=st") == "abc")
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?code=abc&state=other") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?code=abc") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?state=st") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?state=st&code=") }
        #expect(throws: IndmoneyError.signInFailed) { try code("other://oauth/callback?code=abc&state=st") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://elsewhere/callback?code=abc&state=st") }
        #expect(throws: IndmoneyError.signInDeclined) { try code("hub-app://oauth/callback?error=access_denied&state=st") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?error=server_error&code=abc&state=st") }
        #expect(throws: IndmoneyError.signInFailed) { try code("hub-app://oauth/callback?error=access_denied&state=other") }
    }

    @Test("A public client's token request has no secret")
    func tokenRequest() {
        let request = IndmoneyAuth.tokenRequest(code: "a b+c", verifier: "ver", client: publicClient)
        #expect(request.url?.absoluteString == "https://mcp.indmoney.com/token")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(form(request) == ["grant_type": "authorization_code", "code": "a b+c", "code_verifier": "ver",
                                  "client_id": "fake-client-id", "redirect_uri": "hub-app://oauth/callback",
                                  "resource": "https://mcp.indmoney.com/mcp"])
    }

    @Test("A secret, when registration gave one, goes in the form and not in a header")
    func secretPost() {
        let request = IndmoneyAuth.tokenRequest(code: "c", verifier: "v", client: secretClient)
        #expect(form(request)["client_secret"] == IndmoneyFixture.clientSecret)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("Tokens are read from the answer and kept out of any description")
    func tokens() throws {
        let tokens = try IndmoneyAuth.tokens(data: Data(#"{"access_token":"\#(IndmoneyFixture.accessToken)","refresh_token":"\#(IndmoneyFixture.refreshToken)"}"#.utf8))
        #expect(tokens.access?.value == IndmoneyFixture.accessToken)
        #expect(tokens.refresh?.value == IndmoneyFixture.refreshToken)
        var dumped = ""
        dump(tokens, to: &dumped)
        for text in [String(describing: tokens), String(reflecting: tokens), dumped, "\(tokens.access!)"] {
            for secret in IndmoneyFixture.secrets { #expect(!text.contains(secret)) }
        }
        let accessOnly = try IndmoneyAuth.tokens(data: Data(#"{"access_token":"a"}"#.utf8))
        #expect(accessOnly.refresh == nil)
        #expect(throws: IndmoneyError.unreadableReply) { try IndmoneyAuth.tokens(data: Data(#"{"token_type":"Bearer"}"#.utf8)) }
        #expect(throws: IndmoneyError.unreadableReply) { try IndmoneyAuth.tokens(data: Data("no".utf8)) }
    }

    @Test("A wiped secret holds nothing")
    func wipe() {
        let secret = IndmoneySecret("abc")
        secret.wipe()
        #expect(secret.value == nil)
    }

    @Test("Revoking names the token and its kind; a public client sends an empty secret")
    func revoke() {
        let access = IndmoneyAuth.revokeRequest(token: IndmoneyFixture.accessToken, kind: .access, client: publicClient)
        #expect(access.url?.absoluteString == "https://mcp.indmoney.com/revoke")
        #expect(access.httpMethod == "POST")
        #expect(form(access) == ["token": IndmoneyFixture.accessToken, "token_type_hint": "access_token",
                                 "client_id": "fake-client-id", "client_secret": ""])
        let refresh = IndmoneyAuth.revokeRequest(token: "r", kind: .refresh, client: secretClient)
        #expect(form(refresh)["token_type_hint"] == "refresh_token")
        #expect(form(refresh)["client_secret"] == IndmoneyFixture.clientSecret)
    }

    @Test("Only https on the INDmoney MCP host is allowed", arguments: [
        ("https://mcp.indmoney.com/mcp", true), ("https://mcp.indmoney.com:443/token", true),
        ("http://mcp.indmoney.com/mcp", false), ("https://indmoney.com/mcp", false),
        ("https://mcp.indmoney.com.example.com/mcp", false), ("https://mcp.indmoney.com:8443/mcp", false),
        ("https://user@mcp.indmoney.com/mcp", false), ("https://example.com/https://mcp.indmoney.com", false),
    ])
    func allowedAddresses(address: String, allowed: Bool) {
        #expect(IndmoneyAuth.allows(URL(string: address)) == allowed)
    }

    @Test("Every error reads as a plain sentence with no server text")
    func messages() {
        let all: [IndmoneyError] = [.cancelled, .offline, .signInDeclined, .signInFailed, .registrationRefused, .tokenRefused,
                                    .accessRefused, .server(502), .blockedAddress, .unreadableReply]
        for error in all { #expect(error.errorDescription?.isEmpty == false) }
        #expect(IndmoneyError.unreadableReply.errorDescription == "INDmoney's reply could not be read.")
    }
}
