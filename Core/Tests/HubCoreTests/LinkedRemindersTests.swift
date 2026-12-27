import Foundation
import XCTest
@testable import HubCore

/// A to-do linked to an Apple Reminder shows the reminder's live date and tick; when the reminder
/// is gone or unreadable it falls back to the plan's own fields with a note. Fictional data only.
final class LinkedRemindersTests: XCTestCase {
    /// Answers from a dictionary and records what was asked, so the merge never reads EventKit.
    private final class FakeReminderSource: LinkedReminderSource {
        var access = true
        var reminders: [String: LinkedReminderSnapshot] = [:]
        private(set) var asked: [String] = []
        func lookup(_ reminderID: String) -> LinkedReminderLookup {
            asked.append(reminderID)
            guard access else { return .noAccess }
            return reminders[reminderID].map(LinkedReminderLookup.found) ?? .missing
        }
    }

    private let linkedID = "0F0F0F0F-1111-2222-3333-444455556666"

    private func task(reminderID: String? = nil, due: String = "2026-12-01", complete: Bool = false) -> JourneyTask {
        JourneyTask(id: "call-builder", stage: .handover, title: "Call the example builder", detail: "",
                    complete: complete, dueDate: due, reminderID: reminderID)
    }

    private func reminder(due: String? = "2026-12-09", completed: Bool = false, notes: String? = nil) -> LinkedReminderSnapshot {
        LinkedReminderSnapshot(identifier: "local-1", title: "Call the example builder", dueDate: due,
                               completed: completed, notes: notes)
    }

    func testTasksSavedBeforeTheLinkDecodeWithoutIt() throws {
        let old = #"{"id":"t","stage":"Registration","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":""}"#
        let decoded = try JSONDecoder().decode(JourneyTask.self, from: Data(old.utf8))
        XCTAssertNil(decoded.reminderID)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertFalse(encoded.contains("reminderID"), "an unlinked task keeps the old shape")
        let linked = try JSONDecoder().decode(JourneyTask.self, from: JSONEncoder().encode(task(reminderID: linkedID)))
        XCTAssertEqual(linked.reminderID, linkedID)
    }

    func testAnUnlinkedTaskNeverAsksTheSource() {
        let source = FakeReminderSource()
        let merged = LinkedTasks.merge(task(), source: source)
        XCTAssertEqual(merged.source, .plan)
        XCTAssertEqual(merged.task.dueDate, "2026-12-01")
        XCTAssertNil(merged.note)
        XCTAssertFalse(merged.isLinked)
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertEqual(LinkedTasks.merge(task(reminderID: "  "), source: source).source, .plan, "a blank id is no link")
    }

    func testTheLiveDateWinsOverTheTasksOwn() {
        let source = FakeReminderSource()
        source.reminders[linkedID] = reminder(due: "2026-12-09", notes: "\nAsked for the drawings.\n\nCall back Tuesday\nThird line")
        let merged = LinkedTasks.merge(task(reminderID: linkedID, due: "2026-12-01"), source: source)
        XCTAssertEqual(merged.source, .reminder)
        XCTAssertTrue(merged.isLive)
        XCTAssertEqual(merged.task.dueDate, "2026-12-09")
        XCTAssertFalse(merged.task.complete)
        XCTAssertEqual(merged.notesPreview, "Asked for the drawings.\nCall back Tuesday", "the first two non-empty lines")
        XCTAssertNil(merged.note)
        XCTAssertEqual(source.asked, [linkedID])
    }

    func testACompletedReminderCompletesTheTaskAndAnOpenOneReopensIt() {
        let source = FakeReminderSource()
        source.reminders[linkedID] = reminder(completed: true)
        let done = LinkedTasks.merge(task(reminderID: linkedID, complete: false), source: source)
        XCTAssertTrue(done.task.complete)
        XCTAssertFalse(done.task.isOpen)

        source.reminders[linkedID] = reminder(completed: false)
        let reopened = LinkedTasks.merge(task(reminderID: linkedID, complete: true), source: source)
        XCTAssertFalse(reopened.task.complete, "live completion wins both ways")
    }

    func testAMissingReminderFallsBackToTheTasksDateWithANote() {
        let source = FakeReminderSource()
        let merged = LinkedTasks.merge(task(reminderID: linkedID, due: "2026-12-01", complete: true), source: source)
        XCTAssertEqual(merged.source, .reminderMissing)
        XCTAssertEqual(merged.task.dueDate, "2026-12-01")
        XCTAssertTrue(merged.task.complete)
        XCTAssertNil(merged.reminder)
        XCTAssertEqual(merged.note, "Linked reminder not found · showing Hub’s date")
    }

    func testDeniedAccessFallsBackWithItsOwnNote() {
        let source = FakeReminderSource()
        source.access = false
        source.reminders[linkedID] = reminder()
        let merged = LinkedTasks.merge(task(reminderID: linkedID), source: source)
        XCTAssertEqual(merged.source, .noAccess)
        XCTAssertEqual(merged.task.dueDate, "2026-12-01")
        XCTAssertEqual(merged.note, "Reminders access is off · showing Hub’s date")
        XCTAssertEqual(LinkedTasks.merge(task(reminderID: linkedID), source: nil).source, .noAccess, "no source reads as no access")
    }

    func testAReminderWithoutADateKeepsTheTasksDate() {
        let source = FakeReminderSource()
        source.reminders[linkedID] = reminder(due: nil, completed: false)
        let merged = LinkedTasks.merge(task(reminderID: linkedID, due: "2026-12-01"), source: source)
        XCTAssertEqual(merged.source, .reminder)
        XCTAssertEqual(merged.task.dueDate, "2026-12-01")
        XCTAssertEqual(merged.note, "The reminder has no date · showing Hub’s date")
    }

    func testRetiredStaysThePlansCallAndOrderIsKept() {
        let source = FakeReminderSource()
        source.reminders[linkedID] = reminder(completed: false)
        var retired = task(reminderID: linkedID)
        retired.retired = true
        let other = JourneyTask(id: "other", stage: .handover, title: "Other", detail: "", dueDate: "2026-11-30")
        let effective = LinkedTasks.effective([retired, other], source: source)
        XCTAssertEqual(effective.map(\.id), ["call-builder", "other"])
        XCTAssertTrue(effective[0].isRetired)
        XCTAssertEqual(effective[0].dueDate, "2026-12-09")
    }

    func testTheTableAnswersLikeEventKit() {
        let table = LinkedReminderTable(hasAccess: true, reminders: [linkedID: reminder()])
        XCTAssertEqual(table.lookup(linkedID), .found(reminder()))
        XCTAssertEqual(table.lookup("unknown"), .missing)
        XCTAssertEqual(LinkedReminderTable(hasAccess: false, reminders: [linkedID: reminder()]).lookup(linkedID), .noAccess)
    }

    func testPreviewIsNilWithoutNotes() {
        XCTAssertNil(LinkedTasks.preview(nil))
        XCTAssertNil(LinkedTasks.preview(" \n\n "))
        XCTAssertEqual(LinkedTasks.preview("One", lines: 2), "One")
    }
}
