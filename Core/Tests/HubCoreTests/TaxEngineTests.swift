import Foundation
import Testing
@testable import HubCore

// The estimate, each case worked by hand for 2026-27, new regime. The
// slabs give 3,00,000 on 24,00,000 and 30% above it, so tax on a slab income x over 24 L is
// 3,00,000 + 0.3 (x - 24,00,000). Cess is 4% on tax and surcharge. Every figure is invented except the two
// anchors, which say so.

private let rules = TaxRules.year("2026-27")
private let today = "2026-12-25"
private let byHand = TaxSource(kind: .manual, importedOn: "2026-12-01")

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

private func line(_ kind: TaxLineKind, _ amount: Double, id: String? = nil, date: String = "2026-09-30",
                  through: String? = nil, expectedMore: Double? = nil) -> TaxIncomeLine {
    TaxIncomeLine(id: id ?? "\(kind.rawValue)-\(date)-\(amount)", kind: kind, label: "Example \(kind.rawValue)",
                  entries: [TaxDatedAmount(date: date, amount: amount)], through: through,
                  expectedMore: expectedMore, source: byHand)
}

private func paid(_ kind: TaxPaymentKind, _ amount: Double, on date: String) -> TaxPayment {
    TaxPayment(id: "\(kind.rawValue)-\(date)-\(amount)", kind: kind, date: date, amount: amount, source: byHand)
}

/// A year with the given salary; payroll cuts exactly the tax on it unless told otherwise.
private func year(salary: Double? = nil, payroll: Double? = nil, asOfMonth: String = "2026-11",
                  lines: [TaxIncomeLine] = [], payments: [TaxPayment] = []) -> TaxYearRecord {
    let kept = salary.map {
        TaxSalary(taxableIncome: $0, taxForYear: payroll ?? TaxEngine.taxOnSalaryAlone($0, rules: rules).rounded(),
                  taxCutToDate: 0, asOfMonth: asOfMonth, source: byHand)
    }
    return TaxYearRecord(year: "2026-27", salary: kept, lines: lines, payments: payments)
}

private func estimate(_ record: TaxYearRecord, today day: String = today) -> TaxEstimate {
    TaxEngine.estimate(record, rules: rules, today: day)
}

@Suite("Tax engine: the slabs, rebate and surcharge")
struct TaxEngineSlabTests {
    @Test("Anchor: salary alone of 47,96,752 gives 10,59,787")
    func salaryOnlyAnchor() {
        // 3,00,000 + 0.3 x 23,96,752 = 10,19,025.60; cess 40,761.02; 10,59,786.62.
        let result = estimate(year(salary: 4_796_752))
        #expect(result.salaryIncome == 4_796_752)
        #expect(result.totalIncome == 4_796_752)
        #expect(near(result.slabTax, 1_019_025.60))
        #expect(result.surcharge == 0 && result.marginalRelief == 0 && result.gainsTax == 0)
        #expect(near(result.cess, 40_761.02))
        #expect(result.totalTax.rounded() == 1_059_787)
        #expect(TaxEngine.taxOnSalaryAlone(4_796_752, rules: rules).rounded() == 1_059_787)
        #expect(result.payrollTax == 1_059_787)
        #expect(result.leftToPay == 0)
        #expect(near(result.refundDue, 0.38), "payroll's figure is in whole rupees")
        #expect(result.nextAction == nil)
        #expect(result.warnings.isEmpty)
    }

