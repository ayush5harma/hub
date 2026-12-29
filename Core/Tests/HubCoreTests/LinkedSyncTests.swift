import XCTest
@testable import HubCore

/// Which way a difference between the plan and Apple's apps goes (LinkedSync.swift): one test a row.
/// Plain values and invented data; nothing here touches EventKit.
final class LinkedSyncTests: XCTestCase {
    private typealias Rules = LinkedSync
    private let week4 = LinkedItem(.checkpoint, "week4")
    private let todo = LinkedItem(.todo, "papers")
    private let fee = LinkedItem(.roadmap, "fee")
    private let walk = LinkedItem(.routine, "walk")
    private let today = "2031-03-05"

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2031-03-01", durationDays: 100,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement")],
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00"),
                         HealthMilestone(id: "week8", title: "Week 8", dayOffset: 55)])
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee", remind: true)])
        plan.financeWorkspace = finance
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "", dueDate: "2031-06-03")]
        return plan
    }

    private func seen(_ app: LinkedApp, _ item: LinkedItem, _ moment: String?, done: Bool? = nil, title: String? = nil,
                      writable: Bool = true, base: String? = nil) -> Rules.Observation {
        .init(key: LinkedKey(app, item), base: base,
              found: .init(link: "\(app.rawValue)-\(item.id)", moment: moment.flatMap(LinkedMoment.init(text:)),
                           done: done, title: title, writable: writable))
    }
    private func gone(_ app: LinkedApp, _ item: LinkedItem, base: String? = nil) -> Rules.Observation {
        .init(key: LinkedKey(app, item), base: base, found: nil)
    }
    private func pass(_ plan: PlanData, _ observed: [Rules.Observation], automatic: Bool = true) -> Rules.Result {
        Rules.reconcile(plan, observed: observed, today: today, automatic: automatic)
    }
    /// The plan after both sides agreed once, which records what they agreed on.
    private func synced(_ observed: [Rules.Observation]) -> PlanData {
        let result = pass(plan(), observed)
        XCTAssertTrue(result.writes.isEmpty)
        return result.plan
    }
    private func state(_ plan: PlanData, _ app: LinkedApp, _ item: LinkedItem) -> LinkedState? { plan.linkedState(app, item) }
    private func checkpoint(_ plan: PlanData, _ id: String = "week4") -> String? {
        plan.linkedMoment(LinkedItem(.checkpoint, id))?.text
    }

    // MARK: the three-way table

    func testTheThreeWayTable() {
        let same: (Int, Int) -> Bool = (==)
        XCTAssertEqual(Rules.verdict(plan: 1, outside: 1, synced: nil, matches: same), .record, "no value yet, and they agree")
        XCTAssertEqual(Rules.verdict(plan: 1, outside: 2, synced: nil, matches: same), .check, "no value yet: never guess")
        XCTAssertEqual(Rules.verdict(plan: 1, outside: 2, synced: 1, matches: same), .adopt, "changed outside")
        XCTAssertEqual(Rules.verdict(plan: 2, outside: 1, synced: 1, matches: same), .write, "changed in Hub")
        XCTAssertEqual(Rules.verdict(plan: 2, outside: 3, synced: 1, matches: same), .check, "both changed")
        XCTAssertEqual(Rules.verdict(plan: 2, outside: 2, synced: 1, matches: same), .record, "both changed alike")
        XCTAssertEqual(Rules.verdict(plan: 1, outside: 1, synced: 1, matches: same), .same)
    }

    // MARK: Apple to Hub

    func testAReminderMovedOutsideMovesThatCheckpointAndItsBlock() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00"), seen(.calendar, week4, "2031-03-28 07:00")])
        let result = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00"), seen(.calendar, week4, "2031-03-28 07:00")])
        XCTAssertEqual(checkpoint(result.plan), "2031-04-02 07:00")
        XCTAssertEqual(result.plan.healthWorkspace?.milestones[0].movedDate, "2031-04-02")
        XCTAssertEqual(result.plan.healthWorkspace?.startDate, "2031-03-01", "the sprint does not move")
        XCTAssertEqual(checkpoint(result.plan, "week8"), "2031-04-25 09:00", "nor does another checkpoint")
        XCTAssertEqual(state(result.plan, .reminders, week4)?.when, "2031-04-02 07:00")
        XCTAssertEqual(state(result.plan, .reminders, week4)?.change,
                       LinkedChange(on: today, from: "2031-03-28 07:00", to: "2031-04-02 07:00", previousTime: "07:00"))
        XCTAssertEqual(result.writes, [Rules.Write(key: LinkedKey(.calendar, week4), moment: LinkedMoment(text: "2031-04-02 07:00"))],
                       "the block follows, and the reminder is not written back")
    }

    func testMovedTwiceBeforeTheNoticeIsReadKeepsTheFirstDate() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00")])
        let once = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00")]).plan
        let twice = pass(once, [seen(.reminders, week4, "2031-04-03 07:00")]).plan
        XCTAssertEqual(state(twice, .reminders, week4)?.change?.from, "2031-03-28 07:00")
        XCTAssertEqual(state(twice, .reminders, week4)?.change?.to, "2031-04-03 07:00")
        XCTAssertNil(state(twice, .reminders, week4)?.change?.previousDate, "Undo goes back to the counted day")
        XCTAssertEqual(twice.linkedNotices().count, 1)
    }

    func testAnAllDayReminderMovedKeepsThePlansTime() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28")])
        let result = pass(agreed, [seen(.reminders, week4, "2031-04-01")])
        XCTAssertEqual(checkpoint(result.plan), "2031-04-01 07:00")
        XCTAssertTrue(result.writes.isEmpty)
    }

    func testARoadmapLineAndAToDoTakeAMovedDate() {
        let agreed = synced([seen(.reminders, fee, "2031-05-02 09:00"), seen(.reminders, todo, "2031-06-03")])
        let result = pass(agreed, [seen(.reminders, fee, "2031-05-09 10:00"), seen(.reminders, todo, "2031-06-10 18:00")])
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].date, "2031-05-09")
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].time, "10:00")
        XCTAssertEqual(result.plan.tasks[0].dueDate, "2031-06-10", "a to-do keeps a day, not a time")
        XCTAssertEqual(result.plan.linkedNotices().count, 2)
        XCTAssertTrue(result.writes.isEmpty)
    }

    func testAReminderAndABlockMovedToDifferentDaysChangeNothing() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00"), seen(.calendar, week4, "2031-03-28 07:00")])
        let result = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00"), seen(.calendar, week4, "2031-04-03 07:00")])
        XCTAssertEqual(checkpoint(result.plan), "2031-03-28 07:00")
        XCTAssertNotNil(state(result.plan, .reminders, week4)?.check)
        XCTAssertNotNil(state(result.plan, .calendar, week4)?.check)
        XCTAssertTrue(result.writes.isEmpty)
    }

    func testDoneInRemindersTicksItInHub() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00", done: false),
                             seen(.reminders, fee, "2031-05-02 09:00", done: false)])
        let result = pass(agreed, [seen(.reminders, week4, "2031-03-28 07:00", done: true),
                                   seen(.reminders, fee, "2031-05-02 09:00", done: true)])
        XCTAssertEqual(result.plan.healthWorkspace?.milestones[0].completed, true)
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].status, .done)
        XCTAssertTrue(result.writes.isEmpty)
        let unticked = pass(result.plan, [seen(.reminders, week4, "2031-03-28 07:00", done: false)])
        XCTAssertEqual(unticked.plan.healthWorkspace?.milestones[0].completed, false, "and unticked")
    }

    func testAToDoTakesItsRemindersTickEvenWithNothingRecorded() {
        let result = pass(plan(), [seen(.reminders, todo, "2031-06-03", done: true)])
        XCTAssertTrue(result.plan.tasks[0].complete, "Hub already shows the reminder's tick for a to-do")
        let checkpoint = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: true)])
        XCTAssertEqual(checkpoint.plan.healthWorkspace?.milestones[0].completed, false)
        XCTAssertNotNil(state(checkpoint.plan, .reminders, week4)?.check, "elsewhere it is not guessed")
    }

    func testARenamedToDoOrMoneyLineTakesTheNewTitle() {
        let agreed = synced([seen(.reminders, todo, "2031-06-03", title: "Collect papers"),
                             seen(.reminders, fee, "2031-05-02 09:00", title: "Pay the fee")])
        let result = pass(agreed, [seen(.reminders, todo, "2031-06-03", title: "Collect the deed"),
                                   seen(.reminders, fee, "2031-05-02 09:00", title: "Pay the society")])
        XCTAssertEqual(result.plan.tasks[0].title, "Collect the deed")
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].title, "Pay the society")
        XCTAssertEqual(result.plan.linkedNotices().map(\.isTitle), [true, true])
    }

    func testARenamedCheckpointOrRoutineIsOnlyPointedOut() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00", title: "Week 4"),
                             seen(.calendar, walk, "06:30", title: "Walk")])
        let result = pass(agreed, [seen(.reminders, week4, "2031-03-28 07:00", title: "Month one"),
                                   seen(.calendar, walk, "06:30", title: "Stroll")])
        XCTAssertEqual(result.plan.healthWorkspace?.milestones[0].title, "Week 4")
        XCTAssertEqual(result.plan.healthWorkspace?.habits[0].title, "Walk")
        XCTAssertNotNil(state(result.plan, .reminders, week4)?.check)
        XCTAssertNotNil(state(result.plan, .calendar, walk)?.check)
        XCTAssertTrue(result.writes.isEmpty, "and Hub's wording is not written back over it")
    }

    func testADeletedItemIsMarkedKeptAndNeverMadeAgain() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00"), seen(.reminders, todo, "2031-06-03")])
        var changed = agreed
        changed.tasks[0].dueDate = "2031-06-20"
        let result = pass(changed, [gone(.reminders, week4), gone(.reminders, todo)])
        XCTAssertEqual(state(result.plan, .reminders, week4)?.removed, today)
        XCTAssertEqual(state(result.plan, .reminders, todo)?.removed, today)
        XCTAssertEqual(result.plan.healthWorkspace?.milestones.count, 2)
        XCTAssertEqual(result.plan.tasks.count, 1)
        XCTAssertTrue(result.writes.isEmpty)
        let back = pass(result.plan, [seen(.reminders, week4, "2031-03-28 07:00")])
        XCTAssertNil(state(back.plan, .reminders, week4)?.removed, "found again")
    }

    func testAnItemNeverSeenIsNotCalledDeleted() {
        let result = pass(plan(), [gone(.reminders, week4)])
        XCTAssertNil(state(result.plan, .reminders, week4))
    }

    func testAnItemLeftBehindByANewSprintIsNotCalledDeleted() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00", base: "c1|2031-03-01")])
        let result = pass(agreed, [gone(.reminders, week4, base: "c2|2031-04-01")])
        XCTAssertNil(state(result.plan, .reminders, week4))
    }

    func testARoutinesNewTimeIsTaken() {
        let agreed = synced([seen(.calendar, walk, "06:30", base: "c1")])
        let result = pass(agreed, [seen(.calendar, walk, "07:15", base: "c1")])
        XCTAssertEqual(result.plan.healthWorkspace?.habits[0].time, "07:15")
        XCTAssertEqual(state(result.plan, .calendar, walk)?.change?.previousTime, "06:30")
        XCTAssertTrue(result.writes.isEmpty)
    }

    func testARoutineAtTwoTimesIsPointedOut() {
        let agreed = synced([seen(.calendar, walk, "06:30", base: "c1")])
        var mixed = seen(.calendar, walk, nil, base: "c1")
        mixed.found?.mixed = "06:30 until 8 Mar, then 07:15"
        let result = pass(agreed, [mixed])
        XCTAssertEqual(result.plan.healthWorkspace?.habits[0].time, "06:30")
        XCTAssertTrue(state(result.plan, .calendar, walk)?.check?.contains("07:15") == true)
    }

    // MARK: Hub to Apple

    func testAChangeInHubIsWrittenAtOnce() {
        var changed = synced([seen(.reminders, week4, "2031-03-28 07:00", done: false),
                              seen(.calendar, week4, "2031-03-28 07:00"),
                              seen(.reminders, todo, "2031-06-03", done: false, title: "Collect papers")])
        changed.healthWorkspace?.milestones[0].dayOffset = 30
        changed.tasks[0].title = "Collect the deed"
        changed.tasks[0].complete = true
        let observed = [seen(.reminders, week4, "2031-03-28 07:00", done: false),
                        seen(.calendar, week4, "2031-03-28 07:00"),
                        seen(.reminders, todo, "2031-06-03", done: false, title: "Collect papers")]
        let result = pass(changed, observed)
        XCTAssertEqual(result.writes, [
            .init(key: LinkedKey(.reminders, week4), moment: LinkedMoment(text: "2031-03-31 07:00")),
            .init(key: LinkedKey(.calendar, week4), moment: LinkedMoment(text: "2031-03-31 07:00")),
            .init(key: LinkedKey(.reminders, todo), done: true, title: "Collect the deed")])
        XCTAssertEqual(state(result.plan, .reminders, week4)?.when, "2031-03-28 07:00", "not agreed until written")
        let written = Rules.wrote(result.plan, result.writes, today: today)
        XCTAssertEqual(state(written, .reminders, week4)?.when, "2031-03-31 07:00")
        XCTAssertEqual(state(written, .reminders, todo)?.done, true)
        XCTAssertEqual(written.hubConnections?.sync?.firstWrite, today)
    }

    func testAChangeOnBothSidesIsWrittenNowhere() {
        var changed = synced([seen(.reminders, fee, "2031-05-02 09:00", title: "Pay the fee")])
        changed.financeWorkspace?.roadmap?.events[0].date = "2031-05-05"
        changed.financeWorkspace?.roadmap?.events[0].title = "Fee"
        let result = pass(changed, [seen(.reminders, fee, "2031-05-08 09:00", title: "Society fee")])
        XCTAssertTrue(result.writes.isEmpty)
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].date, "2031-05-05")
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].title, "Fee")
        XCTAssertNotNil(state(result.plan, .reminders, fee)?.check)
        let settled = pass(result.plan, [seen(.reminders, fee, "2031-05-05 09:00", title: "Fee")])
        XCTAssertNil(state(settled.plan, .reminders, fee)?.check, "made to match, the check is gone")
    }

    func testWithNothingRecordedADifferenceIsOnlyPointedOut() {
        let result = pass(plan(), [seen(.reminders, fee, "2031-05-08 09:00")])
        XCTAssertNotNil(state(result.plan, .reminders, fee)?.check)
        XCTAssertNil(state(result.plan, .reminders, fee)?.when)
        XCTAssertTrue(result.writes.isEmpty)
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].date, "2031-05-02")
    }

    func testAMovedSprintStartWaitsForApply() {
        var changed = synced([seen(.reminders, week4, "2031-03-28 07:00", base: "c1|2031-03-01")])
        changed.healthWorkspace?.startDate = "2031-03-03"
        let result = pass(changed, [seen(.reminders, week4, "2031-03-28 07:00", base: "c1|2031-03-03")])
        XCTAssertTrue(result.writes.isEmpty)
        XCTAssertNil(state(result.plan, .reminders, week4)?.check)
        let applied = pass(result.plan, [seen(.reminders, week4, "2031-03-30 07:00", base: "c1|2031-03-03")])
        XCTAssertEqual(state(applied.plan, .reminders, week4)?.base, "c1|2031-03-03", "after Apply they agree again")
    }

    func testARoutineAndABlockThatMayNotBeWrittenWait() {
        var changed = synced([seen(.calendar, walk, "06:30", base: "c1"), seen(.calendar, week4, "2031-03-28 07:00")])
        changed.healthWorkspace?.habits[0].time = "07:00"
        changed.healthWorkspace?.milestones[0].time = "08:00"
        let result = pass(changed, [seen(.calendar, walk, "06:30", base: "c1"),
                                    seen(.calendar, week4, "2031-03-28 07:00", writable: false)])
        XCTAssertTrue(result.writes.isEmpty, "a series is replaced, never edited, and that waits for Apply")
    }

    func testUndoHoldsTheOldDateUntilHubChangesItAgain() {
        let agreed = synced([seen(.reminders, week4, "2031-03-28 07:00")])
        var adopted = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00")]).plan
        adopted.undoLinkedChanges()
        let observed = [seen(.reminders, week4, "2031-04-02 07:00")]
        let after = pass(adopted, observed)
        XCTAssertTrue(after.writes.isEmpty, "Undo does not write")
        XCTAssertEqual(checkpoint(after.plan), "2031-03-28 07:00", "nor is the date taken in again")
        var again = after.plan
        again.healthWorkspace?.milestones[0].time = "08:00"
        XCTAssertEqual(pass(again, observed).writes.count, 1, "a change made in Hub afterwards is written")
    }

    func testSwitchedOffItOnlyRemembersWhatAgrees() {
        let first = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00")], automatic: false)
        XCTAssertEqual(state(first.plan, .reminders, week4)?.when, "2031-03-28 07:00")
        let moved = pass(first.plan, [seen(.reminders, week4, "2031-04-02 07:00")], automatic: false)
        XCTAssertEqual(checkpoint(moved.plan), "2031-03-28 07:00")
        var changed = first.plan
        changed.healthWorkspace?.milestones[0].time = "08:00"
        XCTAssertTrue(pass(changed, [seen(.reminders, week4, "2031-03-28 07:00")], automatic: false).writes.isEmpty)
    }

    func testStateForADeletedPlanItemGoes() {
        var agreed = synced([seen(.reminders, todo, "2031-06-03")])
        agreed.tasks = []
        XCTAssertNil(state(pass(agreed, []).plan, .reminders, todo))
    }

    func testAMoneyLinesAmountIsNotPartOfItsTitle() {
        XCTAssertEqual(Rules.ownTitle("Pay the fee · ₹1,000", suffix: " · ₹1,000"), "Pay the fee")
        XCTAssertEqual(Rules.ownTitle("Pay the society", suffix: " · ₹1,000"), "Pay the society")
        XCTAssertEqual(Rules.ownTitle(" · ₹1,000", suffix: " · ₹1,000"), "· ₹1,000")
    }
}
