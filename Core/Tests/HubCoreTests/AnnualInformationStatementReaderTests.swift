import Foundation
import XCTest
@testable import HubCore

/// Every name, identifier and figure here is invented. The layout is as PDFKit hands the statement over: page breaks
/// inside tables, the page header of later pages, wrapped source names, a count and amount on their own line and
/// table headers that wrap and repeat.
enum AISFixture {
    static let pageHeader = """
    PAN Name Tax Year (T.Y.)
    ABCDE1234F EXAMPLE PERSON 2026-27
    """
    static let summaryHeader = "SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT"
    static let rowHeader = "SR. NO. QUARTER DATE OF PAYMENT/CREDIT AMOUNT PAID/CREDITED TDS DEDUCTED TDS DEPOSITED STATUS"
    static let paymentHeader = """
    SR. NO. FINANCIAL
    YEAR
    MAJOR HEAD MINOR HEAD TAX (A) SURCHARGE (B) EDUCATION
    CESS (C)
    OTHERS (D) TOTAL (A+B+C
    +D)
    BSR CODE DATE OF
    DEPOSIT
    CHALLAN
    SERIAL
    NUMBER
    CHALLAN IDENTIFICATION NUMBER
    """

    static var pages: [String] {
        let first = """
        Annual Information Statement (AIS - Form 168) Tax Year (T.Y.) 2026-27
        Part A-General Information
        Permanent Account Number (PAN) Aadhaar Number Name of Assessee
        ABCDE1234F XXXX XXXX 0000 EXAMPLE PERSON
        Date of Birth Mobile Number E-mail Address Address
        01/01/1990 9000000000 person@example.com 1 Example Street, Example City 400000
        Part B1-Information relating to tax deducted or collected at source
        Salary
        \(summaryHeader)
        1 TDS-392 Salary received (Section 392) EXAMPLE SOFTWARE PRIVATE LIMITED
        (MUMB12345D)
        6 24,00,000
        \(rowHeader)
        1 Q2(Jul-Sep) 30/09/2026 4,00,000 52,000 52,000 Active
        2 Q2(Jul-Sep) 31/08/2026 4,00,000 52,000 52,000 Active
        3 Q2(Jul-Sep) 31/07/2026 4,00,000 52,000 52,000 Active
        Page 1 of 4
        """
        let second = """
        \(pageHeader)
        SR. NO. QUARTER DATE OF PAYMENT/CREDIT AMOUNT PAID/CREDITED TDS DEDUCTED TDS DEPOSITED
        STATUS
        4 Q1(Apr-Jun) 30/06/2026 4,00,000 52,000 52,000 Active
        5 Q1(Apr-Jun) 31/05/2026 4,00,000 52,000 52,000
        Active
        6 Q1(Apr-Jun) 30/04/2026 4,00,000 52,000 52,000 Active
        Dividend
        \(summaryHeader)
        1 TDS-393(1)[Table: S.No. 7] Dividend received (Section 393(1) [Table: S.No. 7]) EXAMPLE COMPANY LIMITED (MUMT12345F) 1 450
        \(rowHeader)
        1 Q1(Apr-Jun) 20/06/2026 450 0 0 Active
        2 TDS-393(1)[Table: S.No. 7] Dividend received (Section 393(1) [Table: S.No. 7]) ANOTHER EXAMPLE 2 12,500
        INDUSTRIES LIMITED (DELA54321B)
        \(rowHeader)
        1 Q2(Jul-Sep) 14/08/2026 10,000 1,000 1,000 Active
        2 Q1(Apr-Jun) 12/05/2026 2,500 250 250 Active
        Part B2-Information relating to specified financial transaction (SFT)
        Dividend income
        \(summaryHeader)
        1 SFT-015 Dividend income (SFT-015) EXAMPLE COMPANY LIMITED (AAAAE1111E.CD456) 1 450
        SR. NO. REPORTED ON DIVIDEND AMOUNT STATUS
        1 31/05/2027 450 Active
        Interest from savings bank
        \(summaryHeader)
        1 SFT-016(SB) Interest income (SFT-016) – Savings EXAMPLE BANK LIMITED (AAAAA1234A.AB123) 1 40,000
        2 SFT-016(SB) Interest income (SFT-016) – Savings EXAMPLE SMALL FINANCE BANK
        LIMITED (BBBBB1234B.
        CD789)
        1 1,234
        Page 2 of 4
        """
        let third = """
        \(pageHeader)
        Interest from deposit
        3 SFT-016(TD) Interest income (SFT-016) – Term Deposit EXAMPLE POST OFFICE (CHEC12345E.AP123) 1 24,000
        Part B3-Information relating to demand and refund
        No transactions present
        Part B4-Information relating to payment of taxes
        \(paymentHeader)
        1 2025-26 Income Tax
        (Other than
        Companies)
        Self
        Assessment
        11,000 0 0 0 11,000 0001234 10/06/2026 12344 26061000012344SBIN
        2 2026-27 Income Tax
        (Other than
        Companies)
        Advance Tax 25,000 0 0 0 25,000 0001234 14/09/2026 12345 26091400012345SBIN
        3 2026-27 Income Tax
        (Other than
        Companies)
        Self
        Page 3 of 4
        """
        let fourth = """
        PAN Name Tax Year (T.Y.)
        ABCDE1234F
        EXAMPLE PERSON
        2026-27
        Part B4-Information relating to payment of taxes
        \(paymentHeader)
        Assessment
        60,000 0 0 7,970 67,970 0001234 04/07/2026 12346
        26070400012346SBIN
        Note: figures are as reported to the department.
        Page 4 of 4
        """
        return [first, second, third, fourth]
    }

