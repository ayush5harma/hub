import Foundation
import Testing
@testable import HubCore

/// The home loan payoff engine and the cases on the Home loan page. Every expected figure was worked by
/// hand from the rules in LoanPayoff. Invented loans only.
@Suite("Loan payoff")
struct LoanPayoffTests {
    /// 10 lakh released on 1 Jan 2027 and 5 lakh on 1 Feb at 7.3% (exactly 0.02% a day), first EMI 5 Apr.
    private func staged(addsEarlyInterest: Bool = false, rateChanges: [HomeLoanRateChange] = []) -> LoanTerms {
        LoanTerms(start: "2027-01-01", draws: [.init(date: "2027-01-01", amount: 1_000_000), .init(date: "2027-02-01", amount: 500_000)],
                  annualRate: 7.3, rateChanges: rateChanges, emi: 20_000, firstEMIDate: "2027-04-05",
                  addsEarlyInterest: addsEarlyInterest)
    }

    @Test("interest before the first EMI is daily on what is released and paid each month")
    func stagedDraws() throws {
        let payoff = try LoanPayoffEngine.run(staged())
        let early = payoff.rows.filter { $0.emi == 0 }
        // 31 days on 10 L, 28 on 15 L, then 1 to 5 March on 15 L, the last day before the first EMI cycle.
        #expect(early.map(\.date) == ["2027-01-31", "2027-02-28", "2027-03-05"])
        #expect(early.map(\.interest) == [6_200, 8_400, 1_500])
        #expect(early.map(\.balance) == [1_000_000, 1_500_000, 1_500_000])
        // The first EMI pays a month at 7.3 / 1200 on the 15 L: 9,125.
        let first = try #require(payoff.rows.first { $0.emi > 0 })
        #expect(first.date == "2027-04-05")
        #expect(first.interest == 9_125)
        #expect(first.balance == 1_489_125)
        #expect(payoff.rows.last?.balance == 0)
    }

    @Test("interest added to the loan instead of paid")
    func addedInterest() throws {
        let payoff = try LoanPayoffEngine.run(staged(addsEarlyInterest: true))
        // Jan 6,200 on 10 L; Feb 28 days on 15,06,200 = 8,434.72; to 5 Mar 5 days on 15,14,634.72 = 1,514.63.
        #expect(payoff.rows.prefix(3).map(\.interest) == [6_200, 8_434.72, 1_514.63])
        #expect(abs(payoff.rows[2].balance - 1_516_149.35) < 0.005)
    }

    @Test("a part payment before the first EMI saves from the next day")
    func prepaymentBeforeEMI() throws {
        let payoff = try LoanPayoffEngine.run(staged(), prepayments: [.init(date: "2027-02-14", amount: 300_000)])
        // Feb: 14 days on 15 L (the day of payment still charges) and 14 on 12 L.
        let february = try #require(payoff.rows.first { $0.date == "2027-02-28" })
        #expect(february.interest == 7_560)
        #expect(february.prepaid == 300_000)
        #expect(february.balance == 1_200_000)
        let base = try LoanPayoffEngine.run(staged())
        #expect(payoff.totalInterest < base.totalInterest)
        #expect(try #require(payoff.closedOn) < (try #require(base.closedOn)))
    }

    @Test("a lump on an EMI day saves from the next cycle and ends the loan sooner")
    func lump() throws {
        // 1,00,000 at 12%, EMI 10,000 from 1 Jan: 1% a month, all drawn before.
        let terms = LoanTerms(start: "2026-12-02", openingBalance: 100_000, draws: [], annualRate: 12, emi: 10_000,
                              firstEMIDate: "2027-01-01")
        let plain = try LoanPayoffEngine.run(terms)
        #expect(plain.rows.prefix(2).map(\.interest) == [1_000, 910])
        #expect(plain.rows.count == 11)
        #expect(plain.closedOn == "2027-11-01")
        let lump = try LoanPayoffEngine.run(terms, prepayments: [.init(date: "2027-02-01", amount: 50_000)])
        // Feb interest 910 on 91,000, then 81,910 less 50,000 leaves 31,910.
        #expect(lump.rows[1].interest == 910)
        #expect(lump.rows[1].balance == 31_910)
        #expect(lump.closedOn == "2027-06-01")
        #expect(plain.totalInterest > lump.totalInterest)
    }

    @Test("a part payment inside a cycle counts for the days left")
    func midCycle() throws {
        let terms = LoanTerms(start: "2027-01-02", openingBalance: 100_000, draws: [], annualRate: 12, emi: 10_000,
                              firstEMIDate: "2027-02-01")
        // Cycle 2 Jan to 1 Feb, 31 days; paid on 1 Feb less 15 days saves nothing before 17 Jan: 1,000 less 500 x 15/31.
        let payoff = try LoanPayoffEngine.run(terms, prepayments: [.init(date: "2027-01-17", amount: 50_000)])
        #expect(payoff.rows[0].interest == 758.06)
    }

