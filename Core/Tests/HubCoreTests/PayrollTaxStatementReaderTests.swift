import Foundation
import XCTest
@testable import HubCore

/// Every name, employer and figure here is invented. The layout is as PDFKit hands a statement over: table cells
/// out of order, a column of figures detached from its labels, and a page break inside the working.
enum PayrollFixture {
    static func pages(year: String = "2026-2027", regime: String = "NEW", m: String = "2,000,000.00",
                      n: String? = "208,000.00", o: String = "138,664.00", q: String? = "69,336.00",
                      instalment: String? = "17334.00", instalments: Int = 4) -> [String] {
        let first = """
        Income Tax Computation For The Tax Year \(year)
        EXAMPLE SOFTWARE PRIVATE LIMITED
        Statement as of Nov 2026
        Employee Name : Example Person   Employee No : 1234
        Date of Birth : 01-Jan-1990 Age : 36 years and 11 months Tax Regime: \(regime)
        Particulars Gross Exempt Taxable
        BASIC 1,200,000.00 0.00 1,200,000.00
        0.00
        150,000.00
        Special Allowance 950,000.00 0.00 950,000.00
        0.00
        L) Deductions under 80CCD(2) Employer NPS
        150,000.00
        ... Sub Total 150,000.00 150,000.00 M) Taxable Income ................................ \(m)
        150,000.00
        0.00
        """
        var second = ["0.00"]
        if let n { second.append("N) Total Tax to be Paid ................................................ \(n)") }
        second += ["0.00", "150,000.00",
                   "O) Tax Paid Till Date ..................................... Created on: Dec 05, 2026 9:15 AM \(o)",
                   "2,000,000.00"]
        if let q { second.append("Q) Annual Tax Balance ................................................... \(q)") }
        second.append("0.00")
        if let instalment {
            second.append("S) Balance Payable (in \(instalments) Installments) - Income Tax @Rate of Rs. \(instalment) per month from Dec 2026")
        }
        return [first, second.joined(separator: "\n")]
    }

    /// A statement whose figures are consistent with each other for the given salary and tax.
    static func consistent(m: String, n: String) -> [String] { pages(m: m, n: n, o: "0.00", q: n, instalment: nil) }
}

