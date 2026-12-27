import Testing
import Foundation
@testable import HubCore

/// What the app tells assistants is coming up: today to 60 days ahead. Today is 2026-12-26, so the last day
/// inside is 2027-02-24.
@Suite struct LedgerAgendaTests {
    static func plan() -> PlanData {
        var plan = PlanData()
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [
            RoadmapEvent(id: "a", date: "2026-12-26", time: "11:00", title: "Pause SIPs", amount: 123456),
            RoadmapEvent(id: "b", date: "2027-02-24", title: "Last day", status: .toConfirm),
            RoadmapEvent(id: "c", date: "2027-02-25", title: "Too late"),
            RoadmapEvent(id: "d", date: "2026-12-25", title: "Yesterday"),
            RoadmapEvent(id: "e", date: "2027-01-02", title: "Done", status: .done),
        ])
        var record = JobSwitchWorkspace()
        record.leads = [
            JobLead(id: "1", company: "Example Systems", role: "Engineer", link: "https://example.com/1", foundOn: nil,
                    status: .interviewing, note: "private note", nextDate: "2027-01-12"),
            JobLead(id: "2", company: "Dropped", role: "Engineer", link: "https://example.com/2", foundOn: nil,
                    status: .rejected, nextDate: "2027-01-12"),
        ]
        finance.jobSwitch = record
        plan.financeWorkspace = finance
        plan.tasks = [
            JourneyTask(id: "t1", stage: .handover, title: "Collect keys", detail: "", dueDate: "2027-01-08", notes: "long note"),
            JourneyTask(id: "t2", stage: .handover, title: "Done task", detail: "", complete: true, dueDate: "2027-01-08"),
            JourneyTask(id: "t3", stage: .handover, title: "No date", detail: ""),
        ]
        plan.healthWorkspace = HealthWorkspace(milestones: [HealthMilestone(id: "m", title: "Blood test", fixedDate: "2027-01-08", time: "08:00")])
        plan.homeStatus = HomeStatus(asOf: "2026-12-01", questions: [HomeQuestion(id: "q", title: "Ask about the meter", dueDate: "2027-01-03")])
        return plan
    }
    static let cards = CardsWorkspace(profiles: [CardProfile(id: "x", productKey: "x", nickname: "Example card",
                                                             statementDay: 5, dueOffsetDays: 25, datesEstimated: true)])

    @Test func datedOpenThingsInTheWindowSortedByDate() {
        let items = LedgerAgenda.items(plan: Self.plan(), cards: Self.cards, today: "2026-12-26", includeAmounts: false)
        #expect(items.map { "\($0.date) \($0.area) \($0.item) \($0.status)" } == [
            "2026-12-26 Finance Pause SIPs planned",
            "2026-12-30 Finance Example card due estimated",
            "2027-01-03 Home Ask about the meter open",
            "2027-01-08 Home Collect keys open",
            "2027-01-08 Health Blood test open",
            "2027-01-12 Job search Example Systems, Engineer interviewing",
            "2027-02-24 Finance Last day to confirm",
        ])
        #expect(items[0].time == "11:00" && items[4].time == "08:00")
        #expect(items.allSatisfy { $0.detail.isEmpty })
    }

    /// The app's list leaves these rows out while the line is open, so the assistants' agenda does too.
    @Test func whatAnOpenRoadmapLineStandsForIsNotListedASecondTime() {
        var plan = Self.plan()
        plan.financeWorkspace?.roadmap?.events[0].covers = [
            RoadmapCover(kind: .cardDue, sourceID: "x"), RoadmapCover(kind: .question, sourceID: "q"),
            RoadmapCover(kind: .task, sourceID: "t1"), RoadmapCover(kind: .checkpoint, sourceID: "m"),
            RoadmapCover(kind: .jobStep, sourceID: "1"),
        ]
        func listed() -> [String] {
            LedgerAgenda.items(plan: plan, cards: Self.cards, today: "2026-12-26", includeAmounts: false).map(\.item)
        }
        #expect(listed() == ["Pause SIPs", "Last day"])
        plan.financeWorkspace?.roadmap?.events[0].status = .done
        #expect(listed().count == 6)
    }

    @Test func amountsAppearOnlyWhenAsked() {
        let items = LedgerAgenda.items(plan: Self.plan(), cards: Self.cards, today: "2026-12-26", includeAmounts: true)
        #expect(items[0].detail == "Rs 1,23,456")
        #expect(items.dropFirst().allSatisfy { $0.detail.isEmpty })
    }

    @Test func switchedOffItIsClearedOnce() {
        var state = LedgerState()
        #expect(state.agenda { [] } == nil, "off from the start: the tab is left alone")
        state.setAgendaSharing(true)
        #expect(state.agenda { LedgerAgenda.items(plan: Self.plan(), cards: Self.cards, today: "2026-12-26", includeAmounts: false) }?.count == 7)
        state.setAgendaSharing(false)
        #expect(state.agenda { [LedgerAgendaItem(date: "d", area: "a", item: "i", status: "s")] } == [])
        state.agendaSent([])
        #expect(state.agenda { [] } == nil)
    }
}
