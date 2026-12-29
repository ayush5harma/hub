import Foundation
import Testing
@testable import HubCore

/// Which reminder or event belongs to which item of the plan: by Hub's link or a saved identifier, never by
/// title or notes. Invented data.
@Suite struct LinkedRecordsTests {
    private typealias Record = LinkedSync.Record
    private let today = "2031-03-05"
    private let week4 = LinkedItem(.checkpoint, "week4")
    private let link = "hub://health/milestone/week4/c1"
    private let blockLink = "hub://health/milestone/week4"

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2031-03-01", durationDays: 100,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement")],
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00")])
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee",
                                                               amount: 1_000, remind: true)])
        plan.financeWorkspace = finance
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "",
                                  dueDate: "2031-06-03", reminderID: "EXT-9")]
        return plan
    }
    private func record(_ id: String, _ url: String = "", _ moment: String = "2031-03-28 07:00", title: String = "Week 4",
                        done: Bool? = false, external: String = "", repeats: Bool = false, detached: Bool = false,
                        started: Bool = false, doneByHub: Bool = false) -> Record {
        Record(id: id, externalID: external, url: url, title: title, moment: LinkedMoment(text: moment), done: done,
               doneByHub: doneByHub, repeats: repeats, detached: detached, started: started)
    }
    private func observe(_ plan: PlanData, reminders: [Record]? = [], events: [Record]? = []) -> [LinkedSync.Observation] {
        LinkedSync.observe(plan, reminders: reminders, events: events, today: today) { "₹\(Int($0))" }
    }
    private func found(_ observations: [LinkedSync.Observation], _ app: LinkedApp, _ item: LinkedItem) -> LinkedSync.Observation.Found?? {
        observations.first { $0.key == LinkedKey(app, item) }.map(\.found)
    }

    @Test func aCheckpointReminderIsKnownByItsLinkOrTheSavedIdentifierNeverByTitle() {
        let marked = observe(plan(), reminders: [record("R1", link, external: "E1")])
        #expect(found(marked, .reminders, week4)??.link == "E1")
        #expect(marked.first { $0.key == LinkedKey(.reminders, week4) }?.base == "c1|2031-03-01")
        var saved = plan()
        saved.healthWorkspace?.milestones[0].reminderID = "R2"
        #expect(found(observe(saved, reminders: [record("R2")]), .reminders, week4)??.link == "R2")
        #expect(found(observe(plan(), reminders: [record("R3")]), .reminders, week4)??.link == nil,
                "a reminder with the same title and no link is not Hub's")
    }

    @Test func whatIsNotCertainIsLeftAlone() {
        var saved = plan()
        saved.healthWorkspace?.milestones[0].reminderID = "R1"
        let earlier = observe(saved, reminders: [record("R1", "hub://health/milestone/week4/c0")])
        #expect(found(earlier, .reminders, week4) == nil, "an earlier sprint's reminder is neither this one nor gone")
        #expect(found(observe(plan(), reminders: [record("A", link), record("B", link)]), .reminders, week4) == nil)
        #expect(found(observe(plan(), reminders: [record("A", link, repeats: true)]), .reminders, week4)??.repeats == true,
                "seen, so that it can be said, and never acted on")
        #expect(found(observe(plan(), events: [record("V", blockLink, detached: true)]), .calendar, week4)??.repeats == true)
    }

    @Test func nothingFoundIsSaidSoAndWithoutAccessNothingIsSaid() {
        let gone = observe(plan())
        #expect(found(gone, .reminders, week4) == .some(nil))
        #expect(found(gone, .calendar, week4) == .some(nil))
        let blind = observe(plan(), reminders: nil, events: nil)
        #expect(blind.isEmpty)
        var done = plan()
        done.healthWorkspace?.milestones[0].completed = true
        #expect(found(observe(done), .reminders, week4) == nil, "a finished one cleared away is not missed")
    }

    @Test func aBlockIsKnownByItsIdentifierAndAPastOneIsNotWritten() {
        var saved = plan()
        saved.healthWorkspace?.milestones[0].calendarEventID = "V1"
        let title = "Health checkpoint · Week 4"
        let seen = observe(saved, events: [record("V1", blockLink, title: title, done: nil, started: true),
                                           record("V0", blockLink, "2031-02-01 07:00", title: title, done: nil, started: true)])
        #expect(found(seen, .calendar, week4)??.link == "V1")
        #expect(found(seen, .calendar, week4)??.title == "Week 4", "without the words Hub puts around it")
        #expect(found(seen, .calendar, week4)??.writable == false)
        let unlinked = observe(plan(), events: [record("V0", blockLink, started: true), record("V2", blockLink)])
        #expect(found(unlinked, .calendar, week4)??.link == "V2", "an earlier sprint's passed block is not this one")
    }

    @Test func aCheckpointThatNeedsAClinicianIsNotWritten() {
        var clinical = plan()
        clinical.healthWorkspace?.milestones[0].requiresClinicalConfirmation = true
        #expect(found(observe(clinical, reminders: [record("R", link)]), .reminders, week4)??.writable == false)
    }

    @Test func aRoutinesTimeIsReadFromItsComingDays() {
        let routine = "hub://health/routine/walk/c1", walk = LinkedItem(.routine, "walk")
        func day(_ n: Int, _ time: String, detached: Bool = false, started: Bool = false) -> Record {
            record("S\(n)", routine, "2031-03-\(String(format: "%02d", n)) \(time)", title: "Health · Walk", done: nil,
                   repeats: !detached, detached: detached, started: started)
        }
        let moved = observe(plan(), events: [day(4, "06:30", started: true), day(6, "07:15"), day(7, "07:15"),
                                             day(8, "09:00", detached: true)])
        #expect(found(moved, .calendar, walk)??.moment == LinkedMoment(text: "07:15"))
        #expect(found(moved, .calendar, walk)??.title == "Walk")
        #expect(found(moved, .calendar, walk)??.link == "c1")
        let split = observe(plan(), events: [day(6, "06:30"), day(7, "06:30"), day(8, "07:15")])
        #expect(found(split, .calendar, walk)??.moment == nil)
        #expect(found(split, .calendar, walk)??.mixed == "06:30 until \(LinkedSync.words(day: "2031-03-07")), then 07:15")
        #expect(found(observe(plan()), .calendar, walk) == .some(nil))
        #expect(found(observe(plan(), events: [day(4, "06:30", started: true)]), .calendar, walk) == .some(nil),
                "every coming day deleted")
        var over = plan()
        over.healthWorkspace?.startDate = "2030-01-01"
        #expect(found(observe(over), .calendar, walk) == nil, "a finished sprint has no coming days to miss")
    }

    @Test func aMoneyLineAndAToDoAreRead() {
        let fee = LinkedItem(.roadmap, "fee"), papers = LinkedItem(.todo, "papers")
        let seen = observe(plan(), reminders: [
            record("F", "hub://finance/roadmap/fee", "2031-05-02 09:00", title: "Pay the fee · ₹1000"),
            record("LOCAL", "", "2031-06-03", title: "Collect papers", done: true, external: "EXT-9")])
        #expect(found(seen, .reminders, fee)??.title == "Pay the fee")
        #expect(found(seen, .reminders, papers)??.done == true)
        #expect(found(observe(plan()), .reminders, papers) == .some(nil))
        let byHub = observe(plan(), reminders: [record("F", "hub://finance/roadmap/fee", done: true, doneByHub: true)])
        #expect(found(byHub, .reminders, fee)??.done == nil, "a tick Hub put there is not the person's")
        var skipped = plan()
        skipped.financeWorkspace?.roadmap?.events[0].status = .skipped
        skipped.tasks[0].retired = true
        let none = observe(skipped, reminders: [record("F", "hub://finance/roadmap/fee")])
        #expect(found(none, .reminders, fee) == nil)
        #expect(found(none, .reminders, papers) == nil)
    }

    @Test func thePreviewShowsWhatSyncFound() throws {
        var plan = plan()
        var sync = AppleSync()
        sync.items = ["reminder/checkpoint/week4": LinkedState(link: "R", when: "2031-03-28 07:00", removed: "2031-03-04"),
                      "calendar/checkpoint/week4": LinkedState(link: "V", when: "2031-03-28 07:00", check: "Both moved."),
                      "reminder/todo/papers": LinkedState(link: "EXT-9", when: "2031-06-03",
                        change: LinkedChange(on: "2031-03-02", from: "2031-06-01", to: "2031-06-03"))]
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        let removed = try #require(LinkedSync.override(plan, LinkedKey(.reminders, week4)))
        #expect(removed.action == "Removed")
        #expect(removed.detail == "Removed in Reminders on \(LinkedSync.words(day: "2031-03-04")).")
        #expect(LinkedSync.override(plan, LinkedKey(.calendar, week4))?.action == "Check")
        #expect(LinkedSync.override(plan, LinkedKey(.reminders, .todo, "papers")) == nil)
        #expect(LinkedSync.cameFromOutside(plan, LinkedKey(.reminders, .todo, "papers")), "the preview keeps it")
        plan.hubConnections?.sync?.automatic = false
        #expect(LinkedSync.override(plan, LinkedKey(.reminders, week4)) == nil, "switched off, no removal is reported")
        #expect(LinkedSync.override(plan, LinkedKey(.calendar, week4)) == nil, "nor is a row held up")
        #expect(LinkedSync.note(plan, LinkedKey(.calendar, week4)) == "Both moved.", "the doubt rides on the row")
    }

    @Test func addingItAgainForgetsTheRemovedOne() {
        var plan = plan()
        plan.healthWorkspace?.milestones[0].reminderID = "R"
        plan.healthWorkspace?.milestones[0].calendarEventID = "V"
        var sync = AppleSync()
        sync.items = ["reminder/checkpoint/week4": LinkedState(link: "R", removed: "2031-03-04"),
                      "calendar/checkpoint/week4": LinkedState(link: "V"),
                      "reminder/todo/papers": LinkedState(link: "EXT-9", removed: "2031-03-04")]
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        let again = LinkedSync.forgetting(plan, LinkedKey(.reminders, week4))
        #expect(again.healthWorkspace?.milestones[0].reminderID == nil)
        #expect(again.healthWorkspace?.milestones[0].calendarEventID == "V")
        #expect(again.linkedState(.reminders, week4) == nil)
        #expect(again.linkedState(.calendar, week4) != nil)
        #expect(LinkedSync.forgetting(plan, LinkedKey(.reminders, .todo, "papers")).tasks[0].reminderID == nil)
    }

    @Test func aSeriesMovedAsAWholeIsStillTheRoutinesOwn() {
        let notes = "Cycle: x\nSchedule: 06:30|[]|15 min\nTitle: Health · Walk"
        let signature = notes.replacingOccurrences(of: "06:30", with: "07:15")
        #expect(LinkedSync.seriesIsCurrent(notes: notes, signature: signature, time: "07:15", habitTime: "07:15"))
        #expect(!LinkedSync.seriesIsCurrent(notes: notes, signature: signature, time: "06:30", habitTime: "07:15"),
                "Hub moved the routine and the series has not followed")
        #expect(LinkedSync.seriesIsCurrent(notes: notes, signature: notes, time: nil, habitTime: "06:30"))
        #expect(!LinkedSync.seriesIsCurrent(notes: notes, signature: signature + " and more", time: "07:15", habitTime: "07:15"))
        #expect(!LinkedSync.seriesIsCurrent(notes: nil, signature: signature, time: "07:15", habitTime: "07:15"))
    }

    @Test func aToDoHeldBackByUndoWaitsForApply() {
        var plan = plan()
        let key = LinkedKey(.reminders, .todo, "papers")
        var sync = AppleSync()
        sync.items = [key.raw: LinkedState(link: "EXT-9", when: "2031-06-10", title: "Collect papers")]
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        #expect(LinkedSync.waiting(plan, key) == nil, "a difference that was not undone is written at once")
        let held = plan.linkedHoldValue(key.item)
        plan.hubConnections?.sync?.items?[key.raw]?.held = held
        #expect(LinkedSync.waiting(plan, key) == LinkedSync.Write(key: key, moment: LinkedMoment(text: "2031-06-03")))
        plan.hubConnections?.sync?.items?[key.raw]?.when = "2031-06-03"
        #expect(LinkedSync.waiting(plan, key) == nil)
    }

    @Test func theNoticeSaysHowManyWhereAndWhat() {
        func notice(_ app: LinkedApp, _ id: String, from: String, to: String, kind: LinkedNotice.Kind = .date) -> LinkedNotice {
            LinkedNotice(key: LinkedKey(app, .checkpoint, id), title: "Week 4",
                         change: LinkedChange(on: today, from: from, to: to), kind: kind)
        }
        let date = notice(.reminders, "a", from: "2031-03-28 07:00", to: "2031-04-02 07:00")
        #expect(LinkedSync.headline([date]) == "1 date changed in Reminders")
        #expect(LinkedSync.headline([date, notice(.calendar, "b", from: "06:30", to: "07:15")])
                == "2 dates changed in Reminders and Calendar")
        #expect(LinkedSync.headline([date, notice(.reminders, "c", from: "Fee", to: "Dues", kind: .title)])
                == "2 changes in Reminders")
        #expect(LinkedSync.line(date) == "Week 4: \(LinkedSync.words(LinkedMoment(day: "2031-03-28", time: "07:00")))"
                + " → \(LinkedSync.words(LinkedMoment(day: "2031-04-02", time: "07:00")))")
        #expect(LinkedSync.line(notice(.reminders, "c", from: "Fee", to: "Dues", kind: .title)) == "Renamed: Fee → Dues")
    }

    @Test func anItemSaysWhatIsRemovedInDoubtOrCameFromOutside() {
        var plan = plan()
        var sync = AppleSync()
        sync.items = ["reminder/checkpoint/week4": LinkedState(link: "R", when: "2031-03-28 07:00",
                        change: LinkedChange(on: "2031-03-02", from: "2031-03-27 07:00", to: "2031-03-28 07:00", seen: true)),
                      "calendar/checkpoint/week4": LinkedState(link: "V", check: "Both moved.")]
        var connections = HubConnections(); connections.sync = sync; plan.hubConnections = connections
        let day = LinkedSync.words(day: "2031-03-02")
        #expect(LinkedSync.lines(plan, week4).map(\.text) == ["Both moved.", "Date changed in Reminders on \(day)"])
        #expect(LinkedSync.lines(plan, week4).map(\.kind) == [.check, .changed])
        plan.hubConnections?.sync?.automatic = false
        #expect(LinkedSync.lines(plan, week4).map(\.kind) == [.check, .changed], "switched off, a doubt is still shown")
        plan.hubConnections?.sync?.automatic = nil
        plan.hubConnections?.sync?.items?["calendar/checkpoint/week4"]?.removed = "2031-03-02"
        #expect(LinkedSync.lines(plan, week4).first?.text == "Removed in Calendar on \(day)")
        #expect(LinkedSync.lines(plan, week4).first?.app == .calendar)
        #expect(LinkedSync.lines(plan, LinkedItem(.todo, "papers")).isEmpty)
    }

    /// A test launch must not reach the person's Reminders and Calendar on a device.
    @Test func onlyThePersonsOwnLaunchOrAContainedOneMaySync() {
        func may(underTest: Bool = false, stubbed: Bool = false, standIn: Bool = false, confined: Bool = false,
                 simulator: Bool = false) -> Bool {
            LinkedSync.maySync(underTest: underTest, stubbedSchedule: stubbed, standInPlan: standIn,
                               confined: confined, simulator: simulator)
        }
        #expect(may())
        #expect(!may(underTest: true, simulator: true))
        #expect(!may(stubbed: true, simulator: true), "the screen tests' fake schedule reads nothing real")
        #expect(!may(standIn: true), "a demo or throwaway plan on a device")
        #expect(may(standIn: true, confined: true), "held to the test's own list and calendar")
        #expect(may(standIn: true, simulator: true), "a simulator's store is its own")
    }

    @Test func aRecordedChangeWithKeysMissingStillLoadsThePlan() throws {
        let sync = try JSONDecoder().decode(AppleSync.self, from: Data(#"{"items":{"example-link":{"change":{}}}}"#.utf8))
        #expect(sync.items?["example-link"]?.change == LinkedChange(on: "", from: "", to: ""))
        #expect(sync.isAutomatic)
    }

    @Test func aMovedCardReminderIsOnlyPointedOutSinceTheDateIsTheBanks() {
        let planned = LinkedMoment(day: "2031-04-05", time: "09:00")
        #expect(LinkedSync.cardCheck(outside: LinkedMoment(day: "2031-04-03", time: "09:00"), planned: planned) != nil)
        #expect(LinkedSync.cardCheck(outside: LinkedMoment(day: "2031-04-05", time: "18:00"), planned: planned) != nil)
        #expect(LinkedSync.cardCheck(outside: planned, planned: planned) == nil)
        #expect(LinkedSync.cardCheck(outside: LinkedMoment(day: "2031-04-05", time: nil), planned: planned) == nil)
        #expect(LinkedSync.cardCheck(outside: nil, planned: planned) == nil)
    }
}
