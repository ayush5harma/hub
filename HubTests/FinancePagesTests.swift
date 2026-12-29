import XCTest
import HubCore
@testable import Hub

/// The rules behind the redesigned Finance pages: what the cash chart draws, what an unknown
/// amount does to it, the 14-day window, the loan chart and its goal line. Synthetic values only.
@MainActor final class FinancePagesTests: XCTestCase {
    /// A date in another year than today's carries its year, so "today" is pinned to the fixtures' year
    /// or the expected wording would change on 1 January.
    override func invokeTest() {
        HubFormat.$todayOverride.withValue("2026-11-16") { super.invokeTest() }
    }

    private let today = "2026-11-16"

    private func roadmap(floor: Double? = 300_000, events: [RoadmapEvent]) -> FinanceRoadmap {
        FinanceRoadmap(asOf: "2026-11-01", openingBalance: RoadmapBalance(amount: 600_000, asOf: "2026-11-01"), reserveFloor: floor, events: events)
    }

    // MARK: Cash

    func testRunningBalanceFollowsTheEngineAndSkipsNeutralSkippedAndAlreadyInsideItems() {
        let model = RoadmapCashModel(roadmap: roadmap(events: [
            RoadmapEvent(id: "inside", date: "2026-11-01", title: "On the opening day", direction: .outflow, amount: 99_999),
            RoadmapEvent(id: "a", date: "2026-11-20", title: "Out", direction: .outflow, amount: 200_000),
            RoadmapEvent(id: "b", date: "2026-11-25", title: "In", direction: .inflow, amount: 50_000),
            RoadmapEvent(id: "skipped", date: "2026-11-26", title: "Skipped", direction: .outflow, amount: 1_000_000, status: .skipped),
            RoadmapEvent(id: "note", date: "2026-11-27", title: "Neutral", direction: .neutral, amount: 5),
        ]), today: today)
        XCTAssertEqual(model.steps.map(\.balance), [400_000, 450_000])
    }

    func testAnUnknownAmountIsAHollowPointNeverZero() throws {
        let model = RoadmapCashModel(roadmap: roadmap(events: [
            RoadmapEvent(id: "a", date: "2026-11-20", title: "Out", direction: .outflow, amount: 200_000),
            RoadmapEvent(id: "u", date: "2026-11-22", title: "Unknown", direction: .outflow, amount: nil),
            RoadmapEvent(id: "b", date: "2026-12-20", title: "In", direction: .inflow, amount: 100_000),
        ]), today: today)
        XCTAssertNil(model.steps[1].balance)
        let chart = try XCTUnwrap(model.chart(.sixMonths))
        XCTAssertEqual(chart.unknownCount, 1)
        let hollow = chart.points.filter { $0.value == nil }
        XCTAssertEqual(hollow.count, 1, "the bucket with the unknown amount is a gap with a lower bound")
        XCTAssertEqual(hollow.first?.lowerBound, 400_000)
        XCTAssertFalse(chart.points.contains { $0.value == 0 || $0.lowerBound == 0 }, "no zero is invented")
        XCTAssertEqual(chart.lowest?.balance, 400_000)
        XCTAssertEqual(chart.lowest?.iso, "2026-11-20")
    }

    func testNoOpeningBalanceMeansNoChart() {
        var plan = roadmap(events: [RoadmapEvent(id: "a", date: "2026-11-20", title: "Out", direction: .outflow, amount: 10)])
        plan.openingBalance = nil
        let model = RoadmapCashModel(roadmap: plan, today: today)
        XCTAssertFalse(model.hasOpening)
        XCTAssertTrue(model.steps.isEmpty)
        XCTAssertNil(model.chart(.sixMonths))
    }

    func testTheLowestPointMatchesTheEngineTroughOnTheExampleRoadmap() throws {
        let plan = try XCTUnwrap(PlanStore.bundledPlan().financeWorkspace?.roadmap)
        let model = RoadmapCashModel(roadmap: plan, today: "2026-11-01")
        let engine = try XCTUnwrap(RoadmapEngine.trough(plan))
        let chart = try XCTUnwrap(model.chart(.year))
        XCTAssertEqual(chart.lowest?.balance, engine.balance)
        XCTAssertEqual(chart.lowest?.iso, engine.date)
    }

