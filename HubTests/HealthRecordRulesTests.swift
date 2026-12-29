import Foundation
import XCTest
import HubCore
@testable import Hub

/// The deletion decision table, on plain values: what Hub deletes in Reminders and Calendar, what it only
/// points out, and what it leaves. All data invented.
final class HealthRecordRulesTests: XCTestCase {
    private typealias Rules = HealthCalendarPlanner

    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    /// A sprint restarted once (so "old" is an ended cycle) with one checkpoint removed since.
    private func workspace() -> HealthWorkspace {
        HealthWorkspace(cycleID: "now", startDate: "2030-03-01", milestones: [
            HealthMilestone(id: "kept", title: "Week 2", dayOffset: 13)
        ], archivedCycles: [HealthCycleArchive(cycleID: "old", startDate: "2030-01-01", durationDays: 60, milestones: [
            HealthMilestone(id: "kept", title: "Week 2", dayOffset: 13), HealthMilestone(id: "gone", title: "Week 4", dayOffset: 27)
        ])])
    }
    private func link(_ id: String, _ cycle: String? = "old") -> URL { Rules.marker("milestone", id, cycle: cycle) }

    private func reminder(_ url: URL?, title: String = "Week 4", list: String = "list", completed: Bool = false,
                          repeats: Bool = false) -> Rules.Record {
        .init(id: "r", linkIDs: ["r", "external"], title: title, url: url, day: "2030-01-28", listID: list,
              completed: completed, repeats: repeats)
    }
    private func findings(_ record: Rules.Record, linked: Set<String> = [], kept: Set<String> = [],
                          settled: Set<String> = ["kept"], in workspace: HealthWorkspace? = nil) -> [Rules.Finding] {
        Rules.reminderFindings([record], listID: "list", linked: linked, kept: kept, settled: settled,
                               in: workspace ?? self.workspace())
    }

    // MARK: reminders

    func testReminderOfARemovedCheckpointIsDeleted() {
        XCTAssertEqual(findings(reminder(link("gone"))).map(\.action), ["Remove"])
        XCTAssertEqual(findings(reminder(link("gone", "now"))).map(\.action), ["Remove"])
    }

    func testReminderOfAnEndedCycleIsDeleted() {
        XCTAssertEqual(findings(reminder(link("kept"), title: "Week 2")).map(\.action), ["Remove"])
    }

    func testReminderOfACheckpointWithNothingElseIsLeft() {
        XCTAssertEqual(findings(reminder(link("kept")), settled: []), [])
        XCTAssertEqual(Rules.settled(writing: ["a"], keptCompleted: ["b"], in: workspace()), ["a", "b"])
    }

    func testReminderWithAnythingButTheExactHubLinkIsLeft() {
        for text in ["hub://health/milestone/gone/old?x=1", "hub://health/milestone/gone/old/more",
                     "hub://finance/milestone/gone/old", "https://example.com/milestone/gone/old",
                     "hub://health/routine/gone/old"] {
            XCTAssertEqual(findings(reminder(URL(string: text))), [], text)
        }
        XCTAssertEqual(findings(reminder(nil)), [])
    }

    func testReminderInAnotherListIsLeft() {
        XCTAssertEqual(findings(reminder(link("gone"), list: "another")), [])
    }

    func testCompletedReminderIsLeft() {
        XCTAssertEqual(findings(reminder(link("gone"), completed: true)), [])
    }

    func testRepeatingReminderIsLeft() {
        XCTAssertEqual(findings(reminder(link("gone"), repeats: true)), [])
    }

    func testLinkedReminderIsLeft() {
        XCTAssertEqual(findings(reminder(link("gone")), linked: ["r"]), [])
        XCTAssertEqual(findings(reminder(link("gone")), linked: ["external"]), [])
        XCTAssertEqual(findings(reminder(link("gone")), linked: [""]).count, 1, "an empty saved id links nothing")
    }

    func testReminderBeingRewrittenIsLeft() {
        XCTAssertEqual(findings(reminder(link("gone")), kept: ["r"]), [])
    }

    /// Restoring a plan saved before the first Apply: every checkpoint would get a second reminder.
    func testReminderOfAnUnknownCycleIsShownAndNeverDeleted() {
        for id in ["kept", "gone", "never-here"] {
            XCTAssertEqual(findings(reminder(link(id, "another-devices"))).map(\.action), ["Check"], id)
        }
    }

    /// An update or an import can move an unnamed cycle's start without archiving the old day.
    func testReminderOfARemovedCheckpointUnderAnUnarchivedDayIsDeleted() {
        var moved = workspace()
        moved.cycleID = nil
        XCTAssertEqual(findings(reminder(link("gone", "2029-12-01")), in: moved).map(\.action), ["Remove"])
        XCTAssertEqual(findings(reminder(link("kept", "2029-12-01")), in: moved).map(\.action), ["Check"])
    }

