import XCTest
@testable import HubCore

/// Sequences a review of the sync found going wrong (29 Dec 2026), one test each. Invented data.
final class LinkedSyncReviewTests: XCTestCase {
    private let week4 = LinkedItem(.checkpoint, "week4")
    private let walk = LinkedItem(.routine, "walk")
    private let todo = LinkedItem(.todo, "papers")
    private let today = "2031-03-05"

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2031-03-01", durationDays: 100,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement", weekdays: [2])],
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00")])
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "", dueDate: "2031-06-03",
                                  reminderID: "EXT-9")]
        return plan
    }
    /// The plan once the week 4 reminder was seen, in a list called "list".
    private var agreedPlan: PlanData {
        var result = plan()
        var connections = HubConnections()
        connections.sync = AppleSync(items: ["reminder/checkpoint/week4": LinkedState(link: "R", place: "list")])
        result.hubConnections = connections
        return result
    }
    private func seen(_ app: LinkedApp, _ item: LinkedItem, _ moment: String?, link: String? = nil, done: Bool? = nil,
                      title: String? = nil, base: String? = nil) -> LinkedSync.Observation {
        .init(key: LinkedKey(app, item), base: base,
              found: .init(link: link ?? "\(app.rawValue)-\(item.id)", moment: moment.flatMap(LinkedMoment.init(text:)),
                           done: done, title: title))
    }
    private func pass(_ plan: PlanData, _ observed: [LinkedSync.Observation]) -> LinkedSync.Result {
        LinkedSync.reconcile(plan, observed: observed, today: today, mode: .on)
    }

    // A money line's amount is not the person's words.

    func testAnAmountChangedInHubDoesNotBecomeATitle() {
        XCTAssertEqual(LinkedSync.ownTitle("Pay the fee · ₹10,000", suffix: " · ₹12,000", own: "Pay the fee"), "Pay the fee")
        XCTAssertEqual(LinkedSync.ownTitle("Pay the fee · ₹10,000", suffix: nil, own: "Pay the fee"), "Pay the fee")
        XCTAssertEqual(LinkedSync.ownTitle("Pay the dues · ₹10,000", suffix: " · ₹12,000", own: "Pay the fee"), "Pay the dues")
        XCTAssertEqual(LinkedSync.ownTitle("Save · ₹500", suffix: nil, own: "Save · ₹500"), "Save · ₹500")
    }

    // Absent from what was read is not the same as deleted.

    func testOnlyWhatIsAbsentTwiceAndNowhereElseIsGone() {
        let gone = LinkedSync.Observation(key: LinkedKey(.reminders, week4), found: nil)
        let here = seen(.calendar, week4, "2031-03-28 07:00")
        func look(_ observed: [LinkedSync.Observation], stillThere: Bool = false, suspected: [LinkedKey: Date], at: Double)
            -> (observed: [LinkedSync.Observation], suspected: [LinkedKey: Date]) {
            LinkedSync.confirmGone(observed, plan: agreedPlan, places: ["list"], held: ["list": 3], stillThere: { _ in stillThere },
                                   suspected: suspected, now: Date(timeIntervalSinceReferenceDate: at))
        }
        let first = look([gone, here], suspected: [:], at: 0)
        XCTAssertEqual(first.observed, [here], "once is not enough")
        XCTAssertEqual(Array(first.suspected.keys), [LinkedKey(.reminders, week4)])
        let second = look([gone, here], suspected: first.suspected, at: 31)
        XCTAssertEqual(second.observed, [gone, here])
        let elsewhere = look([gone], stillThere: true, suspected: first.suspected, at: 31)
        XCTAssertEqual(elsewhere.observed.map(\.presence), [.elsewhere], "moved to another list is not deleted")
        XCTAssertEqual(elsewhere.suspected, [:])
    }

    func testARoutineIsNotRemovedWhenItHasNoDayLeft() {
        // Mondays only, in a sprint ending on Wednesday 12 March: on Tuesday 11 March nothing is left to come.
        var short = plan()
        short.healthWorkspace?.durationDays = 12
        let past = LinkedSync.Record(id: "s", url: HubLink.health("routine", "walk", cycle: "c1").absoluteString,
                                     moment: LinkedMoment(text: "2031-03-10 06:30"), started: true)
        let none = LinkedSync.observe(short, reminders: nil, events: [past], today: "2031-03-11") { "\($0)" }
        XCTAssertNil(none.first { $0.key == LinkedKey(.calendar, walk) })
        let more = LinkedSync.observe(plan(), reminders: nil, events: [past], today: "2031-03-11") { "\($0)" }
        XCTAssertNotNil(more.first { $0.key == LinkedKey(.calendar, walk) }, "with Mondays still ahead it is missed")
    }

    func testARoutineSwitchedOffOrLeftByANewSprintIsForgotten() {
        let agreed = pass(plan(), [seen(.calendar, walk, "06:30", link: "c1", base: "c1")]).plan
        var agreedTime = agreed
        agreedTime.hubConnections?.sync?.items?["calendar/routine/walk"]?.when = "06:30"
        var off = agreedTime
        off.healthWorkspace?.habits[0].enabled = false
        XCTAssertNil(pass(off, []).plan.linkedState(.calendar, walk))
        var restarted = agreedTime
        restarted.healthWorkspace?.cycleID = "c2"
        restarted.hubConnections?.sync?.items?["calendar/routine/walk"]?.base = nil
        let result = pass(restarted, [.init(key: LinkedKey(.calendar, walk), base: "c2", found: nil)])
        XCTAssertNil(result.plan.linkedState(.calendar, walk), "the old sprint's series is not the new one's removed")
    }

    func testWhatHubRemovesItselfIsNotAskedAboutAgain() {
        XCTAssertEqual(LinkedSync.key(removed: HubLink.health("routine", "walk", cycle: "c1"), in: .calendar),
                       LinkedKey(.calendar, walk))
        XCTAssertEqual(LinkedSync.key(removed: HubLink.health("milestone", "week4", cycle: "c1"), in: .reminders),
                       LinkedKey(.reminders, week4))
        XCTAssertNil(LinkedSync.key(removed: URL(string: "https://example.com"), in: .calendar))
    }

    // Check must not outlive what caused it, nor block a restart.

    func testACheckGoesWhenTheItemIsNoLongerSeen() {
        var checked = pass(plan(), [seen(.reminders, week4, "2031-04-09 07:00", base: "c1|2031-03-01")]).plan
        XCTAssertNotNil(checked.linkedState(.reminders, week4)?.check)
        checked = pass(checked, []).plan
        XCTAssertNil(checked.linkedState(.reminders, week4)?.check)
    }

    func testARestartMadeBeforeTheFirstPassWaitsForTheBatchNotACheck() throws {
        var restarted = plan()
        restarted.healthWorkspace = try HealthEngine.restart(restarted.healthWorkspace!, startDate: "2031-03-11")
        let cycle = restarted.healthWorkspace!.cycleID!
        // The block still on the earlier sprint's day.
        let result = pass(restarted, [seen(.calendar, week4, "2031-03-28 07:00", base: "\(cycle)|2031-03-11")])
        XCTAssertNil(result.plan.linkedState(.calendar, week4)?.check)
        XCTAssertTrue(result.writes.isEmpty, "the preview's batch moves it")
        XCTAssertEqual(result.plan.linkedMoment(week4)?.day, "2031-04-07")
    }

    // A tick is not rewritten across a restart.

    func testAFinishedReminderIsNotUntickedByANewSprint() throws {
        var agreed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false, base: "c1|2031-03-01")]).plan
        agreed.hubConnections?.sync?.items?["reminder/checkpoint/week4"]?.done = true
        agreed.healthWorkspace = try HealthEngine.restart(agreed.healthWorkspace!, startDate: "2031-03-11")
        let cycle = agreed.healthWorkspace!.cycleID!
        let result = pass(agreed, [seen(.reminders, week4, "2031-03-28 07:00", done: true, base: "\(cycle)|2031-03-11")])
        XCTAssertTrue(result.writes.isEmpty)
    }

    // Undo holds a date and a title apart.

    func testRenamingAfterUndoDoesNotSendTheUndoneDate() {
        var agreed = pass(plan(), [seen(.reminders, todo, "2031-06-03", title: "Collect papers")]).plan
        agreed = pass(agreed, [seen(.reminders, todo, "2031-06-09", title: "Collect papers")]).plan
        agreed.undoLinkedChanges()
        agreed.tasks[0].title = "Collect the papers"
        let result = pass(agreed, [seen(.reminders, todo, "2031-06-09", title: "Collect papers")])
        XCTAssertEqual(result.writes, [LinkedSync.Write(key: LinkedKey(.reminders, todo), title: "Collect the papers")])
    }

    func testUndoLeavesADateChosenSince() {
        var agreed = pass(plan(), [seen(.reminders, todo, "2031-06-03")]).plan
        agreed = pass(agreed, [seen(.reminders, todo, "2031-06-09")]).plan
        agreed.tasks[0].dueDate = "2031-06-20"
        agreed.undoLinkedChanges()
        XCTAssertEqual(agreed.tasks[0].dueDate, "2031-06-20")
        XCTAssertTrue(agreed.linkedNotices().isEmpty)
    }

    func testARoutineWhoseAgreedTimeIsNotThePlansIsReplaced() {
        var agreed = pass(plan(), [seen(.calendar, walk, "06:30", link: "c1", base: "c1")]).plan
        XCTAssertEqual(LinkedSync.routinesToReplace(agreed), [])
        agreed.hubConnections?.sync?.items?["calendar/routine/walk"]?.when = "07:15"
        XCTAssertEqual(LinkedSync.routinesToReplace(agreed), ["walk"], "after Undo, or a time set back in Hub")
    }

    // A new sprint and a moved day.

    func testARestartDropsMovedDaysThatAreFinishedOrPast() throws {
        var workspace = plan().healthWorkspace!
        workspace.milestones = [
            HealthMilestone(id: "done", title: "Done", dayOffset: 7, completed: true, movedDate: "2031-05-01"),
            HealthMilestone(id: "past", title: "Past", dayOffset: 7, movedDate: "2031-03-02"),
            HealthMilestone(id: "ahead", title: "Ahead", dayOffset: 7, movedDate: "2031-05-01")]
        let next = try HealthEngine.restart(workspace, startDate: "2031-03-11")
        XCTAssertEqual(next.milestones.map(\.movedDate), [nil, nil, "2031-05-01"])
    }

    // An editor open while a change arrived saves only what was edited in it.

    func testSavingAnEditorKeepsWhatArrivedWhileItWasOpen() {
        let opened = plan().healthWorkspace!.milestones[0]
        var current = opened
        current.movedDate = "2031-04-02"; current.time = "08:00"
        var edited = opened
        edited.detail = "Bring the sheet"
        let merged = LinkedSync.merged(edited, opened: opened, current: current)
        XCTAssertEqual(merged.movedDate, "2031-04-02")
        XCTAssertEqual(merged.time, "08:00")
        XCTAssertEqual(merged.detail, "Bring the sheet")
        edited.time = "09:30"
        XCTAssertEqual(LinkedSync.merged(edited, opened: opened, current: current).time, "09:30", "what was typed wins")

        let walk = HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement")
        var taken = walk
        taken.time = "07:15"
        var noted = walk
        noted.detail = "Along the lake"
        XCTAssertEqual(LinkedSync.merged(noted, opened: walk, current: taken).time, "07:15")

        let line = RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee")
        var arrived = line
        arrived.date = "2031-05-09"; arrived.title = "Pay the dues"; arrived.status = .done
        var typed = line
        typed.note = "By transfer"
        let saved = LinkedSync.merged(typed, opened: line, current: arrived)
        XCTAssertEqual([saved.date, saved.title, saved.note], ["2031-05-09", "Pay the dues", "By transfer"])
        XCTAssertEqual(saved.status, .done)
    }

    func testJoinersInIndicTextAndEmojiAreKept() {
        let title = "क्\u{200D}ष 👩\u{200D}👩\u{200D}👧"
        XCTAssertEqual(AppleSync.cleanTitle(title), title)
        XCTAssertEqual(AppleSync.cleanTitle("Pay\u{202E} now\u{200B}"), "Pay now")
    }

    func testGivingACountedCheckpointAFixedDateIsWritten() {
        var agreed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", base: "c1|2031-03-01")]).plan
        agreed.healthWorkspace?.milestones[0].fixedDate = "2031-04-01"
        let result = pass(agreed, [seen(.reminders, week4, "2031-03-28 07:00")])
        XCTAssertEqual(result.writes.map(\.moment), [LinkedMoment(text: "2031-04-01 07:00")])
    }
}