    func testALowBelowZeroYearsOutIsOnTheChartThatOpensAndIsDrawnUnderZero() throws {
        let plan = roadmap(events: [
            RoadmapEvent(id: "a", date: "2026-11-20", title: "Out", direction: .outflow, amount: 100_000),
            RoadmapEvent(id: "big", date: "2029-01-05", title: "Out", direction: .outflow, amount: 900_000),
            RoadmapEvent(id: "in", date: "2029-01-28", title: "In", direction: .inflow, amount: 100_000),
        ])
        let model = RoadmapCashModel(roadmap: plan, today: today)
        XCTAssertEqual(model.openingRange, .all, "the low is outside a year")
        XCTAssertEqual(try XCTUnwrap(model.chart(.year)).lowest?.balance, 500_000)
        let chart = try XCTUnwrap(model.chart(model.openingRange))
        XCTAssertEqual(chart.lowest?.balance, -400_000)
        XCTAssertEqual(chart.points.compactMap(\.value).min(), -400_000, "the dip is a point of its own, not lost in a month")
        XCTAssertEqual(chart.points.map { ChartBucketing.isoString($0.date) },
                       ["2026-11-16", "2026-11-20", "2029-01-05", "2029-01-28"])
    }

    func testTheChartOpensOnTheShortestRangeThatHoldsTheLow() {
        func range(lowOn date: String) -> ChartRange {
            RoadmapCashModel(roadmap: roadmap(events: [RoadmapEvent(id: "a", date: date, title: "Out", direction: .outflow, amount: 1)]),
                             today: today).openingRange
        }
        XCTAssertEqual(range(lowOn: "2027-03-01"), .sixMonths)
        XCTAssertEqual(range(lowOn: "2027-09-01"), .year)
        XCTAssertEqual(range(lowOn: "2028-09-01"), .all)
    }

    func testTheAxisWritesAYearOnlyWhereItChanges() throws {
        func day(_ iso: String) throws -> Date { try XCTUnwrap(ChartBucketing.date(iso)) }
        let now = try day("2026-11-16")
        XCTAssertNil(HubChart.ticks(span: try day("2026-02-01")...(try day("2026-12-01")), unit: .month, today: now, count: 6),
                     "inside this year the system's labels carry no year")
        let ticks = try XCTUnwrap(HubChart.ticks(span: try day("2026-11-16")...(try day("2027-05-10")), unit: .week, today: now, count: 6))
        XCTAssertEqual(ticks.dates.map(ChartBucketing.isoString),
                       ["2026-12-01", "2027-01-01", "2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01"])
        let labels = ticks.dates.map { date in
            HubChart.axisText(date, unit: ticks.unit, span: nil, today: now, previous: ticks.dates.last { $0 < date })
        }
        XCTAssertEqual(labels, ["Dec", "Jan\n2027", "Feb", "Mar", "Apr", "May"])
        let years = try XCTUnwrap(HubChart.ticks(span: try day("2026-11-16")...(try day("2046-11-30")), unit: .month, today: now, count: 6))
        XCTAssertEqual(years.unit, .year)
        XCTAssertLessThanOrEqual(years.dates.count, 6)
    }

    // MARK: Days

    func testDayPhrases() {
        XCTAssertEqual(FinanceDays.between("2026-11-16", "2026-11-25"), 9)
        XCTAssertEqual(FinanceDays.phrase(0), "Today")
        XCTAssertEqual(FinanceDays.phrase(9), "In 9 days")
        XCTAssertEqual(FinanceDays.phrase(-3), "3 days ago")
        XCTAssertNil(FinanceDays.between("nope", "2026-11-25"))
    }

    // MARK: To do

    func testTheMoneyPagesListEveryLateThingAndOnlyMoneyAhead() {
        let items = [OverdueItem(kind: .loanInterest, sourceID: "late-home", title: "A", date: "2026-11-01"),
                     OverdueItem(kind: .checkpoint, sourceID: "late-health", title: "B", date: "2026-11-02"),
                     OverdueItem(kind: .tax, sourceID: "late-money", title: "C", date: "2026-11-03"),
                     OverdueItem(kind: .task, sourceID: "home-ahead", title: "D", date: "2026-11-20"),
                     OverdueItem(kind: .roadmap, sourceID: "money-ahead", title: "E", date: "2026-11-20")]
        XCTAssertEqual(FinanceToDo.rows(items, today: today).map(\.sourceID),
                       ["late-money", "late-home", "late-health", "money-ahead"])
    }