    func testNothingIsDeletedByTitleOrNotes() {
        XCTAssertEqual(findings(reminder(nil, title: "Week 4")), [])
        let block = Rules.Record(id: "e", linkIDs: ["e"], title: "Health checkpoint · Week 4", day: "2030-04-01",
                                 start: instant("2030-04-01"), listID: "cal")
        XCTAssertEqual(blocks(block), [])
    }

    func testARemovalRowCarriesItsOwnDayAndSaysWhenItsTitleWasChanged() throws {
        let untouched = try XCTUnwrap(findings(reminder(link("gone"))).first?.detail)
        XCTAssertTrue(untouched.hasPrefix("Dated 2030-01-28."), untouched)
        XCTAssertFalse(untouched.contains("changed since Hub wrote it"), untouched)
        XCTAssertTrue(untouched.hasSuffix("The reminder is deleted."), untouched)
        let renamed = try XCTUnwrap(findings(reminder(link("gone"), title: "Dentist")).first?.detail)
        XCTAssertTrue(renamed.contains("Its title was changed since Hub wrote it."), renamed)
        XCTAssertFalse(Rules.retitled("Anything", checkpoint: "never-held", prefix: "", in: workspace()),
                       "with no title on record nothing is claimed")
    }

    /// A restart unticks a recorded checkpoint, and Apply makes it a reminder it never had. Undo must
    /// leave that one to be removed, not move it to the old date and complete it (29 Dec 2026).
    func testAfterUndoTheReminderOnlyTheRestartMadeIsRemoved() throws {
        let before = HealthWorkspace(startDate: "2030-01-01", durationDays: 100, milestones: [
            HealthMilestone(id: "done", title: "Week 1", dayOffset: 6, completed: true),
            HealthMilestone(id: "open", title: "Week 2", dayOffset: 13, reminderID: "had")
        ])
        let after = try HealthEngine.restart(before, startDate: "2030-03-01")
        var applied = after
        applied.milestones[0].reminderID = "made"
        let undone = try HealthRestartUndo(before: before, after: after).undone(applied)
        XCTAssertEqual(undone.milestones.map(\.reminderID), [nil, "had"])

        let made = Rules.Record(id: "made", linkIDs: ["made"], title: "Week 1", url: link("done", after.cycleID),
                                day: "2030-03-07", listID: "list")
        let found = Rules.reminderFindings([made], listID: "list", linked: Set(undone.milestones.compactMap(\.reminderID)), kept: [],
                                           settled: Rules.settled(writing: ["open"], keptCompleted: [], in: undone), in: undone)
        XCTAssertEqual(found.map(\.action), ["Remove"])
        XCTAssertTrue(found.first?.detail.hasPrefix("Dated 2030-03-07.") == true, found.first?.detail ?? "")
    }

    // MARK: checkpoint blocks

    private func instant(_ day: String) -> Date { HealthEngine.date(day)!.addingTimeInterval(9 * 3600) }
    private func block(_ url: URL?, day: String = "2030-04-01", calendar: String = "cal", repeats: Bool = false,
                       title: String = "Health checkpoint · Week 4", detached: Bool = false) -> Rules.Record {
        .init(id: "e", linkIDs: ["event"], title: title, url: url, day: day, start: instant(day), listID: calendar,
              repeats: repeats, detached: detached, seriesID: "series")
    }
    private func blocks(_ record: Rules.Record, linked: Set<String> = []) -> [Rules.Finding] {
        Rules.blockFindings([record], calendarID: "cal", linked: linked, now: instant("2030-03-02"), in: workspace())
    }

    func testFutureSingleBlockOfARemovedCheckpointIsDeletedAloneAndSaysSo() throws {
        let finding = try XCTUnwrap(blocks(block(link("gone", nil))).first)
        XCTAssertEqual(finding.action, "Remove future")
        XCTAssertTrue(finding.detail.hasPrefix("Dated 2030-04-01."), finding.detail)
        XCTAssertEqual(Rules.blockRemovalSpan, .thisOccurrence)
        let renamed = blocks(block(link("gone", nil), title: "Lunch")).first?.detail ?? ""
        XCTAssertTrue(renamed.contains("changed since Hub wrote it"), renamed)
    }

    func testPastBlockIsLeft() {
        XCTAssertEqual(blocks(block(link("gone", nil), day: "2030-02-01")), [])
    }

