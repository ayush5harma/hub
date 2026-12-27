import XCTest
import HubCore
@testable import Hub

final class HubMigrationTests: XCTestCase {
    @MainActor func testLegacyModulesAreAddedWithoutChangingDeal() throws {
        var legacy = PlanData()
        legacy.meetingNotes = "User-owned meeting notes"
        var seed = PlanData()
        seed.financeWorkspace = FinanceWorkspace()
        seed.financeWorkspace?.asOf = "2026-10-16"
        seed.healthWorkspace = HealthWorkspace(startDate: "2026-10-17")
        seed.propertyReview = PropertyReviewData()
        let migrated = PlanStore.addingMissingHubModules(to: legacy, from: seed)
        XCTAssertEqual(migrated.meetingNotes, legacy.meetingNotes)
        XCTAssertEqual(migrated.healthWorkspace?.startDate, "2026-10-17")
        XCTAssertEqual(migrated.financeWorkspace?.asOf, "2026-10-16")
        XCTAssertNotNil(migrated.propertyReview)
        let twice = PlanStore.addingMissingHubModules(to: migrated, from: seed)
        XCTAssertEqual(twice.healthWorkspace, migrated.healthWorkspace)
    }

    @MainActor func testHomeStatusIsAddedOnceAndTheOwnersTicksSurvive() {
        let seedStatus = HomeStatus(asOf: "2026-11-16", headline: "Seed",
                                    questions: [HomeQuestion(id: "q", title: "Seed question")])
        var seed = PlanData()
        seed.homeStatus = seedStatus

        let migrated = PlanStore.addingMissingHubModules(to: PlanData(), from: seed)
        XCTAssertEqual(migrated.homeStatus, seedStatus)

        var ticked = migrated
        ticked.homeStatus = seedStatus.settingQuestionResolved(id: "q", resolved: true)
        let again = PlanStore.addingMissingHubModules(to: ticked, from: seed)
        XCTAssertEqual(again.homeStatus?.questions.first?.resolved, true)
        XCTAssertEqual(again.homeStatus, ticked.homeStatus)

        var noStatusSeed = PlanData()
        noStatusSeed.homeStatus = nil
        XCTAssertNil(PlanStore.addingMissingHubModules(to: PlanData(), from: noStatusSeed).homeStatus)
        XCTAssertNil(PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: false).homeStatus,
                     "the example's fictional house must never fill a saved plan")
    }

    /// Opt-in: HUB_PATCH_CHECK_PLAN is the phone's plan read back from the device and
    /// HUB_HOME_STATUS_SEED the staged seed (prefix both with TEST_RUNNER_ under xcodebuild). The
    /// migration must add homeStatus and leave every other field of the phone's file as it was.
    /// Prints counts only.
    @MainActor func testStagedHomeStatusSeedOnlyAddsHomeStatusToThePhonePlan() throws {
        let env = ProcessInfo.processInfo.environment
        guard let planPath = env["HUB_PATCH_CHECK_PLAN"], let seedPath = env["HUB_HOME_STATUS_SEED"] else {
            throw XCTSkip("Set HUB_PATCH_CHECK_PLAN and HUB_HOME_STATUS_SEED to check a private seed.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("plan.json")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: planPath), to: copy)

        let rawBytes = try Data(contentsOf: copy)
        let phone = try JSONDecoder().decode(PlanData.self, from: rawBytes)
        let seed = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: seedPath)))
        XCTAssertNil(phone.homeStatus, "the phone already has a homeStatus; nothing would be added")
        let seedStatus = try XCTUnwrap(seed.homeStatus)

        let migrated = PlanStore.addingMissingHubModules(to: phone, from: seed)
        XCTAssertEqual(migrated.homeStatus, seedStatus)
        try PlanValidation.validate(migrated)
        let known = Set(migrated.payments.map(\.id))
        XCTAssertTrue(Set(seedStatus.construction?.paymentIDs ?? []).isSubset(of: known))

        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: rawBytes) as? [String: Any])
        var after = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(migrated)) as? [String: Any])
        XCTAssertNotNil(after.removeValue(forKey: "homeStatus"))
        XCTAssertEqual(NSDictionary(dictionary: after), NSDictionary(dictionary: raw),
                       "the migrated plan differs from the phone's file outside homeStatus")
        let twice = PlanStore.addingMissingHubModules(to: migrated, from: seed)
        XCTAssertEqual(twice.homeStatus, migrated.homeStatus)
        print("home status migration check: top-level fields \(raw.count) kept, homeStatus added; "
              + "tasks \(phone.tasks.count) -> \(migrated.tasks.count); payments \(phone.payments.count) -> \(migrated.payments.count); "
              + "applied patch ids \(migrated.appliedPatches?.count ?? 0)")
    }

    /// Opt-in: the launch pipeline exactly as PlanStore runs it on the phone (the seed's groups,
    /// then missing modules) over HUB_PATCH_CHECK_PLAN with HUB_PATCH_CHECK_SEED. Expectations come
    /// from the environment too (HUB_PATCH_CHECK_GOAL month, HUB_PATCH_CHECK_SPRINT_START day), so
    /// no owner value lives in git. Prints group ids, their results and those two values only.
    @MainActor func testStagedSeedOnTheReadbackGivesWhatTheOwnerExpects() throws {
        let env = ProcessInfo.processInfo.environment
        guard let planPath = env["HUB_PATCH_CHECK_PLAN"], let seedPath = env["HUB_PATCH_CHECK_SEED"] else {
            throw XCTSkip("Set HUB_PATCH_CHECK_PLAN and HUB_PATCH_CHECK_SEED to check a private seed.")
        }
        let phone = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: planPath)))
        let seed = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: seedPath)))
        let patched = PlanStore.applyingFactsPatches(to: phone, from: seed, seedIsPersonal: true,
                                                     today: HealthEngine.dateString(Date()))
        let plan = PlanStore.addingMissingHubModules(to: patched.plan, from: seed)
        try PlanValidation.validate(plan)

        let decided = patched.decided.map { "\($0.id)=\($0.result)" }.joined(separator: ", ")
        let already = Set(phone.appliedPatches?.map(\.id) ?? [])
        let untouched = (seed.pendingPatches ?? []).map(\.id).filter(already.contains)
        let summary = "pipeline check: decided [\(decided)]; already on the phone \(untouched.count); "
            + "homeStatus \(plan.homeStatus == nil ? "missing" : "present"); goal \(plan.financeWorkspace?.repayment.debtFreeGoal ?? "nil"); "
            + "sprint start \(plan.healthWorkspace?.startDate ?? "nil"); archived starts "
            + (plan.healthWorkspace?.archivedCycles.map(\.startDate).joined(separator: ",") ?? "")
        XCTContext.runActivity(named: summary) { _ in print(summary) }

        XCTAssertTrue(patched.decided.allSatisfy { $0.result == .applied }, "a group was decided and skipped")
        XCTAssertNotNil(plan.homeStatus)
        if let goal = env["HUB_PATCH_CHECK_GOAL"] { XCTAssertEqual(plan.financeWorkspace?.repayment.debtFreeGoal, goal) }
        if let start = env["HUB_PATCH_CHECK_SPRINT_START"] { XCTAssertEqual(plan.healthWorkspace?.startDate, start) }
        let again = PlanStore.applyingFactsPatches(to: plan, from: seed, seedIsPersonal: true, today: HealthEngine.dateString(Date()))
        XCTAssertTrue(again.decided.isEmpty, "a second launch would run a group again")
    }

    @MainActor func testExistingModulesWinOverNewBundle() {
        var edited = PlanData()
        edited.healthWorkspace = HealthWorkspace(startDate: "2026-11-01")
        edited.financeWorkspace = FinanceWorkspace()
        edited.financeWorkspace?.repayment.targetNetIncome = 123
        edited.propertyReview = PropertyReviewData()
        edited.propertyReview?.summary = "My independent inspection"
        var seed = PlanData()
        seed.healthWorkspace = HealthWorkspace(startDate: "2026-10-17")
        seed.financeWorkspace = FinanceWorkspace()
        seed.propertyReview = PropertyReviewData()
        let result = PlanStore.addingMissingHubModules(to: edited, from: seed)
        XCTAssertEqual(result.healthWorkspace, edited.healthWorkspace)
        XCTAssertEqual(result.financeWorkspace, edited.financeWorkspace)
        XCTAssertEqual(result.propertyReview, edited.propertyReview)
    }

    @MainActor func testHubModulesPersistAsOnePlan() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PlanStore(directory: dir)
        store.healthWorkspace = HealthWorkspace(startDate: "2026-10-17")
        var finance = FinanceWorkspace()
        finance.repayment.targetNetIncome = 345_678
        store.financeWorkspace = finance
        store.propertyReview.summary = "Independent review pending"
        XCTAssertNil(store.persistenceMessage)
        let restored = PlanStore(directory: dir)
        XCTAssertEqual(restored.financeWorkspace.repayment.targetNetIncome, 345_678)
        XCTAssertEqual(restored.healthWorkspace.startDate, "2026-10-17")
        XCTAssertEqual(restored.propertyReview.summary, "Independent review pending")
    }

    @MainActor func testMeetingMigrationPreservesEditedPlanAndNeverRestoresDeletedSnag() throws {
        var legacy = PlanData()
        legacy.inputs.price = 12_345_678
        legacy.inputs.bankCash = 456_789
        legacy.meetingNotes = "My negotiated terms"
        legacy.banks = [BankOffer(id: "my-bank", name: "My bank", product: "Home loan", notes: "Custom quote")]
        legacy.financeWorkspace = FinanceWorkspace()
        legacy.financeWorkspace?.repayment.targetNetIncome = 123_456
        legacy.healthWorkspace = HealthWorkspace(startDate: "2026-11-01")
        legacy.propertyReview = PropertyReviewData()
        legacy.propertyReview?.summary = "My inspection"
        legacy.decisionWorkspace = .empty
        legacy.decisionWorkspace?.meetingOutcome = "My earlier outcome"
        var existing = SnagItem()
        existing.id = "stable-snag"
        existing.issue = "My edited issue"
        existing.status = .accepted
        legacy.snags = [existing]

        var seed = PlanData()
        seed.meetingPreparation = MeetingPreparation()
        seed.meetingPreparation?.outcome = "Bundled draft"
        var duplicate = SnagItem()
        duplicate.id = "stable-snag"
        duplicate.issue = "Bundle issue"
        var suggested = SnagItem()
        suggested.id = "new-snag"
        suggested.issue = "New inspection point"
        seed.meetingPreparation?.recommendedSnags = [duplicate, suggested]

        var migrated = PlanStore.addingMissingHubModules(to: legacy, from: seed)
        XCTAssertEqual(migrated.inputs.price, 12_345_678)
        XCTAssertEqual(migrated.inputs.bankCash, 456_789)
        XCTAssertEqual(migrated.banks.first?.notes, "Custom quote")
        XCTAssertEqual(migrated.meetingNotes, "My negotiated terms")
        XCTAssertEqual(migrated.financeWorkspace?.repayment.targetNetIncome, 123_456)
        XCTAssertEqual(migrated.healthWorkspace?.startDate, "2026-11-01")
        XCTAssertEqual(migrated.propertyReview?.summary, "My inspection")
        XCTAssertEqual(migrated.decisionWorkspace?.meetingOutcome, "My earlier outcome")
        XCTAssertEqual(migrated.snags.count, 2)
        XCTAssertEqual(migrated.snags.first?.issue, "My edited issue")
        XCTAssertEqual(migrated.snags.first?.status, .accepted)

        migrated.snags.removeAll { $0.id == "new-snag" }
        migrated.meetingPreparation?.outcome = "My edited outcome"
        let again = PlanStore.addingMissingHubModules(to: migrated, from: seed)
        XCTAssertEqual(again.meetingPreparation?.outcome, "My edited outcome")
        XCTAssertEqual(again.snags.map(\.id), ["stable-snag"])
    }

    @MainActor func testRecommendedSnagCannotReuseExistingTaskID() throws {
        var legacy = PlanData()
        legacy.tasks = [JourneyTask(id: "shared-id", stage: .meeting, title: "My task", detail: "Retain me")]
        var seed = PlanData()
        seed.meetingPreparation = MeetingPreparation()
        var suggestion = SnagItem()
        suggestion.id = "shared-id"
        suggestion.issue = "Suggested inspection"
        seed.meetingPreparation?.recommendedSnags = [suggestion]
        let migrated = PlanStore.addingMissingHubModules(to: legacy, from: seed)
        XCTAssertTrue(migrated.snags.isEmpty)
        XCTAssertEqual(migrated.tasks.first?.title, "My task")
        try PlanValidation.validate(migrated)
    }

    // MARK: Money roadmap

    private func seedWithRoadmap() -> PlanData {
        var seed = PlanData()
        seed.financeWorkspace = FinanceWorkspace()
        seed.financeWorkspace?.roadmap = FinanceRoadmap(asOf: "2026-11-01", title: "Seed roadmap",
            events: [RoadmapEvent(id: "e1", date: "2026-11-10", title: "Seed event", kind: .emi, direction: .outflow, amount: 10)])
        return seed
    }

    @MainActor func testRoadmapIsAddedWhenFinanceExistsWithoutOne() {
        var saved = PlanData()
        saved.financeWorkspace = FinanceWorkspace()
        saved.financeWorkspace?.repayment.targetNetIncome = 777
        let migrated = PlanStore.addingMissingHubModules(to: saved, from: seedWithRoadmap())
        XCTAssertEqual(migrated.financeWorkspace?.roadmap?.title, "Seed roadmap")
        XCTAssertEqual(migrated.financeWorkspace?.repayment.targetNetIncome, 777)
    }

    @MainActor func testRoadmapIsAddedWhenFinanceIsAbsent() {
        let migrated = PlanStore.addingMissingHubModules(to: PlanData(), from: seedWithRoadmap())
        XCTAssertEqual(migrated.financeWorkspace?.roadmap?.events.count, 1)
    }

    @MainActor func testExistingRoadmapIsNeverReplacedAndMigrationIsIdempotent() {
        var saved = PlanData()
        saved.financeWorkspace = FinanceWorkspace()
        saved.financeWorkspace?.roadmap = FinanceRoadmap(asOf: "2026-11-02", title: "Mine",
            events: [RoadmapEvent(id: "mine", date: "2026-11-12", title: "My event", status: .done)])
        let once = PlanStore.addingMissingHubModules(to: saved, from: seedWithRoadmap())
        XCTAssertEqual(once.financeWorkspace?.roadmap, saved.financeWorkspace?.roadmap)
        let twice = PlanStore.addingMissingHubModules(to: once, from: seedWithRoadmap())
        XCTAssertEqual(twice.financeWorkspace?.roadmap, once.financeWorkspace?.roadmap)
    }

    @MainActor func testOnlyAPersonalSeedFillsARoadmapIntoAFinanceWorkspace() {
        var saved = PlanData()
        saved.financeWorkspace = FinanceWorkspace()
        let fromPersonal = PlanStore.addingMissingHubModules(to: saved, from: seedWithRoadmap(), seedIsPersonal: true)
        XCTAssertNotNil(fromPersonal.financeWorkspace?.roadmap)
        let fromExample = PlanStore.addingMissingHubModules(to: saved, from: seedWithRoadmap(), seedIsPersonal: false)
        XCTAssertNil(fromExample.financeWorkspace?.roadmap)
        // A plan with no finance workspace at all stays without one: nothing invented is added to it.
        let bare = PlanStore.addingMissingHubModules(to: PlanData(), from: seedWithRoadmap(), seedIsPersonal: false)
        XCTAssertNil(bare.financeWorkspace)
    }

    @MainActor func testPatchGroupsRunOnlyFromAPersonalSeed() {
        var seed = PlanData()
        seed.pendingPatches = [PlanPatchGroup(id: "g", summary: "", ops: [PlanPatchOp(op: "replace", path: "/generalNotes", value: .string("patched"))])]
        var saved = PlanData()
        saved.generalNotes = "mine"
        let personal = PlanStore.applyingFactsPatches(to: saved, from: seed, seedIsPersonal: true, today: "2026-11-06")
        XCTAssertEqual(personal.plan.generalNotes, "patched")
        XCTAssertEqual(personal.decided.count, 1)
        let example = PlanStore.applyingFactsPatches(to: saved, from: seed, seedIsPersonal: false, today: "2026-11-06")
        XCTAssertEqual(example.plan.generalNotes, "mine")
        XCTAssertTrue(example.decided.isEmpty)
        XCTAssertNil(example.plan.appliedPatches)
    }

    /// The test host bundles the example plan, so a saved real plan must come through untouched.
    @MainActor func testSavedPlanIsNeverGivenTheExampleRoadmapOrPatches() throws {
        XCTAssertFalse(PlanStore.bundledSeed().isPersonal, "unit tests run against the example seed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var old = PlanData()
        old.generalNotes = "Saved by an earlier build"
        old.financeWorkspace = FinanceWorkspace()
        old.financeWorkspace?.bankCash = 4321
        let bytes = try JSONEncoder().encode(old)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(text.contains("roadmap") || text.contains("appliedPatches") || text.contains("pendingPatches"))
        try bytes.write(to: dir.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: dir)
        XCTAssertNil(store.persistenceMessage)
        XCTAssertEqual(store.data.generalNotes, "Saved by an earlier build")
        XCTAssertEqual(store.financeWorkspace.bankCash, 4321)
        XCTAssertNil(store.financeWorkspace.roadmap)
        XCTAssertNil(store.data.appliedPatches)
        XCTAssertNil(store.data.pendingPatches)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("plan.json")), bytes, "nothing was rewritten")
    }

    @MainActor func testFreshInstallKeepsTheExampleRoadmapWithoutRunningItsPatch() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PlanStore(directory: dir)
        XCTAssertNotNil(store.financeWorkspace.roadmap)
        XCTAssertEqual(store.financeWorkspace.bankCash, PlanStore.bundledPlan().financeWorkspace?.bankCash)
        XCTAssertNil(store.data.pendingPatches)
    }

    @MainActor func testImportClearsPendingPatchesAndAddsNoExampleRoadmap() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: file) }
        var incoming = PlanData()
        incoming.financeWorkspace = FinanceWorkspace()
        incoming.pendingPatches = [PlanPatchGroup(id: "x", summary: "", ops: [])]
        try JSONEncoder().encode(incoming).write(to: file)
        let store = PlanStore(directory: dir)
        try store.importPlan(from: file)
        XCTAssertNil(store.data.pendingPatches)
        XCTAssertNil(store.financeWorkspace.roadmap)
    }

    @MainActor func testSettingRoadmapStatusPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PlanStore(directory: dir)
        let id = try XCTUnwrap(store.financeWorkspace.roadmap?.events.first { $0.status == .planned }?.id)
        store.setRoadmapStatus(id, .done)
        let reloaded = PlanStore(directory: dir)
        XCTAssertEqual(reloaded.financeWorkspace.roadmap?.events.first { $0.id == id }?.status, .done)
    }
}
