import Foundation
import XCTest
import HubCore
@testable import Hub

/// The job page's hub work on the stub hub. Every company and link is invented.
@MainActor final class JobSearchModelTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-12-25T06:00:00Z")! }

    private var folder: URL!
    private var store: PlanStore!
    private let clock = Clock()
    private var owed = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
        store = PlanStore(directory: folder)
        store.setUpJobSwitch(today: "2026-12-01")
        store.saveJobProfile(JobSearchProfile(roles: ["Platform Engineer"]), today: "2026-12-01")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model(_ hub: (any JobHubbing)?) -> JobSearchModel {
        JobSearchModel(store: store, hub: { hub }, changed: { self.owed += 1 }, now: { [clock] in clock.now })
    }

    private func stub(jobs: Bool = true) -> HubBridgeStub { HubBridgeStub(delay: .zero, jobs: jobs) }

    private var run: JobSearchRun? { store.financeWorkspace.jobSwitch?.lastSearch }

    func testOpeningThePageSearchesAtMostOnceInTwelveHoursAndAskingSearchesAgain() async {
        let model = model(stub())
        await model.searchIfDue()
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(store.jobLeads.count, 3)
        XCTAssertEqual(store.jobLeads.map(\.status), [.new, .new, .new])
        XCTAssertEqual(run, JobSearchRun(at: "2026-12-25T06:00:00Z", added: 3))
        XCTAssertEqual(owed, 1, "the shared sheet is owed the new leads")

        clock.now += 11 * 3600
        await model.searchIfDue()
        XCTAssertEqual(owed, 1)
        await model.search()
        XCTAssertEqual(run?.added, 0)
        XCTAssertEqual(store.jobLeads.count, 3)

        clock.now += 13 * 3600
        await model.searchIfDue()
        XCTAssertEqual(run?.at, "2026-12-26T06:00:00Z")
    }

    func testNoHubOrAnOldOneStoresNothing() async {
        let none = model(nil)
        await none.searchIfDue()
        XCTAssertEqual(none.state, .notSetUp)
        let old = model(stub(jobs: false))
        await old.searchIfDue()
        XCTAssertEqual(old.state, .tooOld)
        XCTAssertNil(run)
        XCTAssertTrue(store.jobLeads.isEmpty)
    }

    func testAFailureIsNotRetriedByThePageForTenMinutes() async {
        StubHub.shared.reset(error: URLError(.notConnectedToInternet)) { _, _ in (500, Data()) }
        let model = model(HubBridgeClientTests.client())
        await model.searchIfDue()
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
        clock.now += 300
        await model.searchIfDue()
        XCTAssertEqual(StubHub.shared.requests.count, 1)
        clock.now += 301
        await model.searchIfDue()
        XCTAssertEqual(StubHub.shared.requests.count, 2)
        XCTAssertNil(run)
    }

    func testASearchThatReadNothingOrIsSwitchedOffKeepsWhatIsThere() async {
        StubHub.shared.reset { method, path in
            if path == "/app/health" { return (200, Data(#"{"ok":true,"types":["job-search"]}"#.utf8)) }
            if method == "POST" { return (202, Data(#"{"jobId":"job-1"}"#.utf8)) }
            return (200, Data(#"{"status":"done","result":{"leads":[],"pagesRead":[],"remarks":[]}}"#.utf8))
        }
        let empty = model(HubBridgeClientTests.client())
        await empty.search()
        XCTAssertEqual(empty.state, .failed("No job site could be read."))
        XCTAssertNil(run)

        StubHub.shared.reset { method, _ in
            method == "POST"
                ? (400, Data(#"{"error":"job-search jobs are off on this hub: BRIDGE_APP_JOB_DOMAINS is empty"}"#.utf8))
                : (200, Data(#"{"ok":true,"types":["job-search"]}"#.utf8))
        }
        let off = model(HubBridgeClientTests.client())
        await off.search()
        XCTAssertEqual(off.state, .switchedOff)
        XCTAssertNil(run)
    }

    func testTheClientSubmitsTheJobAndReadsItsResult() async {
        StubHub.shared.reset { method, path in
            if path == "/app/health" { return (200, Data(#"{"ok":true,"types":["job-search","job-parse"]}"#.utf8)) }
            if method == "POST" { return (202, Data(#"{"jobId":"job-1"}"#.utf8)) }
            return (200, Data(#"{"status":"done","result":{"checkedOn":"2026-12-25","leads":[{"company":"Example Orbit","role":"Engineer","workMode":"remote","link":"https://example.com/orbit/1"}],"pagesRead":["https://example.com/orbit"],"remarks":[]}}"#.utf8))
        }
        await model(HubBridgeClientTests.client()).search()
        XCTAssertEqual(store.jobLeads.map(\.company), ["Example Orbit"])
        let posted = StubHub.shared.requests.first { $0.method == "POST" }
        let body = posted?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(body?["type"] as? String, "job-search")
        XCTAssertEqual((body?["input"] as? [String: Any])?["roles"] as? [String], ["Platform Engineer"])
        XCTAssertEqual(StubHub.shared.requests.last?.method, "DELETE")
    }

    func testAPastedMessageIsReadReviewedAndFiled() async throws {
        let model = model(stub())
        let read = await model.read("Two roles from a friend")
        let reading = try XCTUnwrap(read)
        XCTAssertNil(reading.simpler)
        XCTAssertEqual(reading.found.map(\.company), ["Stub Pasted Foundry"])
        XCTAssertEqual(reading.incomplete.map(\.posting.company), ["Stub Lantern Labs"])
        XCTAssertTrue(store.jobLeads.isEmpty, "nothing is added before the owner says so")

        let linked = reading.incomplete[0].completed(link: "https://example.com/lantern/7")
        XCTAssertTrue(model.add(reading.found, completed: [linked]))
        XCTAssertEqual(store.jobLeads.map(\.company), ["Stub Pasted Foundry", "Stub Lantern Labs"])
        XCTAssertEqual(store.jobLeads.map(\.foundOn), ["2026-12-25", "2026-12-25"])
        XCTAssertEqual(owed, 1)

        let again = await model.read("The same message")
        XCTAssertEqual(again?.found, [])
        XCTAssertEqual(again?.alreadyKept, 1)
    }

    func testWithoutTheHubThePhonesReaderTakesTheMessageAndSaysSo() async throws {
        StubHub.shared.reset(error: URLError(.cannotConnectToHost)) { _, _ in (500, Data()) }
        let text = "Hello\nLEAD | Example Orbit | Engineer | - | remote | - | https://example.com/orbit/1 | Muse | -"
        for hub in [HubBridgeClientTests.client() as any JobHubbing, stub(jobs: false), nil] {
            let read = await model(hub).read(text)
            let reading = try XCTUnwrap(read)
            XCTAssertEqual(reading.found.map(\.company), ["Example Orbit"])
            XCTAssertEqual(reading.simpler?.contains("simpler reader"), true)
        }
    }
}