    /// Measured 29 Dec 2026 on iOS 27.0: a moved occurrence has no recurrence rule, and Apply deleted it.
    func testABlockThePersonMadeRepeatIsOnlyShown() {
        for record in [block(link("gone", nil), repeats: true), block(link("gone", nil), detached: true),
                       block(link("kept", nil), detached: true), block(link("kept", nil), repeats: true)] {
            let findings = blocks(record, linked: ["event"])
            XCTAssertEqual(findings.map(\.action), ["Check"])
            XCTAssertTrue(findings.first?.detail.hasPrefix("Dated 2030-04-01. You made this block repeat; Hub leaves it alone.") == true,
                          findings.first?.detail ?? "")
        }
    }

    func testARepeatingBlockOrAChangedOccurrenceIsNeverRewritten() {
        let url = link("kept", nil), now = instant("2030-03-02")
        func match(linked: [Rules.Record], marked: [Rules.Record]) -> Rules.BlockMatch {
            Rules.blockMatch(savedID: "event", linked: linked, marked: marked, calendarID: "cal", url: url, now: now)
        }
        let theirs = Rules.BlockMatch.theirs("Dated 2030-04-01. You made this block repeat; Hub leaves it alone.")
        XCTAssertEqual(match(linked: [block(url, repeats: true)], marked: []), theirs)
        XCTAssertEqual(match(linked: [], marked: [block(url, detached: true)]), theirs)
        XCTAssertEqual(match(linked: [block(url, day: "2030-02-01", repeats: true)], marked: [block(url, detached: true)]), theirs,
                       "the date is the next one ahead")
    }

    func testOneRepeatingBlockIsListedOnce() {
        let items = [block(link("gone", nil), day: "2030-04-01", repeats: true), block(link("gone", nil), day: "2030-04-08", detached: true)]
        func judged(rowed: Set<String>) -> [Rules.Finding] {
            Rules.judgedBlocks(items, record: { $0 }, calendarID: "cal", linked: [], now: instant("2030-03-02"),
                               in: workspace(), rowed: rowed).map(\.finding)
        }
        XCTAssertEqual(judged(rowed: []).map(\.action), ["Check"])
        XCTAssertEqual(judged(rowed: ["gone"]), [], "the checkpoint already has its row")
    }

    func testBlockInAnotherCalendarOrWithAnotherLinkIsLeft() {
        XCTAssertEqual(blocks(block(link("gone", nil), calendar: "another")), [])
        XCTAssertEqual(blocks(block(link("gone", "old"))), [], "a block's link has no cycle")
        XCTAssertEqual(blocks(block(link("kept", nil))), [], "its checkpoint is still there")
        XCTAssertEqual(blocks(block(link("gone", nil)), linked: ["event"]), [], "linked")
    }

    func testWhichEventACheckpointsBlockIs() {
        let url = link("kept", nil), now = instant("2030-03-02")
        func record(_ id: String, _ day: String, calendar: String = "cal") -> Rules.Record {
            .init(id: id, url: url, start: instant(day), listID: calendar)
        }
        func match(saved: String?, linked: [Rules.Record], marked: [Rules.Record]) -> Rules.BlockMatch {
            Rules.blockMatch(savedID: saved, linked: linked, marked: marked, calendarID: "cal", url: url, now: now)
        }
        func isConflict(_ result: Rules.BlockMatch) -> Bool { if case .conflict = result { true } else { false } }
        let ahead = record("a", "2030-04-01"), past = record("p", "2030-02-01")
        XCTAssertEqual(match(saved: nil, linked: [], marked: []), .write(existing: nil, keepsPast: false))
        XCTAssertEqual(match(saved: "a", linked: [ahead], marked: [ahead]), .write(existing: "a", keepsPast: false))
        XCTAssertEqual(match(saved: "p", linked: [past], marked: []), .write(existing: nil, keepsPast: true))
        XCTAssertTrue(isConflict(match(saved: "p", linked: [past], marked: [ahead])), "perhaps another device's block")
        XCTAssertTrue(isConflict(match(saved: "gone", linked: [], marked: [])), "not found")
        XCTAssertTrue(isConflict(match(saved: "a", linked: [record("a", "2030-04-01", calendar: "x")], marked: [])))
    }

    func testOnlyOneUnrepeatingUnpastUnclaimedEventIsRewritten() {
        let url = link("kept", nil), now = instant("2030-03-02")
        func record(_ id: String, _ day: String = "2030-04-01", url: URL?, repeats: Bool = false) -> Rules.Record {
            .init(id: id, url: url, start: instant(day), listID: "cal", repeats: repeats)
        }
        func match(linked: [Rules.Record], marked: [Rules.Record]) -> Rules.BlockMatch {
            Rules.blockMatch(savedID: linked.first?.id, linked: linked, marked: marked, calendarID: "cal", url: url, now: now)
        }
        XCTAssertEqual(match(linked: [], marked: [record("a", url: url), record("b", url: url)]),
                       .conflict("Several owned events match this milestone."))
        let retained = Rules.BlockMatch.conflict("Linked event is past or has another owner URL. It was retained.")
        let someones = record("mine", url: URL(string: "https://example.com/dentist"))
        XCTAssertEqual(match(linked: [someones], marked: []), retained, "a person's own linked event is never rewritten")
        XCTAssertEqual(match(linked: [record("p", "2030-02-01", url: nil)], marked: []), retained)
    }

