import XCTest
import HubCore
@testable import Hub

/// The Health Calendar preview's routine decisions. The EventKit write itself needs the system
/// permission and is exercised through the Preview then Apply flow by hand.
final class HealthCalendarPlannerTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private var calendar: Calendar { HealthEngine.calendar }

    private func instant(_ day: String, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: HealthEngine.date(day)!)!
    }
    private func parts(_ date: Date) -> [Int?] {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return [c.year, c.month, c.day, c.hour, c.minute, c.second]
    }

    /// A sprint restarted in the app from an older, unscoped one, shaped like the owner's
    /// (synthetic titles and times): a legacy routine with no stated length stays at 15 minutes.
    private func restartedWorkspace() throws -> (old: HealthWorkspace, new: HealthWorkspace) {
        let old = HealthWorkspace(startDate: "2026-10-05", durationDays: 100, habits: [
            HealthHabit(id: "strength", title: "Strength · 1 h", time: "05:30", category: "Movement", durationMinutes: 60),
            HealthHabit(id: "weigh-in", title: "Weigh-in", time: "05:20", category: "Tracking", weekdays: [2], durationMinutes: 5),
            HealthHabit(id: "lights-out", title: "Lights out", time: "22:00", category: "Evening"),
            HealthHabit(id: "care", title: "Clinic plan", time: "09:00", requiresClinicalConfirmation: true),
            HealthHabit(id: "someday", title: "Untimed"),
            HealthHabit(id: "paused", title: "Paused", time: "07:00", enabled: false)
        ])
        return (old, try HealthEngine.restart(old, startDate: "2026-11-16"))
    }
    private func occurrence(_ habitID: String, cycle: String, notes: String?, series: String) -> HealthCalendarPlanner.Occurrence {
        HealthCalendarPlanner.Occurrence(seriesID: series, marker: HealthCalendarPlanner.marker("routine", habitID, cycle: cycle).absoluteString,
                                         notes: notes, title: "Health · Movement")
    }
    private func plan(_ workspace: HealthWorkspace, _ occurrences: [HealthCalendarPlanner.Occurrence] = []) -> HealthCalendarPlanner.RoutinePlan {
        HealthCalendarPlanner.routines(workspace: workspace, occurrences: occurrences, now: instant("2026-11-15", 21, 0)) { "rev-\($0)" }
    }
    private func action(_ plan: HealthCalendarPlanner.RoutinePlan, _ id: String) -> String? {
        plan.rows.first { $0.id == id }?.action
    }

    func testNewSprintCreatesSeriesWithTheirLengthTitleAndAlerts() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace)
        XCTAssertEqual(result.rows.map(\.id).sorted(), ["routine-care", "routine-lights-out", "routine-someday", "routine-strength", "routine-weigh-in"])
        XCTAssertEqual(action(result, "routine-strength"), "Create")
        XCTAssertEqual(action(result, "routine-weigh-in"), "Create")
        XCTAssertEqual(action(result, "routine-lights-out"), "Create")
        XCTAssertEqual(action(result, "routine-care"), "Skip")
        XCTAssertEqual(action(result, "routine-someday"), "Skip")
        XCTAssertTrue(result.removals.isEmpty)

        let byID = Dictionary(uniqueKeysWithValues: result.additions.map { ($0.habit.id, $0) })
        XCTAssertEqual(byID["strength"]?.minutes, 60)
        XCTAssertEqual(byID["weigh-in"]?.minutes, 5)
        XCTAssertEqual(byID["lights-out"]?.minutes, 15, "no stated length keeps the 15-minute block")
        XCTAssertEqual(byID["strength"]?.title, "Health · Strength · 1 h")
        XCTAssertEqual(byID["strength"].map { parts($0.start) }, [2026, 11, 16, 5, 30, 0], "Day 1 is Monday 16 Nov")
        XCTAssertEqual(byID["weigh-in"].map { parts($0.start) }, [2026, 11, 16, 5, 20, 0], "the Monday weigh-in starts on Day 1")
        XCTAssertEqual(byID["strength"].map { parts($0.end) }, [2027, 2, 23, 23, 59, 59], "Day 100 is Tue 23 Feb, inclusive")
        XCTAssertEqual(byID["strength"]?.marker.absoluteString, "hub://health/routine/strength/\(workspace.cycleID!)")
        XCTAssertEqual(HealthCalendarPlanner.routineAlarmOffsets, [-600, 0])

        let strength = try XCTUnwrap(result.rows.first { $0.id == "routine-strength" })
        XCTAssertEqual(strength.detail, "Daily routine from 2026-11-16 through 2027-02-23, 05:30 India time, 1 h, alerts 10 min before and at start. Past occurrences retained.")
        XCTAssertTrue(try XCTUnwrap(result.rows.first { $0.id == "routine-weigh-in" }).detail.hasPrefix("Weekly routine from 2026-11-16"))
    }

    func testSignatureV2CarriesLengthTitleAndAlerts() throws {
        let workspace = try restartedWorkspace().new
        let habit = workspace.habits[0]
        let signature = HealthCalendarPlanner.routineSignature(habit, workspace: workspace)
        XCTAssertEqual(signature, """
            Hub Health routine v2
            Cycle: 2026-11-16 · \(workspace.cycleID!)
            Through: 2027-02-23
            Schedule: 05:30|[]|60 min
            Title: Health · Strength · 1 h
            Alerts: 10 min before, at start
            """)
        var longer = habit; longer.durationMinutes = 90
        var renamed = habit; renamed.title = "Gym"
        XCTAssertNotEqual(HealthCalendarPlanner.routineSignature(longer, workspace: workspace), signature)
        XCTAssertNotEqual(HealthCalendarPlanner.routineSignature(renamed, workspace: workspace), signature)
    }

    func testSeriesWrittenByAnEarlierBuildIsReplacedSoItGainsAlerts() throws {
        let workspace = try restartedWorkspace().new
        let cycle = workspace.cycleID!
        // The v1 signature an earlier build wrote: no length, title or alerts.
        let v1 = "Hub Health routine v1\nCycle: 2026-11-16 · \(cycle)\nThrough: 2027-02-23\nSchedule: 05:30|[]"
        let result = plan(workspace, [
            occurrence("strength", cycle: cycle, notes: v1, series: "S1"),
            occurrence("strength", cycle: cycle, notes: v1, series: "S1")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Replace future")
        XCTAssertEqual(result.rows.first { $0.id == "routine-strength" }?.revision, "rev-S1")
        XCTAssertEqual(result.removals, ["S1"])
        XCTAssertEqual(result.additions.first { $0.habit.id == "strength" }?.minutes, 60)
    }

    func testUnchangedV2SeriesIsKept() throws {
        let workspace = try restartedWorkspace().new
        let signature = HealthCalendarPlanner.routineSignature(workspace.habits[0], workspace: workspace)
        let result = plan(workspace, [occurrence("strength", cycle: workspace.cycleID!, notes: signature, series: "S1")])
        XCTAssertEqual(action(result, "routine-strength"), "Keep")
        XCTAssertFalse(result.additions.contains { $0.habit.id == "strength" })
        XCTAssertTrue(result.removals.isEmpty)
    }

    func testRestartRemovesThePreviousCycleSeriesFromNowOn() throws {
        let (old, new) = try restartedWorkspace()
        // The unscoped cycle's markers end in its start date.
        let result = plan(new, [
            occurrence("lights-out", cycle: old.startDate, notes: "Hub Health routine v1", series: "OLD"),
            HealthCalendarPlanner.Occurrence(seriesID: "M", marker: "hub://health/milestone/x", notes: nil, title: "Checkpoint"),
            HealthCalendarPlanner.Occurrence(seriesID: "H", marker: "https://example.com/routine", notes: nil, title: "Other")
        ])
        XCTAssertEqual(action(result, "remove-OLD"), "Remove future")
        XCTAssertEqual(action(result, "routine-lights-out"), "Create")
        XCTAssertEqual(result.removals, ["OLD"], "milestones and other owners' events are never routine removals")
        XCTAssertNil(action(result, "remove-M"))
        XCTAssertNil(action(result, "remove-H"))
    }

    func testASeriesOfACycleThisPlanNeverHadIsLeftAlone() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace, [occurrence("strength", cycle: "another-devices-cycle", notes: nil, series: "THEIRS")])
        XCTAssertTrue(result.removals.isEmpty)
        XCTAssertEqual(result.rows.first { $0.id == "unknown-THEIRS" }?.action, "Check")
    }

    func testOnlyALinkedBlockOnAStaleDateIsRemovedOrShown() {
        let workspace = HealthWorkspace(cycleID: "c", startDate: "2030-01-01", milestones: [
            HealthMilestone(id: "done", title: "Done", dayOffset: 13, completed: true, calendarEventID: "E1"),
            HealthMilestone(id: "missed", title: "Missed", dayOffset: 6, calendarEventID: "E2"),
            HealthMilestone(id: "ahead", title: "Ahead", dayOffset: 40, calendarEventID: "E3"),
            HealthMilestone(id: "fixed", title: "Fixed", fixedDate: "2030-02-01", completed: true, calendarEventID: "E4")
        ])
        func stranded(_ checkpoint: String, _ event: String, on day: String) -> String? {
            HealthCalendarPlanner.stranded(HealthCalendarPlanner.marker("milestone", checkpoint), eventID: event,
                                           eventDay: day, today: "2030-01-20", in: workspace)?.action
        }
        XCTAssertEqual(stranded("done", "E1", on: "2030-03-01"), "Remove future")
        XCTAssertNil(stranded("done", "E1", on: "2030-01-14"), "on its own date")
        XCTAssertNil(stranded("done", "another-devices-event", on: "2030-03-01"), "not linked here")
        XCTAssertEqual(stranded("missed", "E2", on: "2030-03-01"), "Check", "moved by hand or left over: not Hub's to delete")
        XCTAssertNil(stranded("ahead", "E3", on: "2030-03-01"), "an upcoming checkpoint's block is moved")
        XCTAssertNil(stranded("fixed", "E4", on: "2030-03-01"), "a fixed date never moves with the sprint")
    }

    func testASeriesCarryingTwoMarkersIsRemovedOnce() throws {
        let (old, new) = try restartedWorkspace()
        let signature = HealthCalendarPlanner.routineSignature(new.habits[0], workspace: new)
        let result = plan(new, [
            occurrence("strength", cycle: new.cycleID!, notes: "edited", series: "S"),
            occurrence("strength", cycle: old.startDate, notes: signature, series: "S"),
            occurrence("lights-out", cycle: old.startDate, notes: nil, series: "L"),
            occurrence("lights-out", cycle: "older", notes: nil, series: "L")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Replace future")
        XCTAssertEqual(result.removals.sorted(), ["L", "S"])
        XCTAssertEqual(result.rows.filter { $0.id == "remove-L" }.count, 1)
        XCTAssertNil(action(result, "remove-S"), "a replaced series is not listed again for removal")
    }

    func testTwoSeriesOnOneMarkerAreAConflict() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace, [
            occurrence("strength", cycle: workspace.cycleID!, notes: nil, series: "A"),
            occurrence("strength", cycle: workspace.cycleID!, notes: nil, series: "B")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Conflict")
        XCTAssertTrue(result.removals.isEmpty)
        XCTAssertFalse(result.additions.contains { $0.habit.id == "strength" })
    }

    func testCheckpointBlocksAlertOnceAtTheirStart() {
        XCTAssertEqual(HealthCalendarPlanner.milestoneAlarmOffsets, [0])
        XCTAssertEqual(HealthCalendarPlanner.milestoneMinutes, 30)
        XCTAssertEqual(HealthCalendarPlanner.milestoneDetail(day: "2026-12-01"),
                       "Planning block · 2026-12-01 India time, 30 min, alert at start; no appointment booked.")
        XCTAssertEqual(HubFormat.duration(minutes: 5), "5 min")
        XCTAssertEqual(HubFormat.duration(minutes: 90), "1 h 30 min")
        XCTAssertEqual(HubFormat.duration(minutes: 60), "1 h")
    }

    // MARK: Adopting the owner's own series (26 Nov 2026)

    /// A repeating event the owner made by hand: no hub:// marker, a start time and its days.
    private func ownSeries(_ title: String, day: String = "2026-11-16", _ hour: Int, _ minute: Int,
                           weekdays: [Int]?, series: String) -> HealthCalendarPlanner.Occurrence {
        HealthCalendarPlanner.Occurrence(seriesID: series, marker: "", notes: nil, title: title,
                                         start: instant(day, hour, minute), weekdays: weekdays)
    }

    func testTheOwnersMatchingSeriesIsAdoptedInsteadOfCopied() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace, [
            // Title with Hub's "Health · " prefix, days daily, same time.
            ownSeries("Health · Strength · 1 h", 5, 30, weekdays: [], series: "MINE-1"),
            // Without the prefix, weekly on the same Monday.
            ownSeries("Weigh-in", 5, 20, weekdays: [2], series: "MINE-2")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Keep")
        XCTAssertEqual(action(result, "routine-weigh-in"), "Keep")
        XCTAssertFalse(result.additions.contains { ["strength", "weigh-in"].contains($0.habit.id) }, "no copy is added")
        XCTAssertTrue(result.removals.isEmpty, "the owner's own series are never removed")
        XCTAssertEqual(action(result, "routine-lights-out"), "Create", "a block with no series of the owner's is still created")
    }

    func testEveryDayOfTheWeekReadsAsDaily() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace, [ownSeries("Strength · 1 h", 5, 30, weekdays: [1, 2, 3, 4, 5, 6, 7], series: "MINE")])
        XCTAssertEqual(action(result, "routine-strength"), "Keep")
    }

    func testADifferentTimeDaysOrAOneOffIsNotTheSameBlock() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace, [
            ownSeries("Health · Strength · 1 h", 6, 0, weekdays: [], series: "LATER"),
            ownSeries("Weigh-in", 5, 20, weekdays: [3], series: "WEDNESDAY"),
            ownSeries("Health · Lights out", 22, 0, weekdays: nil, series: "ONE-OFF")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Create")
        XCTAssertEqual(action(result, "routine-weigh-in"), "Create")
        XCTAssertEqual(action(result, "routine-lights-out"), "Create")
        XCTAssertTrue(result.removals.isEmpty)
    }

    func testHubsOwnCopyGoesWhenTheOwnerKeepsTheSameBlock() throws {
        let workspace = try restartedWorkspace().new
        let signature = HealthCalendarPlanner.routineSignature(workspace.habits[0], workspace: workspace)
        let result = plan(workspace, [
            occurrence("strength", cycle: workspace.cycleID!, notes: signature, series: "HUB"),
            ownSeries("Health · Strength · 1 h", 5, 30, weekdays: [], series: "MINE")
        ])
        XCTAssertEqual(action(result, "routine-strength"), "Keep")
        XCTAssertEqual(result.removals, ["HUB"])
        XCTAssertEqual(result.rows.first { $0.id == "remove-HUB" }?.detail,
                       "Hub's copy of a block you already keep in Calendar. Past occurrences retained.")
    }

    func testRoutinesApplesAppsCoverGetNoBlockAndLoseHubsOldOne() throws {
        var workspace = try restartedWorkspace().new
        workspace.habits.append(HealthHabit(id: "dinner", title: "Dinner", time: "20:00", category: "Food"))
        workspace.habits.append(HealthHabit(id: "breaks", title: "Workday movement breaks", time: "10:30", category: "Routine"))
        let result = plan(workspace, [occurrence("dinner", cycle: workspace.cycleID!, notes: nil, series: "OLD-DINNER")])
        XCTAssertEqual(action(result, "routine-dinner"), "Skip")
        XCTAssertEqual(action(result, "routine-breaks"), "Skip")
        XCTAssertFalse(result.additions.contains { ["dinner", "breaks"].contains($0.habit.id) })
        XCTAssertEqual(result.removals, ["OLD-DINNER"])
    }

    func testDisabledRoutinesGetNoBlock() throws {
        let workspace = try restartedWorkspace().new
        let result = plan(workspace)
        XCTAssertNil(action(result, "routine-paused"))
        XCTAssertFalse(result.additions.contains { $0.habit.id == "paused" })
    }

    // MARK: Where blocks go: never Family

    private func calendar(_ id: String, _ title: String, iCloud: Bool = true, writable: Bool = true) -> HealthCalendarPlanner.CalendarCandidate {
        HealthCalendarPlanner.CalendarCandidate(id: id, title: title, isICloud: iCloud, writable: writable)
    }

    func testThePickerNeverListsFamilyOrReadOnlyCalendars() {
        let all = [calendar("c", "Calendar"), calendar("f", "Family"), calendar("f2", " family "),
                   calendar("w", "Work", iCloud: false), calendar("h", "Holidays", writable: false)]
        XCTAssertEqual(HealthCalendarPlanner.eventDestinations(all).map(\.id), ["c", "w"])
    }

    func testTheAutomaticDestinationIsOnlyTheICloudCalendarNamedCalendar() throws {
        let all = [calendar("f", "Family"), calendar("local", "Calendar", iCloud: false), calendar("c", "Calendar"),
                   calendar("w", "Work")]
        XCTAssertEqual(try HealthCalendarPlanner.eventDestination(all, savedID: "")?.id, "c")
        XCTAssertEqual(try HealthCalendarPlanner.eventDestination([calendar("c", " calendar ")], savedID: "")?.id, "c",
                       "the title is trimmed and compared ignoring case")
        let noICloud = [calendar("f", "Family"), calendar("local", "Calendar", iCloud: false), calendar("w", "Work")]
        XCTAssertNil(try HealthCalendarPlanner.eventDestination(noICloud, savedID: ""),
                     "no stand-in: not the system default, not another account's Calendar, never a new calendar")
        XCTAssertNil(try HealthCalendarPlanner.eventDestination([calendar("ro", "Calendar", writable: false)], savedID: ""))
        XCTAssertThrowsError(try HealthCalendarPlanner.eventDestination([calendar("a", "Calendar"), calendar("b", "Calendar")], savedID: ""),
                             "two iCloud calendars named Calendar are ambiguous")
    }

    func testASavedChoiceIsHonouredWhileItIsWritableAndNotFamily() throws {
        let all = [calendar("a", "Calendar"), calendar("b", "Calendar"), calendar("w", "Work", iCloud: false),
                   calendar("f", " FAMILY"), calendar("ro", "Holidays", writable: false)]
        XCTAssertEqual(try HealthCalendarPlanner.eventDestination(all, savedID: "w")?.id, "w")
        XCTAssertEqual(try HealthCalendarPlanner.eventDestination(all, savedID: "b")?.id, "b", "a saved choice settles two Calendars")
        XCTAssertThrowsError(try HealthCalendarPlanner.eventDestination(all, savedID: "f")) { error in
            XCTAssertTrue(error.localizedDescription.contains("Family"), error.localizedDescription)
        }
        XCTAssertThrowsError(try HealthCalendarPlanner.eventDestination(all, savedID: "ro"))
        XCTAssertThrowsError(try HealthCalendarPlanner.eventDestination(all, savedID: "gone"))
    }

    func testOneFamilyRuleForEveryPath() {
        for title in ["Family", " family ", "FAMILY\n"] { XCTAssertTrue(HealthCalendarPlanner.isExcluded(title), title) }
        for title in ["Family trips", "Calendar", ""] { XCTAssertFalse(HealthCalendarPlanner.isExcluded(title), title) }
    }
}
