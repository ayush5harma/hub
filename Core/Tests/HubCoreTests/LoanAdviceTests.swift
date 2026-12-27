import Foundation
import Testing
@testable import HubCore

/// One figure for a month's interest, and a prepayment suggested only when the cash allows it.
@Suite struct LoanAdviceTests {
    private func loan(account: HomeLoanAccount? = nil, emi: Double = 20_000) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-12-01", sanctionedAmount: 2_000_000,
                       annualRate: 7.3, rateBasis: "Floating", tenureMonths: 240, moratoriumMonths: 4, emi: emi,
                       firstEMIDate: "2027-04-05",
                       draws: [HomeDraw(id: "a", plannedDate: "2027-01-01", amount: 1_000_000, status: .drawn),
                               HomeDraw(id: "b", plannedDate: "2027-02-01", amount: 500_000)],
                       account: account)
    }

    /// 500,000 in the bank on 1 Jan 2027, a floor of 100,000, and money listed coming in until 1 Dec 2027.
    private func finance(_ events: [RoadmapEvent] = [], floor: Double? = 100_000, opening: Bool = true) -> FinanceWorkspace {
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(openingBalance: opening ? RoadmapBalance(amount: 500_000, asOf: "2027-01-01") : nil,
                                         reserveFloor: floor,
                                         events: events + [RoadmapEvent(id: "pay", date: "2027-12-01", title: "Salary",
                                                                        direction: .inflow, amount: 1_000_000)])
        return finance
    }

    private func part(_ id: String, _ date: String, _ amount: Double?, _ status: RoadmapStatus = .planned) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Part payment", kind: .prepayment, direction: .outflow, amount: amount, status: status)
    }

    private func spend(_ id: String, _ date: String, _ amount: Double) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Bill", direction: .outflow, amount: amount)
    }

    private func income(_ id: String, _ date: String, _ amount: Double) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Money in", direction: .inflow, amount: amount)
    }

    private func plan(_ events: [RoadmapEvent] = [], today: String = "2027-01-15", loan custom: HomeLoanStatus? = nil,
                      floor: Double? = 100_000, opening: Bool = true) -> LoanPlan {
        LoanPlan(loan: custom ?? loan(), finance: finance(events, floor: floor, opening: opening), today: today)
    }

    // MARK: A month's interest

    @Test("the estimate is the forecast's own row for the month, and says when it counts a release not yet drawn")
    func estimate() throws {
        let january = try #require(plan().interest(month: "2027-01"))
        #expect(january == LoanMonthInterest(month: "2027-01", amount: 6_200, isBank: false, countsPlannedDraws: false))
        let february = try #require(plan().interest(month: "2027-02"))
        #expect(february.amount == 8_400 && february.countsPlannedDraws)
        #expect(plan().interestThisMonth == january)
    }

    @Test("the bank's own entry for a month wins over the estimate")
    func bank() throws {
        let account = HomeLoanAccount(asOf: "2027-01-31", outstanding: 1_006_200,
                                      interest: [HomeLoanInterestEntry(id: "i", appliedOn: "2027-01-31", amount: 6_211.5)])
        let january = try #require(plan(today: "2027-02-01", loan: loan(account: account)).interest(month: "2027-01"))
        #expect(january == LoanMonthInterest(month: "2027-01", amount: 6_211.5, isBank: true, countsPlannedDraws: false))
    }

    @Test("without the terms for a forecast, only the current month is estimated, on what is drawn")
    func withoutTerms() {
        let bare = plan(loan: loan(emi: 0))
        #expect(bare.onPlan == nil)
        #expect(bare.interestThisMonth == LoanMonthInterest(month: "2027-01", amount: 6_083.33, isBank: false, countsPlannedDraws: false))
        #expect(bare.interest(month: "2027-02") == nil)
    }

    @Test("with no loan there is no figure")
    func noLoan() {
        #expect(LoanPlan(loan: nil, finance: nil, today: "2027-01-15").interestThisMonth == nil)
    }

    // MARK: Whether to suggest a prepayment

    @Test("suggested when the cash stays at or above the floor after it")
    func clear() {
        let first = part("a", "2027-02-10", 400_000)
        #expect(plan([first]).check(first) == .clear(lowest: 100_000, date: "2027-02-10", floor: 100_000,
                                                     through: "2027-12-01", unknownAmounts: 0))
        #expect(plan([first]).check(first).isClear)
    }

    @Test("held back when the cash would go under the floor after it, saying whether it does so anyway")
    func short() {
        let big = part("a", "2027-02-10", 450_000)
        #expect(plan([big]).check(big) == .short(lowest: 50_000, date: "2027-02-10", floor: 100_000,
                                                 through: "2027-12-01", unknownAmounts: 0, withoutIt: false))
        let already = [spend("rent", "2027-03-01", 450_000), part("a", "2027-02-10", 10_000)]
        #expect(plan(already).check(already[1]) == .short(lowest: 40_000, date: "2027-03-01", floor: 100_000,
                                                          through: "2027-12-01", unknownAmounts: 0, withoutIt: true))
    }

    @Test("earlier part payments count against it, later ones do not")
    func order() {
        let events = [part("a", "2027-02-10", 300_000), part("b", "2027-03-10", 300_000)]
        let both = plan(events)
        #expect(both.check(events[0]).isClear)
        #expect(both.check(events[1]) == .short(lowest: -100_000, date: "2027-03-10", floor: 100_000,
                                                through: "2027-12-01", unknownAmounts: 0, withoutIt: false))
    }

    @Test("a dip before its day is not held against it")
    func dipBefore() {
        let events = [spend("rent", "2027-01-20", 450_000), income("bonus", "2027-02-01", 400_000), part("a", "2027-02-10", 100_000)]
        #expect(plan(events).check(events[2]) == .clear(lowest: 350_000, date: "2027-02-10", floor: 100_000,
                                                        through: "2027-12-01", unknownAmounts: 0))
    }

    @Test("one already past is paid from today, and an amount not set is counted")
    func overdue() {
        let late = part("a", "2026-12-20", 100_000)
        let fee = RoadmapEvent(id: "fee", date: "2027-03-01", title: "Fee", direction: .outflow, amount: nil)
        #expect(plan([late, fee]).check(late) == .clear(lowest: 400_000, date: "2027-01-15", floor: 100_000,
                                                        through: "2027-12-01", unknownAmounts: 1))
    }

    @Test("what stops the check is named, and nothing is suggested")
    func cannotSay() {
        let event = part("a", "2027-02-10", 1_000)
        #expect(LoanPlan(loan: loan(), finance: nil, today: "2027-01-15").check(event) == .noRoadmap)
        #expect(plan([event], opening: false).check(event) == .noOpeningBalance)
        #expect(plan([event], floor: nil).check(event) == .noFloor)
        let unpriced = part("u", "2027-02-10", nil)
        #expect(plan([unpriced]).check(unpriced) == .noAmount)
        let far = part("f", "2028-01-01", 1_000)
        #expect(plan([far]).check(far) == .noIncomeListed(through: "2027-12-01"))
        #expect(!plan([far]).check(far).isClear)
    }
}
