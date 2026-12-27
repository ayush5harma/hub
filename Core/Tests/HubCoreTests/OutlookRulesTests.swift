import Foundation
import Testing
@testable import HubCore

/// Outlook's rules: one table per area with a row for every verdict, "Not set"
/// included, each checked for its reason in words. Synthetic values only.
@Suite("Outlook rules")
struct OutlookRulesTests {
    struct Row: CustomTestStringConvertible, Sendable {
        let name: String
        let verdict: OutlookVerdict
        /// A fragment the reason must contain.
        let reason: String
        var testDescription: String { name }
    }

    // MARK: House

    private static func house(handedOver: Bool = false, confirmed: Bool = false, resolved: Bool = false,
                              target: String? = "2026-09-30") -> HomeStatus {
        var status = HomeStatusFixtures.status()
        if handedOver {
            status.phases.append(HomePhase(id: "handover", title: "Handover", status: .done, date: "2026-09-30"))
        }
        if confirmed, var loan = status.loan {
            loan.draws = loan.draws.map { draw in
                var draw = draw
                if draw.status == .unconfirmed { draw.status = .drawn }
                return draw
            }
            status.loan = loan
        }
        if resolved {
            status.questions = status.questions.map { question in
                var question = question
                question.resolved = true
                return question
            }
        }
        status.construction?.targetDate = target
        return status
    }

    static let houseRows: [(Row, HomeStatus?, String)] = [
        (Row(name: "no house status is not set", verdict: .notSet, reason: "No house status"), nil, "2026-03-10"),
        (Row(name: "before the target, all confirmed, is on track", verdict: .onTrack,
             reason: "204 days to the 30 Sep 2026 possession target; next stage: Slab."),
         house(confirmed: true, resolved: true), "2026-03-10"),
        (Row(name: "an unconfirmed draw and open questions are watch", verdict: .watch,
             reason: "1 loan draw is not confirmed and 3 questions are open."),
         house(), "2026-03-10"),
        (Row(name: "no target date is watch", verdict: .watch, reason: "No possession target date is set."),
         house(confirmed: true, resolved: true, target: nil), "2026-03-10"),
        (Row(name: "target passed before handover is behind", verdict: .behind,
             reason: "The 30 Sep 2026 possession target has passed"),
         house(confirmed: true, resolved: true), "2026-10-05"),
        (Row(name: "handed over is on track even past the target", verdict: .onTrack, reason: "handed over"),
         house(handedOver: true), "2026-10-05"),
    ]

    @Test("house", arguments: houseRows)
    func house(row: Row, status: HomeStatus?, today: String) {
        let result = OutlookRules.house(status, payments: HomeStatusFixtures.payments(), today: today)
        #expect(result.area == .house)
        #expect(result.verdict == row.verdict)
        #expect(result.reason.contains(row.reason), "\(result.reason)")
        #expect(result.asOf == status?.asOf)
    }

    // MARK: Cash

    private static func roadmap(floor: Double? = 100_000, opening: Double? = 500_000,
                                events: [RoadmapEvent] = []) -> FinanceRoadmap {
        FinanceRoadmap(asOf: "2026-01-01", openingBalance: opening.map { RoadmapBalance(amount: $0, asOf: "2026-01-01") },
                       reserveFloor: floor, events: events)
    }

