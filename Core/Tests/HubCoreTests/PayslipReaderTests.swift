import Foundation
import XCTest
@testable import HubCore

/// Every name, employer and figure here is invented. The layout is a payslip table as PDFKit hands it over.
enum PayslipFixture {
    static func pages(month: String = "Nov 2026", incomeTax: String? = "INCOME TAX 17,334.00",
                      totals: String = "Total Earnings 180,000.00 180,000.00 Total Deductions 19,334.00",
                      net: String = "Net Pay for the Month 160666") -> [String] {
        let first = """
        EXAMPLE SOFTWARE PRIVATE LIMITED
        Payslip for the month of \(month)
        Name: Example Person [1234] Join Date: 01 Aug 2022 Designation: Engineer
        Earnings Master Amount
        Deductions Amount
        BASIC 100000 100,000.00
        HOUSE RENT ALLOWANCE 50000 50,000.00
        SPECIAL ALLOWANCE 30000 30,000.00
        PF 1,800.00
        PROF TAX 200.00
        \(incomeTax ?? "")
        """
        // The totals fall on a second page.
        let second = """
        \(totals)
        \(net)
        This is a computer generated payslip.
        """
        return [first, second]
    }
}

final class PayslipReaderTests: XCTestCase {
    private func assertRefused(_ pages: [String], _ expected: TaxDocumentError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try PayslipReader.read(pages: pages), file: file, line: line) {
            XCTAssertEqual($0 as? TaxDocumentError, expected, file: file, line: line)
        }
    }

    func testReadsTheMonthTaxAndTotals() throws {
        XCTAssertEqual(try PayslipReader.read(pages: PayslipFixture.pages()),
                       Payslip(month: "2026-11", incomeTax: 17_334, totalEarnings: 180_000, totalDeductions: 19_334, netPay: 160_666))
    }

    func testReadsAFullMonthNameIndianGroupingAndColumnsJoinedOnOneLine() throws {
        let pages = PayslipFixture.pages(
            month: "November 2026", incomeTax: "SPECIAL PAY 0 0.00 INCOME TAX 17,334.00",
            totals: "Total Earnings 1,80,000.00 1,80,000.00 Total Deductions 19,334.00",
            net: "Net Pay for the Month : Rs. 1,60,666.00")
        let payslip = try PayslipReader.read(pages: pages)
        XCTAssertEqual(payslip.month, "2026-11")
        XCTAssertEqual(payslip.totalEarnings, 180_000)
        XCTAssertEqual(payslip.netPay, 160_666)
    }

    func testAMissingLabelIsRefused() {
        assertRefused(PayslipFixture.pages(incomeTax: nil), .missing("INCOME TAX"))
        assertRefused(PayslipFixture.pages(totals: "Total Deductions 19,334.00"), .missing("Total Earnings"))
        assertRefused(PayslipFixture.pages(totals: "Total Earnings 180,000.00"), .missing("Total Deductions"))
        assertRefused(PayslipFixture.pages(net: "Net Salary 160666"), .missing("Net Pay for the Month"))
        assertRefused(PayslipFixture.pages(month: ""), .unreadable("The payslip's month"))
    }

    func testGarbageIsRefusedRatherThanReadAsZero() {
        assertRefused(PayslipFixture.pages(incomeTax: "INCOME TAX 17,33A.00"), .unreadable("INCOME TAX"))
        assertRefused(PayslipFixture.pages(incomeTax: "INCOME TAX -17,334.00"), .unreadable("INCOME TAX"))
        assertRefused(PayslipFixture.pages(totals: "Total Earnings 180,000.00 18O,000.00 Total Deductions 19,334.00"),
                      .unreadable("Total Earnings"))
        assertRefused(PayslipFixture.pages(totals: "Total Earnings 180,000.00 Total Deductions nil"),
                      .unreadable("Total Deductions"))
        assertRefused(PayslipFixture.pages(net: "Net Pay for the Month 16O666"), .unreadable("Net Pay for the Month"))
    }

    func testSumsThatDoNotAddUpAreRefused() {
        assertRefused(PayslipFixture.pages(net: "Net Pay for the Month 160668"),
                      .doesNotAddUp("Total Earnings less Total Deductions is not the Net Pay"))
        XCTAssertNoThrow(try PayslipReader.read(pages: PayslipFixture.pages(net: "Net Pay for the Month 160667")), "a rupee of rounding")
        assertRefused(PayslipFixture.pages(incomeTax: "INCOME TAX 19,335.00"),
                      .doesNotAddUp("INCOME TAX is more than Total Deductions"))
    }

    func testTwoDifferentFiguresOrMonthsAreRefused() {
        assertRefused(PayslipFixture.pages(incomeTax: "INCOME TAX 17,334.00\nINCOME TAX 18,000.00"), .conflicting("INCOME TAX"))
        assertRefused(PayslipFixture.pages() + PayslipFixture.pages(month: "Oct 2026"), .conflicting("The payslip's month"))
    }

    func testAnotherDocumentIsRefused() {
        assertRefused(["Annual Information Statement"], .notThisDocument(.payslip))
        assertRefused([], .notThisDocument(.payslip))
    }
}
