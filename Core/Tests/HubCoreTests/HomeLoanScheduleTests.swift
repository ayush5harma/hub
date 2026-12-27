import Foundation
import Testing
@testable import HubCore

/// The lender's illustrative schedule on FICTIONAL loans. Expected values were worked out apart from
/// this implementation: the small loan by hand (1% a month on round numbers, every row below), the
/// 75 L loan with a separate Python script using decimal.Decimal and ROUND_HALF_UP on the same
/// written rules (sanction month 0, flat moratorium interest added, interest rounded every month,
/// last row pays everything), then copied here.
@Suite("Home loan schedule")
struct HomeLoanScheduleTests {
    /// ₹1,20,000 at 12% (1% a month), 2 moratorium months, tenure 6 months, EMI ₹31,000.
    private func small(emi: Double = 31_000, tenure: Int = 6, moratorium: Int = 2,
                       sanctionedOn: String = "2027-01-15", firstEMI: String = "2027-04-05") -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank", scheme: "Fictional", sanctionedOn: sanctionedOn, sanctionedAmount: 120_000,
                       annualRate: 12, rateBasis: "", tenureMonths: tenure, moratoriumMonths: moratorium, emi: emi,
                       firstEMIDate: firstEMI)
    }

    private func amount(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    @Test("a small loan matches the hand-worked table row by row")
    func smallLoanByHand() throws {
        let schedule = try HomeLoanSchedule(loan: small())
        // month, date, instalment, principal, interest, amount due
        let expected: [(Int, String, String, String, String, String)] = [
            (0, "2027-01-15", "0", "0", "0", "120000"),
            (1, "2027-02-05", "0", "0", "1200", "121200"),
            (2, "2027-03-05", "0", "0", "1200", "122400"),
            (3, "2027-04-05", "31000", "29776", "1224", "92624"),
            (4, "2027-05-05", "31000", "30073.76", "926.24", "62550.24"),
            (5, "2027-06-05", "31000", "30374.5", "625.5", "32175.74"),
            (6, "2027-07-14", "32497.5", "32175.74", "321.76", "0"),
        ]
        #expect(schedule.rows.count == expected.count)
        for (row, want) in zip(schedule.rows, expected) {
            #expect(row.month == want.0)
            #expect(row.date == want.1, "month \(want.0)")
            #expect(row.instalment == amount(want.2), "month \(want.0)")
            #expect(row.principal == amount(want.3), "month \(want.0)")
            #expect(row.interest == amount(want.4), "month \(want.0)")
            #expect(row.amountDue == amount(want.5), "month \(want.0)")
        }
        #expect(schedule.rows.map(\.kind) == [.sanction, .moratorium, .moratorium, .emi, .emi, .emi, .last])
        #expect(schedule.moratoriumMonthlyInterest == 1200)
        #expect(schedule.moratoriumInterestTotal == 2400)
        #expect(schedule.dueAtEMIStart == 122_400)
        #expect(schedule.emiCount == 3)
        #expect(schedule.firstEMIDate == "2027-04-05")
        #expect(schedule.lastInstalment == amount("32497.50"))
        #expect(schedule.lastDate == "2027-07-14")
        #expect(schedule.totalInterest == amount("5497.50"))
        #expect(schedule.totalPayable == amount("125497.50"))
    }

    @Test("a fictional 75 L loan matches the independent reference to the paisa")
    func fictionalLoanMatchesReference() throws {
        let loan = HomeLoanStatus(lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-09-14",
                                  sanctionedAmount: 7_500_000, annualRate: 8.4, rateBasis: "", tenureMonths: 240,
                                  moratoriumMonths: 12, emi: 71_480, firstEMIDate: "2027-10-05")
        let schedule = try HomeLoanSchedule(loan: loan)
        let rows = schedule.rows
        #expect(schedule.moratoriumMonthlyInterest == 52_500)
        #expect(schedule.dueAtEMIStart == 8_130_000)
        #expect(rows[13].principal == 14_570)
        #expect(rows[13].interest == 56_910)
        #expect(rows[239].amountDue == amount("71116.41"))
        #expect(rows[240].interest == amount("497.81"))
        #expect(schedule.lastInstalment == amount("71614.22"))
        #expect(schedule.totalInterest == amount("8797574.22"))
        #expect(schedule.totalPayable == amount("16297574.22"))
        #expect(schedule.lastDate == "2046-09-13")
        #expect(rows[1].date == "2026-10-05")
        #expect(rows[12].date == "2027-09-05")
        #expect(rows[13].date == "2027-10-05")
    }

    @Test("invariants hold on several fictional loans")
    func invariants() throws {
        let loans = [
            small(),
            small(emi: 15_700, tenure: 8, moratorium: 0, firstEMI: "2027-02-15"),
            HomeLoanStatus(lender: "Example", scheme: "", sanctionedOn: "2026-01-31", sanctionedAmount: 2_345_678.9,
                           annualRate: 9.15, rateBasis: "", tenureMonths: 120, moratoriumMonths: 6, emi: 31_500,
                           firstEMIDate: "2026-08-31"),
        ]
        for loan in loans {
            let schedule = try HomeLoanSchedule(loan: loan)
            #expect(schedule.rows.count == loan.tenureMonths + 1)
            #expect(schedule.rows.last?.amountDue == 0)
            let principalPaid = schedule.rows.filter { $0.kind == .emi || $0.kind == .last }.reduce(Decimal(0)) { $0 + $1.principal }
            #expect(principalPaid == schedule.dueAtEMIStart)
            #expect(schedule.totalPayable == schedule.sanctionedAmount + schedule.totalInterest)
            #expect(schedule.rows.allSatisfy { HomeLoanSchedule.paise($0.interest) == $0.interest })
            #expect(zip(schedule.rows, schedule.rows.dropFirst()).allSatisfy { $0.date < $1.date })
        }
    }

    @Test("a moratorium-free loan has no moratorium interest")
    func noMoratorium() throws {
        let schedule = try HomeLoanSchedule(loan: small(emi: 15_700, tenure: 8, moratorium: 0, firstEMI: "2027-02-15"))
        #expect(schedule.moratoriumMonthlyInterest == nil)
        #expect(schedule.moratoriumInterestTotal == 0)
        #expect(schedule.dueAtEMIStart == 120_000)
        #expect(schedule.rows[1].interest == 1200)
    }

    @Test("half a paisa rounds up, and the plan's 8.4 is read as written")
    func rounding() {
        #expect(HomeLoanSchedule.paise(amount("1000.005")) == amount("1000.01"))
        #expect(HomeLoanSchedule.paise(amount("1000.0049")) == amount("1000"))
        #expect(HomeLoanSchedule.paise(amount("625.5024")) == amount("625.5"))
        #expect(HomeLoanSchedule.decimal(8.4) == amount("8.4"))
    }

    @Test("a month-end EMI day clamps in short months")
    func monthEnd() throws {
        let schedule = try HomeLoanSchedule(loan: small(sanctionedOn: "2026-12-10", firstEMI: "2027-03-31"))
        #expect(schedule.rows[1].date == "2027-01-31")
        #expect(schedule.rows[2].date == "2027-02-28")
        #expect(schedule.rows[4].date == "2027-04-30")
        #expect(schedule.lastDate == "2027-06-09")
    }

    @Test("terms that cannot amortise give an error, never a table")
    func refusals() {
        #expect(throws: HomeLoanScheduleError.emiNotAboveInterest) { try HomeLoanSchedule(loan: small(emi: 1224)) }
        #expect(throws: HomeLoanScheduleError.tenureNotAboveMoratorium) { try HomeLoanSchedule(loan: small(tenure: 2)) }
        #expect(throws: HomeLoanScheduleError.invalidDate("firstEMIDate")) { try HomeLoanSchedule(loan: small(firstEMI: "2027-02-30")) }
        #expect(throws: HomeLoanScheduleError.invalidDate("sanctionedOn")) { try HomeLoanSchedule(loan: small(sanctionedOn: "")) }
        #expect(throws: HomeLoanScheduleError.datesOutOfOrder) { try HomeLoanSchedule(loan: small(firstEMI: "2027-02-05")) }
        #expect(throws: HomeLoanScheduleError.paidOffEarly(month: 4)) { try HomeLoanSchedule(loan: small(emi: 70_000)) }
        #expect(throws: HomeLoanScheduleError.invalidAmount("emi")) { try HomeLoanSchedule(loan: small(emi: 0)) }
        if case .success = HomeLoanSchedule.make(small(emi: 0)) { Issue.record("a zero EMI must not make a table") }
    }

    @Test("rows group by calendar year")
    func byYear() throws {
        let schedule = try HomeLoanSchedule(loan: small(sanctionedOn: "2026-11-15", firstEMI: "2027-02-05"))
        #expect(schedule.rowsByYear.map(\.year) == ["2026", "2027"])
        #expect(schedule.rowsByYear.map(\.rows.count) == [2, 5])
    }
}
