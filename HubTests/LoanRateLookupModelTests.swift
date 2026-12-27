import Foundation
import XCTest
import HubCore
@testable import Hub

/// The one-tap rate lookup on a FICTIONAL loan (8% sanctioned, repo plus 2): what it saves and when, and when it
/// runs by itself. The hub is a fake; no test here reaches a network.
@MainActor final class LoanRateLookupModelTests: XCTestCase {
    private final class FakeHub: HubBridging, @unchecked Sendable {
        var answer: Result<LoanRateCheckResponse, HubBridgeError>
        private(set) var asked: [LoanRateCheckRequest] = []
        private(set) var discarded: [String] = []
        init(_ answer: Result<LoanRateCheckResponse, HubBridgeError>) { self.answer = answer }
        func health() async throws -> HubBridgeHealth {
            HubBridgeHealth(ok: true, types: ["rate-check"], defaultModel: nil, running: 0, queued: 0)
        }
        func extractStatement(_ input: StatementJobInput,
                              progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
            throw HubBridgeError.jobGone
        }
        func extractTerms(_ input: TermsJobInput,
                          progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
            throw HubBridgeError.jobGone
        }
        func rateCheck(_ input: LoanRateCheckRequest) async throws -> LoanRateCheckResponse {
            asked.append(input)
            return try answer.get()
        }
        func discardJob(_ jobId: String) async { discarded.append(jobId) }
    }

    /// The last day an automatic lookup ran, as the app keeps it between launches.
    private final class Memory {
        var day: String?
    }

    private static let today = "2026-12-24"

    private static func answer(repo: Double, verified: Bool = true, from: String? = "2026-12-05") -> LoanRateCheckResponse {
        LoanRateCheckResponse(checkedOn: today,
                              repo: .init(percent: repo, sourceUrl: "https://www.centralbank.example/", verified: verified),
                              benchmark: .init(name: "EBLR", percent: repo + 3, effectiveFrom: from,
                                               sourceUrl: "https://www.bank.example/rates", verified: true))
    }

