import Foundation
import XCTest
@testable import HubCore

final class RewardsEngineTests: XCTestCase {
    private typealias F = CardFixtures
    private let axisCard = F.profile("axis", "axis-airtel", network: .mastercard, limit: 100_000, cycleEndDay: 11)

    private func one(_ rewards: [CardCycleRewards]) throws -> CardCycleRewards {
        XCTAssertEqual(rewards.count, 1)
        return try XCTUnwrap(rewards.first)
    }

    private func rule(_ r: CardCycleRewards, _ id: String) -> CardRuleTotal? { r.rules.first { $0.ruleId == id } }

    // MARK: cycles

    func testCycleAssignmentAcrossMonthEnds() {
        func c(_ date: String, endDay: Int?, statements: [CardStatement] = []) -> String {
            let p = CardProfile(id: "x", productKey: "p", nickname: "x", cycleEndDay: endDay)
            let cycle = RewardsEngine.cycle(containing: date, profile: p, statements: statements)
            return "\(cycle?.start ?? "-")..\(cycle?.end ?? "-")"
        }
        XCTAssertEqual(c("2026-07-12", endDay: 11), "2026-07-12..2026-08-11")
        XCTAssertEqual(c("2026-07-11", endDay: 11), "2026-06-12..2026-07-11")
        XCTAssertEqual(c("2026-12-25", endDay: 22), "2026-12-23..2027-01-22")
        XCTAssertEqual(c("2026-02-15", endDay: 31), "2026-02-01..2026-02-28")
        XCTAssertEqual(c("2026-03-01", endDay: 30), "2026-03-01..2026-03-30", "a cycle after a short February starts on 1 March")
        XCTAssertEqual(c("2026-02-10", endDay: nil), "2026-02-01..2026-02-28")
        let s = CardStatement(id: "s", cardId: "x", kind: .monthly, periodStart: "2026-08-14", periodEnd: "2026-08-22", importedAt: "",
                              reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        XCTAssertEqual(c("2026-08-15", endDay: 22, statements: [s]), "2026-08-14..2026-08-22", "a printed period wins")
    }

    func testInventedPeriodWithoutStatementDateIsIgnored() {
        let p = CardProfile(id: "x", productKey: "p", nickname: "x", cycleEndDay: 11)
        func statement(_ start: String, _ end: String, statementDate: String? = nil) -> CardStatement {
            CardStatement(id: "s-\(end)", cardId: "x", kind: .monthly, periodStart: start, periodEnd: end, statementDate: statementDate,
                          importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        }
        let invented = statement("2026-07-12", "2026-08-07")
        let c = RewardsEngine.cycle(containing: "2026-08-05", profile: p, statements: [invented])
        XCTAssertEqual(c.map { "\($0.start)..\($0.end)" }, "2026-07-12..2026-08-11", "the profile's cycle, not the invented one")
        XCTAssertNil(c?.statementId)
        XCTAssertNil(RewardsEngine.trustedPeriod(invented, profile: p))
        // Dated, or ending on the cycle end day (clamped in short months), the printed period is used.
        XCTAssertEqual(RewardsEngine.cycle(containing: "2026-08-05", profile: p,
                                           statements: [statement("2026-07-14", "2026-08-07", statementDate: "2026-08-07")])?.end, "2026-08-07")
        XCTAssertEqual(RewardsEngine.cycle(containing: "2026-08-05", profile: p, statements: [statement("2026-07-12", "2026-08-11")])?.statementId,
                       "s-2026-08-11")
        let feb = CardProfile(id: "x", productKey: "p", nickname: "x", cycleEndDay: 30)
        XCTAssertNotNil(RewardsEngine.trustedPeriod(statement("2026-01-31", "2026-02-28"), profile: feb))
        let noDay = CardProfile(id: "x", productKey: "p", nickname: "x")
        XCTAssertNotNil(RewardsEngine.trustedPeriod(invented, profile: noDay), "with no cycle end day the period is taken as printed")

        // Rows on both sides of the invented end land in one cycle.
        let txns = [F.txn("x", "2026-08-05", 1_000), F.txn("x", "2026-08-10", 1_000)]
        let set = CardRuleSet(productKey: "p", issuer: "", product: "", rewardCurrency: .cashback,
                              earn: [CardEarnRule(id: "base", label: "1%", isBase: true, rate: 0.01)])
        let all = RewardsEngine.cycleRewards(profile: p, ruleSet: set, transactions: txns, statements: [invented], today: "2026-08-20")
        XCTAssertEqual(all.map(\.cycle.end), ["2026-08-11"])
        XCTAssertEqual(all.first?.expectedCashINR, 20)
    }

    // MARK: Axis

    func testAxisTermsWorkedExample() throws {
        let txns = [F.txn("axis", "2026-09-15", 25_000),
                    F.txn("axis", "2026-09-16", 2_500, merchant: "airtel", category: .telecom, paidVia: .airtelThanks),
                    F.txn("axis", "2026-09-17", 4_000, category: .utilities, paidVia: .airtelThanks)]
        let r = try one(RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-09-20"))
        XCTAssertEqual(rule(r, "base")?.capped, 250)
        XCTAssertEqual(rule(r, "airtel")?.uncapped, 625)
        XCTAssertEqual(rule(r, "airtel")?.capped, 500)
        XCTAssertEqual(rule(r, "utility")?.uncapped, 400)
        XCTAssertEqual(rule(r, "utility")?.capped, 250)
        XCTAssertNotNil(rule(r, "airtel")?.capReason)
        XCTAssertEqual(r.expectedCashINR, 1_000)
        XCTAssertEqual(r.expectedOnStatement, 1_000)
        XCTAssertEqual(r.expectedValueINR, 1_000)
    }

    func testAxisAirtelEarnsNothingWithoutBaseSpend() throws {
        let txns = [F.txn("axis", "2026-09-16", 2_500, merchant: "airtel", category: .telecom, paidVia: .airtelThanks)]
        let r = try one(RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-09-20"))
        XCTAssertEqual(rule(r, "airtel")?.capped, 0)
        XCTAssertEqual(r.expectedCashINR, 0)
    }

    func testAxisZeroRateOutsideAirtelThanksExclusionsAndPartnerCaps() throws {
        let txns = [F.txn("axis", "2026-09-15", 1_000),
                    F.txn("axis", "2026-09-15", 1_650, merchant: "airtel", category: .telecom, paidVia: .cardDirect),
                    F.txn("axis", "2026-09-16", 2_000, category: .fuel),
                    F.txn("axis", "2026-09-17", 3_000, merchant: "zomato", category: .foodDelivery),
                    F.txn("axis", "2026-09-18", 400, merchant: "blinkit", category: .quickCommerce),
                    F.txn("axis", "2026-09-19", 600, merchant: "blinkit", category: .quickCommerce)]
        let r = try one(RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-09-20"))
        XCTAssertEqual(rule(r, "telecom-utility-elsewhere")?.capped, 0)
        XCTAssertEqual(r.excludedSpendINR, 2_000)
        XCTAssertNil(r.rules.first { $0.netSpendINR == 2_000 })
        XCTAssertEqual(rule(r, "partner")?.uncapped, 360, "300 Zomato + 0 below Rs 499 + 60 Blinkit")
        XCTAssertEqual(rule(r, "partner")?.capped, 260, "Rs 200 per partner per month")
        XCTAssertEqual(rule(r, "base")?.netSpendINR, 5_000, "partner spend earns base 1% too, the Rs 400 order included")
        XCTAssertEqual(r.unmatchedSpendINR, 0)
        XCTAssertEqual(r.expectedCashINR, 310)
        XCTAssertEqual(r.expectedOnStatement, 50, "partner value-back goes to the partner wallet, not the statement")
    }

    func testAxisPartnerValueBackStacksOnBaseAndRaisesTheAirtelCap() throws {
        // Shaped like the Sep 2026 evidence: the base credit is 1% of the cycle's Zomato/Blinkit spend.
        let txns = [F.txn("axis", "2026-08-20", 2_600.05, merchant: "zomato", category: .foodDelivery),
                    F.txn("axis", "2026-08-25", 2_700.07, merchant: "blinkit", category: .quickCommerce),
                    F.txn("axis", "2026-08-28", 1_650, merchant: "airtel", category: .telecom, paidVia: .airtelThanks)]
        var octRow = F.txn("axis", "2026-10-01", 10, category: .rent)
        octRow.statementId = "oct"
        let oct = CardStatement(id: "oct", cardId: "axis", kind: .monthly, periodStart: "2026-09-12", periodEnd: "2026-10-11",
                                statementDate: "2026-10-12",
                                rewardLines: [CardRewardLine(kind: .cashback, label: "Cashback credit Sep26-Base 1%:53~TELECOM:106",
                                                             amount: 159, unit: .inr)],
                                importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        // The next statement is in, so the Sep cycle is past its credit lag and checkable.
        let nov = CardStatement(id: "nov", cardId: "axis", kind: .monthly, periodStart: "2026-10-12", periodEnd: "2026-11-11",
                                statementDate: "2026-11-12", importedAt: "",
                                reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns + [octRow], statements: [oct, nov],
                                             today: "2026-11-15")
        let sep = try XCTUnwrap(all.first { $0.cycle.end == "2026-09-11" })
        XCTAssertEqual(rule(sep, "base")?.capped ?? 0, 53, accuracy: 0.001)
        XCTAssertEqual(rule(sep, "partner")?.capped, 400, "over Rs 200 per partner, capped at Rs 200 each")
        XCTAssertEqual(rule(sep, "airtel")?.capped ?? 0, 106, accuracy: 0.001, "2 x the base that now includes partner spend")
        XCTAssertEqual(sep.expectedOnStatement, 159)
        XCTAssertEqual(sep.expectedCashINR, 559)
        XCTAssertEqual(sep.creditedOnStatement, 159)
        XCTAssertEqual(sep.difference, 0)
        XCTAssertTrue(sep.checkable)
        XCTAssertFalse(sep.isShortfall)
    }

    func testAxisJulyShapedMonthMatchesItsCreditLabel() throws {
        // Base 3,100 -> 31; Airtel 1,650 via Thanks -> 412.50 capped at 2 x 31; utility 1,000 via Thanks -> 100 capped at 31.
        let txns = [F.txn("axis", "2026-06-20", 3_100),
                    F.txn("axis", "2026-06-25", 1_650, merchant: "airtel", category: .telecom, paidVia: .airtelThanks),
                    F.txn("axis", "2026-07-01", 1_000, category: .utilities, paidVia: .airtelThanks)]
        func statement(_ credited: Double) -> CardStatement {
            CardStatement(id: "aug", cardId: "axis", kind: .monthly, statementDate: nil, dueDate: "2026-09-01",
                          rewardLines: [CardRewardLine(kind: .cashback, label: "Cashback credit Jul26-NONTELECOM:31~TELECOM:62~OTHERS:31",
                                                       amount: credited, unit: .inr)],
                          importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        }
        var augRows = [F.txn("axis", "2026-08-11", 10)]
        augRows[0].statementId = "aug"
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns + augRows,
                                                 statements: [statement(124)], today: "2026-11-15")
        let july = try XCTUnwrap(all.first { $0.cycle.end == "2026-07-11" })
        XCTAssertEqual(rule(july, "base")?.capped, 31)
        XCTAssertEqual(rule(july, "airtel")?.capped, 62)
        XCTAssertEqual(rule(july, "utility")?.capped, 31)
        XCTAssertEqual(july.expectedOnStatement, 124)
        XCTAssertEqual(july.creditedOnStatement, 124)
        XCTAssertEqual(july.credited.first?.labelMonth, "2026-07")
        XCTAssertEqual(july.credited.first?.components.map(\.name), ["NONTELECOM", "TELECOM", "OTHERS"])
        XCTAssertTrue(july.checkable)
        XCTAssertFalse(july.isShortfall)

        let short = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns + augRows,
                                                   statements: [statement(100)], today: "2026-11-15")
        XCTAssertEqual(short.first { $0.cycle.end == "2026-07-11" }?.difference, -24)
        XCTAssertEqual(short.first { $0.cycle.end == "2026-07-11" }?.isShortfall, true)
        let small = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns + augRows,
                                                   statements: [statement(120)], today: "2026-11-15")
        XCTAssertEqual(small.first { $0.cycle.end == "2026-07-11" }?.isShortfall, false, "4 short is within the Rs 5 floor")
        let early = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns,
                                                   statements: [], today: "2026-07-20")
        XCTAssertEqual(early.first?.checkable, false, "inside the credit lag nothing is flagged")
        XCTAssertEqual(early.first?.isShortfall, false)
    }

    func testCycleWithNoSpendDataAndNoCoveringStatementIsNotCheckable() throws {
        // The Oct statement's credit line names Sep26, whose cycle (12 Aug - 11 Sep) has no rows and no statement of
        // its own, so the credit has nothing to be compared with. The Nov statement is in, so that is the only blocker.
        func statement(_ id: String, _ start: String, _ end: String, _ label: String?, _ amount: Double = 90) -> CardStatement {
            CardStatement(id: id, cardId: "axis", kind: .monthly, periodStart: start, periodEnd: end, statementDate: end,
                          rewardLines: label.map { [CardRewardLine(kind: .cashback, label: $0, amount: amount, unit: .inr)] } ?? [],
                          importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        }
        var octRow = F.txn("axis", "2026-10-01", 500)
        octRow.statementId = "oct"
        let oct = statement("oct", "2026-09-12", "2026-10-11", "Cashback credit Sep26-Base 1%:90")
        let nov = statement("nov", "2026-10-12", "2026-11-11", nil)
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: [octRow], statements: [oct, nov], today: "2026-12-20")
        let sep = try XCTUnwrap(all.first { $0.cycle.end == "2026-09-11" })
        XCTAssertNil(sep.cycle.statementId)
        XCTAssertEqual(sep.creditedOnStatement, 90, "the label is still credited to the cycle it names")
        XCTAssertEqual(sep.expectedOnStatement, 0)
        XCTAssertEqual(sep.difference, 90)
        XCTAssertFalse(sep.checkable)
        XCTAssertEqual(sep.uncheckableReason, "no spend data imported for this cycle")
        XCTAssertFalse(sep.isShortfall)
        // The cycle the Oct statement defines has a row and stays checkable once its credit lag (31 days) has passed.
        let octCycle = try XCTUnwrap(all.first { $0.cycle.end == "2026-10-11" })
        XCTAssertTrue(octCycle.checkable)
        XCTAssertNil(octCycle.uncheckableReason)

        // A statement that covers the cycle but lists no purchases is real data: zero spend, checkable.
        let emptySep = statement("sep", "2026-08-12", "2026-09-11", "Cashback credit", 10)
        let covered = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: [], statements: [emptySep, nov], today: "2026-12-20")
        let sepCovered = try XCTUnwrap(covered.first { $0.cycle.end == "2026-09-11" })
        XCTAssertEqual(sepCovered.cycle.statementId, "sep")
        XCTAssertEqual(sepCovered.difference, 10)
        XCTAssertTrue(sepCovered.checkable)
        XCTAssertNil(sepCovered.uncheckableReason)
    }

    func testEveryUncheckableCycleSaysWhy() throws {
        let txns = [F.txn("axis", "2026-06-20", 3_100)]
        let early = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-07-20")
        XCTAssertEqual(early.first?.uncheckableReason, "rewards for this cycle can post until 2026-08-11", "31 days after the cycle ends")
        let noLaterStatement = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-12-20")
        XCTAssertEqual(noLaterStatement.first?.checkable, false)
        XCTAssertEqual(noLaterStatement.first?.uncheckableReason, "no statement imported yet that is late enough to carry this cycle's credit")
        for c in early + noLaterStatement { XCTAssertEqual(c.checkable, c.uncheckableReason == nil) }
    }

    func testAnAnnualStatementNeitherMakesCyclesCheckableNorCountsAsTheLatestStatement() throws {
        let annual = CardStatement(id: "annual", cardId: "axis", kind: .annual, periodStart: "2026-04-01", periodEnd: "2027-03-31",
                                   statementDate: "2027-04-05", importedAt: "",
                                   reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        var fromAnnual = [F.txn("axis", "2026-06-20", 3_100), F.txn("axis", "2026-07-20", 2_000)]
        for i in fromAnnual.indices { fromAnnual[i].statementId = "annual" }
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: fromAnnual, statements: [annual], today: "2027-05-01")
        XCTAssertEqual(all.count, 2)
        for c in all {
            XCTAssertFalse(c.checkable)
            XCTAssertFalse(c.isShortfall, "nothing credited is not a shortfall when no monthly statement could carry it")
            XCTAssertEqual(c.uncheckableReason, "only an annual statement covers this cycle")
        }
        // A manual row's cycle is not covered by the annual statement, but the annual is still not late enough to count.
        let manual = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: [F.txn("axis", "2026-06-20", 3_100, manual: true)],
                                                statements: [annual], today: "2027-05-01")
        XCTAssertEqual(manual.first?.uncheckableReason, "no statement imported yet that is late enough to carry this cycle's credit")
    }

    func testRewardLabelParsing() {
        let base = RewardsEngine.parseRewardLabel("Cashback credit Sep26-Base 1%:17")
        XCTAssertEqual(base.month, "2026-09")
        XCTAssertEqual(base.components, [CardRewardLabelComponent(name: "Base 1%", amount: 17)])
        let june = RewardsEngine.parseRewardLabel("Cashback credit Jun26-TELECOM:24~OTHERS:12")
        XCTAssertEqual(june.month, "2026-06")
        XCTAssertEqual(june.components.map(\.amount), [24, 12])
        XCTAssertNil(RewardsEngine.parseRewardLabel("Reward points earned").month)
    }

    func testCreditedPrefersSummaryPointsAndSkipsBalanceLines() {
        let lines = [CardRewardLine(kind: .points, label: "Reward points earned", amount: 100, unit: .points),
                     CardRewardLine(kind: .points, label: "Bonus points", amount: 15, unit: .points),
                     CardRewardLine(kind: .points, label: "Opening balance", amount: 5_000, unit: .points),
                     CardRewardLine(kind: .points, label: "Closing Balance", amount: 5_115, unit: .points),
                     CardRewardLine(kind: .points, label: "Total available points", amount: 5_115, unit: .points),
                     CardRewardLine(kind: .cashback, label: "Cashback credited", amount: 20, unit: .inr),
                     CardRewardLine(kind: .cashback, label: "Available cashback", amount: 300, unit: .inr)]
        func statement(_ summary: CardRewardSummary?) -> CardStatement {
            CardStatement(id: "s", cardId: "d", kind: .monthly, periodEnd: "2026-09-15", rewardLines: lines, rewardSummary: summary,
                          importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        }
        let withSummary = RewardsEngine.creditedLines(statement(CardRewardSummary(pointsOpening: 5_000, pointsEarned: 120, pointsClosing: 5_120)))
        XCTAssertEqual(withSummary.filter { $0.line.unit == .points }.map(\.line.amount), [120], "the summary's earned points win")
        XCTAssertEqual(withSummary.filter { $0.line.unit == .inr }.map(\.line.amount), [20], "an available balance is not a credit")
        let linesOnly = RewardsEngine.creditedLines(statement(CardRewardSummary(pointsOpening: 5_000, pointsClosing: 5_115)))
        XCTAssertEqual(linesOnly.filter { $0.line.unit == .points }.map(\.line.amount), [100, 15])

        let p = F.profile("d", "hdfc-diners-privilege", network: .diners, cycleEndDay: 15)
        let r = RewardsEngine.cycleRewards(profile: p, ruleSet: F.diners, transactions: [F.txn("d", "2026-09-01", 6_000)],
                                           statements: [statement(CardRewardSummary(pointsEarned: 120))], today: "2026-09-20")
        XCTAssertEqual(r.first?.creditedOnStatement, 120)
        XCTAssertEqual(r.first?.expectedOnStatement, 120)
    }

    // MARK: Kiwi, points, refunds

    func testKiwiMonthlyCapIsOnePercentOfLimit() throws {
        let kiwi = F.profile("kiwi", "kiwi-neon", network: .rupay, limit: 10_000, cycleEndDay: 20)
        let txns = [F.txn("kiwi", "2026-09-01", 10_000, channel: .upiScan), F.txn("kiwi", "2026-09-02", 500, category: .utilities, channel: .upiScan)]
        let r = try one(RewardsEngine.cycleRewards(profile: kiwi, ruleSet: F.kiwi, transactions: txns, statements: [], today: "2026-09-10"))
        XCTAssertEqual(rule(r, "upi-scan")?.capped, 200)
        XCTAssertEqual(r.cardCap, 100)
        XCTAssertEqual(r.expectedCashINR, 100)
        XCTAssertEqual(r.excludedSpendINR, 500)
        var unknownLimit = kiwi
        unknownLimit.creditLimitINR = nil
        let u = try one(RewardsEngine.cycleRewards(profile: unknownLimit, ruleSet: F.kiwi, transactions: txns, statements: [], today: "2026-09-10"))
        XCTAssertTrue(u.cardCapUnknown)
        XCTAssertNil(u.cardCap)
        XCTAssertEqual(u.expectedCashINR, 200, "an unknown cap is shown as unknown, not as zero")
    }

    func testPointsRoundDownPerTransactionAndRefundsReduceTheSameRule() throws {
        let diners = F.profile("d", "hdfc-diners-privilege", network: .diners, cycleEndDay: 15)
        let txns = [F.txn("d", "2026-09-01", 399), F.txn("d", "2026-09-02", 200), F.txn("d", "2026-09-03", 199),
                    F.txn("d", "2026-09-04", 200, direction: .credit, kind: .refund),
                    F.txn("d", "2026-09-05", 5_000, direction: .credit, kind: .payment)]
        let r = try one(RewardsEngine.cycleRewards(profile: diners, ruleSet: F.diners, transactions: txns, statements: [], today: "2026-09-10"))
        XCTAssertEqual(rule(r, "base")?.uncapped, 4)
        XCTAssertEqual(rule(r, "base")?.netSpendINR, 598)
        XCTAssertEqual(r.expectedPoints, 4)
        XCTAssertEqual(r.expectedValueINR ?? 0, 0.8, accuracy: 0.0001)
    }

    func testUnknownPointValueOrRateLeavesValueUnknown() throws {
        var set = F.diners
        set.pointValue = nil
        let p = F.profile("d", "hdfc-diners-privilege", cycleEndDay: 15)
        let r = try one(RewardsEngine.cycleRewards(profile: p, ruleSet: set, transactions: [F.txn("d", "2026-09-01", 1_000)], statements: [], today: "2026-09-10"))
        XCTAssertEqual(r.expectedPoints, 20)
        XCTAssertNil(r.expectedValueINR)
        set.earn = [CardEarnRule(id: "x", label: "3x", isBase: true, creditedTo: .points)]
        let x = try one(RewardsEngine.cycleRewards(profile: p, ruleSet: set, transactions: [F.txn("d", "2026-09-01", 1_000)], statements: [], today: "2026-09-10"))
        XCTAssertEqual(x.rules.first?.rateKnown, false)
        XCTAssertNil(x.expectedValueINR)
        XCTAssertFalse(x.checkable)
    }

    func testYearCapCarriesAcrossCycles() throws {
        var set = F.axis
        set.earn = [CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01, caps: [CardCap(period: .year, kind: .absolute, amountINR: 300)])]
        let txns = [F.txn("axis", "2026-08-01", 20_000), F.txn("axis", "2026-09-01", 20_000), F.txn("axis", "2027-01-01", 20_000)]
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2027-02-01")
        XCTAssertEqual(all.map(\.expectedCashINR), [200, 100, 200], "the 2027 cycle starts a new year")
    }

    private func cashback(_ earn: [CardEarnRule]) -> CardRuleSet {
        CardRuleSet(productKey: "axis-airtel", issuer: "", product: "", rewardCurrency: .cashback, earn: earn, creditLagDays: 31)
    }

    func testAMonthCapIsACalendarMonthCarriedAcrossCycles() throws {
        // Cycles end on the 11th, so the cycle ending 11 Oct holds parts of September and October.
        let set = cashback([CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01,
                                         caps: [CardCap(period: .month, kind: .absolute, amountINR: 100)])])
        let txns = [F.txn("axis", "2026-09-20", 8_000), F.txn("axis", "2026-10-05", 8_000), F.txn("axis", "2026-10-20", 8_000)]
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2026-11-20")
        XCTAssertEqual(all.map(\.cycle.end), ["2026-10-11", "2026-11-11"])
        XCTAssertEqual(all.map(\.expectedCashINR), [160, 20], "Rs 80 in each of Sep and Oct, then Oct has Rs 20 left")
        XCTAssertEqual(all[1].rules.first?.capReason, "Capped at ₹100 per calendar month")
    }

