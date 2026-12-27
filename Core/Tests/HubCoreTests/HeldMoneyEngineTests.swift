import Foundation
import Testing
@testable import HubCore

// Held money: one test per fairness rule, on invented figures chosen so each
// day's interest can be checked by hand. The slab table pays 3.65% on the first 1 L and 7.3% above it,
// that is 0.01% and 0.02% a day: a balance of 3 L earns 10 + 40 = 50 a day, 1 L earns 10.

private let tiers = HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [
    HeldMoneySlab(upTo: 100_000, ratePercent: 3.65), HeldMoneySlab(upTo: nil, ratePercent: 7.3)
])

private func statement(_ from: String, _ to: String, balances: [(String, Double)],
                       credits: [(String, Double)] = []) -> HeldMoneyStatement {
    HeldMoneyStatement(importedOn: to, periodFrom: from, periodTo: to, accountLast4: "0042",
                       balances: balances.map { HeldMoneyBalance(date: $0.0, balance: $0.1) },
                       interestCredits: credits.map { HeldMoneyCredit(date: $0.0, amount: $0.1) })
}

private func entry(heldFrom: String = "2026-03-01", tax: Double = 0, statement: HeldMoneyStatement?,
                   payments: [HeldMoneyPayment] = [], tables: [HeldMoneyRateTable] = [tiers]) -> HeldMoney {
    HeldMoney(id: "held-example", person: "Example Person", accountLabel: "Example savings", accountLast4: "0042",
              principal: 100_000, heldFrom: heldFrom, taxRatePercent: tax, rateTables: tables, payments: payments,
              statement: statement)
}

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }

/// 3 L all March, no credit in it.
private let flatMarch = statement("2026-03-01", "2026-03-31", balances: [("2026-03-01", 300_000)])

@Suite("Held money: the fairness rules")
struct HeldMoneyEngineTests {
    @Test("Rule 2: each slab's rate applies only to the part of the balance inside it")
    func slabs() {
        let slabs = tiers.slabs
        #expect(HeldMoneyEngine.annualInterest(0, slabs: slabs) == 0)
        #expect(HeldMoneyEngine.annualInterest(-5_000, slabs: slabs) == 0)
        #expect(near(HeldMoneyEngine.annualInterest(50_000, slabs: slabs), 1_825))
        #expect(near(HeldMoneyEngine.annualInterest(100_000, slabs: slabs), 3_650))
        // 1 L at 3.65% and 2 L at 7.3%, not 3 L at the top rate.
        #expect(near(HeldMoneyEngine.annualInterest(300_000, slabs: slabs), 3_650 + 14_600))
    }

    @Test("Rules 3, 5 and 10: her share of each day from held-from to the day before the pay date, rounded once")
    func proportionalShare() {
        let result = HeldMoneyEngine.settlement(entry(statement: flatMarch), payOn: "2026-03-11")
        // 1 to 10 March: ten days of a third of 50.
        #expect(result.months.map(\.month) == ["2026-03"])
        #expect(result.months[0].daysHeld == 10)
        #expect(result.months[0].source == .accrued)
        #expect(near(result.interestGross, 500.0 / 3))
        #expect(result.interestGross != result.interestGross.rounded(), "kept unrounded inside")
        #expect(result.amountToPay == 100_167, "1,00,166.67 rounded once")
        #expect(near(result.perDayGross, 50.0 / 3))
        #expect(result.warnings.isEmpty)
    }

    @Test("Rule 4: on a day the balance is below her stake she earns as if her money had stayed, and the day is listed")
    func shortfall() {
        let dipped = statement("2026-03-01", "2026-03-31",
                               balances: [("2026-03-01", 300_000), ("2026-03-05", 50_000), ("2026-03-08", 300_000)])
        let result = HeldMoneyEngine.settlement(entry(statement: dipped), payOn: "2026-03-10")
        // 1-4 and 8-9 March at a third of 50; 5-7 March on a balance of 1 L, all hers: 10 a day.
        #expect(near(result.interestGross, 6 * 50.0 / 3 + 3 * 10))
        #expect(result.months[0].shortfallDays == 3)
        #expect(result.warnings.contains(.shortfall(days: ["2026-03-05", "2026-03-06", "2026-03-07"])))
    }