    private func store(checkedOn: String? = nil, link: Bool = true) throws -> PlanStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var loan = HomeLoanStatus(lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-01-20",
                                  sanctionedAmount: 8_000_000, annualRate: 8, rateBasis: "Floating",
                                  tenureMonths: 240, moratoriumMonths: 12, emi: 70_000, firstEMIDate: "2027-02-10",
                                  rateCheckedOn: checkedOn)
        if link {
            loan.rateLink = HomeLoanRateLink(benchmark: "EBLR", spreadOverRepo: 2,
                                             sources: ["https://www.centralbank.example/", "https://www.bank.example/rates"])
        }
        var plan = PlanData()
        plan.homeStatus = HomeStatus(asOf: "2026-12-01", loan: loan)
        try JSONEncoder().encode(plan).write(to: folder.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: folder)
        var finance = store.financeWorkspace
        finance.repayment.annualRate = 8
        store.financeWorkspace = finance
        return store
    }

    private func model(_ hub: (any HubBridging)?, memory: Memory = Memory(), allowed: Bool = true) -> LoanRateLookupModel {
        LoanRateLookupModel(dependencies: .init(hub: { hub }, lastAutomatic: { memory.day },
                                                recordAutomatic: { memory.day = $0 }, automaticAllowed: { allowed }))
    }

    private func lookUp(_ model: LoanRateLookupModel, _ store: PlanStore) async {
        model.start(store: store, today: Self.today)
        await model.waitUntilIdle()
    }

    private func finding(_ model: LoanRateLookupModel, _ store: PlanStore) throws -> LoanRateFinding? {
        model.finding(for: try XCTUnwrap(store.data.homeStatus?.loan), today: Self.today)
    }

    func testAnUnchangedRateStampsTodayAndRecordsNoChange() async throws {
        let store = try store(checkedOn: "2026-11-01")
        let hub = FakeHub(.success(Self.answer(repo: 6)))
        let model = model(hub)
        await lookUp(model, store)
        XCTAssertEqual(hub.asked.map(\.lender), ["Example Bank A"])
        XCTAssertEqual(store.data.homeStatus?.loan?.rateCheckedOn, Self.today)
        XCTAssertNil(store.data.homeStatus?.loan?.rateChanges)
        XCTAssertEqual(store.data.financeWorkspace?.repayment.annualRate, 8)
        guard case .unchanged? = try finding(model, store) else { return XCTFail("\(String(describing: try finding(model, store)))") }
        XCTAssertNil(model.failure(for: try XCTUnwrap(store.data.homeStatus?.loan), today: Self.today))
    }

    func testAChangeSavesNothingUntilAppliedThenIsKeptOnTheLoanAlone() async throws {
        let store = try store(checkedOn: "2026-11-01")
        let model = model(FakeHub(.success(Self.answer(repo: 6.25))))
        let before = store.data
        await lookUp(model, store)
        XCTAssertEqual(store.data.homeStatus, before.homeStatus, "nothing is saved before Update rate")
        XCTAssertEqual(store.data.financeWorkspace?.repayment.annualRate, 8)
        XCTAssertNil(model.appliedRate(for: try XCTUnwrap(store.data.homeStatus?.loan), today: Self.today))

        model.apply(store: store, today: Self.today)
        let loan = try XCTUnwrap(store.data.homeStatus?.loan)
        XCTAssertEqual(loan.rateChanges, [HomeLoanRateChange(
            id: "2026-12-05-rate", effectiveFrom: "2026-12-05", annualRate: 8.25,
            note: "Hub lookup 24 Dec 2026: repo 6.25% (centralbank.example), EBLR 9.25% from 5 Dec 2026 (bank.example).")])
        XCTAssertEqual(loan.rateCheckedOn, Self.today)
        XCTAssertEqual(store.data.financeWorkspace?.repayment.annualRate, 8, "the payoff pages read the loan; nothing is copied")
        XCTAssertEqual(model.appliedRate(for: loan, today: Self.today), 8.25)

        model.apply(store: store, today: Self.today)
        XCTAssertEqual(store.data.homeStatus?.loan, loan, "a second tap records nothing more")
    }

    func testAnAnswerThatConfirmsNothingOrWaitsForTheLenderSavesNothing() async throws {
        for response in [Self.answer(repo: 6.25, verified: false), Self.answer(repo: 6.25, from: nil)] {
            let store = try store(checkedOn: "2026-11-01")
            let before = store.data.homeStatus
            let model = model(FakeHub(.success(response)))
            await lookUp(model, store)
            model.apply(store: store, today: Self.today)
            XCTAssertEqual(store.data.homeStatus, before)
        }
    }

    func testAHubErrorIsKeptForTheScreenAndAJobPastItsDeadlineIsDiscarded() async throws {
        let store = try store(checkedOn: "2026-11-01")
        let loan = try XCTUnwrap(store.data.homeStatus?.loan)
        let failing = model(FakeHub(.failure(.busy)))
        await lookUp(failing, store)
        XCTAssertEqual(failing.failure(for: loan, today: Self.today), HubBridgeError.busy.localizedDescription)
        XCTAssertFalse(failing.running)

        let slow = FakeHub(.failure(.stillRunning(jobId: "job-1", minutes: 3)))
        let waiting = model(slow)
        await lookUp(waiting, store)
        XCTAssertEqual(slow.discarded, ["job-1"], "nothing resumes a rate check, so it is not left on the hub")
        XCTAssertNotNil(waiting.failure(for: loan, today: Self.today))

        let none = model(nil)
        await lookUp(none, store)
        XCTAssertNotNil(none.failure(for: loan, today: Self.today))
        XCTAssertEqual(store.data.homeStatus?.loan?.rateCheckedOn, "2026-11-01")
    }

    func testAnAnswerIsShownOnlyOnItsDayAndForTheLoanItWasAskedAbout() async throws {
        let store = try store()
        let model = model(FakeHub(.success(Self.answer(repo: 6))))
        await lookUp(model, store)
        var other = try XCTUnwrap(store.data.homeStatus?.loan)
        XCTAssertNil(model.finding(for: other, today: "2026-12-25"), "yesterday's answer is not today's")
        other.lender = "Example Bank B"
        XCTAssertNil(model.finding(for: other, today: Self.today))
    }

    func testALoanWithoutARateLinkIsNeverLookedUp() async throws {
        let store = try store(checkedOn: "2026-11-01", link: false)
        let hub = FakeHub(.success(Self.answer(repo: 6)))
        let model = model(hub)
        await lookUp(model, store)
        await model.appeared(store: store, today: Self.today)
        await model.waitUntilIdle()
        XCTAssertTrue(hub.asked.isEmpty)
    }

    func testOpeningThePageLooksUpOnlyWhenDueAndAtMostOnceADay() async throws {
        let hub = FakeHub(.success(Self.answer(repo: 6.25, from: nil)))
        let memory = Memory()
        func open(_ store: PlanStore, today: String = Self.today, allowed: Bool = true) async {
            // A new model each time, as a relaunch would give: only the remembered day carries over.
            let model = model(hub, memory: memory, allowed: allowed)
            await model.appeared(store: store, today: today)
            await model.waitUntilIdle()
        }
        await open(try store(checkedOn: "2026-12-01"))
        await open(try store())
        XCTAssertTrue(hub.asked.isEmpty, "not due: checked this month, or never opted in")

        let due = try store(checkedOn: "2026-11-01")
        await open(due, allowed: false)
        XCTAssertTrue(hub.asked.isEmpty)
        await open(due)
        XCTAssertEqual(hub.asked.count, 1)
        await open(due)
        XCTAssertEqual(hub.asked.count, 1, "still due, but looked up already today")
        await open(due, today: "2026-12-25")
        XCTAssertEqual(hub.asked.count, 2)
    }

    func testWithoutAHubTheDaysAutomaticLookupIsNotUsedUp() async throws {
        let memory = Memory()
        let model = model(nil, memory: memory)
        let due = try store(checkedOn: "2026-11-01")
        await model.appeared(store: due, today: Self.today)
        await model.waitUntilIdle()
        XCTAssertNil(memory.day)
        XCTAssertEqual(model.hubAvailable, false)
        XCTAssertNil(model.failure(for: try XCTUnwrap(due.data.homeStatus?.loan), today: Self.today), "no error nobody asked for")
    }

    func testTheStubHubReadsTheDemoLoanAsUnchangedOrRaised() async throws {
        let today = HealthEngine.dateString(Date())
        let loan = try XCTUnwrap(DemoSeed.plan(today: today)?.homeStatus?.loan)
        let request = try XCTUnwrap(LoanRateCheckRequest(loan: loan))
        XCTAssertFalse(loan.rateCheckIsDue(asOf: today), "the demo starts with no check due")

        let same = try await HubBridgeStub(delay: .milliseconds(1)).rateCheck(request)
        guard case .unchanged(let rate, _, _) = LoanRateFinding.evaluate(loan: loan, result: same, today: today) else {
            return XCTFail("\(same)")
        }
        XCTAssertEqual(rate, 8.4)

        let raised = try await HubBridgeStub(delay: .milliseconds(1), rateChanged: true).rateCheck(request)
        guard case .changed(let newRate, _, let repo, _, _) = LoanRateFinding.evaluate(loan: loan, result: raised, today: today) else {
            return XCTFail("\(raised)")
        }
        XCTAssertEqual(newRate, 8.65)
        XCTAssertEqual(repo, 6.25)
    }
}