    func testCapsThatCannotBeAppliedAreReportedAsNotKnown() throws {
        let unknownPeriod = cashback([CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01,
                                                   caps: [CardCap(period: .unknown, kind: .absolute, amountINR: 50)])])
        let noAmount = cashback([CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01,
                                              caps: [CardCap(period: .txn, kind: .absolute)])])
        let statement = CardStatement(id: "dec", cardId: "axis", kind: .monthly, periodStart: "2026-11-12", periodEnd: "2026-12-11",
                                      statementDate: "2026-12-11", importedAt: "",
                                      reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        for (what, set) in [("unknown period", unknownPeriod), ("txn cap without an amount", noAmount)] {
            let r = try one(RewardsEngine.cycleRewards(profile: axisCard, ruleSet: set, transactions: [F.txn("axis", "2026-09-20", 10_000)],
                                                       statements: [statement], today: "2027-01-20"))
            let base = try XCTUnwrap(rule(r, "base"))
            XCTAssertTrue(base.capUnknown, what)
            XCTAssertEqual(base.capped, 100, "not applied as if it were per cycle: \(what)")
            XCTAssertEqual(r.uncheckableReason, "a reward cap on this card is not known", what)
            XCTAssertFalse(r.isShortfall, what)
        }
    }

    func testAQuarterCapRecordsWhatWasLeftAfterTheMultipleOfBaseTrim() throws {
        let set = cashback([
            CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01),
            CardEarnRule(id: "airtel", label: "Airtel", priority: 20, match: CardMatch(categories: [.telecom]), rate: 0.25,
                         caps: [CardCap(period: .quarter, kind: .absolute, amountINR: 1_000),
                                CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "base", multiple: 2)]),
        ])
        let txns = [F.txn("axis", "2026-07-15", 10_000), F.txn("axis", "2026-07-16", 4_000, category: .telecom),
                    F.txn("axis", "2026-08-15", 50_000), F.txn("axis", "2026-08-16", 4_000, category: .telecom)]
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2026-09-20")
        XCTAssertEqual(all.map(\.cycle.end), ["2026-08-11", "2026-09-11"], "both cycles end in the third quarter")
        XCTAssertEqual(all.compactMap { rule($0, "airtel")?.capped }, [200, 800],
                       "the quarter used Rs 200 in the first cycle, not the Rs 1,000 before the 2x base cap")
    }

    func testAPerMerchantQuarterCapIsTrackedPerMerchant() throws {
        let set = cashback([CardEarnRule(id: "partner", label: "Partners", isBase: true, rate: 0.10,
                                         caps: [CardCap(period: .quarter, kind: .absolute, amountINR: 100, perMerchant: true)])])
        let txns = [F.txn("axis", "2026-07-15", 800, merchant: "zomato"), F.txn("axis", "2026-07-16", 500, merchant: "blinkit"),
                    F.txn("axis", "2026-08-15", 800, merchant: "zomato"), F.txn("axis", "2026-08-16", 500, merchant: "blinkit")]
        let all = RewardsEngine.cycleRewards(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2026-09-20")
        XCTAssertEqual(all.map(\.expectedCashINR), [130, 70], "Zomato has Rs 20 left of its Rs 100, Blinkit Rs 50")
    }

    func testManualRowsCountAndAreReportedAsProvisional() throws {
        let txns = [F.txn("axis", "2026-09-15", 1_000, manual: true), F.txn("axis", "2026-09-16", 1_000)]
        let r = try one(RewardsEngine.cycleRewards(profile: axisCard, ruleSet: F.axis, transactions: txns, statements: [], today: "2026-09-20"))
        XCTAssertEqual(r.expectedCashINR, 20)
        XCTAssertEqual(r.provisionalCount, 1)
    }

    // MARK: milestones

    func testDinersQuarterlyVoucherGapAndDaysLeft() {
        let p = F.profile("d", "hdfc-diners-privilege", network: .diners, cycleEndDay: 15)
        let txns = [F.txn("d", "2026-09-30", 50_000), F.txn("d", "2026-10-05", 100_000), F.txn("d", "2026-11-01", 25_000),
                    F.txn("d", "2026-11-02", 5_000, direction: .credit, kind: .refund), F.txn("d", "2026-11-03", 9_000, category: .fuel)]
        let m = RewardsEngine.milestoneProgress(F.diners.milestones[0], profile: p, ruleSet: F.diners, transactions: txns,
                                                statements: [], today: "2026-11-15")
        XCTAssertEqual(m.windowStart, "2026-10-01")
        XCTAssertEqual(m.windowEnd, "2026-12-31")
        XCTAssertEqual(m.eligibleSpendINR, 120_000)
        XCTAssertEqual(m.gapINR, 30_000)
        XCTAssertEqual(m.daysLeft, 46)
        XCTAssertEqual(m.hits, 0)
        XCTAssertEqual(m.earnedINR, 0)
        let done = RewardsEngine.milestoneProgress(F.diners.milestones[0], profile: p, ruleSet: F.diners,
                                                   transactions: txns + [F.txn("d", "2026-11-10", 40_000, manual: true)],
                                                   statements: [], today: "2026-11-15")
        XCTAssertEqual(done.hits, 1)
        XCTAssertTrue(done.maxed)
        XCTAssertNil(done.gapINR)
        XCTAssertEqual(done.earnedINR, 1_500)
        XCTAssertTrue(done.provisionalIncluded)
    }

    func testCoralAnnualMilestoneRepeatsUpToTheYearlyMaximum() {
        var p = F.profile("c", "icici-coral", network: .rupay)
        p.anniversary = "04-01"
        p.chasingMilestoneIds = ["annual"]
        let some = [F.txn("c", "2026-03-31", 90_000), F.txn("c", "2026-05-01", 300_000), F.txn("c", "2026-10-01", 150_000)]
        let m = RewardsEngine.milestoneProgress(F.coral.milestones[0], profile: p, ruleSet: F.coral, transactions: some,
                                                statements: [], today: "2026-11-15")
        XCTAssertEqual(m.windowStart, "2026-04-01")
        XCTAssertEqual(m.windowEnd, "2027-03-31")
        XCTAssertEqual(m.eligibleSpendINR, 450_000)
        XCTAssertEqual(m.hits, 3)
        XCTAssertEqual(m.earnedPoints, 4_000)
        XCTAssertEqual(m.nextThresholdINR, 500_000)
        XCTAssertEqual(m.gapINR, 50_000)
        XCTAssertTrue(m.chasing)
        let lots = RewardsEngine.milestoneProgress(F.coral.milestones[0], profile: p, ruleSet: F.coral,
                                                   transactions: [F.txn("c", "2026-06-01", 1_200_000)], statements: [], today: "2026-11-15")
        XCTAssertEqual(lots.hits, 9)
        XCTAssertTrue(lots.maxed)
        XCTAssertEqual(lots.earnedPoints, 10_000)
        XCTAssertNil(lots.nextThresholdINR)
        p.anniversary = nil
        let unknown = RewardsEngine.milestoneProgress(F.coral.milestones[0], profile: p, ruleSet: F.coral, transactions: some,
                                                      statements: [], today: "2026-11-15")
        XCTAssertNil(unknown.windowStart)
        XCTAssertNil(unknown.eligibleSpendINR, "no anniversary: the card year is not known")
    }

    func testPartnerSpendCountsTowardMilestonesOnlyWhenItStacksOnBase() {
        var set = F.axis
        set.milestones = [CardMilestone(id: "m", label: "m", period: .month, thresholdINR: 10_000, reward: CardMilestoneReward(kind: .cashback, valueINR: 100))]
        let txns = [F.txn("axis", "2026-11-01", 3_000), F.txn("axis", "2026-11-02", 2_000, merchant: "zomato", category: .foodDelivery),
                    F.txn("axis", "2026-11-03", 1_000, category: .rent)]
        let stacked = RewardsEngine.milestones(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2026-11-15")
        XCTAssertEqual(stacked.first?.eligibleSpendINR, 5_000, "stacked partner spend is base spend")
        let i = set.earn.firstIndex { $0.id == "partner" }!
        set.earn[i].stacks = false
        set.earn[i].countsTowardBase = false
        let replacing = RewardsEngine.milestones(profile: axisCard, ruleSet: set, transactions: txns, statements: [], today: "2026-11-15")
        XCTAssertEqual(replacing.first?.eligibleSpendINR, 3_000)
    }

    func testStackingRuleDecodesAndDefaultsToFalse() throws {
        let rule = try JSONDecoder().decode(CardEarnRule.self, from: Data(#"{"id": "x", "rate": 0.1, "stacks": true}"#.utf8))
        XCTAssertTrue(rule.stacks)
        XCTAssertFalse(try JSONDecoder().decode(CardEarnRule.self, from: Data(#"{"id": "y"}"#.utf8)).stacks)
        XCTAssertEqual(F.axis.rule(for: CardSpendFacts(merchantKey: "zomato", category: .foodDelivery))?.id, "base")
        XCTAssertEqual(F.axis.stackingRules(for: CardSpendFacts(merchantKey: "zomato", category: .foodDelivery)).map(\.id), ["partner"])
        XCTAssertEqual(F.axis.rules(for: CardSpendFacts(merchantKey: "zomato", category: .fuel)).count, 0, "exclusions stop stacking too")
    }
}