    private static func out(_ id: String, _ date: String, _ amount: Double?) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Outflow \(id)", direction: .outflow, amount: amount)
    }

    static let cashRows: [(Row, FinanceRoadmap?)] = [
        (Row(name: "no roadmap is not set", verdict: .notSet, reason: "No money roadmap"), nil),
        (Row(name: "no floor is not set", verdict: .notSet, reason: "No reserve floor"), roadmap(floor: nil)),
        (Row(name: "low above the floor is on track", verdict: .onTrack,
             reason: "Lowest ₹4,00,000 on 10 Jan 2026, ₹3,00,000 above the ₹1,00,000 floor."),
         roadmap(events: [out("a", "2026-01-10", 100_000)])),
        (Row(name: "low exactly at the floor is on track", verdict: .onTrack, reason: "₹0 above"),
         roadmap(events: [out("a", "2026-01-10", 400_000)])),
        (Row(name: "a month's amount unknown is watch", verdict: .watch,
             reason: "1 month has an amount that is not known"),
         roadmap(events: [out("a", "2026-01-10", 100_000), out("b", "2026-02-05", nil)])),
        (Row(name: "no opening balance is watch", verdict: .watch, reason: "No month's low is known"),
         roadmap(opening: nil, events: [out("a", "2026-01-10", 100_000)])),
        (Row(name: "low under the floor is behind", verdict: .behind,
             reason: "Lowest ₹50,000 on 10 Jan 2026, ₹50,000 under the ₹1,00,000 floor."),
         roadmap(events: [out("a", "2026-01-10", 450_000), out("b", "2026-02-05", nil)])),
    ]

    @Test("cash", arguments: cashRows)
    func cash(row: Row, roadmap: FinanceRoadmap?) {
        let result = OutlookRules.cash(roadmap)
        #expect(result.verdict == row.verdict)
        #expect(result.reason.contains(row.reason), "\(result.reason)")
    }

    // MARK: Loan

    /// The loan is paid off in May 2027 wherever a month is given.
    static let loanRows: [(Row, String?, String?, Int?)] = [
        (Row(name: "no goal is not set", verdict: .notSet, reason: "No debt-free goal"), nil, "2027-05", nil),
        (Row(name: "a blank goal is not set", verdict: .notSet, reason: "No debt-free goal"), "", "2027-05", nil),
        (Row(name: "ahead of the goal is on track", verdict: .onTrack,
             reason: "clears the loan in May 2027, 3 months before the Aug 2027 goal."), "2027-08", "2027-05", -3),
        (Row(name: "on the goal month is on track", verdict: .onTrack, reason: "in the goal month, May 2027."),
         "2027-05", "2027-05", 0),
        (Row(name: "a goal that is not a month is watch", verdict: .watch, reason: "is not a month"), "2027-13", "2027-05", nil),
        (Row(name: "a plan that never repays is watch", verdict: .watch, reason: "does not repay"), "2027-08", nil, nil),
        (Row(name: "after the goal is behind", verdict: .behind,
             reason: "clears the loan in May 2027, 2 months after the Mar 2027 goal."), "2027-03", "2027-05", 2),
    ]

    @Test("loan", arguments: loanRows)
    func loan(row: Row, goal: String?, payoff: String?, signed: Int?) {
        let result = OutlookRules.loan(goal: goal, payoffMonth: payoff, computed: true)
        #expect(result.verdict == row.verdict)
        #expect(result.reason.contains(row.reason), "\(result.reason)")
        #expect(OutlookRules.debtFreeMonths(DebtFreeGoal.status(goal: goal, payoffMonth: payoff)) == signed)
    }

    @Test("an incomplete loan record is not the same as no loan")
    func loanWithoutAPayoff() {
        let incomplete = OutlookRules.loan(goal: "2027-08", payoffMonth: nil, computed: false, loanEntered: true)
        #expect(incomplete.verdict == .watch)
        #expect(incomplete.reason.hasPrefix("The loan record is incomplete"), "\(incomplete.reason)")
        let none = OutlookRules.loan(goal: "2027-08", payoffMonth: nil, computed: false)
        #expect(none.reason.hasPrefix("No loan is entered"), "\(none.reason)")
    }

    // MARK: Health

    private static func sprint(start: String = "2026-12-01", length: Int = 100, overdue: Int = 0) -> HealthWorkspace {
        let milestones = (0..<overdue).map { HealthMilestone(id: "m\($0)", title: "Checkpoint \($0 + 1)", dayOffset: $0 + 2) }
        return HealthWorkspace(startDate: start, durationDays: length, sourceDate: "2026-11-30",
                               milestones: milestones + [HealthMilestone(id: "later", title: "Later", dayOffset: 60)])
    }

    static let healthRows: [(Row, HealthWorkspace?)] = [
        (Row(name: "no workspace is not set", verdict: .notSet, reason: "No sprint start date"), nil),
        (Row(name: "a blank start is not set", verdict: .notSet, reason: "No sprint start date"), sprint(start: "")),
        (Row(name: "running with nothing overdue is on track", verdict: .onTrack,
             reason: "Day 10 of 100, with no checkpoint overdue."), sprint()),
        (Row(name: "not yet started is on track", verdict: .onTrack, reason: "starts on 20 Dec 2026"), sprint(start: "2026-12-20")),
        (Row(name: "an overdue checkpoint is watch", verdict: .watch, reason: "Checkpoint 1 was due 3 Dec 2026."), sprint(overdue: 1)),
        (Row(name: "several overdue checkpoints are still only watch", verdict: .watch, reason: "and 3 more are overdue"),
         sprint(overdue: 4)),
        (Row(name: "an ended sprint is watch", verdict: .watch, reason: "ended on 10 Apr 2026"),
         HealthWorkspace(startDate: "2026-01-01", durationDays: 100)),
    ]

    @Test("health", arguments: healthRows)
    func health(row: Row, workspace: HealthWorkspace?) {
        let result = OutlookRules.health(workspace, today: "2026-12-10")
        #expect(result.verdict == row.verdict)
        #expect(result.reason.contains(row.reason), "\(result.reason)")
    }

    @Test("health is never behind, however late", arguments: [0, 1, 5, 30])
    func healthNeverBehind(overdue: Int) {
        for today in ["2026-11-01", "2026-12-10", "2027-06-01", "2030-01-01"] {
            #expect(OutlookRules.health(Self.sprint(overdue: overdue), today: today).verdict != .behind)
        }
    }

    // MARK: Move-in

    private static func list(bought: Int, open: Int) -> MoveInPlan {
        let items = (0..<bought).map { MoveInItem(id: "b\($0)", category: "Room", title: "Bought \($0)", status: .bought) }
            + (0..<open).map { MoveInItem(id: "o\($0)", category: "Room", title: "Open \($0)", status: .shortlisted) }
        return MoveInPlan(month: "2027-03", items: items)
    }

    static let moveInRows: [(Row, MoveInPlan?, Int?)] = [
        (Row(name: "no list is not set", verdict: .notSet, reason: "No move-in items"), nil, 90),
        (Row(name: "an empty list is not set", verdict: .notSet, reason: "No move-in items"), MoveInPlan(month: "2027-03"), 90),
        (Row(name: "everything bought is on track", verdict: .onTrack, reason: "All 3 items are bought."), list(bought: 3, open: 0), 5),
        (Row(name: "more than 60 days out is on track", verdict: .onTrack,
             reason: "61 days to possession, outside the 60-day window; 2 of 3 items are not bought yet."),
         list(bought: 1, open: 2), 61),
        (Row(name: "60 days out with items open is watch", verdict: .watch,
             reason: "60 days to possession and 2 of 3 items are not bought."), list(bought: 1, open: 2), 60),
        (Row(name: "possession day with items open is watch", verdict: .watch, reason: "0 days to possession"),
         list(bought: 1, open: 2), 0),
        (Row(name: "no possession date is watch", verdict: .watch, reason: "no possession date is set"), list(bought: 1, open: 1), nil),
        (Row(name: "possession passed with items open is behind", verdict: .behind,
             reason: "Possession has passed and 1 of 2 items is not bought."), list(bought: 1, open: 1), -1),
    ]

    @Test("move-in", arguments: moveInRows)
    func moveIn(row: Row, plan: MoveInPlan?, days: Int?) {
        let result = OutlookRules.moveIn(plan, daysToPossession: days)
        #expect(result.verdict == row.verdict)
        #expect(result.reason.contains(row.reason), "\(result.reason)")
    }

    @Test("the move-in window is the owner's 60 days")
    func moveInWindow() {
        #expect(OutlookRules.moveInWatchDays == 60)
        #expect(OutlookArea.moveIn.rule.contains("60 days"))
    }

    // MARK: Overview

    private static func results(_ verdicts: [OutlookVerdict]) -> [OutlookResult] {
        zip(OutlookArea.allCases, verdicts).map { OutlookResult(area: $0, verdict: $1, reason: "r") }
    }

    @Test("headline and summary count the areas that need the owner", arguments: [
        ([OutlookVerdict.onTrack, .onTrack, .onTrack, .onTrack, .onTrack], "Every Area Is on Track", "House, Cash, Loan, Health and Move-in on track."),
        ([.onTrack, .notSet, .onTrack, .onTrack, .onTrack], "Nothing Needs You", "House, Loan, Health and Move-in on track; Cash not set."),
        ([.watch, .behind, .onTrack, .onTrack, .watch], "Three Areas Need You", "Cash behind; House and Move-in to watch; Loan and Health on track."),
        ([.onTrack, .behind, .onTrack, .onTrack, .onTrack], "One Area Needs You", "Cash behind; House, Loan, Health and Move-in on track."),
        ([.notSet, .notSet, .notSet, .notSet, .notSet], "Nothing to Measure Yet", "House, Cash, Loan, Health and Move-in not set."),
    ])
    func overview(verdicts: [OutlookVerdict], headline: String, summary: String) {
        let results = Self.results(verdicts)
        #expect(OutlookRules.headline(results) == headline)
        #expect(OutlookRules.summary(results) == summary)
        #expect(OutlookRules.onTrackCount(results) == verdicts.filter { $0 == .onTrack }.count)
    }

    @Test("not set draws an outline, never an empty fill")
    func fills() {
        #expect(OutlookVerdict.onTrack.fill == 1)
        #expect(OutlookVerdict.watch.fill == 0.66)
        #expect(OutlookVerdict.behind.fill == 0.44)
        #expect(OutlookVerdict.notSet.fill == nil)
    }

    @Test("an empty plan is not set everywhere, never zero")
    func emptyPlan() {
        let results = OutlookRules.evaluate(PlanData(), today: "2026-12-10")
        #expect(results.map(\.area) == OutlookArea.allCases)
        #expect(results.allSatisfy { $0.verdict == .notSet })
        #expect(results.allSatisfy { !$0.reason.contains("0") })
    }

    @Test("evaluate reads every area of one plan")
    func evaluatePlan() {
        var plan = PlanData()
        plan.homeStatus = Self.house(confirmed: true, resolved: true)
        plan.payments = HomeStatusFixtures.payments()
        var finance = FinanceWorkspace()
        finance.roadmap = Self.roadmap(events: [Self.out("a", "2026-01-10", 450_000)])
        plan.financeWorkspace = finance
        plan.healthWorkspace = Self.sprint(start: "2026-03-01")
        plan.moveIn = Self.list(bought: 1, open: 1)
        let results = OutlookRules.evaluate(plan, today: "2026-03-10")
        #expect(results.map(\.verdict) == [.onTrack, .behind, .notSet, .onTrack, .onTrack])
        #expect(OutlookRules.headline(results) == "One Area Needs You")
    }
}