    @Test("Anchor: salary with interest and gains, 87,338 above the 50 L line")
    func salaryAndGainsAnchor() {
        // Slab income 47,96,752 + 1,58,501 + 9,860.93 (other gains) = 49,65,113.93; equity short-term
        // 39,955.93; long-term 82,268.11, all inside the 1,25,000 exemption; total 50,87,337.97.
        // Slab tax 3,00,000 + 0.3 x 25,65,113.93 = 10,69,534.18; gains tax 20% x 39,955.93 = 7,991.19.
        // Surcharge 10% = 1,07,752.54, so tax and surcharge would be 11,85,277.90.
        // Marginal relief: at exactly 50 L the 87,337.97 comes off the slab income (48,77,775.96), tax
        // 10,43,332.79 + 7,991.19 = 10,51,323.97 with no surcharge; the cap is that plus 87,337.97 =
        // 11,38,661.94. Cess 45,546.48. Total 11,84,208.42.
        // (12,11,458 would be the tax on the whole 50.87 L plus 87,338: a cap built on the tax at this
        // income, not the tax at 50 L, which charges 1.30 on each rupee over the line.)
        let result = estimate(year(salary: 4_796_752, lines: [
            line(.other, 158_501), line(.otherGains, 9_860.93),
            line(.equityShortTerm, 39_955.93), line(.equityLongTerm, 82_268.11),
        ]))
        #expect(near(result.salaryIncome + result.otherToDate + result.otherExpected, 4_965_113.93))
        #expect(near(result.equityShortTerm, 39_955.93))
        #expect(near(result.equityLongTerm, 82_268.11))
        #expect(near(result.longTermExempt, 82_268.11))
        #expect(near(result.totalIncome, 5_087_337.97))
        #expect(near(result.slabTax, 1_069_534.18))
        #expect(near(result.gainsTax, 7_991.19))
        #expect(near(result.surcharge, 107_752.54))
        #expect(near(result.marginalRelief, 46_615.95, 0.02))
        #expect(near(result.cess, 45_546.48))
        #expect(result.totalTax.rounded() == 1_184_208)
        #expect(near(result.totalTax, result.slabTax + result.gainsTax + result.surcharge - result.marginalRelief + result.cess))
        #expect(result.warnings == [.nearSurchargeThreshold(threshold: 5_000_000, above: result.totalIncome - 5_000_000)])
    }

    @Test("Rebate up to 12 L, marginal relief just over it, none well over")
    func twelveLakh() {
        // 11,99,999: slab 59,999.90, all rebated.
        #expect(TaxEngine.taxOnSalaryAlone(1_199_999, rules: rules) == 0)
        #expect(TaxEngine.taxOnSalaryAlone(1_200_000, rules: rules) == 0)
        // 12,10,000: slab 61,500, capped at the 10,000 above 12 L; cess 400.
        let over = estimate(year(salary: 1_210_000))
        #expect(near(over.slabTax, 61_500))
        #expect(near(over.marginalRelief, 51_500))
        #expect(near(over.totalTax, 10_400))
        // 13,00,000: slab 75,000, less than the 1,00,000 above 12 L.
        let well = estimate(year(salary: 1_300_000))
        #expect(well.marginalRelief == 0)
        #expect(near(well.totalTax, 78_000))
    }

    @Test("No rupee of income ever adds more than a rupee of tax and its cess, across every line and mix")
    func neverMoreThanARupee() {
        // The reliefs exist for exactly this. Paise in the gains keep the sums at each line inexact.
        for gains in [[], [line(.equityShortTerm, 39_955.93), line(.equityLongTerm, 182_268.11)],
                      [line(.equityShortTerm, 4_000_000.07), line(.equityLongTerm, 2_000_000.33)],
                      [line(.dividend, 6_000_000.13), line(.equityShortTerm, 1_000_000.07)],
                      [line(.otherLongTerm, 4_000_000.19), line(.equityLongTerm, 300_000.03), line(.equityShortTerm, 90_000.07)]] {
            var before: (income: Double, tax: Double)?
            var salary = 0.11
            while salary < 25_000_000 {
                let result = estimate(year(salary: salary, payroll: 0, lines: gains))
                if let before {
                    let rise = result.totalTax - before.tax
                    #expect(rise >= -0.01 && rise <= 1.04 * (result.totalIncome - before.income) + 0.01, "at \(salary)")
                }
                before = (result.totalIncome, result.totalTax)
                salary += 9_999.99
            }
        }
    }

    @Test("The rebate never touches the tax on gains")
    func rebateLeavesGains() {
        // 8,00,000 salary (slab 20,000, rebated) and 1,00,000 short-term: 20,000, cess 800.
        let result = estimate(year(salary: 800_000, lines: [line(.equityShortTerm, 100_000)]))
        #expect(result.slabTax == 0)
        #expect(near(result.gainsTax, 20_000))
        #expect(near(result.totalTax, 20_800))
    }

