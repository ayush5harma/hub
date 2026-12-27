import Foundation
import XCTest
import HubCore
@testable import Hub

/// The to-do screen's live check: the answer lands in the plan, failures stay on the screen, and
/// opening the to-do checks only when the last answer is a day old. No test here reaches a network.
final class TaskLiveCheckModelTests: XCTestCase {
    /// Answers every check the same way and counts them.
    private actor FakeClient: RCMSStatusChecking {
        enum Answer: Sendable {
            case success(TaskLiveCheckResult)
            case failure(any Error & Sendable)
        }
        private let answer: Answer
        private(set) var references: [String] = []
        init(_ answer: Answer) { self.answer = answer }
        func check(reference: String) async throws -> TaskLiveCheckResult {
            references.append(reference)
            switch answer {
            case .success(let result): return result
            case .failure(let error): throw error
            }
        }
    }

    private static let reference = "DEMO-APP-0001"

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A saved plan with one to-do that has a live check, and one without.
    @MainActor private func store(last: TaskLiveCheckResult? = nil, in folder: URL? = nil) throws -> PlanStore {
        let folder = try folder ?? directory()
        var plan = PlanData()
        plan.tasks = [
            JourneyTask(id: "mutation", stage: .aftercare, title: "Mutation", detail: "",
                        liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: Self.reference, lastResult: last)),
            JourneyTask(id: "plain", stage: .aftercare, title: "Plain", detail: ""),
        ]
        try JSONEncoder().encode(plan).write(to: folder.appendingPathComponent("plan.json"))
        return PlanStore(directory: folder)
    }

    private func result(_ checkedAt: String, stage: String? = nil) -> TaskLiveCheckResult {
        TaskLiveCheckResult(checkedAt: checkedAt, status: "InProces", stage: stage)
    }

    @MainActor func testRecordingKeepsTheAnswerAndMarksAChangeAndSaves() throws {
        let folder = try directory()
        let store = try store(last: result("2026-12-01T04:30:00Z"), in: folder)
        try store.recordLiveCheck("mutation", result("2026-12-07T04:30:00Z", stage: "Submited To PO"))
        let check = try XCTUnwrap(store.data.tasks.first?.liveCheck)
        XCTAssertEqual(check.lastResult?.stage, "Submited To PO")
        XCTAssertEqual(check.changedAt, "2026-12-07T04:30:00Z")
        XCTAssertNil(store.persistenceMessage)
        XCTAssertEqual(PlanStore(directory: folder).data.tasks.first?.liveCheck, check, "saved like any edit")

        try store.recordLiveCheck("plain", result("2026-12-07T04:30:00Z"))
        XCTAssertNil(store.data.tasks[1].liveCheck, "a to-do without a check is left alone")
        try store.recordLiveCheck("gone", result("2026-12-07T04:30:00Z"))
        XCTAssertEqual(store.data.tasks.count, 2)
    }

    /// An answer that would make the plan invalid is refused, so the plan keeps saving.
    @MainActor func testAnAnswerThatWouldBreakThePlanIsRefusedAndShownAsAChangedPage() async throws {
        let folder = try directory()
        let store = try store(last: result("2026-12-01T04:30:00Z"), in: folder)
        var ancient = result("2026-12-07T04:30:00Z", stage: "Submited To PO")
        ancient.filedOn = "0001-01-01"
        XCTAssertThrowsError(try store.recordLiveCheck("mutation", ancient)) { error in
            guard case .pageChanged? = error as? RCMSCheckError else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(store.data.tasks.first?.liveCheck?.lastResult?.checkedAt, "2026-12-01T04:30:00Z")

        let model = TaskLiveCheckModel(makeClient: { FakeClient(.success(ancient)) })
        await model.check(taskID: "mutation", store: store)
        XCTAssertEqual(model.errorMessage, RCMSCheckError.pageChanged("").errorDescription)
        XCTAssertEqual(store.data.tasks.first?.liveCheck?.lastResult?.checkedAt, "2026-12-01T04:30:00Z")
        store.data.tasks[1].notes = "a later edit"
        XCTAssertNil(store.persistenceMessage, "later edits still save")
        XCTAssertEqual(PlanStore(directory: folder).data.tasks[1].notes, "a later edit")
    }

    @MainActor func testCheckNowRecordsTheAnswerAndEndsIdle() async throws {
        let store = try store()
        let client = FakeClient(.success(result("2026-12-07T04:30:00Z", stage: "Submited To PO")))
        let model = TaskLiveCheckModel(makeClient: { client })
        await model.check(taskID: "mutation", store: store)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(store.data.tasks.first?.liveCheck?.lastResult?.stage, "Submited To PO")
        let sent = await client.references
        XCTAssertEqual(sent, [Self.reference])
    }

    @MainActor func testAFailureIsShownAndTheLastAnswerKept() async throws {
        let store = try store(last: result("2026-12-01T04:30:00Z"))
        let model = TaskLiveCheckModel(makeClient: { FakeClient(.failure(RCMSCheckError.offline)) })
        await model.check(taskID: "mutation", store: store)
        XCTAssertEqual(model.errorMessage, RCMSCheckError.offline.errorDescription)
        XCTAssertEqual(store.data.tasks.first?.liveCheck?.lastResult?.checkedAt, "2026-12-01T04:30:00Z")

        let notFound = TaskLiveCheckModel(makeClient: { FakeClient(.failure(RCMSCheckError.notFound)) })
        await notFound.check(taskID: "mutation", store: store)
        XCTAssertEqual(notFound.errorMessage, "The RCMS portal has no application with this number.")
    }

    @MainActor func testACancelledCheckShowsNoError() async throws {
        let store = try store()
        let model = TaskLiveCheckModel(makeClient: { FakeClient(.failure(CancellationError())) })
        await model.check(taskID: "mutation", store: store)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(store.data.tasks.first?.liveCheck?.lastResult)
    }

    @MainActor func testOpeningChecksOnlyWhenTheAnswerIsADayOldOrMissing() async throws {
        let now = try XCTUnwrap(TaskLiveCheck.date("2026-12-07T12:00:00Z"))
        let answer = result("2026-12-07T12:00:00Z")

        let fresh = FakeClient(.success(answer))
        let recent = try store(last: result("2026-12-07T00:00:00Z"))
        await TaskLiveCheckModel(makeClient: { fresh }).checkIfDue(taskID: "mutation", store: recent, now: now, allowed: true)
        let freshCalls = await fresh.references.count
        XCTAssertEqual(freshCalls, 0, "12 hours old: no check")

        let stale = FakeClient(.success(answer))
        let old = try store(last: result("2026-12-06T11:00:00Z"))
        await TaskLiveCheckModel(makeClient: { stale }).checkIfDue(taskID: "mutation", store: old, now: now, allowed: true)
        let staleCalls = await stale.references.count
        XCTAssertEqual(staleCalls, 1, "25 hours old: checked")
        XCTAssertEqual(old.data.tasks.first?.liveCheck?.lastResult?.checkedAt, "2026-12-07T12:00:00Z")

        let never = FakeClient(.success(answer))
        await TaskLiveCheckModel(makeClient: { never }).checkIfDue(taskID: "mutation", store: try store(), now: now, allowed: true)
        let neverCalls = await never.references.count
        XCTAssertEqual(neverCalls, 1, "never checked: checked")

        let demo = FakeClient(.success(answer))
        await TaskLiveCheckModel(makeClient: { demo }).checkIfDue(taskID: "mutation", store: try store(), now: now, allowed: false)
        let demoCalls = await demo.references.count
        XCTAssertEqual(demoCalls, 0, "not allowed (the demo plan): no check")

        let plain = FakeClient(.success(answer))
        await TaskLiveCheckModel(makeClient: { plain }).checkIfDue(taskID: "plain", store: try store(), now: now, allowed: true)
        let plainCalls = await plain.references.count
        XCTAssertEqual(plainCalls, 0, "a to-do without a check")
    }

    /// The UI test and the screenshots rely on the seed's answer having no stage and the stub's having one.
    @MainActor func testTheDemoSeedCarriesALiveCheckThatTheStubMoves() async throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: HealthEngine.dateString(Date())))
        let check = try XCTUnwrap(plan.tasks.first { $0.id == "demo-task-mutation" }?.liveCheck)
        let seeded = try XCTUnwrap(check.lastResult)
        XCTAssertNil(seeded.stage)
        let stubbed = try await RCMSStatusStub(delay: .zero).check(reference: check.reference)
        XCTAssertEqual(stubbed.caseNumber, seeded.caseNumber)
        XCTAssertEqual(stubbed.court, seeded.court)
        XCTAssertEqual(stubbed.filedOn, seeded.filedOn, "the stub's filing day follows the seed's day shift")
        XCTAssertEqual(check.recording(stubbed).changedAt, stubbed.checkedAt)
        XCTAssertTrue(TaskLiveCheckModel.defaultClient() is RCMSStatusClient, "the test host is no demo launch")
    }

    /// A kind written by a later build loads with the plan and stays as it was: never checked,
    /// never recorded and never shown.
    @MainActor func testAKindFromALaterBuildIsNeverCheckedOrShown() async throws {
        let folder = try directory()
        let future = TaskLiveCheck(kind: TaskLiveCheckKind(rawValue: "futureOfficeStatus"), reference: "ref with spaces",
                                   lastResult: result("2026-12-01T04:30:00Z"))
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "future", stage: .aftercare, title: "Future", detail: "", liveCheck: future)]
        try JSONEncoder().encode(plan).write(to: folder.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: folder)
        XCTAssertEqual(store.data.tasks.first?.liveCheck, future, "the plan loads with it")

        let client = FakeClient(.success(result("2026-12-07T04:30:00Z", stage: "Submited To PO")))
        let model = TaskLiveCheckModel(makeClient: { client })
        await model.check(taskID: "future", store: store)
        await model.checkIfDue(taskID: "future", store: store, now: Date(), allowed: true)
        let asked = await client.references
        XCTAssertEqual(asked, [])
        XCTAssertEqual(model.phase, .idle)
        try store.recordLiveCheck("future", result("2026-12-07T04:30:00Z", stage: "Submited To PO"))
        XCTAssertEqual(store.data.tasks.first?.liveCheck, future)
        XCTAssertNil(TaskLiveCheckText.rowLine(store.data.tasks[0]))
    }

    @MainActor func testRowLineAndAgeWords() throws {
        let store = try store(last: result("2026-12-07T04:30:00Z", stage: "Submited To PO"))
        XCTAssertEqual(TaskLiveCheckText.rowLine(store.data.tasks[0]), "RCMS: In process · With the presiding officer")
        XCTAssertNil(TaskLiveCheckText.rowLine(store.data.tasks[1]))
        XCTAssertNil(TaskLiveCheckText.rowLine(try self.store().data.tasks[0]), "no line before the first answer")

        let now = try XCTUnwrap(TaskLiveCheck.date("2026-12-07T12:00:00Z"))
        XCTAssertEqual(TaskLiveCheckText.ago("2026-12-07T11:59:30Z", now: now), "just now")
        XCTAssertEqual(TaskLiveCheckText.ago("2026-12-07T10:00:00Z", now: now), "2 hours ago")
        XCTAssertEqual(TaskLiveCheckText.ago("garbled", now: now), "garbled")
    }
}