    @Test("monthly extras close the loan sooner")
    func monthlyExtras() throws {
        let terms = LoanTerms(start: "2026-12-02", openingBalance: 120_000, draws: [], annualRate: 0.000_001, emi: 10_000,
                              firstEMIDate: "2027-01-01")
        #expect(try LoanPayoffEngine.run(terms).closedOn == "2027-12-01")
        let extras = (0..<12).map { LoanPrepayment(date: LoanPayoffEngine.addingMonths("2027-01-01", $0), amount: 5_000) }
        #expect(try LoanPayoffEngine.run(terms, prepayments: extras).closedOn == "2027-08-01")
    }

    @Test("a rate change applies from its day, before and after the first EMI")
    func rateChange() throws {
        let payoff = try LoanPayoffEngine.run(staged(rateChanges: [.init(id: "c", effectiveFrom: "2027-02-15", annualRate: 14.6)]))
        // Feb: 14 days at 7.3% and 14 at 14.6% on 15 L = 4,200 + 8,400.
        #expect(payoff.rows[1].interest == 12_600)
        #expect(payoff.rows.first { $0.emi > 0 }?.interest == 18_250)
    }

    @Test("an EMI that does not cover the interest is refused")
    func smallEMI() {
        var terms = staged()
        terms.emi = 9_000
        #expect(throws: LoanPayoffError.emiBelowInterest) { try LoanPayoffEngine.run(terms) }
    }

    // MARK: The plan

