import Foundation
import Testing
@testable import HubCore

/// What Hub keeps about the reminders and events it has linked, and what a date, tick or title taken in from
/// Apple's apps does to the plan. Invented data.
@Suite struct AppleSyncTests {
    private func plan() throws -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(startDate: "2031-03-01", durationDays: 100,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement")],
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00"),
                         HealthMilestone(id: "week8", title: "Week 8", dayOffset: 55),
                         HealthMilestone(id: "scan", title: "Scan", fixedDate: "2031-04-10")])
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee", amount: 1_000, remind: true)])
        plan.financeWorkspace = finance
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "", dueDate: "2031-06-03")]
        return plan
    }
    private let week4 = LinkedItem(.checkpoint, "week4")
    private func day(_ plan: PlanData, _ id: String) -> String? {
        let workspace = plan.healthWorkspace!
        return HealthEngine.scheduledDate(for: workspace.milestones.first { $0.id == id }!, in: workspace)
    }

    @Test func aPlanSavedBeforeTheseFieldsStillLoads() throws {
        let connections = try JSONDecoder().decode(HubConnections.self, from: Data(#"{"reminderListID":"L"}"#.utf8))
        #expect(connections.sync == nil)
        let milestone = try JSONDecoder().decode(HealthMilestone.self, from: Data(
            #"{"id":"m","title":"M","dayOffset":3,"time":"","detail":"","completed":false,"requiresClinicalConfirmation":false}"#.utf8))
        #expect(milestone.movedDate == nil)
        #expect(AppleSync().isAutomatic, "no switch saved reads as on")
    }

    @Test func theStateSurvivesSavingThePlan() throws {
        var connections = HubConnections()
        var sync = AppleSync()
        sync.automatic = false
        sync.items = ["reminder/todo/papers": LinkedState(link: "R1", when: "2031-06-03", done: false, title: "Collect papers",
                                                          change: LinkedChange(on: "2031-06-01", from: "2031-06-02", to: "2031-06-03"))]
        connections.sync = sync
        let read = try JSONDecoder().decode(HubConnections.self, from: JSONEncoder().encode(connections))
        #expect(read.sync == sync)
    }

    @Test func aKeyNamesTheAppTheKindAndTheItem() {
        let key = LinkedKey(.reminders, .checkpoint, "a/b")
        #expect(key.raw == "reminder/checkpoint/a/b")
        #expect(LinkedKey(raw: key.raw) == key)
        #expect(LinkedKey(raw: "reminder/nothing/x") == nil)
        #expect(LinkedKey(raw: "reminder") == nil)
    }

    @Test func momentsMatchByDayWhenOneSideHasNoTime() {
        let timed = LinkedMoment(day: "2031-03-28", time: "07:00")
        #expect(timed.text == "2031-03-28 07:00")
        #expect(LinkedMoment(text: timed.text) == timed)
        #expect(LinkedMoment(text: "06:30") == LinkedMoment(day: "", time: "06:30"))
        #expect(LinkedMoment(text: "2031-03-28") == LinkedMoment(day: "2031-03-28", time: nil))
        #expect(LinkedMoment(text: "soon") == nil)
        #expect(timed.matches(LinkedMoment(day: "2031-03-28", time: nil)))
        #expect(!timed.matches(LinkedMoment(day: "2031-03-28", time: "08:00")))
        #expect(!timed.matches(LinkedMoment(day: "2031-03-29", time: nil)))
    }

    @Test func thePlanSaysWhatHubWrites() throws {
        let plan = try plan()
        #expect(plan.linkedMoment(week4) == LinkedMoment(day: "2031-03-28", time: "07:00"))
        #expect(plan.linkedMoment(LinkedItem(.checkpoint, "week8"))?.time == "09:00", "a checkpoint with no time is written at 9")
        #expect(plan.linkedMoment(LinkedItem(.routine, "walk")) == LinkedMoment(day: "", time: "06:30"))
        #expect(plan.linkedMoment(LinkedItem(.roadmap, "fee")) == LinkedMoment(day: "2031-05-02", time: "09:00"))
        #expect(plan.linkedMoment(LinkedItem(.todo, "papers")) == LinkedMoment(day: "2031-06-03", time: nil))
        #expect(plan.linkedMoment(LinkedItem(.todo, "gone")) == nil)
        #expect(plan.linkedDone(week4) == false)
        #expect(plan.linkedDone(LinkedItem(.routine, "walk")) == nil, "a routine has no tick")
        #expect(plan.linkedTitle(LinkedItem(.roadmap, "fee")) == "Pay the fee")
    }

    @Test func aMovedCheckpointKeepsItsOwnDayAndMovesNothingElse() throws {
        var plan = try plan()
        plan.setLinkedMoment(LinkedMoment(day: "2031-04-02", time: "07:00"), week4)
        #expect(day(plan, "week4") == "2031-04-02")
        #expect(plan.healthWorkspace?.milestones[0].movedDate == "2031-04-02")
        #expect(plan.healthWorkspace?.milestones[0].dayOffset == 27)
        #expect(plan.healthWorkspace?.startDate == "2031-03-01")
        #expect(day(plan, "week8") == "2031-04-25")
        plan.setLinkedMoment(LinkedMoment(day: "2031-03-28", time: "07:00"), week4)
        #expect(plan.healthWorkspace?.milestones[0].movedDate == nil, "back on the counted day, it follows the start again")
        plan.setLinkedMoment(LinkedMoment(day: "2031-04-11", time: "09:00"), LinkedItem(.checkpoint, "scan"))
        #expect(plan.healthWorkspace?.milestones[2].fixedDate == "2031-04-11")
        #expect(plan.healthWorkspace?.milestones[2].movedDate == nil)
        #expect(plan.healthWorkspace?.milestones[2].time == "", "the time Hub assumed is not written down")
    }

    @Test func movingTheSprintStartKeepsAMovedDayAndMovesTheRest() throws {
        var plan = try plan()
        plan.setLinkedMoment(LinkedMoment(day: "2031-04-02", time: "07:00"), week4)
        for start in [try HealthEngine.restart(plan.healthWorkspace!, startDate: "2031-03-11"),
                      try HealthEngine.correctingStart(plan.healthWorkspace!, startDate: "2031-03-11")] {
            #expect(HealthEngine.scheduledDate(for: start.milestones[0], in: start) == "2031-04-02")
            #expect(HealthEngine.scheduledDate(for: start.milestones[1], in: start) == "2031-05-05")
            #expect(HealthEngine.movedByHand(start).map(\.id) == ["week4"])
        }
    }

    @Test func choosingADayInHubReplacesTheMovedOne() throws {
        var plan = try plan()
        plan.setLinkedMoment(LinkedMoment(day: "2031-04-02", time: "07:00"), week4)
        let workspace = plan.healthWorkspace!
        var renamed = workspace.milestones[0]
        renamed.title = "Month one"
        #expect(try workspace.savingMilestone(renamed).milestones[0].movedDate == "2031-04-02")
        var later = workspace.milestones[0]
        later.dayOffset = 30
        #expect(try workspace.savingMilestone(later).milestones[0].movedDate == nil)
        var withID = workspace
        withID.milestones[0].reminderID = "R1"
        let moved = HealthEngine.movingMilestone(linkedTo: "R1", .reminder, to: "2031-04-05", time: nil, in: withID)
        #expect(moved?.workspace.milestones[0].movedDate == nil)
        var broken = workspace
        broken.milestones[0].movedDate = "2031-02-30"
        #expect(throws: (any Error).self) { try HealthEngine.validate(broken) }
    }

    @Test func undoPutsBackThePlanAndHoldsItFromBeingWritten() throws {
        var plan = try plan()
        var sync = AppleSync()
        let todo = LinkedItem(.todo, "papers"), fee = LinkedItem(.roadmap, "fee")
        for (item, to) in [(week4, LinkedMoment(day: "2031-04-02", time: "08:00")),
                           (todo, LinkedMoment(day: "2031-06-09", time: nil)),
                           (fee, LinkedMoment(day: "2031-05-04", time: "09:00"))] {
            let from = plan.linkedMoment(item)!, previous = plan.linkedRaw(item)
            plan.setLinkedMoment(to, item)
            sync.items = sync.items ?? [:]
            sync.items?[LinkedKey(.reminders, item).raw] = LinkedState(link: "R", when: to.text,
                change: LinkedChange(on: "2031-03-02", from: from.text, to: to.text, previousDate: previous.date, previousTime: previous.time))
        }
        // The block of the checkpoint was written to follow, so it must be held too.
        sync.items?[LinkedKey(.calendar, week4).raw] = LinkedState(link: "E", when: "2031-04-02 08:00")
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        #expect(plan.linkedNotices().count == 3)

        plan.undoLinkedChanges()
        #expect(day(plan, "week4") == "2031-03-28")
        #expect(plan.healthWorkspace?.milestones[0].movedDate == nil)
        #expect(plan.healthWorkspace?.milestones[0].time == "07:00")
        #expect(plan.tasks[0].dueDate == "2031-06-03")
        #expect(plan.financeWorkspace?.roadmap?.events[0].date == "2031-05-02")
        #expect(plan.financeWorkspace?.roadmap?.events[0].time == nil)
        #expect(plan.linkedNotices().isEmpty)
        let items = try #require(plan.hubConnections?.sync?.items)
        #expect(items["reminder/checkpoint/week4"]?.when == "2031-04-02 08:00", "what Reminders holds is still what was last seen")
        // Only the date was taken back, so only the date is held: a tick or a name changed later still goes out.
        let dateOnly = "2031-03-28 07:00|\u{1}|\u{1}"
        #expect(items["calendar/checkpoint/week4"]?.held == dateOnly)
        #expect(items["reminder/checkpoint/week4"]?.held == dateOnly)
    }

    @Test func aDismissedNoticeKeepsTheItemsOwnLine() throws {
        var plan = try plan()
        var sync = AppleSync()
        sync.items = ["reminder/checkpoint/week4": LinkedState(change: LinkedChange(on: "2031-03-02", from: "2031-03-27 07:00", to: "2031-03-28 07:00"))]
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        plan.markLinkedNoticesSeen()
        #expect(plan.linkedNotices().isEmpty)
        #expect(plan.linkedState(.reminders, week4)?.change?.seen == true)
        #expect(plan.linkedDateNote(week4)?.app == .reminders)
        plan.setLinkedMoment(LinkedMoment(day: "2031-04-02", time: "07:00"), week4)
        #expect(plan.linkedDateNote(week4) == nil, "Hub's own later date is not Reminders' doing")
    }

    @Test func aTitleFromOutsideIsCleaned() {
        #expect(AppleSync.cleanTitle("  Pay\u{200B} the\nfee \u{202E}") == "Pay the fee")
        #expect(AppleSync.cleanTitle(" \u{200B} ") == nil)
        #expect(AppleSync.cleanTitle(String(repeating: "a", count: 500))?.count == 200)
    }
}