    @Test("50 L: nothing at the line, relief just over it, the full surcharge well over")
    func fiftyLakh() {
        // At 50 L: 3,00,000 + 0.3 x 26,00,000 = 10,80,000; with cess 11,23,200.
        #expect(near(TaxEngine.taxOnSalaryAlone(5_000_000, rules: rules), 1_123_200))
        // 50,10,000: tax 10,83,000, surcharge 1,08,300; capped at 10,80,000 + 10,000 = 10,90,000.
        let over = estimate(year(salary: 5_010_000))
        #expect(near(over.surcharge, 108_300))
        #expect(near(over.marginalRelief, 101_300))
        #expect(near(over.totalTax, 1_133_600))
        // 60 L: 13,80,000 + 1,38,000 is under 20,80,000, so no relief; with cess 15,78,720.
        let well = estimate(year(salary: 6_000_000))
        #expect(well.marginalRelief == 0)
        #expect(near(well.totalTax, 1_578_720))
    }

    @Test("1 Cr: the 10% surcharge at the line, 15% over it with relief")
    func oneCrore() {
        // At 1 Cr: 25,80,000 + 2,58,000 = 28,38,000; with cess 29,51,520.
        #expect(near(TaxEngine.taxOnSalaryAlone(10_000_000, rules: rules), 2_951_520))
        // 1,00,10,000: tax 25,83,000 + 15% 3,87,450; capped at 28,38,000 + 10,000 = 28,48,000.
        let over = estimate(year(salary: 10_010_000))
        #expect(near(over.surcharge, 387_450))
        #expect(near(over.marginalRelief, 122_450))
        #expect(near(over.totalTax, 2_961_920))
    }

    @Test("Above 2 Cr the surcharge is 25%, and never more than 15% on equity gains")
    func equitySurchargeCap() {
        // Slab 2.4 Cr: 3,00,000 + 0.3 x 2,16,00,000 = 67,80,000; gains 2,00,000. 25% of the first and
        // 15% of the second: 16,95,000 + 30,000. With cess 87,05,000 x 1.04.
        let result = estimate(year(salary: 24_000_000, lines: [line(.equityShortTerm, 1_000_000)]))
        #expect(near(result.surcharge, 1_725_000))
        #expect(result.marginalRelief == 0)
        #expect(near(result.totalTax, 9_053_200))
    }

    @Test("The 15% surcharge cap covers dividends too, their tax taken at the average slab rate")
    func dividendSurchargeCap() {
        // Salary 2.4 Cr and 10,00,000 of dividends, 6 L Indian and 4 L foreign: slab income 2.5 Cr, tax
        // 3,00,000 + 0.3 x 2,26,00,000 = 70,80,000. Dividends are 1/25 of the income, so 2,83,200 of the tax is
        // theirs. Surcharge 25% of 67,96,800 + 15% of 2,83,200 = 16,99,200 + 42,480 = 17,41,680 (17,70,000
        // without the cap). No relief: tax and surcharge at 2 Cr plus 50 L is far more. Cess on 88,21,680.
        let result = estimate(year(salary: 24_000_000, lines: [line(.dividend, 600_000), line(.foreignDividend, 400_000)]))
        #expect(near(result.slabTax, 7_080_000))
        #expect(near(result.surcharge, 1_741_680))
        #expect(result.marginalRelief == 0)
        #expect(near(result.totalTax, 9_174_547.20))
    }

    @Test("A year with no table of its own gets no estimate")
    func unknownYear() {
        var record = year(salary: 2_000_000)
        record.year = "2027-28"
        #expect(TaxEngine.estimate(record, today: "2027-12-25") == nil)
        #expect(estimate(record, today: "2027-12-25").instalments.first?.dueDate == "2027-06-15", "the dates are the record's year's")
    }
}

@Suite("Tax engine: gains, losses and credits")
struct TaxEngineGainsTests {
    @Test("Long-term gains above 1,25,000 are taxed at 12.5%, and a short-term loss comes off them")
    func shortTermLossAgainstLongTerm() {
        // -50,000 short against 3,00,000 long leaves 2,50,000; 1,25,000 exempt, 1,25,000 at 12.5%.
        let result = estimate(year(salary: 3_000_000, lines: [line(.equityShortTerm, -50_000), line(.equityLongTerm, 300_000)]))
        #expect(result.equityShortTerm == 0)
        #expect(near(result.equityLongTerm, 250_000))
        #expect(result.longTermExempt == 125_000)
        #expect(near(result.gainsTax, 15_625))
        #expect(near(result.totalIncome, 3_250_000), "exempt gains count towards total income")
    }