    /// The pages with `old` replaced by `new`; `old` must be there, so a fixture edit cannot quietly miss.
    static func changed(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        XCTAssertTrue(pages.contains { $0.contains(old) }, "the fixture has no \(old)", file: file, line: line)
        return pages.map { $0.replacingOccurrences(of: old, with: new) }
    }
}

final class AnnualInformationStatementReaderTests: XCTestCase {
    private typealias Deduction = AnnualInformationStatement.Deduction
    private typealias Payment = AnnualInformationStatement.Payment

    private func assertRefused(_ pages: [String], _ expected: TaxDocumentError, expecting year: String? = nil,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try AnnualInformationStatementReader.read(pages: pages, expecting: year), file: file, line: line) {
            XCTAssertEqual($0 as? TaxDocumentError, expected, file: file, line: line)
        }
    }

    func testReadsSalaryTaxAcrossAPageBreak() throws {
        let statement = try AnnualInformationStatementReader.read(pages: AISFixture.pages, expecting: "2026-27")
        XCTAssertEqual(statement.taxYear, "2026-27")
        XCTAssertEqual(statement.salary.count, 1)
        let salary = try XCTUnwrap(statement.salary.first)
        XCTAssertEqual(salary.code, "TDS-392")
        XCTAssertEqual(salary.source, "EXAMPLE SOFTWARE PRIVATE LIMITED")
        XCTAssertEqual(salary.amount, 2_400_000)
        XCTAssertEqual(salary.taxDeducted, 312_000)
        XCTAssertEqual(salary.entries.map(\.date), ["2026-09-30", "2026-08-31", "2026-07-31", "2026-06-30", "2026-05-31", "2026-04-30"])
        XCTAssertEqual(salary.entries.map(\.amount), Array(repeating: 400_000, count: 6))
    }

    func testReadsDividendsAndInterestPerSource() throws {
        let statement = try AnnualInformationStatementReader.read(pages: AISFixture.pages)
        XCTAssertEqual(statement.dividends.map(\.source), ["EXAMPLE COMPANY LIMITED", "ANOTHER EXAMPLE INDUSTRIES LIMITED"])
        XCTAssertEqual(statement.dividends.map(\.amount), [450, 12_500])
        XCTAssertEqual(statement.dividends.map(\.taxDeducted), [0, 1_250])
        XCTAssertEqual(statement.dividends.last?.entries, [
            TaxDocumentAmount(source: "ANOTHER EXAMPLE INDUSTRIES LIMITED", amount: 10_000, date: "2026-08-14"),
            TaxDocumentAmount(source: "ANOTHER EXAMPLE INDUSTRIES LIMITED", amount: 2_500, date: "2026-05-12")
        ])
        XCTAssertEqual(statement.savingsInterest, [
            TaxDocumentAmount(source: "EXAMPLE BANK LIMITED", amount: 40_000),
            TaxDocumentAmount(source: "EXAMPLE SMALL FINANCE BANK LIMITED", amount: 1_234)
        ])
        XCTAssertEqual(statement.depositInterest, [TaxDocumentAmount(source: "EXAMPLE POST OFFICE", amount: 24_000)])
        XCTAssertEqual(statement.otherInterest, [])
        XCTAssertEqual(statement.otherDeductions, [])
        XCTAssertEqual(statement.unreadCodes, ["SFT-015"], "read elsewhere or not at all, but never silently")
    }

    func testRowsUnderAnInterestSourceAreNotAddedAgain() throws {
        let pages = AISFixture.changed("(AAAAA1234A.AB123) 1 40,000\n", """
        (AAAAA1234A.AB123) 1 40,000
        SR. NO. REPORTED ON ACCOUNT NUMBER ACCOUNT TYPE INTEREST AMOUNT STATUS
        1 31/05/2027 XXXX1234 Savings 40,000 Active
        Interest from savings bank
        \(AISFixture.summaryHeader)

        """)
        let statement = try AnnualInformationStatementReader.read(pages: pages)
        XCTAssertEqual(statement.savingsInterest.map(\.amount), [40_000, 1_234])
        XCTAssertEqual(statement.depositInterest.map(\.amount), [24_000])
    }

    func testASourceRowSplitByAPageBreakIsOneRow() throws {
        var pages = AISFixture.pages
        let cut = try XCTUnwrap(pages[0].range(of: "(MUMB12345D)"))
        let rest = String(pages[0][cut.lowerBound...])
        pages[0] = String(pages[0][..<cut.lowerBound]) + "Page 1 of 4"
        pages.insert("\(AISFixture.pageHeader)\n\(AISFixture.summaryHeader)\n" + rest, at: 1)
        let statement = try AnnualInformationStatementReader.read(pages: pages)
        XCTAssertEqual(statement.salary.map(\.source), ["EXAMPLE SOFTWARE PRIVATE LIMITED"])
        XCTAssertEqual(statement.salary.map(\.taxDeducted), [312_000])
    }

    func testAPageHeaderOnOneLineTakesNothingElseWithIt() throws {
        var pages = AISFixture.pages
        // The next line ends like a year and must survive.
        pages[2] = pages[2].replacingOccurrences(of: AISFixture.pageHeader, with: "PAN Name Tax Year (T.Y.) ABCDE1234F EXAMPLE PERSON 2026-27")
            .replacingOccurrences(of: "Interest from deposit\n3 SFT", with: "3 SFT")
            .replacingOccurrences(of: "(CHEC12345E.AP123) 1 24,000", with: "(CHEC12345E.AP123) 1 24,000\nInterest of 2026-27")
        XCTAssertThrowsError(try AnnualInformationStatementReader.read(pages: pages)) {
            XCTAssertEqual($0 as? TaxDocumentError, .unattributed(part: "Part B2", page: 3), "the line is still there to be seen")
        }
    }

    func testReadsPaymentsAndSetsAnotherYearsApart() throws {
        let statement = try AnnualInformationStatementReader.read(pages: AISFixture.pages)
        XCTAssertEqual(statement.payments, [
            Payment(minorHead: .advanceTax, total: 25_000, date: "2026-09-14", financialYear: "2026-27"),
            Payment(minorHead: .selfAssessment, total: 67_970, date: "2026-07-04", financialYear: "2026-27")
        ])
        XCTAssertEqual(statement.paymentsNotCounted,
                       [Payment(minorHead: .selfAssessment, total: 11_000, date: "2026-06-10", financialYear: "2025-26")])
    }

    func testAnotherMinorHeadIsReportedApart() throws {
        let statement = try AnnualInformationStatementReader.read(
            pages: AISFixture.changed("Advance Tax 25,000", "Regular Assessment 25,000"))
        XCTAssertEqual(statement.payments.map(\.minorHead), [.selfAssessment])
        XCTAssertEqual(statement.paymentsNotCounted.map(\.minorHead), [.selfAssessment, .other("Regular Assessment")])
    }

    func testAbsentInterestIsNotAnError() throws {
        let pages = ["""
        Annual Information Statement (AIS - Form 168) Tax Year (T.Y.) 2026-27
        Part B1-Information relating to tax deducted or collected at source
        No transactions present
        Part B2-Information relating to specified financial transaction (SFT)
        No transactions present
        """]
        XCTAssertEqual(try AnnualInformationStatementReader.read(pages: pages), AnnualInformationStatement(taxYear: "2026-27"))
    }

    func testAnInactiveRowIsLeftOut() throws {
        let statement = try AnnualInformationStatementReader.read(
            pages: AISFixture.changed("14/08/2026 10,000 1,000 1,000 Active", "14/08/2026 10,000 1,000 1,000 Inactive"))
        XCTAssertEqual(statement.dividends.last?.taxDeducted, 250)
        XCTAssertEqual(statement.dividends.last?.entries.map(\.amount), [2_500])
        assertRefused(AISFixture.changed("1,000 1,000 Active", "1,000 1,000 Pending"), .unreadable("A tax row in Part B1"))
    }

    func testOneSourceTwiceIsOneFigure() throws {
        let statement = try AnnualInformationStatementReader.read(
            pages: AISFixture.changed("ANOTHER EXAMPLE 2 12,500\nINDUSTRIES LIMITED (DELA54321B)",
                                      "EXAMPLE COMPANY 2 12,500\nLIMITED (MUMT12345F)"))
        XCTAssertEqual(statement.dividends.map(\.amount), [12_950])
        XCTAssertEqual(statement.dividends.map(\.taxDeducted), [1_250])
        XCTAssertEqual(statement.dividends.first?.entries.count, 3)
    }

    func testTaxOnInterestIsKeptAsAnotherDeduction() throws {
        let pages = AISFixture.changed("""
        Part B2-Information relating to specified
        """.trimmingCharacters(in: .newlines), """
        3 TDS-393(1)[Table: S.No. 5(ii)] Interest other than interest on securities received (Section 393(1) [Table: S.No. 5(ii)]) EXAMPLE BANK LIMITED (MUMA11111A) 1 20,000
        1 Q1(Apr-Jun) 30/06/2026 20,000 2,000 2,000 Active
        Part B2-Information relating to specified
        """)
        let statement = try AnnualInformationStatementReader.read(pages: pages)
        XCTAssertEqual(statement.otherDeductions.map(\.source), ["EXAMPLE BANK LIMITED"])
        XCTAssertEqual(statement.otherDeductions.map(\.code), ["TDS-393(1)"])
        XCTAssertEqual(statement.otherDeductions.map(\.taxDeducted), [2_000])
    }

    func testPropertyTaxIsItsOwnListWithItsSide() throws {
        var pages = AISFixture.changed("Part B2-Information relating to specified", """
        Sale of property
        3 TDS-393(1)[Table: S.No. 3(i)] Receipts from transfer of immovable property (Section 393(1) [Table: S.No. 3(i)]) EXAMPLE BUYER (MUMC22222C) 1 60,00,000
        1 Q1(Apr-Jun) 15/06/2026 60,00,000 60,000 60,000 Active
        Part B2-Information relating to specified
        """)
        pages[3] = pages[3].replacingOccurrences(of: "Note:", with: """
        4 2026-27 Income Tax (Other than Companies) TDS on Sale of Property 45,000 0 0 0 45,000 0001234 02/08/2026 12347 26080200012347SBIN
        Note:
        """)
        let statement = try AnnualInformationStatementReader.read(pages: pages)
        XCTAssertEqual(statement.propertyTax, [
            AnnualInformationStatement.PropertyTax(side: .deductedFromOwner, reportedIn: .deduction, source: "EXAMPLE BUYER", tax: 60_000, date: "2026-06-15"),
            AnnualInformationStatement.PropertyTax(side: .paidByOwner, reportedIn: .challan, source: "TDS on Sale of Property", tax: 45_000, date: "2026-08-02")
        ])
        XCTAssertEqual(statement.payments.count, 2, "property tax is no payment of the owner's own tax")
        XCTAssertEqual(statement.otherDeductions, [])
    }

    func testAnotherTaxYearOrDocumentIsRefused() {
        assertRefused(AISFixture.pages, .wrongTaxYear(expected: "2027-28", found: "2026-27"), expecting: "2027-28")
        assertRefused(AISFixture.changed("(T.Y.) 2026-27\nPart A", "(T.Y.)\nPart A"), .missing("The tax year"))
        assertRefused(["Payslip for the month of Nov 2026"], .notThisDocument(.annualInformationStatement))
        assertRefused(["Annual Information Statement Tax Year (T.Y.) 2026-27"], .missing("Part B of the statement"))
    }

    func testALineThatBelongsToNoRowIsAnErrorNamingThePart() {
        // A stray figure between rows of a table.
        assertRefused(AISFixture.changed("1 1,234\n", "1 1,234\n99,999\n"), .unattributed(part: "Part B2", page: 2))
        assertRefused(AISFixture.changed("2 Q2(Jul-Sep) 31/08/2026", "Total 5,000\n2 Q2(Jul-Sep) 31/08/2026"),
                      .unattributed(part: "Part B1", page: 1))
        // A summary row with no source to attribute it to.
        assertRefused(AISFixture.changed("(AAAAA1234A.AB123)", ""), .unattributed(part: "Part B2", page: 2))
        // A count and amount that are not in Indian grouping leave the row unfinished.
        assertRefused(AISFixture.changed("6 24,00,000", "6 2,400,000"), .unattributed(part: "Part B1", page: 1))
        // An interest row without its serial number, inside a block that is otherwise skipped.
        assertRefused(AISFixture.changed("1 31/05/2027 450 Active",
                                         "1 31/05/2027 450 Active\nSFT-016(SB) Interest income (SFT-016) – Savings EXAMPLE 1 5,000"),
                      .unattributed(part: "Part B2", page: 2))
        assertRefused(AISFixture.changed("Note: figures", "12,000\nNote: figures"), .unattributed(part: "Part B4", page: 4))
    }

    func testSumsThatDoNotAddUpAreRefused() {
        assertRefused(AISFixture.changed("4,00,000 52,000 52,000 Active", "4,00,000 5,00,000 5,00,000 Active"),
                      .doesNotAddUp("Tax deducted in Part B1 is more than the amount it was deducted from"))
        assertRefused(AISFixture.changed("6 24,00,000", "6 20,00,000"),
                      .doesNotAddUp("The rows in Part B1 add up to more than their total"))
        assertRefused(AISFixture.changed("4 Q1(Apr-Jun) 30/06/2026 4,00,000 52,000 52,000 Active\n", ""),
                      .doesNotAddUp("A row is missing from a table in Part B1"))
        assertRefused(AISFixture.changed("60,000 0 0 7,970 67,970", "60,000 0 0 7,970 68,970"),
                      .doesNotAddUp("A payment in Part B4 is not the sum of its parts"))
    }

    func testRowsThatCannotBeReadAreRefused() {
        assertRefused(AISFixture.changed("31/07/2026 4,00,000 52,000", "31/07/2026 4,00,000 52,0O0"), .unreadable("A tax row in Part B1"))
        assertRefused(AISFixture.changed("31/07/2026", "31/06/2026"), .unreadable("A tax row in Part B1"))
        assertRefused(AISFixture.changed("14/09/2026", "31/09/2026"), .unreadable("A payment in Part B4"))
        assertRefused(AISFixture.changed("\(AISFixture.rowHeader)\n1 Q1(Apr-Jun) 20/06/2026 450 0 0 Active\n", ""),
                      .missing("The tax rows in Part B1"))
    }
}