    func testADeletionStaysWithTheOccurrenceItWasJudgedFrom() {
        func occurrence(_ day: String, url: URL?) -> Rules.Record {
            .init(id: "same", url: url, day: day, start: instant(day), listID: "cal")
        }
        // Two events under one identifier, only one of them Hub's.
        let items = [occurrence("2030-03-20", url: nil), occurrence("2030-03-27", url: link("gone", nil))]
        let judged = Rules.judgedBlocks(items, record: { $0 }, calendarID: "cal", linked: [],
                                        now: instant("2030-03-02"), in: workspace())
        XCTAssertEqual(judged.map(\.item.day), ["2030-03-27"])
        XCTAssertEqual(judged.map(\.finding.action), ["Remove future"])
    }

    func testOnlyAConflictOrARemovalStopsASyncNobodyIsLookingAt() {
        func preview(_ action: String) -> HubSchedulePreview {
            .init(kind: "Reminders", destination: "list",
                  rows: [.init(id: "1", title: "t", action: action, detail: "", revision: "")], createdAt: Date())
        }
        for action in ["Conflict", "Remove", "Remove future"] { XCTAssertTrue(preview(action).needsReview, action) }
        for action in ["Check", "Create", "Update", "Keep", "Skip"] { XCTAssertFalse(preview(action).needsReview, action) }
    }

    func testDeletedBlocksLoseTheirLink() {
        var sprint = workspace()
        sprint.milestones[0].calendarEventID = "event"
        XCTAssertNil(Rules.clearingBlockLinks(sprint, removed: ["event"]).milestones[0].calendarEventID)
        XCTAssertEqual(Rules.clearingBlockLinks(sprint, removed: ["other"]), sprint)
    }

    /// The shapes measured on iOS 27.0, 29 Dec 2026.
    func testAChangedOccurrenceBelongsToItsSeries() {
        XCTAssertEqual(Rules.seriesKey(external: "ABC/RID=820459800", item: "other", detached: true), "ABC")
        XCTAssertEqual(Rules.seriesKey(external: "ABC", item: "item", detached: false), "ABC")
        XCTAssertEqual(Rules.seriesKey(external: "ABC", item: "item", detached: true), "ABC")
        XCTAssertEqual(Rules.seriesKey(external: "ABC/RID=1", item: "item", detached: false), "ABC/RID=1", "only a changed occurrence")
        XCTAssertEqual(Rules.seriesKey(external: "DEF", item: "item", detached: false), "DEF", "a split series keeps its own")
        XCTAssertEqual(Rules.seriesKey(external: nil, item: "item", detached: true), "item")
        XCTAssertEqual(Rules.seriesKey(external: "", item: "item", detached: false), "item")
    }

    // MARK: what Apply would change

    /// Read back on iOS 27.0 (29 Dec 2026), a reminder's due date gains an era and its start date an era,
    /// a zero nanosecond, a weekday and a leap-month flag, so neither is equal to what was written.
    func testADateReadBackWithMoreFieldsIsTheSameMoment() {
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let written = DateComponents(calendar: calendar, timeZone: zone, year: 2030, month: 4, day: 1, hour: 7, minute: 0, second: 0)
        var due = written, start = written
        due.era = 1
        start.era = 1; start.nanosecond = 0; start.weekday = 2; start.isLeapMonth = false
        XCTAssertEqual(Rules.moment(due), Rules.moment(written))
        XCTAssertEqual(Rules.moment(start), Rules.moment(written))
        var later = written
        later.minute = 1
        XCTAssertNotEqual(Rules.moment(later), Rules.moment(written))
        var elsewhere = written
        elsewhere.timeZone = TimeZone(identifier: "Europe/London")
        XCTAssertNotEqual(Rules.moment(elsewhere), Rules.moment(written))
        XCTAssertNotEqual(Rules.moment(nil as DateComponents?), Rules.moment(written))
    }

    /// An event date written with a fraction of a second is read back without it.
    func testADateReadBackWithoutItsFractionIsTheSameMoment() {
        let date = instant("2030-04-01")
        XCTAssertEqual(Rules.moment(date.addingTimeInterval(0.4)), Rules.moment(date))
        XCTAssertNotEqual(Rules.moment(date.addingTimeInterval(1)), Rules.moment(date))
    }

