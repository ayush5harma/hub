import Foundation
import XCTest
@testable import HubCore

/// The client's three requests against the sanitised captures; no test here touches the network.
final class RCMSStatusClientTests: XCTestCase {
    /// Answers each request with the next canned reply and keeps what was sent.
    private actor FakeTransport: RCMSTransport {
        enum Reply { case page(String, status: Int = 200), failure(any Error) }
        private var replies: [Reply]
        private(set) var sent: [URLRequest] = []
        init(_ replies: [Reply]) { self.replies = replies }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            sent.append(request)
            guard !replies.isEmpty else { throw URLError(.badServerResponse) }
            switch replies.removeFirst() {
            case .page(let html, let status):
                return (Data(html.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
            case .failure(let error): throw error
            }
        }
    }

    private static let reference = "0700000000000-APP-10000001"
    private static let checkedAt = TaskLiveCheck.date("2026-12-07T04:30:00Z")!

    private func client(_ transport: FakeTransport) -> RCMSStatusClient {
        RCMSStatusClient(transport: transport, now: { Self.checkedAt })
    }

    private func fixture(_ name: String) throws -> String { try RCMSStatusPageTests.fixture(name) }

    private func expectError(_ expected: RCMSCheckError, _ transport: FakeTransport, reference: String = reference,
                             file: StaticString = #filePath, line: UInt = #line) async {
        do {
            let result = try await client(transport).check(reference: reference)
            XCTFail("expected \(expected), got \(result)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? RCMSCheckError, expected, "\(error)", file: file, line: line)
        }
    }

    func testTheFormTheSearchAndTheDetailAreAskedInOrder() async throws {
        let transport = FakeTransport([.page(try fixture("rcms-status")), .page(try fixture("rcms-result")), .page(try fixture("rcms-detail"))])
        let result = try await client(transport).check(reference: Self.reference)
        XCTAssertEqual(result.checkedAt, "2026-12-07T04:30:00Z")
        XCTAssertEqual(result.status, "InProces")
        XCTAssertEqual(result.stage, "Submited To PO")
        XCTAssertEqual(result.caseNumber, "1001/अ-6/2026-27")
        XCTAssertEqual(result.filedOn, "2026-11-02")
        XCTAssertNotNil(result.court)
        XCTAssertNil(result.detailUnread, "a full answer carries no flag")

        let sent = await transport.sent
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(sent.map(\.httpMethod), ["GET", "POST", "POST"])
        XCTAssertEqual(Set(sent.compactMap(\.url)), [RCMSStatusPage.url])
        for request in sent {
            XCTAssertEqual(request.timeoutInterval, 30)
        }
        for post in sent.dropFirst() {
            XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
            XCTAssertEqual(post.value(forHTTPHeaderField: "Referer"), RCMSStatusPage.url.absoluteString)
        }
        let search = String(decoding: sent[1].httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(search.hasSuffix("&txtID=0700000000000-APP-10000001&btn_submit=Submit"), search)
        let detail = String(decoding: sent[2].httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(detail.hasPrefix("__EVENTTARGET=gvdtl%24ctl02%24lnkDetail&__EVENTARGUMENT=&"), detail)
        XCTAssertFalse(detail.contains("btn_submit"))
    }

    func testAnAnswerWithoutADetailLinkStopsAfterTheSearch() async throws {
        let plain = "<input type=\"hidden\" name=\"__VIEWSTATE\" value=\"v\" />"
            + "<table id=\"gvdtl\"><tr><th>Status</th></tr><tr><td>Pending</td></tr></table>"
        let transport = FakeTransport([.page(try fixture("rcms-status")), .page(plain)])
        let result = try await client(transport).check(reference: Self.reference)
        XCTAssertEqual(result, TaskLiveCheckResult(checkedAt: "2026-12-07T04:30:00Z", status: "Pending"))
        let count = await transport.sent.count
        XCTAssertEqual(count, 2)
    }

    func testNotFoundStopsAfterTheSearch() async throws {
        let transport = FakeTransport([.page(try fixture("rcms-status")), .page(try fixture("rcms-notfound"))])
        await expectError(.notFound, transport)
        let count = await transport.sent.count
        XCTAssertEqual(count, 2)
    }

    func testAChangedPageAtAnyStepIsReported() async throws {
        await expectError(.pageChanged("__VIEWSTATE"), FakeTransport([.page("<html>maintenance</html>")]))
        await expectError(.pageChanged("gvdtl"), FakeTransport([.page(try fixture("rcms-status")), .page(try fixture("rcms-status"))]))
    }

    /// The search answer already holds the status, so a failure of only the More Details step keeps
    /// it, with the detail fields empty and the result marked as read without them.
    func testAFailedDetailStepKeepsTheSearchAnswer() async throws {
        let failures: [FakeTransport.Reply] = [
            .failure(URLError(.timedOut)), .page("error", status: 500), .page(try fixture("rcms-result")),
            .page(String(repeating: "x", count: RCMSStatusClient.responseLimit + 1)),
        ]
        for failure in failures {
            let transport = FakeTransport([.page(try fixture("rcms-status")), .page(try fixture("rcms-result")), failure])
            let result = try await client(transport).check(reference: Self.reference)
            XCTAssertEqual(result.checkedAt, "2026-12-07T04:30:00Z")
            XCTAssertEqual(result.status, "InProces")
            XCTAssertEqual(result.filedOn, "2026-11-02")
            XCTAssertNotNil(result.court)
            XCTAssertNotNil(result.caseNumber, "the search answer's case table gives the number")
            for (name, value) in [("stage", result.stage), ("orderDate", result.orderDate), ("patwariReport", result.patwariReport),
                                  ("patwariReportDate", result.patwariReportDate), ("noticeServed", result.noticeServed),
                                  ("noticeDate", result.noticeDate)] {
                XCTAssertNil(value, "\(name) after \(failure)")
            }
            XCTAssertEqual(result.detailUnread, true, "\(failure)")
            let count = await transport.sent.count
            XCTAssertEqual(count, 3)
        }
        do {
            _ = try await client(FakeTransport([.page(try fixture("rcms-status")), .page(try fixture("rcms-result")),
                                                .failure(URLError(.cancelled))])).check(reference: Self.reference)
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "a cancelled detail step still cancels the check: \(error)")
        }
    }

    func testHTTPErrorsAndNetworkFailuresAreTyped() async throws {
        await expectError(.httpStatus(503), FakeTransport([.page("busy", status: 503)]))
        await expectError(.httpStatus(500), FakeTransport([.page(try fixture("rcms-status")), .page("error", status: 500)]))
        await expectError(.offline, FakeTransport([.failure(URLError(.notConnectedToInternet))]))
        await expectError(.offline, FakeTransport([.page(try fixture("rcms-status")), .failure(URLError(.timedOut))]))
        await expectError(.offline, FakeTransport([.failure(URLError(.cannotFindHost))]))
    }

    /// Real answers are 26-37 KB; anything past 1 MB is not the page and is never parsed.
    func testAnOversizedAnswerIsAChangedPage() async throws {
        let huge = String(repeating: "x", count: RCMSStatusClient.responseLimit + 1)
        await expectError(.pageChanged("response size"), FakeTransport([.page(huge)]))
        await expectError(.pageChanged("response size"), FakeTransport([.page(try fixture("rcms-status")), .page(huge)]))
        let atLimit = String(repeating: "x", count: RCMSStatusClient.responseLimit)
        await expectError(.pageChanged("__VIEWSTATE"), FakeTransport([.page(atLimit)]))
    }

    func testACancelledCheckIsACancellationNotAnOfflineError() async {
        do {
            _ = try await client(FakeTransport([.failure(URLError(.cancelled))])).check(reference: Self.reference)
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testAnUnsafeReferenceIsNeverSent() async {
        let transport = FakeTransport([])
        await expectError(.invalidReference, transport, reference: "07 00&btn_submit=x")
        let count = await transport.sent.count
        XCTAssertEqual(count, 0)
    }

    func testTheDefaultTransportIsEphemeralWithItsOwnCookiesAndThirtySecondTimeouts() {
        let configuration = URLSessionRCMSTransport().configuration
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 30)
        XCTAssertNotNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpCookieStorage === HTTPCookieStorage.shared, "the portal's session cookie stays out of the app's store")
        XCTAssertFalse(configuration.httpCookieStorage === URLSessionRCMSTransport().configuration.httpCookieStorage,
                       "each check starts a new portal session")
        XCTAssertTrue(configuration.httpShouldSetCookies)
        XCTAssertNil(configuration.urlCache)
    }

    /// A 307 or 308 re-sends the POST body, txtID included, so a redirect is followed only to the
    /// portal's own host over https.
    func testRedirectsAreFollowedOnlyToThePortalOverHTTPS() async {
        for allowed in ["https://rcms.mp.gov.in/citizen/applicationstatus.aspx", "https://RCMS.MP.gov.in/citizen/other.aspx",
                        "https://www.rcms.mp.gov.in/citizen/applicationstatus.aspx"] {
            XCTAssertTrue(RCMSRedirectGuard.allows(URL(string: allowed)), allowed)
        }
        for refused in ["http://rcms.mp.gov.in/citizen/applicationstatus.aspx", "https://rcms.mp.gov.in.example.com/citizen",
                        "https://example.com/rcms.mp.gov.in", "https://other.rcms.mp.gov.in/", "https://rcms.mp.gov.in@example.com/",
                        "ftp://rcms.mp.gov.in/", "/citizen/applicationstatus.aspx"] {
            XCTAssertFalse(RCMSRedirectGuard.allows(URL(string: refused)), refused)
        }
        XCTAssertFalse(RCMSRedirectGuard.allows(nil))

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: RCMSStatusPage.url)
        let redirect = HTTPURLResponse(url: RCMSStatusPage.url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: nil)!
        let away = URLRequest(url: URL(string: "https://example.com/collect")!)
        let home = URLRequest(url: URL(string: "https://www.rcms.mp.gov.in/citizen/applicationstatus.aspx")!)
        let redirectGuard = RCMSRedirectGuard()
        let refused = await redirectGuard.urlSession(session, task: task, willPerformHTTPRedirection: redirect, newRequest: away)
        XCTAssertNil(refused)
        let followed = await redirectGuard.urlSession(session, task: task, willPerformHTTPRedirection: redirect, newRequest: home)
        XCTAssertEqual(followed?.url, home.url)
        XCTAssertTrue(URLSessionRCMSTransport().sessionDelegate is RCMSRedirectGuard, "the check's session uses the guard")
    }
}