    // MARK: Destination rows

    func testRowStatusesSayWhatEachPartHoldsOrThatItIsMissing() {
        XCTAssertEqual(FinanceRowStatus.roadmap(nil, todos: [], today: today), "No roadmap on this \(HubDevice.phone)")
        let saved = roadmap(events: [])
        XCTAssertEqual(FinanceRowStatus.roadmap(saved, todos: [OverdueItem(kind: .roadmap, sourceID: "a", title: "A", date: "2026-11-01"),
                                                               OverdueItem(kind: .tax, sourceID: "b", title: "B", date: "2026-11-18")],
                                                today: today), "1 thing overdue, 1 more due this week.")
        XCTAssertEqual(FinanceRowStatus.roadmap(saved, todos: [], today: today), "Nothing due this week.")
        // The list runs further ahead than a week; the sentence says "this week" and counts only that.
        XCTAssertEqual(FinanceRowStatus.roadmap(saved, todos: [OverdueItem(kind: .roadmap, sourceID: "a", title: "A", date: "2026-11-01"),
                                                               OverdueItem(kind: .tax, sourceID: "b", title: "B", date: "2026-12-30")],
                                                today: today), "1 thing overdue.")
        XCTAssertEqual(FinanceRowStatus.investments(total: nil, count: 0, asOf: nil), HoldingsTaxPage.howHoldingsArrive)
        XCTAssertEqual(FinanceRowStatus.investments(total: 250_000, count: 2, asOf: "2026-11-01"), "₹2.5 L across 2 holdings, as of 1 Nov")
        XCTAssertEqual(FinanceRowStatus.tax(nil), "Not set up yet")
        XCTAssertEqual(FinanceRowStatus.held([]), "Nothing recorded")
        XCTAssertEqual(FinanceRowStatus.cards(nil, hasCards: false), "No cards set up on this \(HubDevice.phone)")
        XCTAssertEqual(FinanceRowStatus.cards(nil, hasCards: true), "Nothing due")
        XCTAssertEqual(FinanceRowStatus.job(nil, today: today), "Look for a higher-paying job")
        XCTAssertEqual(FinanceRowStatus.loan(HomeLoanModel(FinanceWorkspace(), loan: nil), sanction: nil), "Add the loan to see when you are debt-free")
    }

    // MARK: Fields that start empty

    func testAStoredZeroShowsAsNotTypedUntilAZeroIsTyped() {
        XCTAssertNil(OffsetCalculatorView.shown(0, typedZero: false))
        XCTAssertEqual(OffsetCalculatorView.shown(0, typedZero: true), 0, "no fee is a real answer")
        XCTAssertEqual(OffsetCalculatorView.shown(2_50_000, typedZero: false), 2_50_000)
    }

    func testANewTaxLotHasNoUnitsOrCostAndASavedFreeOneKeepsItsZeroCost() {
        let new = TaxLotEditor.figures(TaxLot(instrument: "", acquiredOn: "", units: 0, unitCost: 0))
        XCTAssertNil(new.units)
        XCTAssertNil(new.unitCost)
        XCTAssertNil(new.exitLoad, "no exit load is a figure to confirm, not a default")
        let bonus = TaxLotEditor.figures(TaxLot(instrument: "Example bonus units", acquiredOn: "2026-01-01", units: 10, unitCost: 0))
        XCTAssertEqual(bonus.units, 10)
        XCTAssertEqual(bonus.unitCost, 0)
    }

    // MARK: Home loan