    func testOnlyARealDifferenceIsAnUpdate() {
        let wanted = Rules.Written(title: "Week 2", notes: "n\n", url: "hub://health/milestone/kept", begins: "b", alarms: ["offset 0"])
        XCTAssertEqual(Rules.change(found: nil, wanted: wanted, linked: false).action, "Create")
        XCTAssertEqual(Rules.change(found: wanted, wanted: wanted, linked: true).action, "Keep")
        XCTAssertEqual(Rules.change(found: wanted, wanted: wanted, linked: false).action, "Update", "Apply has the link to save")
        for change: (inout Rules.Written) -> Void in [
            { $0.title = "Dentist" }, { $0.notes = "" }, { $0.url = "" }, { $0.begins = "c" }, { $0.ends = "e" },
            { $0.alarms = [] }, { $0.zone = "Europe/London" }, { $0.allDay = true }
        ] {
            var found = wanted
            change(&found)
            XCTAssertEqual(Rules.change(found: found, wanted: wanted, linked: true).action, "Update", "\(found)")
        }
    }

    func testAnUpdateThatCompletesSaysSo() {
        let open = Rules.Written(title: "Week 2")
        var done = open
        done.completed = true
        let change = Rules.change(found: open, wanted: done, linked: true)
        XCTAssertEqual(change.action, "Update")
        XCTAssertEqual(change.note, " It will be marked completed.")
        XCTAssertEqual(Rules.change(found: open, wanted: open, linked: false).note, "")
    }

    // MARK: routine series

    func testASeriesGoesFromItsNextOccurrenceOnwards() {
        let items = [("s", "2030-02-01"), ("s", "2030-04-02"), ("s", "2030-04-01")]
        let targets = Rules.seriesRemoval(items, detached: { _ in false }, kept: { _ in false }, start: { self.instant($0.1) },
                                          original: { self.instant($0.1) }, now: instant("2030-03-02"))
        XCTAssertEqual(targets.map(\.item.1), ["2030-04-01"], "never a past one")
        XCTAssertEqual(Rules.seriesRemovalSpan, .thisAndFuture)
    }

    /// The template and demo sprints have no cycle id, so their series are named by the start day.
    func testAnUnnamedSprintMovedByAnUpdateReplacesItsOwnSeries() {
        let moved = HealthWorkspace(startDate: "2030-03-08", habits: [HealthHabit(id: "walk", title: "Walk", time: "07:00")])
        let old = Rules.Occurrence(seriesID: "S", marker: Rules.marker("routine", "walk", cycle: "2030-03-01").absoluteString,
                                   notes: "Hub Health routine v2", title: "Health · Walk", start: instant("2030-04-01"))
        let result = Rules.routines(workspace: moved, occurrences: [old], now: instant("2030-03-02")) { $0 }
        XCTAssertEqual(result.removals, ["S"])
        XCTAssertFalse(result.rows.contains { $0.action == "Check" })
        XCTAssertTrue(result.rows.first { $0.id == "remove-S" }?.detail.hasPrefix("Next on 2030-04-01.") == true)
        XCTAssertTrue(result.rows.first { $0.id == "remove-S" }?.detail.contains("another device") == true)
    }

    func testAStartDaySeriesOfAHabitNotInThisPlanIsOnlyShown() {
        let sprint = HealthWorkspace(startDate: "2030-03-08", habits: [HealthHabit(id: "walk", title: "Walk", time: "07:00")])
        let other = Rules.Occurrence(seriesID: "S", marker: Rules.marker("routine", "swim", cycle: "2030-03-01").absoluteString,
                                     notes: "Hub Health routine v2", title: "Health · Swim", start: instant("2030-04-01"))
        let result = Rules.routines(workspace: sprint, occurrences: [other], now: instant("2030-03-02")) { $0 }
        XCTAssertEqual(result.removals, [])
        XCTAssertEqual(result.rows.first { $0.id == "unknown-S" }?.action, "Check")
    }

    /// One daily series as EventKit gives it after its owner moved the next occurrence (29 Dec 2026).
    private func walk(_ day: String, changed: Bool = false, cycle: String = "now", notes: String? = nil,
                      title: String = "Health · Walk", series: String = "S", linked: Bool = true) -> Rules.Occurrence {
        .init(seriesID: Rules.seriesKey(external: changed ? "\(series)/RID=1" : series, item: changed ? "B" : "A", detached: changed),
              marker: linked ? Rules.marker("routine", "walk", cycle: cycle).absoluteString : "", notes: notes, title: title,
              start: instant(day), detached: changed, id: "\(series) \(day)")
    }
    private func routines(_ items: [Rules.Occurrence]) -> Rules.RoutinePlan {
        Rules.routines(workspace: walking, occurrences: items, now: instant("2030-03-02")) { $0 }
    }
    private func detail(_ plan: Rules.RoutinePlan, _ id: String) -> String { plan.rows.first { $0.id == id }?.detail ?? "" }
    private var walking: HealthWorkspace {
        HealthWorkspace(cycleID: "now", startDate: "2030-03-01", habits: [HealthHabit(id: "walk", title: "Walk", time: "07:00")],
                        archivedCycles: [HealthCycleArchive(cycleID: "old", startDate: "2030-01-01", durationDays: 60, milestones: [])])
    }