    @Test("A long-term loss comes off long-term gains only")
    func longTermLoss() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.equityShortTerm, 100_000), line(.equityLongTerm, -50_000)]))
        #expect(result.equityLongTerm == 0)
        #expect(near(result.gainsTax, 20_000))
        #expect(near(result.totalIncome, 3_100_000))
    }

    @Test("A loss on other gains never reduces salary or interest, only other gains")
    func otherGainsLoss() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.otherGains, -40_000), line(.savingsInterest, 10_000),
                                                             line(.equityShortTerm, 100_000)]))
        #expect(near(result.otherToDate, 10_000))
        #expect(near(result.equityShortTerm, 60_000))
        #expect(near(result.totalIncome, 3_070_000))
    }

    @Test("A short-term loss comes off the other short-term gains before the long-term ones")
    func shortTermLossAgainstOtherGains() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.equityShortTerm, -30_000), line(.otherGains, 50_000),
                                                             line(.equityLongTerm, 200_000)]))
        #expect(near(result.otherToDate, 20_000))
        #expect(near(result.equityLongTerm, 200_000))
    }

    @Test("Slab income under the nil band lends the unused band to the gains, short-term first")
    func nilBand() {
        // 1,00,000 interest leaves 3,00,000 of the band for 5,00,000 short-term: 2,00,000 at 20%.
        let short = estimate(year(lines: [line(.depositInterest, 100_000), line(.equityShortTerm, 500_000)]))
        #expect(near(short.gainsTax, 40_000))
        #expect(near(short.totalTax, 41_600))
        // 6,00,000 long-term alone: 1,25,000 exempt, then 4,00,000 of band, 75,000 at 12.5%.
        let long = estimate(year(lines: [line(.equityLongTerm, 600_000)]))
        #expect(near(long.gainsTax, 9_375))
        #expect(long.warnings.contains(.noSalaryFigure))
    }

    @Test("Other long-term gains are taxed at 12.5% with nothing exempt")
    func otherLongTerm() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.otherLongTerm, 200_000)]))
        #expect(result.otherLongTerm == 200_000)
        #expect(result.longTermExempt == 0)
        #expect(near(result.gainsTax, 25_000))
        #expect(near(result.totalIncome, 3_200_000))
        #expect(result.otherToDate == 0, "not a slab-rate line")
        // Alone, it takes the 4,00,000 nil band like any special-rate gain, and the rebate does not reach it.
        let alone = estimate(year(lines: [line(.otherLongTerm, 600_000)]))
        #expect(near(alone.gainsTax, 25_000))
        #expect(near(alone.totalTax, 26_000))
    }

    @Test("A long-term loss of either kind comes off long-term gains of either kind, and nothing else")
    func longTermLossAcrossKinds() {
        let equityLoses = estimate(year(salary: 3_000_000, lines: [line(.equityLongTerm, -50_000), line(.otherLongTerm, 200_000)]))
        #expect(equityLoses.otherLongTerm == 150_000 && equityLoses.equityLongTerm == 0)
        let otherLoses = estimate(year(salary: 3_000_000, lines: [line(.equityLongTerm, 200_000), line(.otherLongTerm, -50_000)]))
        #expect(otherLoses.equityLongTerm == 150_000 && otherLoses.otherLongTerm == 0)
        #expect(near(otherLoses.gainsTax, 3_125))
        let shortStands = estimate(year(salary: 3_000_000, lines: [line(.equityShortTerm, 100_000), line(.otherGains, 20_000),
                                                                  line(.otherLongTerm, -50_000)]))
        #expect(shortStands.equityShortTerm == 100_000 && shortStands.otherLongTerm == 0)
        #expect(near(shortStands.totalIncome, 3_120_000))
    }

    @Test("A short-term loss comes off other long-term gains before equity ones, which have the exemption")
    func shortTermLossAcrossLongTerm() {
        for losing in [TaxLineKind.equityShortTerm, .otherGains] {
            let result = estimate(year(salary: 3_000_000, lines: [line(losing, -50_000), line(.equityLongTerm, 100_000),
                                                                 line(.otherLongTerm, 80_000)]))
            #expect(result.otherLongTerm == 30_000 && result.equityLongTerm == 100_000, "a \(losing.rawValue) loss")
        }
        let allGone = estimate(year(salary: 3_000_000, lines: [line(.equityLongTerm, -100_000), line(.otherLongTerm, 100_000),
                                                              line(.equityShortTerm, -50_000)]))
        #expect(allGone.otherLongTerm == 0 && allGone.equityLongTerm == 0 && allGone.equityShortTerm == 0)
        #expect(near(allGone.totalIncome, 3_000_000))
    }

    @Test("The surcharge on other long-term gains is capped at 15% with the equity gains")
    func otherLongTermSurcharge() {
        // Slab 2.4 Cr: 67,80,000 at 25% = 16,95,000; 10,00,000 long-term: 1,25,000 at 15% = 18,750.
        let result = estimate(year(salary: 24_000_000, lines: [line(.otherLongTerm, 1_000_000)]))
        #expect(near(result.surcharge, 1_713_750))
        #expect(near(result.totalTax, 8_963_500))
    }

    @Test("A line's expected figure is counted apart from what has arrived")
    func expected() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.savingsInterest, 8_000, expectedMore: 2_000),
                                                             line(.equityShortTerm, 1_000, expectedMore: 500)]))
        #expect(near(result.otherToDate, 8_000))
        #expect(near(result.otherExpected, 2_000))
        #expect(near(result.equityShortTerm, 1_500))
        #expect(near(result.totalIncome, result.salaryIncome + result.otherToDate + result.otherExpected
                     + result.equityShortTerm + result.equityLongTerm + result.otherLongTerm))
    }

    @Test("Entries dated outside the year are not counted")
    func outsideTheYear() {
        let result = estimate(year(salary: 3_000_000, lines: [line(.savingsInterest, 8_000, date: "2026-03-31")]))
        #expect(result.otherToDate == 0)
    }

    @Test("Foreign tax is credited up to the Indian tax on that income at the average rate")
    func foreignTaxCredit() {
        // 30,10,000 in all: slab 4,83,000, with cess 5,02,320. 10,000 of it is foreign: 1,668.84 of tax.
        func result(_ abroad: Double) -> TaxEstimate {
            estimate(year(salary: 3_000_000, lines: [line(.foreignDividend, 10_000)],
                          payments: [paid(.foreignTax, abroad, on: "2026-06-12")]))
        }
        #expect(near(result(2_500).totalTax, 502_320))
        #expect(near(result(2_500).otherCredits, 1_668.84))
        #expect(near(result(500).otherCredits, 500))
        #expect(near(result(500).leftToPay, 502_320 - 499_200 - 500))
    }
}

