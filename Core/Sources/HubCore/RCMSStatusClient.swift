import Foundation

/// Something that can read a to-do's live status. Errors are RCMSCheckError, or CancellationError
/// when the caller went away; the app swaps in a stub for UI tests and the demo.
public protocol RCMSStatusChecking: Sendable {
    func check(reference: String) async throws -> TaskLiveCheckResult
}

/// One HTTP exchange. The default is URLSessionRCMSTransport; tests answer from captured pages.
public protocol RCMSTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Asks the RCMS portal for an application's status the way its own page does (see RCMSStatusPage):
/// the empty form, the search, then the More Details postback when the answer offers it.
public struct RCMSStatusClient: RCMSStatusChecking {
    public static let timeout: TimeInterval = 30
    /// The measured pages are 26-37 KB; an answer past this is not the page and is never parsed.
    public static let responseLimit = 1_000_000
    private let transport: any RCMSTransport
    private let now: @Sendable () -> Date

    /// Without a transport, a new ephemeral session: the portal's session cookie lives only for this
    /// check, so a stale one from an earlier check can never be replayed.
    public init(transport: (any RCMSTransport)? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport ?? URLSessionRCMSTransport()
        self.now = now
    }

    public func check(reference: String) async throws -> TaskLiveCheckResult {
        guard TaskLiveCheck.isValidReference(reference) else { throw RCMSCheckError.invalidReference }
        let form = try await page(Self.request(body: nil))
        let answer = try await page(Self.request(body: RCMSStatusPage.searchBody(fields: try RCMSStatusPage.hiddenFields(in: form),
                                                                                  reference: reference)))
        let summary = try RCMSStatusPage.summary(in: answer)
        var detail: RCMSStatusPage.Detail?
        var detailUnread = false
        if summary.hasDetail {
            // The search answer already holds the status, so a failed More Details step keeps it.
            // A cancellation is not an RCMSCheckError and still ends the check.
            do {
                let fields = try RCMSStatusPage.hiddenFields(in: answer)
                detail = try RCMSStatusPage.detail(in: try await page(Self.request(body: RCMSStatusPage.detailBody(fields: fields, reference: reference))))
            } catch is RCMSCheckError {
                detailUnread = true
            }
        }
        var result = RCMSStatusPage.result(summary: summary, detail: detail, checkedAt: TaskLiveCheck.timestamp(now()))
        if detailUnread { result.detailUnread = true }
        return result
    }

    /// A GET of the form, or a POST of `body` back to it as the page's own form does.
    static func request(body: Data?) -> URLRequest {
        var request = URLRequest(url: RCMSStatusPage.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue(RCMSStatusPage.url.absoluteString, forHTTPHeaderField: "Referer")
        } else {
            request.httpMethod = "GET"
        }
        return request
    }

    /// The page's text. Every transport failure reads as offline except a cancellation, which the
    /// caller asked for and must not be told about as an error.
    private func page(_ request: URLRequest) async throws -> String {
        try Task.checkCancellation()
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as RCMSCheckError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RCMSCheckError.offline
        }
        guard (200...299).contains(response.statusCode) else { throw RCMSCheckError.httpStatus(response.statusCode) }
        guard data.count <= Self.responseLimit else { throw RCMSCheckError.pageChanged("response size") }
        return String(decoding: data, as: UTF8.self)
    }
}

/// An ephemeral URLSession per check. Measured on macOS 27 (Dec 2026): each ephemeral
/// configuration has its own in-memory cookie store, apart from HTTPCookieStorage.shared and from
/// every other ephemeral session's, so the portal's ASP.NET session cookie is carried between the
/// three requests of one check and dropped with it.
public final class URLSessionRCMSTransport: RCMSTransport {
    private let session: URLSession
    /// A copy of the session's settings, for tests.
    public var configuration: URLSessionConfiguration { session.configuration }
    var sessionDelegate: (any URLSessionDelegate)? { session.delegate }

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = RCMSStatusClient.timeout
        configuration.timeoutIntervalForResource = RCMSStatusClient.timeout * 3
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: RCMSRedirectGuard(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RCMSCheckError.pageChanged("HTTP response") }
        return (data, http)
    }
}

/// URLSession follows a 307 or 308 with the same method and body, so an unguarded redirect would
/// post the application number wherever the answer pointed. Refusing one hands the redirect answer
/// itself back, which the client then reports as an HTTP error.
public final class RCMSRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    static let hosts: Set<String> = ["rcms.mp.gov.in", "www.rcms.mp.gov.in"]

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return hosts.contains(host)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        Self.allows(request.url) ? request : nil
    }
}