    func testAChangedOccurrenceNeitherConflictsNorDecidesTheSeries() {
        let signature = Rules.routineSignature(walking.habits[0], workspace: walking)
        let items = [walk("2030-03-03", changed: true, notes: "Moved, with my own note."), walk("2030-03-04", notes: signature)]
        let result = Rules.routines(workspace: walking, occurrences: items, now: instant("2030-03-02")) { $0 }
        XCTAssertEqual(result.rows.map(\.action), ["Check", "Keep"])
        XCTAssertEqual(result.removals, [])
    }

    func testEndingASeriesSaysAChangedOccurrenceGoesWithIt() {
        let items = [walk("2030-03-03", changed: true, cycle: "old"), walk("2030-03-04", cycle: "old")]
        let result = Rules.routines(workspace: walking, occurrences: items, now: instant("2030-03-02")) { $0 }
        XCTAssertEqual(result.removals, ["S"])
        let row = result.rows.first { $0.id == "remove-S" }
        XCTAssertTrue(row?.detail.contains("Also removes what you moved: 2030-03-03 Health · Walk.") == true, row?.detail ?? "")
        XCTAssertEqual(result.rows.filter { $0.action == "Remove future" }.count, 1)
        let untouched = Rules.routines(workspace: walking, occurrences: [walk("2030-03-04", cycle: "old")], now: instant("2030-03-02")) { $0 }
        XCTAssertFalse(untouched.rows.contains { $0.detail.contains("you moved") })
        let replaced = Rules.routines(workspace: walking,
                                      occurrences: [walk("2030-03-03", changed: true, notes: "older"), walk("2030-03-04", notes: "older")],
                                      now: instant("2030-03-02")) { $0 }
        XCTAssertEqual(replaced.rows.first?.action, "Replace future")
        XCTAssertTrue(replaced.rows.first?.detail.contains("Also removes what you moved: 2030-03-03 Health · Walk.") == true)
    }

    /// Measured 29 Dec 2026: removing "this and future" from the first regular occurrence takes changed
    /// ones after it and leaves those before it, so each is removed by itself, first.
    func testEndingASeriesRemovesItsChangedOccurrencesAndThenTheRest() {
        let items = [("moved", true, "2030-03-03"), ("past", true, "2030-02-01"), ("first", false, "2030-03-04"), ("next", false, "2030-03-05")]
        let targets = Rules.seriesRemoval(items, detached: { $0.1 }, kept: { _ in false }, start: { self.instant($0.2) },
                                          original: { self.instant($0.2) }, now: instant("2030-03-02"))
        XCTAssertEqual(targets.map(\.item.0), ["moved", "first"])
        XCTAssertEqual(targets.map(\.span), [.thisOccurrence, .thisAndFuture])
    }

    /// "Doctor instead", changed with "only this event", keeps the series' link (29 Dec 2026).
    func testARenamedOccurrenceIsThePersonsOwn() {
        let plan = routines([walk("2030-03-03", changed: true, cycle: "old", title: "Doctor instead"), walk("2030-03-04", cycle: "old")])
        let own = plan.rows.first { $0.id == "routine-check-S 2030-03-03" }
        XCTAssertEqual(own?.action, "Check")
        XCTAssertEqual(own?.title, "Doctor instead")
        XCTAssertEqual(own?.detail, "Dated 2030-03-03. You renamed this occurrence; Hub leaves it.")
        XCTAssertEqual(plan.removals, ["S"])
        XCTAssertFalse(detail(plan, "remove-S").contains("you moved"), "it is not among what goes")
        let kept = routines([walk("2030-03-03", changed: true, title: "Doctor instead"),
                             walk("2030-03-04", notes: Rules.routineSignature(walking.habits[0], workspace: walking))])
        XCTAssertEqual(kept.rows.map(\.action), ["Check", "Keep"], "also while the series stays")
    }

