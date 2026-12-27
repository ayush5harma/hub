import Foundation
import HubCore

/// One request to the shared ledger's web app. A stub stands in for UI tests.
protocol LedgerTransport: Sendable {
    func send(_ request: LedgerRequest, to url: URL) async throws -> LedgerAnswer
}

/// The web app in tools/hub-ledger/Code.gs over URLSession. Google answers the POST with a redirect to the
/// body, which URLSession follows as a GET, so the key in the POST body goes nowhere else.
struct LedgerClient: LedgerTransport {
    var session: URLSession = LedgerClient.makeSession()

    /// Ephemeral, with no cache, cookies or stored credentials: the key is the only thing that identifies
    /// this phone, and answers carry the owner's job search.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }

    func send(_ request: LedgerRequest, to url: URL) async throws -> LedgerAnswer {
        // Checked here as well as when it is typed, so no path can send the key anywhere else.
        guard LedgerAddress.url(url.absoluteString) == url else { throw LedgerError.invalidAddress }
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        // Plain text is what a web app accepts without a preflight.
        post.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONEncoder().encode(request)
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: post) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw LedgerError.unreachable(error.code == .timedOut ? "no answer within 30 seconds" : error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw LedgerError.unexpectedAnswer }
        guard http.statusCode == 200 else { throw LedgerError.server(http.statusCode) }
        return try LedgerAnswer.read(data)
    }
}
