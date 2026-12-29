import XCTest
@testable import HubCore

/// Changing a sprint by hand: correcting a mistyped Day 1, undoing a restart, what is left behind when
/// a checkpoint goes, and the plan's notes. All data invented.
final class HealthChangeTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private func sprint(cycleID: String? = "c1") -> HealthWorkspace {
        HealthWorkspace(cycleID: cycleID, startDate: "2030-01-01", durationDays: 60,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "07:00")],
            milestones: [
                HealthMilestone(id: "relative", title: "Week 2", dayOffset: 13, completed: true, reminderID: "r1", calendarEventID: "e1"),
                HealthMilestone(id: "ahead", title: "Week 4", dayOffset: 27),
                HealthMilestone(id: "fixed", title: "Review", fixedDate: "2030-02-01", completed: true)
            ],
            logs: [HealthLog(id: "l1", date: "2030-01-02", cycleID: cycleID, cycleStartDate: "2030-01-01", completedHabitIDs: ["walk"]),
                   HealthLog(id: "l0", date: "2029-06-02", cycleID: "older", cycleStartDate: "2029-06-01")],
            archivedCycles: [HealthCycleArchive(id: "a0", cycleID: "older", startDate: "2029-06-01", durationDays: 30,
                milestones: [HealthMilestone(id: "gone-long-ago", title: "Old", dayOffset: 3, completed: true)])])
    }

    // MARK: fixing a mistyped Day 1

    func testFixingTheDateMovesDaysAndNothingElse() throws {
        let before = sprint()
        let after = try HealthEngine.correctingStart(before, startDate: "2030-01-08")
        XCTAssertEqual(after.startDate, "2030-01-08")
        XCTAssertEqual(after.cycleID, "c1", "no new cycle")
        XCTAssertEqual(after.milestones, before.milestones, "ticks, fixed dates and links stay")
        XCTAssertEqual(after.archivedCycles, before.archivedCycles)
        XCTAssertEqual(after.habits, before.habits)
        XCTAssertEqual(HealthEngine.scheduledDate(for: after.milestones[0], in: after), "2030-01-21", "a day-based date moves")
        XCTAssertEqual(HealthEngine.scheduledDate(for: after.milestones[2], in: after), "2030-02-01", "a fixed date stays")
        var expectedLogs = before.logs
        expectedLogs[0].cycleStartDate = "2030-01-08"
        XCTAssertEqual(after.logs, expectedLogs, "only this cycle's history learns its new first day")
    }

    func testFixingTheDateOfAnUnnamedCycleKeepsItsReminderMarkersAndHistory() throws {
        var before = sprint(cycleID: nil)
        before.logs[0].cycleID = nil
        let after = try HealthEngine.correctingStart(before, startDate: "2030-01-08")
        // Reminders carry cycleID ?? startDate, so naming the cycle after the old start keeps them matched.
        XCTAssertEqual(after.cycleID, "2030-01-01")
        XCTAssertEqual(after.logs[0].cycleID, "2030-01-01")
        XCTAssertTrue(HealthEngine.isCurrentCycle(after.logs[0], in: after))
        XCTAssertEqual(after.archivedCycles, before.archivedCycles)
    }

    func testFixingRefusesWhatCannotBeFixed() throws {
        XCTAssertThrowsError(try HealthEngine.correctingStart(sprint(), startDate: "2030-02-30"))
        XCTAssertThrowsError(try HealthEngine.correctingStart(HealthWorkspace(), startDate: "2030-01-08"))
        XCTAssertEqual(try HealthEngine.correctingStart(sprint(), startDate: "2030-01-01"), sprint(), "the same day changes nothing")
    }

    // MARK: undoing a restart

    func testUndoingARestartBringsBackTheCycleItsTicksAndItsHistory() throws {
        let before = sprint()
        let after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        XCTAssertTrue(undo.applies(to: after))
        let undone = try undo.undone(after)
        XCTAssertEqual(undone.startDate, "2030-01-01")
        XCTAssertEqual(undone.cycleID, "c1")
        XCTAssertEqual(undone.milestones, before.milestones)
        XCTAssertEqual(undone.archivedCycles, before.archivedCycles, "the archive the restart added goes")
        XCTAssertEqual(undone.logs, before.logs)
        XCTAssertEqual(undone.retiredCycleIDs, [after.cycleID!], "its reminders can then be offered for removal")
        XCTAssertFalse(undo.applies(to: undone), "once")
    }

    func testUndoRelinksAReminderFinishedOnlyInApplesApp() throws {
        var before = sprint()
        before.milestones[1].reminderID = "finished-in-reminders"
        var after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        after.milestones[1].reminderID = "made-for-the-new-cycle"
        let undone = try undo.undone(after)
        XCTAssertEqual(undone.milestones[1].reminderID, "finished-in-reminders")
        XCTAssertFalse(undone.milestones[1].completed)
    }

    func testUndoKeepsANewCalendarLinkAndRestoresAClearedOne() throws {
        let before = sprint()
        var after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        after.milestones[0].calendarEventID = "made-for-the-new-cycle"
        XCTAssertEqual(try undo.undone(after).milestones[0].calendarEventID, "made-for-the-new-cycle", "or Hub loses its own block")
        after.milestones[0].calendarEventID = nil
        XCTAssertEqual(try undo.undone(after).milestones[0].calendarEventID, "e1")
    }

    func testUndoKeepsWhatWasChangedSinceTheRestart() throws {
        let before = sprint()
        var after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        after.habits.append(HealthHabit(id: "new", title: "Stretch"))
        after.milestones[1].completed = true
        after.milestones[1].reminderID = "made-since"
        // Apple's app had the old cycle's reminder completed, so applying made a new one and relinked.
        after.milestones[0].reminderID = "new-cycle-reminder"
        after.milestones[2].completed = false
        let undone = try undo.undone(try HealthEngine.correctingStart(after, startDate: "2030-03-04"))
        XCTAssertEqual(undone.startDate, "2030-01-01", "a corrected typo does not block the undo")
        XCTAssertEqual(undone.habits.map(\.id), ["walk", "new"])
        XCTAssertTrue(undone.milestones[0].completed)
        XCTAssertEqual(undone.milestones[0].reminderID, "r1", "the finished cycle's own reminder is linked again")
        XCTAssertTrue(undone.milestones[1].completed, "a tick made since stays")
        XCTAssertEqual(undone.milestones[1].reminderID, "made-since")
        XCTAssertFalse(undone.milestones[2].completed, "a fixed date's tick is not the restart's to undo")
    }

    /// The restart's archive holds the only copy of the old ticks and the undo drops it, so a checkpoint
    /// removed in between has to come back or its tick is gone.
    func testUndoBringsBackACheckpointRemovedSinceTheRestartWithItsTick() throws {
        let before = sprint()
        let after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        let undone = try undo.undone(try after.removingMilestone(id: "relative"))
        XCTAssertEqual(undone.milestones.map(\.id), ["relative", "ahead", "fixed"], "where it was")
        XCTAssertTrue(undone.milestones[0].completed)
        XCTAssertNil(undone.milestones[0].reminderID, "Apply may have deleted it since; its Hub link finds it again")
        XCTAssertNil(undone.milestones[0].calendarEventID)
        XCTAssertEqual(undone.removedCheckpointIDs ?? [], [], "it is no longer a removed one")
        XCTAssertEqual(undone.archivedCycles, before.archivedCycles)
    }

    func testUndoIsRefusedAfterAnotherRestartAndForAFirstStart() throws {
        let before = sprint()
        let after = try HealthEngine.restart(before, startDate: "2030-03-01")
        let undo = HealthRestartUndo(before: before, after: after)
        let again = try HealthEngine.restart(after, startDate: "2030-04-01")
        XCTAssertFalse(undo.applies(to: again))
        XCTAssertThrowsError(try undo.undone(again))
        let blank = HealthWorkspace()
        let first = try HealthEngine.restart(blank, startDate: "2030-03-01")
        XCTAssertFalse(HealthRestartUndo(before: blank, after: first).applies(to: first), "there is nothing to go back to")
    }

    // MARK: what is left behind

    func testRemovedCheckpointsAreRememberedAndCurrentOnesAreNot() throws {
        let removed = try sprint().removingMilestone(id: "ahead")
        XCTAssertEqual(removed.removedCheckpointIDs, ["ahead"])
        XCTAssertEqual(removed.droppedCheckpointIDs, ["ahead", "gone-long-ago"])
        XCTAssertEqual(sprint().droppedCheckpointIDs, ["gone-long-ago"])
    }

    func testEndedCyclesAreThePastOnesAndTheUndoneOnesNeverTheCurrent() throws {
        XCTAssertEqual(sprint().endedCycleKeys, ["older", "2029-06-01"])
        var unnamed = sprint(cycleID: nil)
        XCTAssertFalse(unnamed.endedCycleKeys.contains("2030-01-01"))
        unnamed.retiredCycleIDs = ["2030-01-01", "undone"]
        XCTAssertEqual(unnamed.endedCycleKeys, ["older", "2029-06-01", "undone"])
    }

    func testAnEarlierCycleKnowsItsLastDay() {
        XCTAssertEqual(sprint().archivedCycles[0].endDate, "2029-06-30")
    }

    // MARK: plan notes and block category

    func testANoteIsAddedChangedAndRemoved() throws {
        let added = try sprint().savingReferenceSection(HealthReferenceSection(id: "s1", title: "  Meals  ", body: "Rice twice a week.\n"))
        XCTAssertEqual(added.referenceSections.map(\.title), ["Meals"])
        XCTAssertEqual(added.referenceSections[0].body, "Rice twice a week.")
        let changed = try added.savingReferenceSection(HealthReferenceSection(id: "s1", title: "Meals", body: ""))
        XCTAssertEqual(changed.referenceSections.map(\.body), [""])
        XCTAssertTrue(try changed.removingReferenceSection(id: "s1").referenceSections.isEmpty)
        XCTAssertThrowsError(try sprint().savingReferenceSection(HealthReferenceSection(title: "  ", body: "x")))
        XCTAssertThrowsError(try sprint().removingReferenceSection(id: "nope"))
    }

    func testABlockCategoryIsTrimmedAndAnEmptyOneReadsAsRoutine() throws {
        let saved = try sprint().savingHabit(HealthHabit(id: "walk", title: "Walk", category: " Movement "))
        XCTAssertEqual(saved.habits[0].category, "Movement")
        XCTAssertEqual(try sprint().savingHabit(HealthHabit(id: "walk", title: "Walk", category: " ")).habits[0].category, "Routine")
    }

    // MARK: older plans

    func testTheNewKeysTravelWithThePlanFileAndCanBeSetByAnUpdate() throws {
        var plan = PlanData()
        plan.healthWorkspace = try HealthEngine.restart(sprint(), startDate: "2030-03-01").removingMilestone(id: "ahead")
        plan.healthWorkspace?.retiredCycleIDs = ["taken-back"]
        let read = try PlanData.read(JSONEncoder().encode(plan)).plan
        XCTAssertEqual(read.healthWorkspace, plan.healthWorkspace)

        let group = try JSONDecoder().decode(PlanPatchGroup.self, from: Data(#"""
            {"id":"g","summary":"","ops":[{"op":"replace","path":"/healthWorkspace/removedCheckpointIDs","value":["a","b"]},
                                          {"op":"replace","path":"/healthWorkspace/retiredCycleIDs","value":["c"]}]}
            """#.utf8))
        let out = PlanPatchEngine.apply(groups: [group], to: plan, today: "2030-03-02")
        XCTAssertEqual(out.decided.first?.result, .applied)
        XCTAssertEqual(out.plan.healthWorkspace?.removedCheckpointIDs, ["a", "b"])
        XCTAssertEqual(out.plan.healthWorkspace?.retiredCycleIDs, ["c"])
    }

    func testTheNewEditsWorkOnAnEmptySprint() throws {
        let noted = try HealthWorkspace().savingReferenceSection(HealthReferenceSection(id: "n", title: "Food", body: ""))
        XCTAssertEqual(noted.referenceSections.map(\.title), ["Food"])
        XCTAssertTrue(try noted.removingReferenceSection(id: "n").referenceSections.isEmpty)
        XCTAssertThrowsError(try HealthEngine.correctingStart(HealthWorkspace(), startDate: "2030-01-01"))
        XCTAssertTrue(HealthWorkspace().droppedCheckpointIDs.isEmpty)
    }

    func testAPlanSavedBeforeTheNewKeysStillLoadsAndWritesNone() throws {
        let json = #"{"startDate":"2030-01-01","durationDays":60,"sourceTitle":"","sourceDate":"","sourceNotes":"","habits":[],"milestones":[],"logs":[],"referenceSections":[],"archivedCycles":[]}"#
        let old = try JSONDecoder().decode(HealthWorkspace.self, from: Data(json.utf8))
        XCTAssertNil(old.removedCheckpointIDs)
        XCTAssertNil(old.retiredCycleIDs)
        XCTAssertTrue(old.droppedCheckpointIDs.isEmpty)
        let written = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        XCTAssertFalse(written.contains("removedCheckpointIDs"))
        XCTAssertFalse(written.contains("retiredCycleIDs"))
    }
}