    func testAnOccurrenceWithoutHubsLinkIsThePersonsOwn() {
        let plan = routines([walk("2030-03-03", changed: true, cycle: "old", linked: false), walk("2030-03-04", cycle: "old")])
        XCTAssertEqual(detail(plan, "routine-check-S 2030-03-03"), "Dated 2030-03-03. You removed Hub's link from this occurrence; Hub leaves it.")
        XCTAssertFalse(detail(plan, "remove-S").contains("you moved"))
    }

    /// The person cleared the link on the series itself; one changed occurrence still has it.
    func testASeriesIsHubsOnlyThroughItsRegularOccurrences() {
        for cycle in ["old", "now"] {
            let plan = routines([walk("2030-03-03", changed: true, cycle: cycle), walk("2030-03-04", linked: false)])
            XCTAssertEqual(plan.removals, [], cycle)
            XCTAssertFalse(plan.rows.contains { $0.action == "Remove future" || $0.action == "Replace future" }, cycle)
            XCTAssertEqual(detail(plan, "routine-check-S 2030-03-03"),
                           "Dated 2030-03-03. Only this changed occurrence of its series carries Hub's link; Hub leaves it.", cycle)
        }
    }

    /// After a restart the renamed one is all that is left ahead of the old series, beside the new one.
    func testASurvivingRenamedOccurrenceNeitherConflictsNorIsRemoved() {
        let signature = Rules.routineSignature(walking.habits[0], workspace: walking)
        for cycle in ["old", "now"] {
            let plan = routines([walk("2030-03-01", cycle: cycle), walk("2030-03-03", changed: true, cycle: cycle, title: "Doctor instead"),
                                 walk("2030-03-04", notes: signature, series: "T")])
            XCTAssertEqual(plan.rows.map(\.action), ["Check", "Keep"], cycle)
            XCTAssertEqual(plan.removals, [], cycle)
        }
    }

    /// At a sprint's end the only occurrence ahead may be a moved one: it is still the series'.
    func testAMovedOccurrenceAloneAheadStillBelongsToItsSeries() {
        let past = walk("2030-03-01", cycle: "old")
        let plan = routines([past, walk("2030-03-03", changed: true, cycle: "old")])
        XCTAssertEqual(plan.removals, ["S"])
        XCTAssertTrue(detail(plan, "remove-S").hasPrefix("Next on 2030-03-03."), detail(plan, "remove-S"))
    }

    func testEachSeriesNamesOnlyItsOwnMovedOccurrences() {
        let plan = routines([walk("2030-03-03", changed: true, cycle: "old"), walk("2030-03-04", cycle: "old"),
                             walk("2030-03-05", changed: true, cycle: "old", series: "T"), walk("2030-03-06", cycle: "old", series: "T")])
        XCTAssertTrue(detail(plan, "remove-S").hasSuffix("you moved: 2030-03-03 Health · Walk."), detail(plan, "remove-S"))
        XCTAssertTrue(detail(plan, "remove-T").hasSuffix("you moved: 2030-03-05 Health · Walk."), detail(plan, "remove-T"))
    }

    /// "This and future" takes a changed occurrence by its original date, wherever it has been moved
    /// (iOS 27.0, 29 Dec 2026), so what stays is stepped around: the regular ones before it go singly.
    func testEndingASeriesStepsAroundAnOccurrenceThePersonKeeps() {
        let items: [(String, Bool, String, String)] = [
            ("a", false, "2030-03-03", "2030-03-03"), ("b", false, "2030-03-04", "2030-03-04"),
            ("kept", true, "2030-03-20", "2030-03-05"), ("c", false, "2030-03-06", "2030-03-06"),
            ("d", false, "2030-03-07", "2030-03-07")]
        func targets(_ items: [(String, Bool, String, String)]) -> [(String, Rules.RemovalSpan)] {
            Rules.seriesRemoval(items, detached: { $0.1 }, kept: { $0.0 == "kept" }, start: { self.instant($0.2) },
                                original: { self.instant($0.3) }, now: self.instant("2030-03-02")).map { ($0.item.0, $0.span) }
        }
        XCTAssertEqual(targets(items).map(\.0), ["a", "b", "c"])
        XCTAssertEqual(targets(items).map(\.1), [.thisOccurrence, .thisOccurrence, .thisAndFuture])
        XCTAssertEqual(targets(Array(items.prefix(3))).map(\.1), [.thisOccurrence, .thisOccurrence], "nothing after it to cut from")
    }

    func testAnOccurrenceMovedIntoThePastIsNotTakenWithItsSeries() {
        let items: [(String, Bool, String, String)] = [
            ("a", false, "2030-03-03", "2030-03-03"), ("past", true, "2030-02-01", "2030-03-04"), ("b", false, "2030-03-05", "2030-03-05")]
        let targets = Rules.seriesRemoval(items, detached: { $0.1 }, kept: { _ in false }, start: { self.instant($0.2) },
                                          original: { self.instant($0.3) }, now: instant("2030-03-02"))
        XCTAssertEqual(targets.map(\.item.0), ["a", "b"])
        XCTAssertEqual(targets.map(\.span), [.thisOccurrence, .thisAndFuture])
    }

