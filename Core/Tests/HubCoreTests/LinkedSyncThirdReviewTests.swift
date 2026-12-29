import XCTest
@testable import HubCore

/// What a third review and the owner's decisions after it ask of the sync (29 Dec 2026): a read that has not
/// caught up, nothing before the yes, time zones left alone, a slower "Removed", and what Undo and "Make a new
/// one" say. Plain values and invented data; nothing here touches EventKit.
final class LinkedSyncThirdReviewTests: XCTestCase {
    private typealias Rules = LinkedSync
    private typealias Record = LinkedSync.Record
    private let week4 = LinkedItem(.checkpoint, "week4")
    private let fee = LinkedItem(.roadmap, "fee")
    private let todo = LinkedItem(.todo, "papers")
    private let today = "2031-03-05"
    private let weekLink = "hub://health/milestone/week4/c1"
    private let blockLink = "hub://health/milestone/week4"
    private let india = TimeZone(identifier: "Asia/Kolkata")!
    private let london = TimeZone(identifier: "Europe/London")!
    private let wroteAt = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2031-03-01", durationDays: 100,
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00")])
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee",
                                                               amount: 1_000, status: .toConfirm, remind: true)])
        plan.financeWorkspace = finance
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "",
                                  dueDate: "2031-06-03", reminderID: "EXT-9")]
        return plan
    }
    private func seen(_ app: LinkedApp, _ item: LinkedItem, _ moment: String?, done: Bool? = nil, title: String? = nil,
                      modified: Date? = nil) -> Rules.Observation {
        var found = Rules.Observation.Found(link: "\(app.rawValue)-\(item.id)", moment: moment.flatMap(LinkedMoment.init(text:)),
                                            done: done, title: title, place: "list")
        found.modified = modified
        return .init(key: LinkedKey(app, item), found: found)
    }
    private func pass(_ plan: PlanData, _ observed: [Rules.Observation], mode: AppleSync.Mode = .on,
                      after seconds: TimeInterval = 30) -> Rules.Result {
        Rules.reconcile(plan, observed: observed, today: today, mode: mode, now: wroteAt.addingTimeInterval(seconds))
    }
    private func state(_ plan: PlanData, _ app: LinkedApp, _ item: LinkedItem) -> LinkedState? { plan.linkedState(app, item) }
    private func record(_ id: String, _ url: String = "", _ moment: String = "2031-03-28 07:00", title: String = "Week 4",
                        done: Bool? = false, external: String = "", zone: String? = "Asia/Kolkata", place: String = "list") -> Record {
        Record(id: id, externalID: external, url: url, title: title, moment: LinkedMoment(text: moment), done: done,
               zone: zone, place: place)
    }
    private func observe(_ plan: PlanData, reminders: [Record]? = [], events: [Record]? = []) -> [Rules.Observation] {
        Rules.observe(plan, reminders: reminders, events: events, today: today) { "₹\(Int($0))" }
    }
    private func inZone<T>(_ zone: TimeZone, _ body: () throws -> T) rethrows -> T {
        try HubCalendar.$pinnedTimeZone.withValue(zone, operation: body)
    }
    private func time(_ plan: PlanData) -> String? { plan.linkedMoment(week4)?.text }

    // MARK: A read that has not caught up with Hub's own write

    /// Agreed at 07:00, changed to 08:00 in Hub and written.
    private func written() -> PlanData {
        var changed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false)]).plan
        changed.healthWorkspace?.milestones[0].time = "08:00"
        let result = pass(changed, [seen(.reminders, week4, "2031-03-28 07:00", done: false)])
        return Rules.wrote(result.plan, result.writes, today: today, at: wroteAt)
    }

    func testAStaleReadDoesNotBringTheOldDateBack() {
        for modified in [nil, wroteAt.addingTimeInterval(-600)] {
            let stale = pass(written(), [seen(.reminders, week4, "2031-03-28 07:00", done: false, modified: modified)])
            XCTAssertEqual(time(stale.plan), "2031-03-28 08:00")
            XCTAssertTrue(stale.writes.isEmpty)
            XCTAssertTrue(stale.plan.linkedNotices().isEmpty)
            XCTAssertNotNil(state(stale.plan, .reminders, week4)?.check)
            let caughtUp = pass(stale.plan, [seen(.reminders, week4, "2031-03-28 08:00", done: false)])
            XCTAssertNil(state(caughtUp.plan, .reminders, week4)?.check)
            XCTAssertNil(state(caughtUp.plan, .reminders, week4)?.last)
            // Once a read has shown what Hub wrote, the old date is a change the person made.
            let back = pass(caughtUp.plan, [seen(.reminders, week4, "2031-03-28 07:00", done: false)])
            XCTAssertEqual(time(back.plan), "2031-03-28 07:00")
        }
    }

    func testAnItemChangedAfterTheWriteIsBelievedEvenWithTheOldValue() {
        let back = pass(written(), [seen(.reminders, week4, "2031-03-28 07:00", done: false,
                                         modified: wroteAt.addingTimeInterval(60))])
        XCTAssertEqual(time(back.plan), "2031-03-28 07:00")
    }

    func testAStaleReadIsNotWrittenOverEither() {
        var edited = written()
        edited.healthWorkspace?.milestones[0].time = "09:00"
        let stale = pass(edited, [seen(.reminders, week4, "2031-03-28 07:00", done: false)])
        XCTAssertTrue(stale.writes.isEmpty)
        XCTAssertEqual(time(stale.plan), "2031-03-28 09:00")
        let caughtUp = pass(stale.plan, [seen(.reminders, week4, "2031-03-28 08:00", done: false)])
        XCTAssertEqual(caughtUp.writes.first?.moment?.time, "09:00")
    }

    func testAStaleTickAndTitleAreNotTakenEither() {
        var changed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")]).plan
        changed.financeWorkspace?.roadmap?.events[0].status = .done
        changed.financeWorkspace?.roadmap?.events[0].title = "Fee paid"
        let sent = pass(changed, [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")])
        let after = Rules.wrote(sent.plan, sent.writes, today: today, at: wroteAt)
        let stale = pass(after, [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")])
        XCTAssertEqual(stale.plan.financeWorkspace?.roadmap?.events[0].status, .done)
        XCTAssertEqual(stale.plan.linkedTitle(fee), "Fee paid")
        XCTAssertTrue(stale.writes.isEmpty)
    }

    func testWhatAWriteReplacedIsKeptForADayAtMost() {
        let old = [seen(.reminders, week4, "2031-03-28 07:00", done: false)]
        let within = pass(written(), old, after: 86_400 - 60)
        XCTAssertEqual(time(within.plan), "2031-03-28 08:00")
        XCTAssertNotNil(state(within.plan, .reminders, week4)?.last)
        let later = pass(written(), old, after: 86_400 + 60)
        XCTAssertEqual(time(later.plan), "2031-03-28 07:00")
        XCTAssertNil(state(later.plan, .reminders, week4)?.last)
    }

    func testAReadThatShowsTheWriteEndsItAtOnce() {
        let shown = pass(written(), [seen(.reminders, week4, "2031-03-28 08:00", done: false)], after: 5)
        XCTAssertNil(state(shown.plan, .reminders, week4)?.last)
    }

    // MARK: A tick only Hub has

    private func papers(done: Bool, repeats: Bool) -> [Rules.Observation] {
        let found = Rules.Observation.Found(link: "r-papers", moment: LinkedMoment(text: "2031-06-03"), done: done,
                                            title: "Collect papers", place: "list", repeats: repeats)
        return [.init(key: LinkedKey(.reminders, todo), found: found)]
    }

    private func shown(_ plan: PlanData, reminderDone: Bool, repeats: Bool) -> LinkedTask {
        let reminder = LinkedReminderSnapshot(identifier: "r-papers", title: "Collect papers", dueDate: "2031-06-03",
                                              completed: reminderDone, repeats: repeats)
        return LinkedTasks.merge(plan.tasks[0], source: LinkedReminderTable(hasAccess: true, reminders: ["EXT-9": reminder]))
    }

    /// Ticked in Hub while the reminder repeats, then the repeat is turned off.
    private func tickedWhileRepeating() -> PlanData {
        var ticked = pass(plan(), papers(done: false, repeats: false)).plan
        ticked.tasks[0].complete = true
        return pass(ticked, papers(done: false, repeats: true)).plan
    }

    func testATickOnlyHubHasStaysWhenTheRepeatIsTurnedOff() {
        let repeating = tickedWhileRepeating()
        XCTAssertEqual(repeating.tasks[0].tickedInHub, true)
        for mode in [AppleSync.Mode.on, .ask, .off] {
            let after = pass(repeating, papers(done: false, repeats: false), mode: mode)
            XCTAssertTrue(after.plan.tasks[0].complete, "\(mode)")
            XCTAssertTrue(after.writes.isEmpty && after.incoming.isEmpty && after.pending.isEmpty, "\(mode)")
            XCTAssertEqual(state(after.plan, .reminders, todo)?.check?.hasPrefix(LinkedTasks.hubTickNote), true, "\(mode)")
        }
        let row = shown(repeating, reminderDone: false, repeats: false)
        XCTAssertTrue(row.task.complete)
        XCTAssertEqual(row.note, LinkedTasks.hubTickNote)
    }

    func testATickSetWithoutAPassIsNotSentLaterEither() {
        var ticked = pass(plan(), papers(done: false, repeats: false)).plan
        ticked.tasks[0].complete = true
        ticked.tasks[0].tickedInHub = true
        let after = pass(ticked, papers(done: false, repeats: false))
        XCTAssertTrue(after.writes.isEmpty)
        XCTAssertNotNil(state(after.plan, .reminders, todo)?.check)
    }

    func testThePersonsOwnAnswerEndsTheQuestion() {
        let ticked = pass(tickedWhileRepeating(), papers(done: true, repeats: false))
        XCTAssertNil(ticked.plan.tasks[0].tickedInHub)
        XCTAssertNil(state(ticked.plan, .reminders, todo)?.check)
        let reopened = pass(ticked.plan, papers(done: false, repeats: false))
        XCTAssertFalse(reopened.plan.tasks[0].complete, "an untick made there afterwards is an ordinary one")
        var unticked = tickedWhileRepeating()
        unticked.tasks[0].complete = false
        unticked.tasks[0].tickedInHub = nil
        let cleared = pass(unticked, papers(done: false, repeats: false))
        XCTAssertFalse(cleared.plan.tasks[0].complete)
        XCTAssertNil(state(cleared.plan, .reminders, todo)?.check)
    }

    // MARK: The zone of a reminder's date

    func testAReminderWithNoZoneOfItsOwnHasItsCalendars() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = london
        var parts = DateComponents(year: 2031, month: 3, day: 28, hour: 7, minute: 0)
        XCTAssertNil(Rules.zone(of: parts))
        parts.calendar = calendar
        XCTAssertNil(parts.timeZone)
        XCTAssertEqual(Rules.zone(of: parts), london)
        XCTAssertEqual(Rules.instant(parts), calendar.date(from: DateComponents(year: 2031, month: 3, day: 28, hour: 7)))
        parts.timeZone = india
        XCTAssertEqual(Rules.zone(of: parts), india, "its own comes first")
        XCTAssertNil(Rules.zone(of: nil))
    }

    // MARK: Nothing moves before the yes

    func testNothingIsTakenInBeforeTheYes() {
        let agreed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false),
                                   seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")]).plan
        let outside = [seen(.reminders, week4, "2031-04-02 07:00", done: true),
                       seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay rent")]
        let asking = pass(agreed, outside, mode: .ask)
        XCTAssertEqual(time(asking.plan), "2031-03-28 07:00")
        XCTAssertEqual(asking.plan.linkedDone(week4), false)
        XCTAssertEqual(asking.plan.linkedTitle(fee), "Pay the fee")
        XCTAssertTrue(asking.plan.linkedNotices().isEmpty)
        XCTAssertEqual(asking.incoming, [
            .init(key: LinkedKey(.reminders, week4), done: true),
            .init(key: LinkedKey(.reminders, fee), title: "Pay rent"),
        ], "a ticked checkpoint is not re-dated")
        XCTAssertEqual(Rules.override(asking.plan, LinkedKey(.reminders, week4))?.action, "Check")
        let dated = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00", done: false)], mode: .ask)
        XCTAssertEqual(dated.incoming, [.init(key: LinkedKey(.reminders, week4), moment: LinkedMoment(text: "2031-04-02 07:00"))])
        let yes = pass(asking.plan, outside)
        XCTAssertEqual(yes.plan.linkedDone(week4), true)
        XCTAssertEqual(yes.plan.linkedTitle(fee), "Pay rent")
    }

    // MARK: Time zones are left alone

    private func agreedInIndia(zone: String? = "Asia/Kolkata") -> PlanData {
        inZone(india) {
            pass(plan(), observe(plan(), reminders: [record("R", weekLink, zone: zone)],
                                 events: [record("V", blockLink, zone: zone)])).plan
        }
    }

    func testAnEditMadeAbroadComesInAsTheItemsOwnTime() {
        let agreed = agreedInIndia()
        inZone(london) {
            let result = pass(agreed, observe(agreed, reminders: [record("R", weekLink, "2031-03-28 14:00")], events: nil))
            XCTAssertEqual(time(result.plan), "2031-03-28 14:00")
        }
    }

    func testAChangeAbroadIsNotWrittenButTheTickIs() {
        var agreed = agreedInIndia()
        agreed.healthWorkspace?.milestones[0].time = "09:00"
        agreed.healthWorkspace?.milestones[0].completed = false
        inZone(london) {
            let result = pass(agreed, observe(agreed, reminders: [record("R", weekLink)], events: [record("V", blockLink)]))
            XCTAssertTrue(result.writes.isEmpty)
            for app in LinkedApp.allCases {
                let key = LinkedKey(app, week4)
                XCTAssertEqual(state(result.plan, app, week4)?.unsent?.contains("another time zone"), true)
                XCTAssertNil(Rules.override(result.plan, key), "the preview offers the change as before")
                XCTAssertEqual(Rules.note(result.plan, key), state(result.plan, app, week4)?.unsent)
                XCTAssertEqual(Rules.lines(result.plan, week4).map(\.kind), [.check, .check])
            }
            var ticked = result.plan
            ticked.healthWorkspace?.milestones[0].completed = true
            let after = pass(ticked, observe(ticked, reminders: [record("R", weekLink)], events: []))
            XCTAssertEqual(after.writes, [.init(key: LinkedKey(.reminders, week4), done: true)])
        }
    }

    func testAFloatingReminderAndAnEventZonedElsewhereKeepTheirZones() {
        inZone(india) {
            var floating = agreedInIndia(zone: nil)
            floating.healthWorkspace?.milestones[0].time = "08:00"
            let result = pass(floating, observe(floating, reminders: [record("R", weekLink, zone: nil)], events: nil))
            XCTAssertTrue(result.writes.isEmpty)
            XCTAssertEqual(state(result.plan, .reminders, week4)?.unsent?.contains("no time zone of its own"), true)

            var tokyo = agreedInIndia(zone: "Asia/Tokyo")
            XCTAssertEqual(time(tokyo), "2031-03-28 07:00", "its own wall clock is the plan's")
            tokyo.healthWorkspace?.milestones[0].time = "08:00"
            let moved = pass(tokyo, observe(tokyo, reminders: nil, events: [record("V", blockLink, zone: "Asia/Tokyo")]))
            XCTAssertTrue(moved.writes.isEmpty)
            XCTAssertNotNil(state(moved.plan, .calendar, week4)?.unsent)

            // The old name of the phone's own zone is the same zone.
            var same = agreedInIndia()
            same.healthWorkspace?.milestones[0].time = "08:00"
            let sent = pass(same, observe(same, reminders: [record("R", weekLink, zone: "Asia/Calcutta")], events: nil))
            XCTAssertEqual(sent.writes.first?.moment?.time, "08:00")
        }
    }

    func testAWriteKeepsTheItemsOwnZone() {
        inZone(london) {
            let old = DateComponents(timeZone: india, year: 2031, month: 3, day: 28, hour: 7, minute: 0)
            let new = LinkedSync.dueComponents(LinkedMoment(day: "2031-03-29", time: "08:00"), replacing: old)
            XCTAssertEqual(new?.timeZone, india)
            XCTAssertEqual(new?.hour, 8)
            let start = LinkedSync.eventStart(LinkedMoment(day: "2031-03-28", time: "07:00"), allDay: false, zone: india)
            XCTAssertEqual(start?.formatted(.iso8601), "2031-03-28T01:30:00Z")
        }
    }

    func testOneReZonedToTheSameInstantWasNotMoved() {
        let agreed = agreedInIndia()
        // 07:00 in India is 01:30 in London on 28 March 2031: the same instant, shown in another zone.
        let result = inZone(india) {
            pass(agreed, observe(agreed, reminders: [record("R", weekLink, "2031-03-28 01:30", zone: london.identifier)], events: nil))
        }
        XCTAssertEqual(time(result.plan), "2031-03-28 07:00")
        XCTAssertNil(state(result.plan, .reminders, week4)?.check)
        XCTAssertTrue(result.plan.linkedNotices().isEmpty)
    }

    // MARK: "Removed" is slow to say

    private func linked(others: [Record]) -> PlanData {
        pass(plan(), observe(plan(), reminders: [record("R", weekLink)] + others, events: nil)).plan
    }

    private func gone(_ plan: PlanData, returning: [Record], after gap: TimeInterval) -> PlanData {
        var suspected: [LinkedKey: Date] = [:]
        var result = plan
        for at in [wroteAt, wroteAt.addingTimeInterval(gap)] {
            let observed = observe(result, reminders: returning, events: nil)
            let looked = Rules.confirmGone(observed, plan: result, places: ["list"], held: Rules.held(returning, nil),
                                           stillThere: { _ in false }, suspected: suspected, now: at)
            suspected = looked.suspected
            result = pass(result, looked.observed).plan
        }
        return result
    }

    func testRemovedNeedsTwoLooksHalfAMinuteApartAtAListThatStillAnswers() {
        let other = record("O", title: "Milk")
        let plan = linked(others: [other])
        XCTAssertEqual(state(plan, .reminders, week4)?.others, 1)
        XCTAssertNil(state(gone(plan, returning: [other], after: 10), .reminders, week4)?.removed)
        XCTAssertEqual(state(gone(plan, returning: [other], after: 31), .reminders, week4)?.removed, today)
        // A list still loading returns nothing where it had items.
        let loading = gone(plan, returning: [], after: 31)
        XCTAssertNil(state(loading, .reminders, week4)?.removed)
        XCTAssertEqual(state(loading, .reminders, week4)?.check, Rules.unseenNote)
        // One that was alone in its list is gone when the list answers with nothing.
        XCTAssertEqual(state(gone(linked(others: []), returning: [], after: 31), .reminders, week4)?.removed, today)
    }

    // MARK: A repeating to-do

    func testARepeatingToDoKeepsHubsOwnTick() {
        var task = plan().tasks[0]
        let reminder = LinkedReminderSnapshot(identifier: "T", title: "Collect papers", dueDate: "2031-07-03",
                                              completed: false, repeats: true)
        let table = LinkedReminderTable(hasAccess: true, reminders: ["EXT-9": reminder])
        XCTAssertNil(LinkedTasks.merge(task, source: table).note)
        task.complete = true
        let merged = LinkedTasks.merge(task, source: table)
        XCTAssertTrue(merged.task.complete)
        XCTAssertEqual(merged.note, "The reminder repeats, so Hub left it as it is")
    }

    // MARK: Undo of a tick

    private func tickedFromOutside() -> PlanData {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")]).plan
        var result = pass(agreed, [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay the fee")]).plan
        var connections = result.hubConnections!
        connections.sync?.agreed = true
        result.hubConnections = connections
        return result
    }

    func testUndoingATickAlsoUnticksTheReminder() {
        var undone = tickedFromOutside()
        undone.undoLinkedChanges()
        let outside = [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay the fee")]
        let result = pass(undone, outside)
        XCTAssertEqual(result.writes, [.init(key: LinkedKey(.reminders, fee), done: false)])
        let written = Rules.wrote(result.plan, result.writes, today: today, at: wroteAt)
        let said = Rules.afterUndo(written, [LinkedKey(.reminders, fee)])
        XCTAssertEqual(said.lines, ["“Pay the fee” is open again in Reminders too."])
    }

    func testWhereTheReminderCannotBeUntickedItSaysSoAndStaysDone() {
        var undone = tickedFromOutside()
        undone.undoLinkedChanges()
        // Nothing wrote it: the reminder now repeats, or the switch went off.
        let said = Rules.afterUndo(undone, [LinkedKey(.reminders, fee)])
        XCTAssertEqual(said.lines, ["“Pay the fee” is open in Hub. Reminders still shows it done."])
        let later = pass(said.plan, [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay the fee")])
        XCTAssertTrue(later.writes.isEmpty, "not written afterwards behind what was said")
        XCTAssertEqual(later.plan.linkedDone(fee), false)
    }

    func testTheNoticeSaysWhatUndoWillDo() {
        let notices = tickedFromOutside().linkedNotices()
        XCTAssertTrue(Rules.undoHint(notices, .on).contains("unticks"))
        XCTAssertFalse(Rules.undoHint(notices, .off).contains("unticks"))
    }

    // MARK: "Make a new one"

    func testMakingANewOneNamesWhereOrAsksForOne() {
        let named = Rules.makeAgain(.roadmap, .reminders, destination: "Errands")
        XCTAssertTrue(named.canMake)
        XCTAssertTrue(named.message.contains("“Errands”"), named.message)
        let none = Rules.makeAgain(.checkpoint, .calendar, destination: nil)
        XCTAssertFalse(none.canMake)
        XCTAssertTrue(none.message.hasPrefix("Choose a calendar in Connections first"), none.message)
        XCTAssertTrue(Rules.makeAgain(.routine, .calendar, destination: "Calendar").message.contains("preview"))
    }
}

/// The fields added with those rules are optional: a plan saved before them still loads.
final class LinkedSyncStoredFieldTests: XCTestCase {
    func testAStateSavedBeforeTheseFieldsStillLoads() throws {
        let state = try JSONDecoder().decode(LinkedState.self, from: Data(#"{"link":"R","when":"2031-03-28 07:00"}"#.utf8))
        XCTAssertNil(state.unsent)
        XCTAssertNil(state.last)
        XCTAssertNil(state.others)
        let written = try JSONDecoder().decode(LinkedWrite.self, from: Data("{}".utf8))
        XCTAssertEqual(written, LinkedWrite())
    }

    func testAToDoSavedBeforeTheHubOnlyTickStillLoads() throws {
        let task = try JSONDecoder().decode(JourneyTask.self, from: Data(#"{"id":"a","stage":"After purchase","title":"T","detail":"","required":true,"complete":true,"dueDate":"","notes":""}"#.utf8))
        XCTAssertNil(task.tickedInHub)
    }
}