    private func sanction() -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-10-01", sanctionedAmount: 7_500_000,
                       annualRate: 8.5, rateBasis: "Floating", tenureMonths: 240, moratoriumMonths: 2, emi: 65_087,
                       firstEMIDate: "2026-12-31", draws: [HomeDraw(id: "a", plannedDate: "2026-10-01", amount: 7_500_000, status: .drawn)])
    }

    private func finance(goal: String? = "2045-12") -> FinanceWorkspace {
        var finance = FinanceWorkspace()
        finance.roadmap = roadmap(events: (0..<48).map { month in
            RoadmapEvent(id: "p\(month)", date: LoanPayoffEngine.addingMonths("2027-01-05", month), title: "Prepayment",
                         kind: .prepayment, direction: .outflow, amount: 25_000)
        })
        finance.repayment.debtFreeGoal = goal
        return finance
    }

    func testTheLoanChartDrawsThePlanBesideTheEMIAlone() throws {
        let model = HomeLoanModel(finance(), loan: sanction(), today: today)
        let chart = try XCTUnwrap(model.chart())
        XCTAssertEqual(chart.series.map(\.id), ["current", "emi"], "no job search figures, so no third line")
        XCTAssertEqual(chart.goalRule?.label, "Goal")
        let balances = chart.series[0].values.compactMap(\.value)
        XCTAssertEqual(balances, balances.sorted(by: >), "the balance only falls")
        XCTAssertNotNil(model.payoffText)
    }

    func testWithoutASanctionNothingIsClaimed() {
        let model = HomeLoanModel(finance(), loan: nil, today: today)
        XCTAssertNil(model.plan.onPlan)
        XCTAssertNil(model.chart())
        XCTAssertNil(model.payoffText)
        XCTAssertEqual(model.goalStatus, .planUnknown(.loanIncomplete))
        XCTAssertTrue(model.miniBalances().isEmpty)
        XCTAssertEqual(HomeLoanPage.cannotSay(model.plan), "Add your home loan to see when you will be debt-free.")
    }

    func testGoalWords() throws {
        XCTAssertEqual(LoanGoalWords.line(goal: "2032-10", status: .ahead(months: 10), extra: nil),
                       "Goal Oct 2032: on track, 10 mo early")
        XCTAssertEqual(LoanGoalWords.line(goal: "2032-10", status: .behind(months: 14), extra: 5_000),
                       "Goal Oct 2032: misses by 1 yr 2 mo\n\(HubFormat.fullRupees(5_000)) more a month closes the gap")
        XCTAssertEqual(LoanGoalWords.line(goal: nil, status: .notSet, extra: nil), "Set a debt-free goal")
        XCTAssertNil(LoanGoalWords.badge(.notSet))
        XCTAssertEqual(DebtFreeGoalField.text(year: 2032, month: 10), "2032-10")
        XCTAssertEqual(DebtFreeGoalField.suggestion(from: ChartBucketing.date("2026-11-16") ?? Date()), "2032-11")
    }

    // MARK: The bank's sanction

    func testTheSanctionRowsShowTheBanksFiguresAndTheRateInForce() {
        var sanction = HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-08-01",
                                      sanctionedAmount: 60_00_000, annualRate: 8.5, rateBasis: "Floating", tenureMonths: 240,
                                      moratoriumMonths: 24, emi: 52_000, firstEMIDate: "2028-09-05")
        let rows = HomeLoanSanctionRow.rows(sanction, today: today)
        XCTAssertEqual(rows.map(\.title), ["Sanctioned amount", "Interest rate now", "EMI at sanction", "Term", "First EMI"])
        XCTAssertEqual(rows[0].value, "₹60,00,000")
        XCTAssertEqual(rows[1].value, "8.5% a year")
        XCTAssertEqual(rows[1].detail, "As sanctioned")
        XCTAssertEqual(rows[2].value, "₹52,000")
        sanction.rateChanges = [HomeLoanRateChange(id: "r", effectiveFrom: "2026-10-01", annualRate: 8.25)]
        sanction.account = HomeLoanAccount(asOf: "2026-11-01", outstanding: 10_00_000)
        let later = HomeLoanSanctionRow.rows(sanction, today: today)
        XCTAssertEqual(later[1].value, "8.25% a year")
        XCTAssertEqual(later[1].detail, "Since 1 Oct 2026")
        XCTAssertEqual(later.last?.title, "Outstanding")
        XCTAssertEqual(later.last?.detail, "Statement of 1 Nov 2026")
    }

    // MARK: Cards

    func testACardWithNoRecordedSpendReadsNotSetNotZero() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = CardsStore(directory: url, seed: (try CardsSeed.bundledExample(), false))
        let overview = CardsOverview(store: store, today: today)
        let credit = overview.summaries.filter { !$0.profile.isDebit && $0.current != nil }
        XCTAssertFalse(credit.isEmpty)
        for summary in credit where summary.current?.eligibleSpendINR == 0 && summary.current?.excludedSpendINR == 0 {
            XCTAssertNil(summary.cycleReward.value, "\(summary.profile.nickname) has no spend this cycle")
        }
    }
}