@Suite("Tax engine: instalments, warnings and the rest of the year")
struct TaxEngineInstalmentTests {
    // Salary 30 L (payroll cuts 4,99,200) and 1,00,000 of interest: 31,200 more, due 4,680 / 14,040 /
    // 23,400 / 31,200.
    private func short(_ payments: [TaxPayment]) -> TaxYearRecord {
        year(salary: 3_000_000, lines: [line(.other, 100_000)], payments: payments)
    }

    @Test("Each instalment carries what was paid by its date; a late payment leaves the shortfalls and their interest")
    func latePayment() throws {
        let result = estimate(short([paid(.advanceTax, 14_040, on: "2026-10-01")]))
        #expect(result.instalments.map(\.dueDate) == ["2026-06-15", "2026-09-15", "2026-12-15", "2027-03-15"])
        #expect(result.instalments.map { $0.amountDue.rounded() } == [4_680, 14_040, 23_400, 31_200])
        #expect(result.instalments.map(\.paidByThen) == [0, 0, 14_040, 14_040])
        #expect(result.instalments.map { $0.shortfall.rounded() } == [4_680, 14_040, 9_360, 17_160])
        // Three months at 1% on each of the three missed: 140.40 + 421.20 + 280.80. March has not passed.
        #expect(near(result.interestSoFar, 842.40))
        let action = try #require(result.nextAction)
        #expect(action.timing == .overdue(since: "2026-12-15"))
        #expect(near(action.amount, 9_360))
    }