final class PayrollTaxStatementReaderTests: XCTestCase {
    private func assertRefused(_ pages: [String], _ expected: TaxDocumentError, expecting year: String? = nil,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try PayrollTaxStatementReader.read(pages: pages, expecting: year), file: file, line: line) {
            XCTAssertEqual($0 as? TaxDocumentError, expected, file: file, line: line)
        }
    }

    func testReadsTheLabelledFiguresAmongDetachedColumns() throws {
        let statement = try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(), expecting: "2026-27")
        XCTAssertEqual(statement, PayrollTaxStatement(
            taxYear: "2026-27", asOfMonth: "2026-11", regime: .new, taxableIncome: 2_000_000, totalTax: 208_000,
            taxPaidToDate: 138_664, annualBalance: 69_336, monthlyInstalment: 17_334, instalmentsLeft: 4,
            payrollDiffers: false))
        // Four instalments of 17,334 are the whole balance, so the printed figure already includes the month.
        XCTAssertEqual(statement.taxCutThroughMonth, 138_664)
    }

    /// Measured on the owner's statement of 25 Dec 2026: "Tax Paid Till Date" stopped before the month the
    /// statement was run for, whose deduction sat on its own line R, and line S spread the rest over the
    /// months after it. What has been cut through the month is the year's tax less those instalments.
    func testTheMonthsOwnDeductionIsCountedWhenThePrintedFigureStopsBeforeIt() throws {
        let pages = PayrollFixture.pages(o: "121,330.00", q: "86,670.00")
        let statement = try PayrollTaxStatementReader.read(pages: pages)
        XCTAssertEqual(statement.taxPaidToDate, 121_330)
        XCTAssertEqual(statement.taxCutThroughMonth, 138_664)
    }

    func testFiguresThatDoNotFitOneMonthsDeductionLeaveThePrintedFigureAlone() throws {
        // Two months' worth between the printed figure and the instalments: not explained, so not adjusted.
        let two = try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(o: "103,996.00", q: "104,004.00"))
        XCTAssertEqual(two.taxCutThroughMonth, 103_996)
        // Instalments that come to more than the balance would mean less was cut than printed.
        let more = try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(instalments: 5))
        XCTAssertEqual(more.taxCutThroughMonth, 138_664)
        let none = try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(q: nil, instalment: nil))
        XCTAssertNil(none.instalmentsLeft)
        XCTAssertEqual(none.taxCutThroughMonth, 138_664)
    }

    func testTheBalanceAndInstalmentLinesMayBeAbsent() throws {
        let statement = try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(q: nil, instalment: nil))
        XCTAssertNil(statement.annualBalance)
        XCTAssertNil(statement.monthlyInstalment)
        XCTAssertEqual(statement.totalTax, 208_000)
    }

    func testARepeatedLineWithTheSameFigureIsNotAConflict() throws {
        var pages = PayrollFixture.pages()
        pages.append("N) Total Tax to be Paid ........ 208,000.00")
        XCTAssertEqual(try PayrollTaxStatementReader.read(pages: pages).totalTax, 208_000)
        pages.append("N) Total Tax to be Paid ........ 209,000.00")
        assertRefused(pages, .conflicting("N) Total Tax to be Paid"))
    }

    func testAMissingLabelIsRefused() {
        assertRefused(PayrollFixture.pages(n: nil), .missing("N) Total Tax to be Paid"))
        let without = { (label: String) in PayrollFixture.pages().map { $0.replacingOccurrences(of: label, with: "Z) Other") } }
        assertRefused(without("M) Taxable Income"), .missing("M) Taxable Income"))
        assertRefused(without("O) Tax Paid Till Date"), .missing("O) Tax Paid Till Date"))
        assertRefused(without("Statement as of"), .missing("The statement's month"))
        assertRefused(without("Tax Regime:"), .missing("Tax Regime"))
    }

    /// A figure that fell onto the next line must not be replaced by a neighbour from the detached column.
    func testAFigureNotOnItsLabelsLineIsNotGuessed() {
        assertRefused(PayrollFixture.pages(m: "\n2,000,000.00"), .unreadable("M) Taxable Income"))
        assertRefused(PayrollFixture.pages(n: ""), .unreadable("N) Total Tax to be Paid"))
    }

    func testALetterInABracketAfterTheLabelIsNotTheNextLabel() throws {
        let pages = PayrollFixture.pages().map {
            $0.replacingOccurrences(of: "M) Taxable Income", with: "M) Taxable Income (I - L)")
        }
        XCTAssertEqual(try PayrollTaxStatementReader.read(pages: pages).taxableIncome, 2_000_000)
        // Another label on the same line still ends this one's part of it.
        assertRefused(PayrollFixture.pages(m: "N) Total Tax to be Paid 208,000.00"), .unreadable("M) Taxable Income"))
    }

    func testGarbageAndTwoFiguresAreRefused() {
        for bad in ["2,000,00O.00", "20,00,000.00", "-2,000,000.00", "2,000,000.00 0.00", "2000000", "abc"] {
            assertRefused(PayrollFixture.pages(m: bad), .unreadable("M) Taxable Income"))
        }
        assertRefused(PayrollFixture.pages(instalment: "17,33x.00"), .unreadable("The monthly instalment"))
        assertRefused(PayrollFixture.pages(q: "69,3.00"), .unreadable("Q) Annual Tax Balance"))
    }

    func testFiguresThatDoNotFollowAreRefused() {
        assertRefused(PayrollFixture.pages(o: "208,001.00", q: nil),
                      .doesNotAddUp("Tax Paid Till Date is more than Total Tax to be Paid"))
        assertRefused(PayrollFixture.pages(q: "69,338.00"),
                      .doesNotAddUp("Annual Tax Balance is not Total Tax to be Paid less Tax Paid Till Date"))
        XCTAssertNoThrow(try PayrollTaxStatementReader.read(pages: PayrollFixture.pages(q: "69,337.00")), "a rupee of rounding")
    }

    func testAnotherTaxYearIsRefusedWithBothYearsNamed() {
        let pages = PayrollFixture.pages(year: "2027-2028")
        assertRefused(pages, .wrongTaxYear(expected: "2026-27", found: "2027-28"), expecting: "2026-27")
        let message = TaxDocumentError.wrongTaxYear(expected: "2026-27", found: "2027-28").errorDescription ?? ""
        XCTAssertTrue(message.contains("2026-27") && message.contains("2027-28"), message)
        assertRefused(PayrollFixture.pages(year: "2025-2026"), .noRulesForTaxYear("2025-26"))
        assertRefused(PayrollFixture.pages(year: "2026-2028"), .unreadable("The tax year"))
    }

    func testAnOldRegimeStatementIsReadAndNotCrossChecked() throws {
        let pages = PayrollFixture.pages(regime: "OLD", n: "300,000.00", q: "161,336.00")
        let statement = try PayrollTaxStatementReader.read(pages: pages)
        XCTAssertEqual(statement.regime, .old)
        XCTAssertEqual(statement.totalTax, 300_000)
        XCTAssertFalse(statement.payrollDiffers)
        assertRefused(PayrollFixture.pages(regime: "FLEXI"), .unreadable("Tax Regime"))
    }

    func testPayrollDiffersOnlyBeyondTenRupees() throws {
        let near = try PayrollTaxStatementReader.read(pages: PayrollFixture.consistent(m: "2,000,000.00", n: "208,010.00"))
        XCTAssertFalse(near.payrollDiffers)
        let far = try PayrollTaxStatementReader.read(pages: PayrollFixture.consistent(m: "2,000,000.00", n: "208,011.00"))
        XCTAssertTrue(far.payrollDiffers)
        XCTAssertEqual(far.totalTax, 208_011, "the figures are still returned as printed")
    }

    /// The tax on the salary alone across the slabs, the rebate, each surcharge step and its marginal relief.
    func testTheCrossCheckFollowsTheSlabsReliefAndSurcharge() throws {
        let cases: [(m: String, n: String)] = [
            ("1,200,000.00", "0.00"),               // rebated in full
            ("1,210,000.00", "10,400.00"),          // tax capped at the income above 12L
            ("4,796,752.00", "1,059,787.00"),       // the spec's anchor
            ("5,010,000.00", "1,133,600.00"),       // surcharge capped just above 50L
            ("6,000,000.00", "1,578,720.00"),       // 10%
            ("10,100,000.00", "3,055,520.00"),      // capped just above 1Cr
            ("12,000,000.00", "3,803,280.00")       // 15%
        ]
        for (m, n) in cases {
            let statement = try PayrollTaxStatementReader.read(pages: PayrollFixture.consistent(m: m, n: n))
            XCTAssertFalse(statement.payrollDiffers, "salary \(m)")
        }
    }

    func testAnotherDocumentIsRefused() {
        assertRefused(["Payslip for the month of Nov 2026"], .notThisDocument(.payrollStatement))
        assertRefused([], .notThisDocument(.payrollStatement))
    }
}
