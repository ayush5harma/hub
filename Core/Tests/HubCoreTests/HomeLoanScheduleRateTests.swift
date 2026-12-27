import Foundation
import Testing
@testable import HubCore

/// The schedule after a rate change, on FICTIONAL loans. The small loan (₹1,20,000, 12% then 18%,
/// i.e. 1% then 1.5% a month) is worked by hand below. The 75 L loan's figures come from a separate
/// Python script using decimal.Decimal and ROUND_HALF_UP on the written rules (each row at the rate
/// in force on its date, the EMI kept, rows until the amount due plus interest fits in one EMI,
/// the level EMI by the annuity formula rounded up), then copied here.
@Suite("Home loan schedule with rate changes")
struct HomeLoanScheduleRateTests {
    private func amount(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    private func change(_ day: String, _ rate: Double) -> HomeLoanRateChange {
        HomeLoanRateChange(id: "\(day)-rate", effectiveFrom: day, annualRate: rate)
    }

    /// ₹1,20,000 at 12%, 2 moratorium months, tenure 6 months, EMI ₹31,000 (HomeLoanScheduleTests).
    private func small(_ changes: [HomeLoanRateChange]? = nil, emi: Double = 31_000) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Fictional", sanctionedOn: "2027-01-15", sanctionedAmount: 120_000,
                       annualRate: 12, rateBasis: "", tenureMonths: 6, moratoriumMonths: 2, emi: emi,
                       firstEMIDate: "2027-04-05", rateChanges: changes)
    }

    /// The fictional 75 L loan of HomeLoanScheduleTests.
    private func large(_ changes: [HomeLoanRateChange]? = nil) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-09-14", sanctionedAmount: 7_500_000,
                       annualRate: 8.4, rateBasis: "", tenureMonths: 240, moratoriumMonths: 12, emi: 71_480,
                       firstEMIDate: "2027-10-05", rateChanges: changes)
    }

    /// Pays `emi` each month from `due` at one rate, interest rounded to paise, apart from this
    /// code: true when the loan is cleared within `payments` instalments of at most `emi`.
    private func clears(_ due: Decimal, rate: Decimal, payments: Int, emi: Decimal) -> Bool {
        var due = due
        for _ in 0..<payments {
            let interest = HomeLoanSchedule.paise(due * rate / 1200)
            if due + interest <= emi { return true }
            due = due + interest - emi
        }
        return false
    }

    @Test("a rise from the second moratorium month matches the hand-worked table and runs a month longer")
    func smallRiseByHand() throws {
        let schedule = try HomeLoanSchedule(loan: small([change("2027-03-01", 18)]))
        // month, date, kind, instalment, principal, interest, amount due
        let expected: [(Int, String, HomeLoanScheduleRow.Kind, String, String, String, String)] = [
            (0, "2027-01-15", .sanction, "0", "0", "0", "120000"),
            (1, "2027-02-05", .moratorium, "0", "0", "1200", "121200"),        // 1% of 1,20,000
            (2, "2027-03-05", .moratorium, "0", "0", "1800", "123000"),        // 1.5% of 1,20,000, not compounded
            (3, "2027-04-05", .emi, "31000", "29155", "1845", "93845"),        // 1.5% of 1,23,000
            (4, "2027-05-05", .emi, "31000", "29592.32", "1407.68", "64252.68"), // 1407.675 rounds up
            (5, "2027-06-05", .emi, "31000", "30036.21", "963.79", "34216.47"),
            (6, "2027-07-05", .emi, "31000", "30486.75", "513.25", "3729.72"), // 34,216.47 + 513.25 > EMI
            (7, "2027-08-05", .last, "3785.67", "3729.72", "55.95", "0"),      // on the EMI day, not 14 Jul
        ]
        #expect(schedule.rows.count == expected.count)
        for (row, want) in zip(schedule.rows, expected) {
            #expect(row.month == want.0)
            #expect(row.date == want.1, "month \(want.0)")
            #expect(row.kind == want.2, "month \(want.0)")
            #expect(row.instalment == amount(want.3), "month \(want.0)")
            #expect(row.principal == amount(want.4), "month \(want.0)")
            #expect(row.interest == amount(want.5), "month \(want.0)")
            #expect(row.amountDue == amount(want.6), "month \(want.0)")
        }
        #expect(schedule.rateChangesApplied)
        #expect(schedule.annualRate == 18)
        #expect(schedule.moratoriumMonthlyInterest == 1800, "the last moratorium month's")
        #expect(schedule.moratoriumInterestTotal == 3000)
        #expect(schedule.dueAtEMIStart == 123_000)
        #expect(schedule.emiCount == 4)
        #expect(schedule.months == 7)
        #expect(schedule.monthsBeyondTenure == 1)
        #expect(schedule.lastDate == "2027-08-05")
        #expect(schedule.lastInstalment == amount("3785.67"))
        #expect(schedule.totalInterest == amount("7785.67"))
        #expect(schedule.totalPayable == amount("127785.67"))
        #expect(schedule.emiToKeepTenure == 31_912)
        #expect(schedule.emiToKeepTenureFrom == "2027-04-05", "the change is before the first EMI")
    }

    @Test("a rise and a cut on the 75 L loan match the independent reference")
    func largeRiseAndCut() throws {
        let rise = try HomeLoanSchedule(loan: large([change("2027-01-01", 8.9)]))
        #expect(rise.rows[3].interest == 52_500, "Dec 2026 is still at 8.4%")
        #expect(rise.rows[4].date == "2027-01-05")
        #expect(rise.rows[4].interest == 55_625, "the first changed moratorium month: 8.9% of 75 L / 12")
        #expect(rise.moratoriumMonthlyInterest == 55_625)
        #expect(rise.moratoriumInterestTotal == 658_125)
        #expect(rise.dueAtEMIStart == 8_158_125)
        #expect(rise.rows[13].interest == amount("60506.09"))
        #expect(rise.rows[13].principal == amount("10973.91"))
        #expect(rise.months == 266)
        #expect(rise.monthsBeyondTenure == 26)
        #expect(rise.lastDate == "2048-11-05")
        #expect(rise.lastInstalment == amount("42674.03"))
        #expect(rise.totalInterest == amount("10627114.03"))
        #expect(rise.emiToKeepTenure == 74_286)
        #expect(rise.emiToKeepTenureFrom == rise.firstEMIDate)

        let cut = try HomeLoanSchedule(loan: large([change("2027-01-01", 7.9)]))
        #expect(cut.dueAtEMIStart == 8_101_875)
        #expect(cut.rows[13].interest == amount("53337.34"))
        #expect(cut.months == 221)
        #expect(cut.monthsBeyondTenure == -19)
        #expect(cut.lastDate == "2045-02-05")
        #expect(cut.lastInstalment == amount("68704.65"))
        #expect(cut.totalInterest == amount("7436544.65"))
        #expect(cut.emiToKeepTenure == 68_735)

        // A second change during the EMIs: rows after it use it, and the level EMI starts from the
        // first EMI on or after it, at its rate, over the months left to the sanction's end.
        let two = try HomeLoanSchedule(loan: large([change("2027-01-01", 8.9), change("2029-06-01", 8.65)]))
        #expect(two.months == 256)
        #expect(two.lastDate == "2048-01-05")
        #expect(two.lastInstalment == amount("24250.30"))
        #expect(two.totalInterest == amount("9893890.30"))
        #expect(two.annualRate == amount("8.9"))
        #expect(two.rows[33].date == "2029-06-05")
        #expect(two.rows[32].amountDue == amount("7922472.42"))
        #expect(two.emiToKeepTenure == 73_639)
        #expect(two.emiToKeepTenureFrom == "2029-06-05")
    }

    @Test("invariants hold after a rise and after a cut")
    func invariants() throws {
        let loans = [small([change("2027-03-01", 18)]), large([change("2027-01-01", 8.9)]), large([change("2027-01-01", 7.9)]),
                     large([change("2026-09-14", 9.15)]), large([change("2028-03-01", 8.15), change("2031-07-15", 9.4)])]
        for loan in loans {
            let schedule = try HomeLoanSchedule(loan: loan)
            #expect(schedule.rateChangesApplied)
            #expect(schedule.rows.last?.amountDue == 0)
            #expect(schedule.rows.last?.kind == .last)
            #expect(schedule.rows.count == schedule.months + 1)
            #expect(schedule.rows.map(\.month) == Array(0...schedule.months))
            #expect(zip(schedule.rows, schedule.rows.dropFirst()).allSatisfy { $0.date < $1.date })
            let principalPaid = schedule.rows.filter { $0.kind == .emi || $0.kind == .last }.reduce(Decimal(0)) { $0 + $1.principal }
            #expect(principalPaid == schedule.dueAtEMIStart)
            #expect(schedule.totalPayable == schedule.sanctionedAmount + schedule.totalInterest)
            #expect(schedule.rows.allSatisfy { HomeLoanSchedule.paise($0.interest) == $0.interest })
            #expect(schedule.rows.filter { $0.kind == .emi }.allSatisfy { $0.instalment == schedule.emi })
            #expect(schedule.lastInstalment <= schedule.emi)
            #expect(schedule.monthsBeyondTenure == schedule.months - loan.tenureMonths)
        }
        #expect(try HomeLoanSchedule(loan: large([change("2027-01-01", 8.9)])).months > 240, "a rise runs longer")
        #expect(try HomeLoanSchedule(loan: large([change("2027-01-01", 7.9)])).months < 240, "a cut ends sooner")
    }

    @Test("the EMI to keep the tenure clears the loan by the sanction's last month and a rupee less does not")
    func emiToKeepTenure() throws {
        for loan in [small([change("2027-03-01", 18)]), large([change("2027-01-01", 8.9)]), large([change("2027-01-01", 7.9)]),
                     large([change("2026-09-14", 0)])] {
            let schedule = try HomeLoanSchedule(loan: loan)
            let keep = try #require(schedule.emiToKeepTenure)
            let payments = loan.tenureMonths - loan.moratoriumMonths
            #expect(keep == keep.rounded0, "a whole rupee")
            #expect(clears(schedule.dueAtEMIStart, rate: schedule.annualRate, payments: payments, emi: keep))
            #expect(!clears(schedule.dueAtEMIStart, rate: schedule.annualRate, payments: payments, emi: keep - 1))
            // The schedule agrees: at that EMI the table ends within the tenure.
            var kept = loan
            kept.emi = NSDecimalNumber(decimal: keep).doubleValue
            #expect(try HomeLoanSchedule(loan: kept).months <= loan.tenureMonths)
        }
        #expect(HomeLoanSchedule.levelEMI(120_000, annualRate: 0, payments: 7) == 17_143)
    }

    @Test("a change after the first EMI: the EMI to keep the end starts from that change's first EMI")
    func keepTenureAfterTheFirstEMI() throws {
        // (change, keep, from, month of that row, amount due before it, months left) from the reference.
        let cases: [(HomeLoanRateChange, Decimal, String, Int, String, Int)] = [
            (change("2029-06-01", 8.9), 73_871, "2029-06-05", 33, "7818383.27", 208),
            (change("2030-02-10", 7.65), 68_075, "2030-03-05", 42, "7663330.40", 199),
        ]
        for (moved, keep, from, month, dueBefore, left) in cases {
            let schedule = try HomeLoanSchedule(loan: large([moved]))
            #expect(schedule.emiToKeepTenure == keep, "\(moved.effectiveFrom)")
            #expect(schedule.emiToKeepTenureFrom == from)
            let row = try #require(schedule.rows.firstIndex { $0.date == from })
            #expect(schedule.rows[row].month == month)
            #expect(schedule.rows[row - 1].amountDue == amount(dueBefore))
            #expect(240 - month + 1 == left)
            // Paying it from that row on clears the loan by the sanction's last month; a rupee less does not.
            let rate = try #require(HomeLoanSchedule.decimal(moved.annualRate))
            #expect(clears(amount(dueBefore), rate: rate, payments: left, emi: keep))
            #expect(!clears(amount(dueBefore), rate: rate, payments: left, emi: keep - 1))
        }
        // A change whose first EMI comes after the sanction's last month leaves no months to spread over.
        let late = try HomeLoanSchedule(loan: large([change("2027-01-01", 8.9), change("2047-01-01", 9)]))
        #expect(late.months == 266)
        #expect(late.emiToKeepTenure == nil && late.emiToKeepTenureFrom == nil)
        #expect(try HomeLoanSchedule(loan: large()).emiToKeepTenureFrom == nil)
    }

    @Test("a change the flexed table never reaches leaves the sanction's table alone")
    func changeAfterTheLastEMIDay() throws {
        // EMI 31,500 clears the small loan in month 6 (5 Jul 2027 on the EMI day, 14 Jul in the fixed
        // table). A change from 10 Jul falls between the two: no row of either table is at a new rate.
        let today = try HomeLoanSchedule(loan: small(emi: 31_500))
        #expect(today.lastInstalment == amount("30967.30"))
        let late = try HomeLoanSchedule(loan: small([change("2027-07-10", 18)], emi: 31_500))
        #expect(!late.rateChangesApplied)
        #expect(late == today)
        // One from 5 Jul is in force on the flexed table's last row, so it applies.
        #expect(try HomeLoanSchedule(loan: small([change("2027-07-05", 18)], emi: 31_500)).rateChangesApplied)
    }

    @Test("without a change that moves a row's rate the table is exactly the sanction's")
    func unchangedTables() throws {
        for base in [small(), large()] {
            let today = try HomeLoanSchedule(loan: base)
            #expect(!today.rateChangesApplied)
            #expect(today.months == base.tenureMonths)
            #expect(today.monthsBeyondTenure == 0)
            #expect(today.emiToKeepTenure == nil)
            var empty = base
            empty.rateChanges = []
            #expect(try HomeLoanSchedule(loan: empty) == today)
            // The sanction's own rate recorded as a change moves nothing.
            var same = base
            same.rateChanges = [change(base.sanctionedOn, base.annualRate)]
            #expect(try HomeLoanSchedule(loan: same) == today)
            // A change on the last row's day moves that row; one after the table moves nothing.
            var after = base
            after.rateChanges = [change(today.lastDate, 99)]
            #expect(try HomeLoanSchedule(loan: after) != today)
            after.rateChanges = [change("2099-01-01", 99)]
            #expect(try HomeLoanSchedule(loan: after) == today)
        }
    }

    @Test("a rise the EMI cannot carry gives an error, never a table that runs forever")
    func refusals() {
        // 30% a month on the 1,57,200 due at the first EMI is 47,160, over the 31,000 EMI.
        #expect(throws: HomeLoanScheduleError.emiNotAboveInterest) { try HomeLoanSchedule(loan: small([change("2027-03-01", 360)])) }
        // 9.9% is carried at first (67,768 against 71,480); 10.5% from 2028 is not (about 71,500).
        #expect(throws: HomeLoanScheduleError.emiNotAboveInterest) {
            try HomeLoanSchedule(loan: large([change("2027-01-01", 9.9), change("2028-01-01", 10.5)]))
        }
        // 12 L at 12% from the sanction day with an EMI 5 paise over the 12,000 interest amortises,
        // but only after 1,246 months (the Python reference): past the cap, so no table.
        let slow = HomeLoanStatus(lender: "Example Bank", scheme: "Fictional", sanctionedOn: "2027-01-15", sanctionedAmount: 1_200_000,
                                  annualRate: 6, rateBasis: "", tenureMonths: 240, moratoriumMonths: 0, emi: 12_000.05,
                                  firstEMIDate: "2027-02-15", rateChanges: [change("2027-01-15", 12)])
        #expect(throws: HomeLoanScheduleError.emiNotAboveInterest) { try HomeLoanSchedule(loan: slow) }
        #expect(throws: HomeLoanScheduleError.invalidAmount("rateChanges")) { try HomeLoanSchedule(loan: small([change("2027-03-01", -1)])) }
        #expect(throws: HomeLoanScheduleError.invalidAmount("rateChanges")) { try HomeLoanSchedule(loan: small([change("2027-03-01", .nan)])) }
        #expect(throws: HomeLoanScheduleError.invalidDate("rateChanges")) { try HomeLoanSchedule(loan: small([change("2027-02-30", 18)])) }
        // A cut that clears the loan early is a table, not paidOffEarly.
        #expect(throws: Never.self) { try HomeLoanSchedule(loan: small([change("2027-01-15", 0)])) }
    }
}

private extension Decimal {
    var rounded0: Decimal {
        var input = self, output = Decimal()
        NSDecimalRound(&output, &input, 0, .plain)
        return output
    }
}