    @Test("June and September carry no interest when 12% and 36% were paid by then; December and March are exact")
    func interestTolerance() {
        // Of 31,200: 3,744 is 12%, 11,232 is 36%, 23,400 is 75%.
        func result(_ june: Double, _ september: Double, _ december: Double, _ march: Double) -> TaxEstimate {
            estimate(short([paid(.advanceTax, june, on: "2026-06-10"), paid(.advanceTax, september, on: "2026-09-10"),
                            paid(.advanceTax, december, on: "2026-12-10"), paid(.advanceTax, march, on: "2027-03-10")]),
                     today: "2027-04-01")
        }
        let tolerated = result(3_744, 7_488, 12_168, 7_800)
        #expect(tolerated.interestSoFar == 0)
        #expect(tolerated.instalments.map { $0.shortfall.rounded() } == [936, 2_808, 0, 0], "still short of 15% and 45%")
        // Paid by each date 3,740 / 11,200 / 23,300 / 31,000: each just misses, and interest runs on the
        // shortfall from the full instalment, 940 x 3% + 2,840 x 3% + 100 x 3% + 200 x 1%.
        let missed = result(3_740, 7_460, 12_100, 7_700)
        #expect(near(missed.interestSoFar, 28.20 + 85.20 + 3 + 2))
    }

    @Test("A missed March instalment carries one month, not three")
    func marchInterest() {
        let result = estimate(short([paid(.advanceTax, 23_400, on: "2026-06-01")]), today: "2027-04-01")
        #expect(near(result.interestSoFar, 78), "1% of 7,800")
        #expect(estimate(short([paid(.advanceTax, 23_400, on: "2026-06-01")]), today: "2027-03-15").interestSoFar == 0)
    }

    @Test("With nothing overdue the next instalment is the action, on its own date too")
    func nextInstalment() throws {
        let record = short([paid(.advanceTax, 14_040, on: "2026-10-01")])
        for day in ["2026-12-10", "2026-12-15"] {
            let result = estimate(record, today: day)
            let action = try #require(result.nextAction)
            #expect(action.timing == .dueBy("2026-12-15"), "on \(day)")
            #expect(near(action.amount, 9_360))
            #expect(near(result.interestSoFar, 561.60))
        }
    }

    @Test("An instalment already covered is passed over, and nothing is asked once all is paid")
    func covered() throws {
        let ahead = estimate(short([paid(.advanceTax, 23_400, on: "2026-06-01")]))
        let action = try #require(ahead.nextAction)
        #expect(action.timing == .dueBy("2027-03-15"))
        #expect(near(action.amount, 7_800))
        let done = estimate(short([paid(.advanceTax, 31_200, on: "2026-06-01")]))
        #expect(done.nextAction == nil)
        #expect(done.leftToPay < 0.01 && done.interestSoFar == 0)
    }

    @Test("Paying late clears the action, including self-assessment after the year ends")
    func paidAfterTheDate() throws {
        let owing = estimate(short([]), today: "2027-05-01")
        let action = try #require(owing.nextAction)
        #expect(action.timing == .overdue(since: "2027-03-15"))
        #expect(near(action.amount, 31_200))
        let settled = estimate(short([paid(.selfAssessment, 31_200, on: "2027-04-10")]), today: "2027-05-01")
        #expect(settled.nextAction == nil && settled.leftToPay < 0.01)
    }

    @Test("Tax cut elsewhere and foreign credit lower the instalments; a surplus is a refund")
    func creditsAndRefund() {
        let cut = estimate(short([paid(.taxDeductedElsewhere, 11_200, on: "2026-09-30")]))
        #expect(cut.instalments.last.map { $0.amountDue.rounded() } == 20_000)
        #expect(near(cut.otherCredits, 11_200))
        #expect(near(cut.leftToPay, 20_000))
        let over = estimate(year(salary: 3_000_000, payroll: 600_000))
        #expect(over.leftToPay == 0)
        #expect(near(over.refundDue, 100_800))
        #expect(over.instalments.allSatisfy { $0.amountDue == 0 && $0.shortfall == 0 })
        #expect(over.nextAction == nil)
    }

