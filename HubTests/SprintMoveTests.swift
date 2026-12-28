import XCTest
import HubCore
@testable import Hub

/// Moving Reminders and Calendar after the sprint start changes: which leftovers are offered for removal,
/// how the two previews are counted, and what one Apply writes. A fake stands in for both apps, so
/// nothing here touches EventKit. All data invented.
@MainActor final class SprintMoveTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private final class FakeScheduler: SprintScheduling {
        var assumesEarlierApply = false
        var reminderRows = [HubSchedulePreviewRow(id: "m1", title: "Week 2", action: "Update", detail: "", revision: "")]
        var calendarRows = [HubSchedulePreviewRow(id: "routine-walk", title: "Walk", action: "Replace future", detail: "a", revision: "")]
        /// What the calendar lists when it is read again after the first time.
        var laterCalendarRows: [HubSchedulePreviewRow]?
        var reminderFailure: String?
        private(set) var calls: [String] = []
        private var calendarReads = 0

        private func preview(_ kind: String, _ rows: [HubSchedulePreviewRow]) -> HubSchedulePreview {
            HubSchedulePreview(kind: kind, destination: "Fake", rows: rows, createdAt: Date())
        }
        func previewHealthReminders(store: PlanStore) async throws -> HubSchedulePreview {
            calls.append("read reminders")
            if let reminderFailure { throw HubScheduleError.message(reminderFailure) }
            return preview("Reminders", reminderRows)
        }
        func previewHealthCalendar(store: PlanStore) async throws -> HubSchedulePreview {
            calls.append("read calendar")
            calendarReads += 1
            return preview("Calendar", calendarReads > 1 ? laterCalendarRows ?? calendarRows : calendarRows)
        }
        func syncHealthReminders(store: PlanStore, expectedPreviewID: UUID) async throws -> String {
            calls.append("write reminders"); return "Reminders saved."
        }
        func syncHealthCalendar(store: PlanStore, expectedPreviewID: UUID) async throws -> String {
            calls.append("write calendar"); return "Calendar saved."
        }
    }

    private var directories: [URL] = []
    override func tearDown() async throws {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
    }

    private func store(reminderID: String? = "r1", lastCalendarSync: String = "2030-01-01T00:00:00Z") -> PlanStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sprint-move-\(UUID().uuidString)")
        directories.append(directory)
        let store = PlanStore(directory: directory)
        store.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2030-01-01", durationDays: 60,
            milestones: [HealthMilestone(id: "m1", title: "Week 2", dayOffset: 13, reminderID: reminderID)])
        store.connections.lastCalendarSync = lastCalendarSync
        return store
    }

    func testOnlyWhatHubHasWrittenBeforeIsRead() async {
        let never = store(reminderID: nil, lastCalendarSync: "")
        // The money roadmap's reminders set this too, so it says nothing about the sprint's.
        never.connections.lastReminderSync = "2030-01-01T00:00:00Z"
        let fake = FakeScheduler()
        let move = SprintMove(store: never, scheduler: fake)
        XCTAssertFalse(move.isInUse)
        await move.load(store: never)
        XCTAssertTrue(fake.calls.isEmpty)
        XCTAssertFalse(move.canApply)

        let reminders = SprintMove(store: store(lastCalendarSync: ""), scheduler: FakeScheduler())
        XCTAssertTrue(reminders.usesReminders)
        XCTAssertFalse(reminders.usesCalendar)
    }

    func testLoadingWritesNothingAndOneApplyWritesBoth() async {
        let store = store()
        let fake = FakeScheduler()
        let move = SprintMove(store: store, scheduler: fake)
        await move.load(store: store)
        XCTAssertEqual(fake.calls, ["read reminders", "read calendar"])
        XCTAssertEqual(move.summary.headline, "Update 1 reminder and 1 calendar block to the new dates")
        await move.apply(store: store)
        XCTAssertEqual(fake.calls, ["read reminders", "read calendar", "write reminders", "read calendar", "write calendar"])
        XCTAssertEqual(move.results, ["Reminders saved.", "Calendar saved."])
        XCTAssertFalse(move.canApply, "one Apply")
    }

    func testCalendarIsNotWrittenWhenItNoLongerListsWhatWasShown() async {
        let store = store()
        let fake = FakeScheduler()
        fake.laterCalendarRows = fake.calendarRows + [HubSchedulePreviewRow(id: "remove-x", title: "Old", action: "Remove future", detail: "", revision: "")]
        let move = SprintMove(store: store, scheduler: fake)
        await move.load(store: store)
        await move.apply(store: store)
        XCTAssertFalse(fake.calls.contains("write calendar"))
        XCTAssertEqual(move.results, ["Reminders saved."])
        XCTAssertEqual(move.calendar?.rows, fake.laterCalendarRows, "the new list is shown for a second tap")
        XCTAssertEqual(move.problems.count, 1)
        XCTAssertTrue(move.canApply)
    }

    func testOneSideFailingLeavesTheOther() async {
        let store = store()
        let fake = FakeScheduler()
        fake.reminderFailure = "Access was not granted."
        let move = SprintMove(store: store, scheduler: fake)
        await move.load(store: store)
        XCTAssertNil(move.reminders)
        XCTAssertEqual(move.problems, ["Reminders: Access was not granted."])
        await move.apply(store: store)
        XCTAssertEqual(move.results, ["Calendar saved."])
        XCTAssertFalse(fake.calls.contains("write reminders"))
    }

    func testTheSummaryCountsWhatWouldBeWritten() {
        func row(_ action: String) -> HubSchedulePreviewRow {
            HubSchedulePreviewRow(id: UUID().uuidString, title: "", action: action, detail: "", revision: "")
        }
        let mixed = SprintMoveSummary(reminders: ["Create", "Update", "Remove", "Skip", "Keep completed", "Conflict"].map(row),
                                      calendar: ["Create", "Replace future", "Remove future", "Keep"].map(row))
        XCTAssertEqual(mixed.headline, "Update 2 reminders and 2 calendar blocks to the new dates")
        XCTAssertEqual(mixed.note, "Also removes 2 old entries that no longer belong.")
        XCTAssertEqual(mixed.leftAlone, 2)
        let onlyRemovals = SprintMoveSummary(reminders: [row("Remove")], calendar: [])
        XCTAssertEqual(onlyRemovals.headline, "Remove 1 old entry")
        XCTAssertNil(onlyRemovals.note)
        XCTAssertEqual(SprintMoveSummary(reminders: [row("Keep completed")], calendar: [row("Keep")]).headline, "Nothing to change")
    }

    func testOnlyKnownLeftoversAreOfferedForRemoval() throws {
        let before = HealthWorkspace(cycleID: "c1", startDate: "2030-01-01", milestones: [
            HealthMilestone(id: "kept", title: "Kept", dayOffset: 13), HealthMilestone(id: "gone", title: "Gone", dayOffset: 20)
        ])
        let now = try HealthEngine.restart(before, startDate: "2030-03-01").removingMilestone(id: "gone")
        func reason(_ id: String, _ cycle: String? = nil) -> String? {
            HealthCalendarPlanner.leftoverReason(HealthCalendarPlanner.marker("milestone", id, cycle: cycle), in: now)
        }
        XCTAssertEqual(reason("gone", "c1"), "Its checkpoint was removed from the sprint.")
        XCTAssertEqual(reason("gone"), "Its checkpoint was removed from the sprint.", "a calendar block has no cycle in its link")
        XCTAssertEqual(reason("kept", "c1"), "Left over from an earlier start date.")
        XCTAssertNil(reason("kept", now.cycleID), "this cycle's own")
        XCTAssertNil(reason("kept"), "a fixed date's, or a block")
        XCTAssertNil(reason("someone-elses"), "a checkpoint this plan never had, perhaps another device's")
        XCTAssertNil(reason("kept", "another-devices-cycle"))
        XCTAssertNil(HealthCalendarPlanner.leftoverReason(HealthCalendarPlanner.marker("routine", "gone", cycle: "c1"), in: now))
        XCTAssertNil(HealthCalendarPlanner.leftoverReason(URL(string: "hub://finance/roadmap/gone"), in: now))
        XCTAssertNil(HealthCalendarPlanner.leftoverReason(nil, in: now))
    }

    func testTheUndoIsOfferedOnceAndGoesWithAnotherRestart() throws {
        let store = store()
        let before = store.healthWorkspace
        let slot = SprintUndoSlot()
        store.healthWorkspace = try HealthEngine.restart(before, startDate: "2030-03-01")
        slot.hold(before: before, after: store.healthWorkspace)
        XCTAssertEqual(slot.previousStart(for: store.healthWorkspace), "2030-01-01")
        try slot.undo(in: store)
        XCTAssertEqual(store.healthWorkspace.startDate, "2030-01-01")
        XCTAssertEqual(store.healthWorkspace.milestones, before.milestones)
        XCTAssertNil(slot.previousStart(for: store.healthWorkspace))

        let again = try HealthEngine.restart(before, startDate: "2030-04-01")
        slot.hold(before: before, after: again)
        XCTAssertNil(slot.previousStart(for: try HealthEngine.restart(again, startDate: "2030-05-01")),
                     "a later restart is not this one's to undo")
    }
}