    private func loan(account: HomeLoanAccount? = nil, draws: [HomeDraw]? = nil) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-12-01", sanctionedAmount: 2_000_000,
                       annualRate: 7.3, rateBasis: "Floating", tenureMonths: 240, moratoriumMonths: 4, emi: 20_000,
                       firstEMIDate: "2027-04-05",
                       draws: draws ?? [HomeDraw(id: "a", plannedDate: "2027-01-01", amount: 1_000_000, status: .drawn),
                                        HomeDraw(id: "b", plannedDate: "2027-02-01", amount: 500_000)],
                       account: account)
    }

    private func finance(_ events: [RoadmapEvent] = [], goal: String? = nil) -> FinanceWorkspace {
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(openingBalance: RoadmapBalance(amount: 500_000, asOf: "2027-01-01"), reserveFloor: 100_000,
                                         events: events + [RoadmapEvent(id: "pay", date: "2027-12-01", title: "Salary", direction: .inflow, amount: 1)])
        finance.repayment.debtFreeGoal = goal
        return finance
    }

    private func part(_ id: String, _ date: String, _ amount: Double?, _ status: RoadmapStatus = .planned,
                      kind: RoadmapKind = .prepayment) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Part payment", kind: kind, direction: .outflow, amount: amount, status: status)
    }

    @Test("the plan reads the roadmap's part payments, not the skipped or other ones")
    func events() throws {
        let events = [part("a", "2027-02-10", 100_000, .done), part("b", "2027-03-10", 100_000, .toConfirm),
                      part("c", "2027-03-11", 900_000, .skipped), part("d", "2027-03-12", 900_000, kind: .transfer),
                      part("e", "2027-03-13", nil)]
        let plan = LoanPlan(loan: loan(), finance: finance(events), today: "2027-01-15")
        #expect(plan.applied.map(\.amount) == [100_000, 100_000])
        #expect(plan.unknownAmountCount == 1)
        #expect(plan.openPrepayments.map(\.id) == ["b", "e"])
        #expect(plan.prepaymentsBeforeFirstEMI.map(\.id) == ["b", "e"])
        #expect(plan.drawnSoFar == 1_000_000)
        let onPlan = try #require(plan.onPlan), alone = try #require(plan.emiOnly)
        #expect(onPlan.totalInterest < alone.totalInterest)
        #expect(plan.interestThisMonth?.amount == 6_200)
    }

    @Test("a statement's balance stands for everything up to its day, less unpaid interest")
    func statement() throws {
        let account = HomeLoanAccount(asOf: "2027-01-31", outstanding: 1_006_200,
                                      interest: [HomeLoanInterestEntry(id: "i", appliedOn: "2027-01-31", amount: 6_200)])
        let events = [part("old", "2027-01-20", 100_000, .done), part("new", "2027-02-14", 300_000)]
        let plan = LoanPlan(loan: loan(account: account), finance: finance(events), today: "2027-02-01")
        #expect(plan.terms?.openingBalance == 1_000_000)
        #expect(plan.terms?.start == "2027-02-01")
        #expect(plan.terms?.draws == [.init(date: "2027-02-01", amount: 500_000)])
        #expect(plan.applied.map(\.date) == ["2027-02-14"])
        #expect(plan.onPlan?.rows.first?.interest == 7_560)
    }

    @Test("what is missing is named, and nothing is worked out")
    func missing() {
        let none = LoanPlan(loan: nil, finance: finance(), today: "2027-01-15")
        #expect(none.gaps == [.record])
        #expect(none.onPlan == nil)
        #expect(none.goalStatus == .notSet)
        var bare = loan(draws: [])
        bare.emi = 0
        bare.firstEMIDate = ""
        let plan = LoanPlan(loan: bare, finance: finance(goal: "2030-01"), today: "2027-01-15")
        #expect(plan.gaps == [.draws, .emi, .firstEMIDate])
        #expect(plan.onPlan == nil && plan.emiOnly == nil)
        #expect(plan.goalStatus == .planUnknown(.loanIncomplete))
        #expect(plan.extraToMeetGoal == nil)
        #expect(plan.jobSwitch(.floor) == .needs(.jobRecord))
    }

    @Test("behind the goal, the extra named closes the gap and no smaller hundred does")
    func goalGap() throws {
        let plan = LoanPlan(loan: loan(), finance: finance(goal: "2030-12"), today: "2027-01-15")
        guard case .behind = plan.goalStatus else { Issue.record("\(plan.goalStatus)"); return }
        let extra = try #require(plan.extraToMeetGoal)
        #expect(try #require(plan.projection(monthly: extra, oneOff: 0)?.closeMonth) <= "2030-12")
        #expect(try #require(plan.projection(monthly: extra - 100, oneOff: 0)?.closeMonth) > "2030-12")
    }

    @Test("adding to the plan writes dated part payments that give the same payoff")
    func addToPlan() throws {
        var finance = finance()
        let plan = LoanPlan(loan: loan(), finance: finance, today: "2027-01-15")
        let tried = try #require(plan.projection(monthly: 25_000, oneOff: 100_000))
        var serial = 0
        let added = plan.prepaymentEvents(monthly: 25_000, oneOff: 100_000) { serial += 1; return "\(serial)" }
        #expect(added.first?.date == "2027-01-15")
        #expect(added.first?.amount == 100_000)
        #expect(added.dropFirst().first?.date == "2027-02-05")
        #expect(added.allSatisfy { $0.kind == .prepayment && $0.direction == .outflow && RoadmapEngine.isSafeID($0.id) })
        finance.roadmap?.events += added
        let after = LoanPlan(loan: loan(), finance: finance, today: "2027-01-15")
        #expect(after.onPlan == tried)
    }

    @Test("the reserve floor is checked only as far as money is listed coming in")
    func reserve() {
        let plan = LoanPlan(loan: loan(), finance: finance(), today: "2027-01-15")
        // 5,00,000 opening, 11 extras of 30,000 to 1 Dec 2027 (Feb to Nov 5 are ten): 2,00,000 left.
        guard case let .checked(lowest, _, floor, through, _, belowWithout) = plan.reserveCheck(monthly: 30_000, oneOff: 0) else {
            Issue.record("not checked"); return
        }
        #expect(through == "2027-12-01")
        #expect(lowest == 200_000)
        #expect(floor == 100_000)
        #expect(!belowWithout)
        var bare = finance()
        bare.bankCash = nil
        #expect(LoanPlan(loan: loan(), finance: bare, today: "2027-01-15").reserveCheck(monthly: 1, oneOff: 0) == .noOpeningBalance)
    }

    @Test("a job switch puts its share of the raise in from the chosen month")
    func jobSwitch() throws {
        var finance = finance()
        finance.jobSwitch = JobSwitchWorkspace(profile: JobSearchProfile(minFixedAnnual: 1_200_000, targetFixedAnnual: nil),
                                               current: JobCurrentPackage(monthlyInHand: 80_000))
        finance.repayment.incrementAllocationPercent = 50
        let unpicked = LoanPlan(loan: loan(), finance: finance, today: "2027-01-15")
        #expect(unpicked.jobSwitch(.floor) == .needs(.switchMonth))
        #expect(unpicked.jobSwitch(.target) == .needs(.pay(.target)))
        finance.repayment.jobSwitchMonth = "2027-06"
        let plan = LoanPlan(loan: loan(), finance: finance, today: "2027-01-15")
        guard case let .ready(payoff, takeHome, extra) = plan.jobSwitch(.floor) else { Issue.record("not ready"); return }
        #expect(extra == ((takeHome - 80_000) * 0.5).rounded(.down))
        #expect(payoff.rows.first { $0.prepaid > 0 }?.date == "2027-06-05")
        #expect(try #require(payoff.closeMonth) < (try #require(plan.onPlan?.closeMonth)))
    }

    @Test("a plan saved before the new fields decodes, and an unknown event kind still loads")
    func olderPlans() throws {
        let saved = #"{"jobSwitchDelayMonths":0,"incrementAllocationPercent":100,"isSanctioned":false,"monthlyExtra":0,"debtFreeGoal":"2032-10"}"#
        let inputs = try JSONDecoder().decode(RepaymentInputs.self, from: Data(saved.utf8))
        #expect(inputs.jobSwitchMonth == nil && inputs.addsInterestBeforeEMI == nil && inputs.debtFreeGoal == "2032-10")
        func event(_ kind: String) throws -> RoadmapEvent {
            try JSONDecoder().decode(RoadmapEvent.self, from: Data(#"{"id":"a","date":"2027-01-01","title":"t","kind":"\#(kind)"}"#.utf8))
        }
        #expect(try event("prepayment").kind == .prepayment)
        #expect(try event("somethingNewer").kind == .other)
    }
}