    @Test("Rules 1, 2 and 6: a credited month is scaled to the bank's credit, earns from the day after, and its credit day is not interest-bearing")
    func reconciliationAndCompounding() throws {
        // March's 31 days model 1,550; the bank credits 1,551 on 1 April, a gap of 1, inside the tolerance.
        let credited = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-04-01", 301_551)],
                                 credits: [("2026-04-01", 1_551)])
        let result = HeldMoneyEngine.settlement(entry(statement: credited), payOn: "2026-04-03")
        let march = try #require(result.months.first { $0.month == "2026-03" })
        #expect(march.source == .credited)
        #expect(near(try #require(march.scale), 1_551.0 / 1_550))
        #expect(near(march.accountInterest, 1_551))
        #expect(near(try #require(march.modelled), 1_550))
        #expect(near(march.herGross, 517), "her third of what the bank paid")
        let april = try #require(result.months.first { $0.month == "2026-04" })
        #expect(april.source == .accrued, "April is not credited yet")
        // 1 April: the credit does not earn that day (3 L, 50). 2 April: 3,01,551 earns 10 + 2,01,551 x 0.02% = 50.3102,
        // and her stake is 1 L plus March's 517.
        #expect(near(april.herGross, 50.0 / 3 + 50.3102 * 100_517 / 301_551))
        #expect(near(april.accountInterest, 50 + 50.3102))
        #expect(result.amountToPay == 100_550)
        #expect(result.warnings.isEmpty)
    }

    @Test("Rule 6: a credit that misses the model by more than the tolerance is flagged and not scaled to; the month is an estimate")
    func mismatchFallsBackToTheModel() throws {
        // A credit of 1,560 against a model of 1,550: a gap of 10 is above both 2 and 0.1%.
        let off = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-04-01", 301_560)],
                            credits: [("2026-04-01", 1_560)])
        let result = HeldMoneyEngine.settlement(entry(statement: off), payOn: "2026-04-03")
        let march = try #require(result.months.first { $0.month == "2026-03" })
        #expect(march.source == .estimated)
        #expect(march.scale == nil)
        #expect(near(march.herGross, 31 * 50.0 / 3), "her third of the model, not of the credit")
        #expect(near(march.accountInterest, 1_550))
        #expect(result.warnings == [.modelMismatch(month: "2026-03", credited: 1_560, modelled: 1_550)])
        // The credit still went into the account on 1 April, so her share of March still earns from 2 April.
        let april = try #require(result.months.first { $0.month == "2026-04" })
        #expect(near(april.herGross, 50.0 / 3 + 50.312 * (100_000 + 31 * 50.0 / 3) / 301_560))
    }

    /// A flat 7.3% (0.02% a day) and tax at 30%: her share of any day is her money / 5,000 whatever the
    /// balance, so only the account's model and the credits move the figures below.
    private static let flat = HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [HeldMoneySlab(upTo: nil, ratePercent: 7.3)])

    @Test("Rule 6: a credit on the last business day pays its own month (31 May 2026 is a Sunday, the bank posts on Friday 29th)")
    func lastBusinessDayCredit() throws {
        // 3 L steady. April models 30 x 60 = 1,800 and the bank credits 1,800 on 30 April. May: 1-29 May bear 3,01,800
        // (29 May's credit earns from the next day), 30-31 May bear 3,03,672: (29 x 3,01,800 + 2 x 3,03,672) / 5,000 =
        // 1,871.9088 against a credit of 1,872.
        let fridays = statement("2026-04-01", "2026-05-31",
                                balances: [("2026-04-01", 300_000), ("2026-04-30", 301_800), ("2026-05-29", 303_672)],
                                credits: [("2026-04-30", 1_800), ("2026-05-29", 1_872)])
        let result = HeldMoneyEngine.settlement(entry(heldFrom: "2026-04-01", tax: 30, statement: fridays, tables: [Self.flat]),
                                                payOn: "2026-06-01")
        #expect(result.warnings.isEmpty)
        let april = try #require(result.months.first { $0.month == "2026-04" })
        #expect(april.source == .credited)
        #expect(near(try #require(april.scale), 1), "April is not given May's credit too")
        #expect(near(april.herGross, 600), "30 days of 1 L / 5,000")
        let may = try #require(result.months.first { $0.month == "2026-05" })
        #expect(may.source == .credited)
        #expect(near(try #require(may.modelled), 1_871.9088))
        #expect(near(try #require(may.scale), 1_872 / 1_871.9088))
        // April's 420 after tax earns from 1 May, the day after April's own credit; May's own credit does not grow
        // the stake that May's share is worked from.
        #expect(near(may.herGross, 31 * 100_420.0 / 5_000 * 1_872 / 1_871.9088))
        #expect(result.amountToPay == 100_856, "1,00,000 + 420 + 435.84")
    }

    @Test("Rule 6: quarterly credits match no single month, so every month stays on the model and the quarter is flagged")
    func quarterlyCredits() throws {
        // 3 L steady from April; one credit of 5,450 on 30 June for the quarter. June models 30 x 60 = 1,800.
        let quarter = statement("2026-04-01", "2026-06-30", balances: [("2026-04-01", 300_000), ("2026-06-30", 305_450)],
                                credits: [("2026-06-30", 5_450)])
        let result = HeldMoneyEngine.settlement(entry(heldFrom: "2026-04-01", tax: 30, statement: quarter, tables: [Self.flat]),
                                                payOn: "2026-07-01")
        #expect(result.months.map(\.source) == [.accrued, .accrued, .estimated])
        #expect(result.months.allSatisfy { $0.scale == nil })
        #expect(near(result.interestGross, 91 * 20), "91 days of 1 L / 5,000")
        #expect(result.amountToPay == 101_274, "1,00,000 + 1,820 less 30%")
        #expect(result.warnings.count == 1)
        guard case .modelMismatch(let month, let credited, let modelled)? = result.warnings.first else {
            Issue.record("expected the quarter's mismatch, got \(result.warnings)")
            return
        }
        #expect(month == "2026-06" && credited == 5_450 && near(modelled, 1_800))
    }

    @Test("Rule 6: an interest credit away from a month's end, or a second one for a month, is left out and named by its date")
    func strayCredits() throws {
        // As the Friday case, with a stray 500 on 20 May and May credited on the 31st. May models
        // (20 x 3,01,800 + 11 x 3,02,300) / 5,000 = 1,872.26: 20 May's 500 does not earn that day, by rule 2.
        let stray = statement("2026-04-01", "2026-05-31",
                              balances: [("2026-04-01", 300_000), ("2026-04-30", 301_800), ("2026-05-20", 302_300),
                                         ("2026-05-31", 304_172.26)],
                              credits: [("2026-04-30", 1_800), ("2026-05-20", 500), ("2026-05-31", 1_872.26)])
        let result = HeldMoneyEngine.settlement(entry(heldFrom: "2026-04-01", tax: 30, statement: stray, tables: [Self.flat]),
                                                payOn: "2026-06-01")
        #expect(result.warnings == [.creditIgnored("2026-05-20")])
        #expect(near(try #require(result.months[0].scale), 1), "April keeps its own credit only")
        #expect(near(try #require(result.months[1].scale), 1))
        #expect(near(result.interestNet, (600 + 31 * 100_420.0 / 5_000) * 0.7), "the 500 is not added to her money either")
        #expect(result.amountToPay == 100_856)

        // Two credits for May: the one nearer the month's end (1 June) is May's, the other is left out.
        let twice = statement("2026-04-01", "2026-06-05",
                              balances: [("2026-04-01", 300_000), ("2026-05-28", 300_010), ("2026-06-01", 301_882)],
                              credits: [("2026-05-28", 10), ("2026-06-01", 1_872)])
        let both = HeldMoneyEngine.settlement(entry(heldFrom: "2026-04-01", statement: twice, tables: [Self.flat]), payOn: "2026-06-02")
        #expect(both.warnings.contains(.creditIgnored("2026-05-28")))
        #expect(!both.warnings.contains(.creditIgnored("2026-06-01")))
    }

    @Test("Rule 6: a credit in a month's last week pays that month, one in the next month's first week the month before, any other none")
    func creditMonths() {
        #expect(HeldMoneyEngine.creditMonth("2026-03-31") == "2026-03")
        #expect(HeldMoneyEngine.creditMonth("2026-04-01") == "2026-03")
        #expect(HeldMoneyEngine.creditMonth("2026-04-05") == "2026-03")
        #expect(HeldMoneyEngine.creditMonth("2026-04-07") == "2026-03")
        #expect(HeldMoneyEngine.creditMonth("2026-04-08") == nil)
        #expect(HeldMoneyEngine.creditMonth("2026-04-15") == nil)
        #expect(HeldMoneyEngine.creditMonth("2026-04-23") == nil)
        #expect(HeldMoneyEngine.creditMonth("2026-04-24") == "2026-04")
        #expect(HeldMoneyEngine.creditMonth("2026-04-30") == "2026-04")
        #expect(HeldMoneyEngine.creditMonth("2026-05-29") == "2026-05")
        #expect(HeldMoneyEngine.creditMonth("2026-02-22") == "2026-02")
        #expect(HeldMoneyEngine.creditMonth("2026-02-21") == nil)
        #expect(HeldMoneyEngine.creditMonth("2026-02-28") == "2026-02")
        #expect(HeldMoneyEngine.creditMonth("2028-02-28") == "2028-02", "2028 is a leap year: 23 to 29 February")
        #expect(HeldMoneyEngine.creditMonth("2027-01-01") == "2026-12")
        #expect(HeldMoneyEngine.creditMonth("2026-13-01") == nil)

        let lastDay = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-03-31", 301_550)],
                                credits: [("2026-03-31", 1_550)])
        let result = HeldMoneyEngine.settlement(entry(statement: lastDay), payOn: "2026-04-02")
        #expect(result.months.first?.source == .credited)
        #expect(near(result.months.first?.scale ?? 0, 1), "31 March earns on 3 L, not on the credit")
        #expect(!result.warnings.contains { if case .modelMismatch = $0 { true } else { false } })
    }

    @Test("Rule 7: tax at the holder's rate comes off her interest only, and her credited interest compounds net")
    func tax() throws {
        let taxed = HeldMoneyEngine.settlement(entry(tax: 31.2, statement: flatMarch), payOn: "2026-03-11")
        #expect(near(taxed.interestGross, 500.0 / 3))
        #expect(near(taxed.tax, 500.0 / 3 * 0.312))
        #expect(near(taxed.interestNet, 500.0 / 3 * 0.688))
        #expect(taxed.amountToPay == 100_115, "1,00,000 + 114.67: the amount held is not taxed")
        #expect(near(taxed.perDayNet, 50.0 / 3 * 0.688))
        let other = taxed.taxAt(34.32)
        #expect(other == HeldMoneyEngine.settlement(entry(tax: 34.32, statement: flatMarch), payOn: "2026-03-11"))
        #expect(other.amountToPay == 100_109)

        let credited = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-04-01", 301_551)],
                                 credits: [("2026-04-01", 1_551)])
        let compounding = HeldMoneyEngine.settlement(entry(tax: 31.2, statement: credited), payOn: "2026-04-03")
        let april = try #require(compounding.months.first { $0.month == "2026-04" })
        #expect(near(april.herGross, 50.0 / 3 + 50.3102 * (100_000 + 517 * 0.688) / 301_551))
    }

    @Test("Rule 8: days after the statement carry its last balance and are counted as estimated")
    func estimatedDays() {
        let short = statement("2026-03-01", "2026-03-15", balances: [("2026-03-01", 300_000)])
        let result = HeldMoneyEngine.settlement(entry(statement: short), payOn: "2026-03-25")
        #expect(result.months[0].daysHeld == 24)
        #expect(result.months[0].source == .estimated)
        #expect(near(result.interestGross, 24 * 50.0 / 3))
        #expect(result.warnings.contains(.estimatedDays(count: 9, after: "2026-03-15")))
    }

    @Test("Rule 9: a payment lowers her stake from its date, and the split settles interest first")
    func payments() {
        let paidOut = statement("2026-03-01", "2026-03-31", balances: [("2026-03-01", 300_000), ("2026-03-11", 290_000)])
        let result = HeldMoneyEngine.settlement(
            entry(statement: paidOut, payments: [HeldMoneyPayment(id: "p1", date: "2026-03-11", amount: 10_000)]), payOn: "2026-03-21")
        // 1-10 March: a third of 50. 11-20 March: 2.9 L earns 10 + 1.9 L x 0.02% = 48, of which 90,000 / 2,90,000 is hers.
        let interest = 10 * 50.0 / 3 + 10 * 48.0 * 90_000 / 290_000
        #expect(near(result.interestGross, interest))
        #expect(near(result.alreadyPaid, 10_000))
        // The payment settles only the interest of 1-10 March, the days before it; 11-20 March's stays owed.
        #expect(near(result.interestPaid, 10 * 50.0 / 3))
        #expect(near(result.principalOutstanding, 100_000 - (10_000 - 10 * 50.0 / 3)))
        #expect(result.amountToPay == 90_316, "the split moves, the amount to pay does not")
        #expect(near(result.principalOutstanding + result.interestNet - result.interestPaid, 90_315.632, 0.001))

        // Two payments: 100 on 6 March settles 1-5 March's 83.33 and 16.67 of the amount held; 10,000 on 11 March
        // settles 6-10 March's interest on 99,900 (5 x 16.65 = 83.25), then 9,916.75 of the amount held.
        let two = HeldMoneyEngine.settlement(
            entry(statement: paidOut, payments: [HeldMoneyPayment(id: "p0", date: "2026-03-06", amount: 100),
                                                 HeldMoneyPayment(id: "p1", date: "2026-03-11", amount: 10_000)]), payOn: "2026-03-21")
        #expect(near(two.interestPaid, 5 * 50.0 / 3 + 5 * 16.65))
        #expect(near(two.principalOutstanding, 100_000 - (10_100 - two.interestPaid)))
        #expect(two.amountToPay == (100_000 + two.interestNet - 10_100).rounded())
        let later = HeldMoneyEngine.settlement(
            entry(statement: paidOut, payments: [HeldMoneyPayment(id: "p2", date: "2026-03-30", amount: 5_000)]), payOn: "2026-03-21")
        #expect(later.alreadyPaid == 0, "a payment after the pay date is not counted")
    }

    @Test("An estimate is a day off the statement or a month that failed the bank's match; a month not credited yet is not")
    func isEstimate() {
        #expect(!HeldMoneyEngine.settlement(entry(statement: flatMarch), payOn: "2026-03-11").isEstimate, "March is accrued")
        #expect(HeldMoneyEngine.settlement(entry(statement: flatMarch), payOn: "2026-04-03").isEstimate, "2 April is past the statement")
        #expect(HeldMoneyEngine.settlement(entry(statement: nil), payOn: "2026-03-11").isEstimate)
        let off = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-04-01", 301_560)],
                            credits: [("2026-04-01", 1_560)])
        #expect(HeldMoneyEngine.settlement(entry(statement: off), payOn: "2026-04-03").isEstimate, "March failed the match")
        let matched = statement("2026-03-01", "2026-04-05", balances: [("2026-03-01", 300_000), ("2026-04-01", 301_551)],
                                credits: [("2026-04-01", 1_551)])
        #expect(!HeldMoneyEngine.settlement(entry(statement: matched), payOn: "2026-04-03").isEstimate, "credited, then accrued")
        #expect(HeldMoneyText.source(.accrued) == "Not credited yet")
    }

    @Test("A rate table from a later date applies from that day")
    func rateTables() {
        let flat = HeldMoneyRateTable(effectiveFrom: "2026-03-16", slabs: [HeldMoneySlab(upTo: nil, ratePercent: 3.65)])
        let result = HeldMoneyEngine.settlement(entry(statement: flatMarch, tables: [tiers, flat]), payOn: "2026-04-01")
        // 1-15 March at 50 a day for the account, 16-31 March at 30.
        #expect(near(result.interestGross, 15 * 50.0 / 3 + 16 * 30.0 / 3))
    }

    @Test("What cannot be worked out from the statement is said, and worked out on her money alone")
    func warnings() {
        let none = HeldMoneyEngine.settlement(entry(statement: nil), payOn: "2026-03-11")
        #expect(none.warnings.contains(.statementMissing))
        #expect(none.months.first?.source == .estimated)
        #expect(near(none.interestGross, 10 * 10), "1 L on its own earns 10 a day")

        let late = statement("2026-03-10", "2026-03-31", balances: [("2026-03-10", 300_000)])
        let started = HeldMoneyEngine.settlement(entry(statement: late), payOn: "2026-03-15")
        #expect(started.warnings.contains(.statementStartsAfterHeldFrom("2026-03-10")))
        #expect(near(started.interestGross, 9 * 10 + 5 * 50.0 / 3))

        let early = HeldMoneyEngine.settlement(entry(statement: flatMarch), payOn: "2026-02-20")
        #expect(early.warnings.contains(.payDateBeforeHeldFrom))
        #expect(early.months.isEmpty)
        #expect(early.amountToPay == 100_000)

        let noRates = HeldMoneyEngine.settlement(entry(statement: flatMarch, tables: []), payOn: "2026-03-11")
        #expect(noRates.warnings.contains(.rateTableMissing))
        #expect(noRates.interestGross == 0)

        let overpaid = HeldMoneyEngine.settlement(
            entry(statement: flatMarch, payments: [HeldMoneyPayment(id: "p", date: "2026-03-05", amount: 150_000)]), payOn: "2026-03-11")
        #expect(overpaid.amountToPay == 0)
        #expect(overpaid.warnings.contains { if case .overpaid = $0 { true } else { false } })
    }
}