    @Test("Under 10,000 for the year no instalment is due and the balance goes with the return; from 10,000 they are")
    func smallLiability() throws {
        // The 31,200 of `short`, less tax cut elsewhere: 10,001 is left in one case and 9,999 in the other.
        let over = estimate(short([paid(.taxDeductedElsewhere, 21_199, on: "2026-05-01")]))
        #expect(over.instalments.map { $0.amountDue.rounded() } == [1_500, 4_500, 7_501, 10_001])
        #expect(over.interestSoFar > 0)
        #expect(over.nextAction?.timing == .overdue(since: "2026-12-15"))

        let under = estimate(short([paid(.taxDeductedElsewhere, 21_201, on: "2026-05-01")]))
        #expect(under.instalments.count == 4)
        #expect(under.instalments.allSatisfy { $0.amountDue == 0 && $0.shortfall == 0 })
        #expect(under.interestSoFar == 0)
        let action = try #require(under.nextAction)
        #expect(action.timing == .withReturn)
        #expect(near(action.amount, 9_999))

        // What was paid anyway comes off; nothing is asked once it is all paid.
        func paying(_ amount: Double) -> TaxEstimate {
            estimate(short([paid(.taxDeductedElsewhere, 21_201, on: "2026-05-01"), paid(.advanceTax, amount, on: "2026-09-01")]))
        }
        #expect(near(try #require(paying(4_000).nextAction).amount, 5_999))
        #expect(paying(9_999).nextAction == nil)
    }

    @Test("A missing, old or odd salary figure is said")
    func salaryWarnings() {
        #expect(estimate(year()).warnings == [.noSalaryFigure])
        // September's statement is 86 days past its month's end; October's 55.
        #expect(estimate(year(salary: 2_000_000, asOfMonth: "2026-09")).warnings == [.salaryStale(asOfMonth: "2026-09", days: 86)])
        #expect(estimate(year(salary: 2_000_000, asOfMonth: "2026-10")).warnings.isEmpty)
        let ours = TaxEngine.taxOnSalaryAlone(3_000_000, rules: rules)
        #expect(estimate(year(salary: 3_000_000, payroll: ours + 10)).warnings.isEmpty)
        #expect(estimate(year(salary: 3_000_000, payroll: ours + 11)).warnings == [.payrollDiffers(payroll: ours + 11, engine: ours)])
        var old = year(salary: 3_000_000, payroll: 700_000)
        old.regime = .old
        #expect(estimate(old).warnings == [.oldRegime], "old-regime payroll tax is not compared with new-regime rules")
    }

    @Test("A line more than 45 days behind is said, unless it already runs to the year's end")
    func staleLines() {
        func record(_ through: String) -> TaxYearRecord {
            year(salary: 3_000_000, lines: [line(.savingsInterest, 10, id: "a", through: through)])
        }
        #expect(estimate(record("2026-11-10")).warnings.isEmpty)
        #expect(estimate(record("2026-11-09")).warnings
                == [.lineStale(id: "a", label: "Example savingsInterest", through: "2026-11-09", days: 46)])
        var whole = record("2027-03-31")
        whole.salary?.asOfMonth = "2027-03"
        #expect(estimate(whole, today: "2027-07-01").warnings.isEmpty)
    }

    @Test("Within 1,00,000 above a surcharge line is said, at the line and further off it is not")
    func nearThreshold() {
        func warned(_ salary: Double) -> Bool {
            estimate(year(salary: salary)).warnings.contains { if case .nearSurchargeThreshold = $0 { true } else { false } }
        }
        #expect(!warned(5_000_000))
        #expect(warned(5_000_001))
        #expect(warned(5_100_000))
        #expect(!warned(5_100_001))
        #expect(warned(10_050_000))
    }

    @Test("The rest of an interest line: the last 92 days' daily average for the days left")
    func projection() {
        // 25 September to 25 December is 92 days: 920 in it is 10 a day, and 96 days are left.
        let entries = [TaxDatedAmount(date: "2026-09-24", amount: 5_000), TaxDatedAmount(date: "2026-09-25", amount: 420),
                       TaxDatedAmount(date: "2026-12-25", amount: 500)]
        #expect(TaxProjection.expectedMore(entries: entries, through: "2026-12-25", yearEnd: "2027-03-31") == 960)
        #expect(TaxProjection.expectedMore(entries: [], through: "2026-12-25", yearEnd: "2027-03-31") == 0)
        #expect(TaxProjection.expectedMore(entries: entries, through: "2027-03-31", yearEnd: "2027-03-31") == 0)
        #expect(TaxProjection.expectedMore(entries: entries, through: "soon", yearEnd: "2027-03-31") == nil)
        for kind in [TaxLineKind.savingsInterest, .depositInterest, .otherInterest] {
            #expect(TaxProjection.expectedMore(for: kind, entries: entries, through: "2026-12-25", yearEnd: "2027-03-31") == 960)
        }
        for kind in [TaxLineKind.dividend, .foreignDividend, .equityShortTerm, .equityLongTerm, .otherGains,
                     .otherLongTerm, .other] {
            #expect(TaxProjection.expectedMore(for: kind, entries: entries, through: "2026-12-25", yearEnd: "2027-03-31") == 0)
        }
    }
}

