import Foundation
import XCTest
import HubCore
@testable import Hub

/// What the Home pages read from to-dos, overdue items and furniture. Synthetic values only.
@MainActor final class HomeOverviewTests: XCTestCase {
    private func store(_ edit: (inout PlanData) -> Void) throws -> PlanStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = PlanStore(directory: url)
        var plan = store.data
        edit(&plan)
        store.data = plan
        return store
    }

    private func task(_ id: String, _ stage: PurchaseStage, due: String = "", complete: Bool = false, retired: Bool? = nil) -> JourneyTask {
        JourneyTask(id: id, stage: stage, title: id, detail: "", complete: complete, dueDate: due, retired: retired)
    }

    /// A done to-do read "In 40 days" as though it were still ahead.
    func testADoneToDoIsDatedWithoutCountingDaysAndAnOpenOneCounts() throws {
        let today = Date()
        let day = HealthEngine.dateString(today)
        let ahead = HubAssistantDigest.addingDays(40, to: day)
        let behind = HubAssistantDigest.addingDays(-3, to: day)
        let store = try store {
            $0.tasks = [self.task("done", .aftercare, due: ahead, complete: true), self.task("open", .aftercare, due: ahead),
                        self.task("late", .aftercare, due: behind), self.task("undated", .aftercare)]
        }
        let model = HomeAreaModel(store: store, today: today)
        func row(_ id: String) -> HomeTaskRow { HomeTaskRow(task: model.plan.tasks.first { $0.id == id }!, model: model) }
        XCTAssertFalse(row("done").due.text.contains("days"), row("done").due.text)
        XCTAssertEqual(row("open").due.text, DueLine(day: ahead, today: day).text)
        XCTAssertTrue(row("open").due.text.hasSuffix("in 40 days"), row("open").due.text)
        XCTAssertTrue(row("late").due.isLate)
        XCTAssertEqual(row("undated").due.text, "No date")
    }

    /// Today lists what the Home area lists as overdue, and the other areas' besides.
    func testTodayAndHomeListTheSameOverdueHouseItems() throws {
        let today = Date()
        let behind = HubAssistantDigest.addingDays(-3, to: HealthEngine.dateString(today))
        let store = try store {
            $0.tasks = [self.task("late", .aftercare, due: behind)]
            $0.financeWorkspace?.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "bill", date: behind, title: "Sample bill", direction: .outflow, amount: 100)])
            // A question naming a late draw is that draw's to-do, not a second one.
            $0.homeStatus?.questions = [HomeQuestion(id: "q-late", title: "Has the third draw gone out?", dueDate: behind, drawID: "draw-3")]
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let day = HealthEngine.dateString(today)
        let listed = HubTodo.items(store: store, cards: CardsStore(directory: url), today: day).filter { $0.isLate(on: day) }
        let house = HomeAreaModel(store: store, today: today).overdue
        XCTAssertTrue(house.contains { $0.id == "task:late" })
        XCTAssertTrue(house.contains { $0.id == "draw:draw-3" })
        XCTAssertFalse(house.contains { $0.id == "question:q-late" })
        XCTAssertEqual(listed.filter { $0.area == .home }, house)
        XCTAssertTrue(listed.contains { $0.id == "roadmap:bill" })
    }

    func testAStoredFurnitureValueOutsideTheListIsStillOffered() {
        XCTAssertEqual(FurnitureEditor.choices(["A", "B"], stored: "B"), ["A", "B"])
        XCTAssertEqual(FurnitureEditor.choices(["A", "B"], stored: "Good"), ["A", "B", "Good"])
    }

    /// Opt-in: the to-dos as they read after a staged seed's groups run on the phone's readback.
    /// Skipped unless HUB_PATCH_CHECK_PLAN and HUB_PATCH_CHECK_SEED are set (prefix them with
    /// TEST_RUNNER_ for xcodebuild). Prints counts and task ids only.
    func testStagedPersonalSeedLeavesHomeOnADatedNextAction() throws {
        let env = ProcessInfo.processInfo.environment
        guard let planPath = env["HUB_PATCH_CHECK_PLAN"], let seedPath = env["HUB_PATCH_CHECK_SEED"] else {
            throw XCTSkip("Set HUB_PATCH_CHECK_PLAN and HUB_PATCH_CHECK_SEED to check a private seed.")
        }
        let phone = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: planPath)))
        let seed = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: seedPath)))
        let patched = PlanPatchEngine.apply(groups: seed.pendingPatches ?? [], to: phone, today: HealthEngine.dateString(Date())).plan
        let store = try store { $0 = patched }
        let model = HomeAreaModel(store: store)
        let summary = "private home check: next \(model.nextTask?.id ?? "none") (due \(model.nextTask?.dueDate ?? "-")); "
            + "open \(model.openTasks.count), required open \(store.requiredOpenCount)"
        // Test output is not in xcodebuild's log; an activity name lands in the result bundle.
        XCTContext.runActivity(named: summary) { _ in print(summary) }
        XCTAssertFalse(model.nextTask?.dueDate.isEmpty ?? true, "the next action has a target date")
    }
}