@Suite("Held money: stored shape and validation")
struct HeldMoneyModelTests {
    @Test("Plans saved before held money decode, and an entry needs only its own fields")
    func decoding() throws {
        let workspace = try JSONDecoder().decode(FinanceWorkspace.self, from: JSONEncoder().encode(FinanceWorkspace()))
        #expect(workspace.heldMoney == nil)
        let text = String(decoding: try JSONEncoder().encode(FinanceWorkspace()), as: UTF8.self)
        #expect(!text.contains("heldMoney"))
        let json = #"{"id":"h","person":"Example Person","accountLabel":"Example savings","principal":5000,"heldFrom":"2026-03-01","taxRatePercent":31.2}"#
        let minimal = try JSONDecoder().decode(HeldMoney.self, from: Data(json.utf8))
        #expect(minimal.payments.isEmpty && minimal.rateTables.isEmpty && minimal.statement == nil && minimal.note == nil)
    }

    @Test("Validation refuses what the engine cannot work fairly from", arguments: [
        "principal", "tax", "slabOrder", "openMiddle", "closedLast", "rate", "tableOrder", "date", "payment", "duplicate", "last4"
    ])
    func validation(_ name: String) {
        var held = entry(statement: flatMarch, payments: [HeldMoneyPayment(id: "p", date: "2026-03-05", amount: 1_000)])
        switch name {
        case "principal": held.principal = 0
        case "tax": held.taxRatePercent = 101
        case "slabOrder": held.rateTables[0].slabs = [HeldMoneySlab(upTo: 200_000, ratePercent: 3), HeldMoneySlab(upTo: 100_000, ratePercent: 4),
                                                      HeldMoneySlab(upTo: nil, ratePercent: 5)]
        case "openMiddle": held.rateTables[0].slabs = [HeldMoneySlab(upTo: nil, ratePercent: 3), HeldMoneySlab(upTo: nil, ratePercent: 4)]
        case "closedLast": held.rateTables[0].slabs = [HeldMoneySlab(upTo: 100_000, ratePercent: 3)]
        case "rate": held.rateTables[0].slabs[1].ratePercent = 120
        case "tableOrder": held.rateTables = [tiers, tiers]
        case "date": held.heldFrom = "2026-02-30"
        case "payment": held.payments[0].amount = 0
        case "duplicate": held.payments.append(held.payments[0])
        default: held.accountLast4 = "12a4"
        }
        var finance = FinanceWorkspace()
        finance.heldMoney = [held]
        #expect(throws: FinanceError.self) { try HubValidation.validate(finance) }
    }

    @Test("A well-formed entry passes, and so do two entries with their own ids")
    func valid() throws {
        var finance = FinanceWorkspace()
        var second = entry(statement: nil)
        second.id = "held-second"
        finance.heldMoney = [entry(statement: flatMarch), second]
        try HubValidation.validate(finance)
        finance.heldMoney?[1].id = "held-example"
        #expect(throws: FinanceError.self) { try HubValidation.validate(finance) }
    }
}