@Suite("Tax: the words")
struct TaxTextTests {
    @Test("The next action names the amount in rupees and the date")
    func nextAction() {
        #expect(TaxText.nextAction(TaxNextAction(amount: 124_420.6, timing: .overdue(since: "2026-12-15")))
                == "Pay ₹1,24,421 now. It was due by 15 Dec 2026.")
        #expect(TaxText.nextAction(TaxNextAction(amount: 7_800, timing: .dueBy("2027-03-15")))
                == "Pay ₹7,800 by 15 Mar 2027.")
        #expect(TaxText.nextAction(TaxNextAction(amount: 9_999, timing: .withReturn))
                == "Pay ₹9,999 with the tax return. No advance tax instalment is due on an amount this small.")
        #expect(TaxText.nextAction(nil) == "No tax payment is due.")
    }

    @Test("Each warning is a short sentence with its figures")
    func warnings() {
        #expect(TaxText.warning(.noSalaryFigure) == "There is no salary figure. Add the payroll tax statement or enter it by hand.")
        #expect(TaxText.warning(.salaryStale(asOfMonth: "2026-09", days: 86))
                == "The salary figures are as of Sep 2026. Add a newer payroll statement.")
        #expect(TaxText.warning(.lineStale(id: "a", label: "Example savings ending 0042", through: "2026-11-09", days: 46))
                == "Example savings ending 0042 runs only to 9 Nov 2026. Add a newer file.")
        #expect(TaxText.warning(.oldRegime) == "The old regime is chosen. This estimate uses the new regime only.")
        #expect(TaxText.warning(.payrollDiffers(payroll: 500_000, engine: 499_200))
                == "Payroll has ₹5,00,000 as the tax on salary, but these rules give ₹4,99,200. Check the statement.")
        #expect(TaxText.warning(.nearSurchargeThreshold(threshold: 5_000_000, above: 87_337.97))
                == "Income is ₹87,338 above ₹50,00,000. Here each rupee off income saves about a rupee of tax.")
    }

    @Test("Every kind of income has a name")
    func kinds() {
        let names: [TaxLineKind: String] = [
            .savingsInterest: "Savings interest", .depositInterest: "Deposit interest", .otherInterest: "Other interest",
            .dividend: "Dividends", .foreignDividend: "Foreign dividends", .equityShortTerm: "Short-term equity gains",
            .equityLongTerm: "Long-term equity gains", .otherGains: "Other gains at slab rates",
            .otherLongTerm: "Other long-term gains", .other: "Other income",
        ]
        for (kind, name) in names { #expect(TaxText.kind(kind) == name) }
    }

    @Test("Each merge warning says what is kept or left out")
    func mergeWarnings() {
        let mine = TaxIncomeLine(id: "hand:nsc", kind: .otherInterest, label: "NSC interest", entries: [], source: byHand)
        var theirs = mine
        theirs.source = TaxSource(kind: .document(.annualInformationStatement), importedOn: "2026-12-01")
        #expect(TaxText.warning(.alsoEnteredByHand(hand: mine, incoming: theirs))
                == "NSC interest is entered by hand and also appears in the AIS. Check that it is not counted twice.")
        #expect(TaxText.warning(.handLineKept(hand: mine, incoming: theirs))
                == "NSC interest is entered by hand, so your figure is kept and the one in the AIS is left out.")
        #expect(TaxText.warning(.handSalaryKept) == "The salary figures were entered by hand, so they are kept.")
        #expect(TaxText.warning(.handPayslipKept(month: "2026-11")) == "The Nov 2026 payslip was entered by hand, so it is kept.")
        #expect(TaxText.warning(.salaryOutsideYear("2026-03"))
                == "The salary figures as of Mar 2026 are outside this tax year and are left out.")
        #expect(TaxText.warning(.payslipOutsideYear("2026-03")) == "The Mar 2026 payslip is outside this tax year and is left out.")
        #expect(TaxText.warning(.paymentOutsideYear(paid(.advanceTax, 100, on: "2026-03-30")))
                == "The payment of ₹100 on 30 Mar 2026 is outside this tax year and is left out.")
    }
}
