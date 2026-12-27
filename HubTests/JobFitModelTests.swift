import Foundation
import XCTest
import HubCore
@testable import Hub

/// What a tap on a rating button sends. Every company, link and résumé line is invented.
@MainActor final class JobFitModelTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-12-26T06:00:00Z")! }

    /// Keeps what it was asked and how many requests were out at once.
    @MainActor private final class FakeHub: JobFitHubbing {
        var requests: [JobFitRequest] = []
        var healthCalls = 0
        var types = ["resume-fit"]
        var failure: (any Error)?
        var leftOut: Set<String> = []
        var score = 70
        var whileRating: (@MainActor () -> Void)?
        private(set) var mostAtOnce = 0
        private var out = 0

        func health() async throws -> HubBridgeHealth {
            healthCalls += 1
            return HubBridgeHealth(ok: true, types: types, defaultModel: nil, running: 0, queued: 0)
        }

        func resumeFit(_ input: JobFitRequest) async throws -> JobFitResponse {
            requests.append(input)
            out += 1
            mostAtOnce = max(mostAtOnce, out)
            defer { out -= 1 }
            let during = whileRating
            whileRating = nil
            during?()
            try await Task.sleep(for: .milliseconds(20))
            if let failure { throw failure }
            return JobFitResponse(ratings: input.leads.filter { !leftOut.contains($0.id) }
                .map { JobFitRating(id: $0.id, score: score, basis: "title", summary: "Invented.") })
        }

        var sizes: [Int] { requests.map(\.leads.count) }
    }

    private var folder: URL!
    private var store: PlanStore!
    private let clock = Clock()
    private var resume: String? = "A fictional résumé."

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fit-\(UUID().uuidString)")
        store = PlanStore(directory: folder)
        store.setUpJobSwitch(today: "2026-12-01")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func add(_ numbers: ClosedRange<Int>, fit: JobFit? = nil) {
        let leads = numbers.map {
            JobLead(id: "lead-\($0)", company: "Company \($0)", role: "Engineer", link: "https://example.com/jobs/\($0)",
                    foundOn: "2026-12-20", fit: fit)
        }
        XCTAssertTrue(store.addJobLeads(leads, today: "2026-12-20"))
    }

    private func model(_ hub: (any JobFitHubbing)?) -> JobFitModel {
        JobFitModel(store: store, hub: { hub }, resume: { [unowned self] in resume }, now: { [clock] in clock.now })
    }

    private var rated: [String] { store.jobLeads.filter { $0.fit != nil }.map(\.id) }

    func testOpenUnratedJobsAreRatedTenAtATimeAndThirtyAVisit() async {
        add(1...35)
        let hub = FakeHub()
        let model = model(hub)
        let visit = UUID()
        await model.rateDue(visit: visit)
        XCTAssertEqual(hub.sizes, [10, 10, 10])
        XCTAssertEqual(rated, (1...30).map { "lead-\($0)" })
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(store.jobLeads[0].fit?.ratedOn, "2026-12-26")
        XCTAssertEqual(store.jobLeads[0].fit?.resumeStamp, JobFitStamp.of("A fictional résumé."))

        await model.rateDue(visit: visit)
        XCTAssertEqual(hub.requests.count, 3, "the same visit sends no more")
        await model.rateDue(visit: UUID())
        XCTAssertEqual(hub.sizes, [10, 10, 10, 5])
        await model.rateDue(visit: UUID())
        XCTAssertEqual(hub.requests.count, 4, "nothing is left to rate")
    }

    func testOneRequestIsOutAtATimeAndJobsAddedMeanwhileFollow() async {
        add(1...2)
        let hub = FakeHub()
        let model = model(hub)
        let visit = UUID()
        hub.whileRating = { [unowned self] in
            add(3...4)
            XCTAssertEqual(model.state, .rating(2, new: true))
            XCTAssertEqual(model.pending, ["lead-1", "lead-2"])
        }
        async let first: Void = model.rateDue(visit: visit)
        async let second: Void = model.rateDue(visit: visit)
        _ = await (first, second)
        XCTAssertEqual(hub.sizes, [2, 2])
        XCTAssertEqual(hub.mostAtOnce, 1)
        XCTAssertEqual(rated.count, 4)
        XCTAssertTrue(model.pending.isEmpty)
    }

    func testWithoutARésuméNothingIsSent() async {
        add(1...2)
        resume = nil
        let hub = FakeHub()
        let model = model(hub)
        await model.rateDue(visit: UUID())
        await model.rate(["lead-1"])
        XCTAssertNil(model.resumeStamp)
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(hub.healthCalls, 0)
        XCTAssertTrue(hub.requests.isEmpty)
        XCTAssertTrue(model.pending.isEmpty)

        // Added later: the next look at the page rates.
        resume = "A fictional résumé."
        await model.rateDue(visit: UUID())
        XCTAssertEqual(rated.count, 2)
    }

    func testAMissingOrOlderHubIsSaid() async {
        add(1...1)
        let old = FakeHub()
        old.types = ["job-search"]
        for hub in [nil, old] as [(any JobFitHubbing)?] {
            let model = model(hub)
            await model.rateDue(visit: UUID())
            guard case .failed = model.state else { return XCTFail("\(model.state)") }
            await model.rate(["lead-1"])
            guard case .failed = model.state else { return XCTFail("\(model.state)") }
            XCTAssertTrue(model.pending.isEmpty)
        }
        XCTAssertTrue(old.requests.isEmpty)
        XCTAssertTrue(rated.isEmpty)
    }

    func testAFailureShowsWaitsTenMinutesAndCanBeTriedAgain() async {
        add(1...2)
        let hub = FakeHub()
        hub.failure = HubBridgeError.jobFailed("Invented failure.")
        let model = model(hub)
        let visit = UUID()
        await model.rateDue(visit: visit)
        XCTAssertEqual(model.state, .failed("The hub could not finish the job: Invented failure."))
        clock.now += 300
        await model.rateDue(visit: UUID())
        XCTAssertEqual(hub.requests.count, 1)
        guard case .failed = model.state else { return XCTFail("the reason should stay up: \(model.state)") }

        hub.failure = nil
        await model.retry()
        XCTAssertEqual(rated, ["lead-1", "lead-2"])
        XCTAssertEqual(model.state, .idle)
    }

    func testTryAgainStillSendsAfterFailuresHaveUsedUpTheVisitsCap() async {
        add(1...12)
        let hub = FakeHub()
        hub.failure = HubBridgeError.jobFailed("Invented failure.")
        let model = model(hub)
        await model.rateDue(visit: UUID())
        await model.retry()
        await model.retry()
        XCTAssertEqual(hub.sizes, [10, 10, 10])
        hub.failure = nil
        await model.retry()
        XCTAssertEqual(rated.count, 12)
        XCTAssertEqual(model.state, .idle)
    }

    func testARatingFromAnOlderRésuméWaitsForTheOwner() async {
        add(1...12, fit: JobFit(score: 40, basis: .listing, ratedOn: "2026-12-01", resumeStamp: "old"))
        let hub = FakeHub()
        let model = model(hub)
        await model.rateDue(visit: UUID())
        XCTAssertTrue(hub.requests.isEmpty)

        let stale = JobFitDue.stale(store.jobLeads, stamp: model.resumeStamp)
        XCTAssertEqual(stale.count, 12)
        await model.rate(stale.map(\.id))
        XCTAssertEqual(hub.sizes, [10, 2])
        XCTAssertEqual(store.jobLeads.map { $0.fit?.score }, Array(repeating: 70, count: 12))
        XCTAssertTrue(JobFitDue.stale(store.jobLeads, stamp: model.resumeStamp).isEmpty)
    }

    func testAFailedAskKeepsWhatItOwesForTryAgain() async {
        add(1...1, fit: JobFit(score: 40, basis: .listing, ratedOn: "2026-12-01", resumeStamp: "old"))
        let hub = FakeHub()
        hub.failure = HubBridgeError.server(503)
        let model = model(hub)
        await model.rate(["lead-1"])
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(store.jobLeads[0].fit?.score, 40, "the old rating stays")
        hub.failure = nil
        await model.retry()
        XCTAssertEqual(store.jobLeads[0].fit?.score, 70)
    }

    func testAJobTheAnswerLeavesOutIsNotSentAgainThisVisit() async {
        add(1...2)
        let hub = FakeHub()
        hub.leftOut = ["lead-2"]
        let model = model(hub)
        let visit = UUID()
        await model.rateDue(visit: visit)
        await model.rateDue(visit: visit)
        XCTAssertEqual(hub.sizes, [2])
        XCTAssertEqual(rated, ["lead-1"])
        XCTAssertTrue(model.unanswered.isEmpty, "only an ask of the owner's is worth saying so")
        await model.rate(["lead-2"])
        XCTAssertEqual(model.unanswered, ["lead-2"])
    }

    func testTheClientSubmitsTheJobAndReadsItsResult() async {
        add(1...1)
        StubHub.shared.reset { method, path in
            if path == "/app/health" { return (200, Data(#"{"ok":true,"types":["resume-fit"]}"#.utf8)) }
            if method == "POST" { return (202, Data(#"{"jobId":"job-1"}"#.utf8)) }
            return (200, Data(#"{"status":"done","result":{"ratings":[{"id":"lead-1","score":82,"level":"weak","basis":"listing","matches":["Swift"],"gaps":[],"summary":"Invented."},{"id":"lead-7","score":90,"basis":"listing"}],"pagesRead":["https://example.com/jobs/1"],"dropped":0}}"#.utf8))
        }
        await model(HubBridgeClientTests.client()).rateDue(visit: UUID())
        XCTAssertEqual(store.jobLeads.map { $0.fit?.score }, [82])
        XCTAssertEqual(store.jobLeads[0].fit?.level, .strong)
        let posted = StubHub.shared.requests.first { $0.method == "POST" }
        let body = posted?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(body?["type"] as? String, "resume-fit")
        let input = body?["input"] as? [String: Any]
        XCTAssertEqual(input?["resume"] as? String, "A fictional résumé.")
        XCTAssertEqual(input?["today"] as? String, "2026-12-26")
        XCTAssertEqual((input?["leads"] as? [[String: Any]])?.first?["link"] as? String, "https://example.com/jobs/1")
        XCTAssertEqual(StubHub.shared.requests.last?.method, "DELETE")
    }

    func testTheDemoSeedsRatingsAreAgainstTheDemoRésuméAndLeaveWorkToDo() throws {
        let leads = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor)?.financeWorkspace?.jobSwitch?.leads)
        let source = try String(contentsOf: XCTUnwrap(ResumeSeed.named("Demo").tex), encoding: .utf8)
        XCTAssertEqual(Set(leads.compactMap { $0.fit?.resumeStamp }), [JobFitStamp.of(source)])
        XCTAssertEqual(JobFitDue.unrated(leads).map(\.id), ["demo-lead-4", "demo-lead-5"])
    }
}