    /// Renamed mid-sprint, then restart, Apply and Undo: the survivor still carries the notes of the
    /// sprint the plan is back on, and was read as that sprint's live series, so nothing was made again.
    func testUndoingARestartRecreatesTheSeriesBesideARenamedSurvivor() {
        let signature = Rules.routineSignature(walking.habits[0], workspace: walking)
        let plan = routines([walk("2030-03-01", notes: signature),
                             walk("2030-03-03", changed: true, notes: signature, title: "Doctor instead"),
                             walk("2030-03-04", cycle: "old", notes: "the restart's", series: "T")])
        XCTAssertEqual(plan.rows.map(\.action), ["Check", "Create", "Remove future"])
        XCTAssertEqual(plan.removals, ["T"])
        XCTAssertEqual(plan.additions.map(\.title), ["Health · Walk"])
    }

    func testAChangedOccurrenceWithOtherNotesIsThePersonsOwn() {
        let plan = routines([walk("2030-03-03", changed: true, cycle: "old", notes: "Ask about the knee."),
                             walk("2030-03-04", cycle: "old", notes: "hub")])
        XCTAssertEqual(detail(plan, "routine-check-S 2030-03-03"), "Dated 2030-03-03. You changed this occurrence's notes; Hub leaves it.")
        XCTAssertFalse(detail(plan, "remove-S").contains("you moved"))
    }

    /// A linked past does not make a series Hub's when what is ahead of it no longer carries the link.
    func testASeriesIsJudgedByItsRegularOccurrencesAhead() {
        for cycle in ["old", "now"] {
            let plan = routines([walk("2030-03-01", cycle: cycle), walk("2030-03-03", changed: true, cycle: cycle),
                                 walk("2030-03-04", linked: false)])
            XCTAssertEqual(plan.removals, [], cycle)
            XCTAssertEqual(detail(plan, "routine-check-S 2030-03-03"),
                           "Dated 2030-03-03. Only this changed occurrence of its series carries Hub's link; Hub leaves it.", cycle)
        }
    }

    /// Only changed occurrences ahead: the series is read from the one that was only moved.
    func testAMovedOccurrenceAndNotAnAppointmentSpeaksForItsSeries() {
        let signature = Rules.routineSignature(walking.habits[0], workspace: walking)
        let plan = routines([walk("2030-03-01", notes: signature),
                             walk("2030-03-03", changed: true, notes: "Ask about the knee.", title: "Doctor instead"),
                             walk("2030-03-05", changed: true, notes: signature)])
        XCTAssertEqual(plan.rows.map(\.action), ["Check", "Keep"])
    }

    func testNextOnSkipsWhatStays() {
        let plan = routines([walk("2030-03-03", changed: true, cycle: "old", title: "Doctor instead"), walk("2030-03-04", cycle: "old")])
        XCTAssertTrue(detail(plan, "remove-S").hasPrefix("Next on 2030-03-04."), detail(plan, "remove-S"))
    }

    /// The removal row speaks for what goes: named after a renamed occurrence that stays, it told the
    /// person their own appointment would be removed (review of 29 Dec 2026).
    func testARemovalIsNamedAfterWhatGoesNotWhatStays() {
        let plan = routines([walk("2030-03-01", cycle: "old"),
                             walk("2030-03-03", changed: true, cycle: "old", title: "Doctor instead"),
                             walk("2030-03-05", changed: true, cycle: "old")])
        let removal = plan.rows.first { $0.action == "Remove future" }
        XCTAssertNotNil(removal, plan.rows.map { "\($0.title): \($0.action)" }.joined(separator: "; "))
        XCTAssertNotEqual(removal?.title, "Doctor instead")
    }

    func testOnlyHubsSeriesGetCheckRows() {
        let plan = routines([walk("2030-03-03", changed: true, title: "Dentist", linked: false), walk("2030-03-04", linked: false)])
        XCTAssertFalse(plan.rows.contains { $0.action == "Check" }, "the owner's own series is not Hub's to speak of")
    }

    func testABlocksDayIsReadWhereItWasWritten() {
        let lateEvening = HealthEngine.date("2030-04-01")!.addingTimeInterval(23 * 3600)
        XCTAssertEqual(Rules.day(of: lateEvening, zone: TimeZone(identifier: "Asia/Kolkata")), "2030-04-01")
        XCTAssertEqual(Rules.day(of: lateEvening, zone: TimeZone(identifier: "Pacific/Auckland")), "2030-04-02")
    }
}
