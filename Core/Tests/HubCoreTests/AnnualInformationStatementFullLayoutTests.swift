import Foundation
import XCTest
@testable import HubCore

/// The structure of a whole statement, line for line, as measured on a real one (25 Dec 2026), part numbers and
/// all (payment of taxes is B3 on that form, not B4): the general
/// information, two kinds of dividend under one title, a property bought, purchases that are not income, notes,
/// and a challan whose head runs over fifteen lines. Every name, number and address is invented.
enum AISFullFixture {
    static let first = """
    Annual Information Statement (AIS - Form 168) Tax Year (T.Y.) 2026-27
    Part A - General Information
    Permanent Account Number (PAN) Aadhaar Number Name of Assessee
    AAAAA1234A XXXX XXXX 1234 EXAMPLE PERSON
    Date of Birth Mobile Number E-mail Address
    01/01/1990 9000000000 person@example.com
    Address
    12 EXAMPLE COLONY,NEAR EXAMPLE SCHOOL - 2,EXAMPLE S.O (EXAMPLE CITY),EXAMPLE CITY,EXAMPLE CITY,400001,EXAMPLE STATE
    ------------------------------------------------------------------------------------- Annual Information Statement (Part B) --------------------------------------------------------------------------------------
    (All amount values are in INR)
    Part B1-Information relating to tax deducted or collected at source
    Salary
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    1 TDS-392 Salary received (Section 392) EXAMPLE SOFTWARE PRIVATE LIMITED (MUMB12345D) 6 24,00,000
    SR. NO. QUARTER DATE OF PAYMENT/CREDIT AMOUNT PAID/CREDITED TDS DEDUCTED TDS DEPOSITED STATUS
    1 Q2(Jul-Sep) 30/09/2026 4,00,000 52,000 52,000 Active
    2 Q2(Jul-Sep) 31/08/2026 4,00,000 52,000 52,000 Active
    3 Q2(Jul-Sep) 31/07/2026 4,00,000 52,000 52,000 Active
    4 Q2(Jul-Sep) 31/07/2026 10,00,000 1,30,000 1,30,000 Active
    5 Q1(Apr-Jun) 30/06/2026 1,00,000 13,000 13,000 Active
    6 Q1(Apr-Jun) 31/05/2026 1,00,000 13,000 13,000 Active
    Dividend
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    1 TDS-393(1)[Table: S.No. 7] Dividend received (Section 393(1) [Table: S.No. 7]) EXAMPLE COMPANY LIMITED (MUMT12345F) 1 450
    SR. NO. QUARTER DATE OF PAYMENT/CREDIT AMOUNT PAID/CREDITED TDS DEDUCTED TDS DEPOSITED STATUS
    1 Q1(Apr-Jun) 20/06/2026 450 0 0 Active
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    2 TDS-393(1)[Table: S.No. 4(i)] Income received in respect of units of mutual funds
    (Section 393(1) [Table: S.No. 4(i)])
    EXAMPLE MUTUAL FUND (MUMR12345A) 6 12
    SR. NO. QUARTER DATE OF RECEIPT/ DEBIT AMOUNT RECEIVED/DEBITED TAX COLLECTED TCS DEPOSITED STATUS
    1 Q2(Jul-Sep) 30/09/2026 2 0 0 Active
    2 Q2(Jul-Sep) 31/08/2026 2 0 0 Active
    3 Q2(Jul-Sep) 31/07/2026 2 0 0 Active
    4 Q1(Apr-Jun) 30/06/2026 2 0 0 Active
    5 Q1(Apr-Jun) 31/05/2026 2 0 0 Active
    6 Q1(Apr-Jun) 30/04/2026 2 0 0 Active
    Purchase of immovable property
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    1 TDS-393(1)[Table: S.No. 3(i)(P)] Purchase of immovable property (Section 393(1)[Table:
    S.No. 3(i)])
    EXAMPLE PERSON (AAAAA1234A) 1 55,00,000
    SR. NO. ACKNOWLEDGEMENT NUMBER PROPERTY ADDRESS DATE OF PAYMENT/CREDIT AMOUNT PAID/CREDITED TDS DEPOSITED STATUS
    1 BTA1234567 Plot No. 12,Example Estate Near
    Example
    Chowk,Example City,EXAMPLE CITY,400001
    28/10/2026 55,00,000 55,000 Active
    Note - If there is variation between the TDS/TCS information as displayed in Form26AS on TRACES portal, and the TDS/TCS information as displayed in AIS on Compliance Portal, the taxpayer may rely on the
    information displayed on TRACES portal for the purpose of filing of tax return and for other tax compliance purposes.
    Part B2-Information relating to specified financial transaction (SFT)
    Purchase of securities and units of mutual funds
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    1 SFT-18(Pur) Purchase of mutual funds (SFT - 18) Example Registrar Pvt. Ltd - EXAMPLE ONE MUTUAL FUND(120)
    (AAAAB1234C)
    1 1,35,000
    SR. NO. QUARTER CLIENT ID AMC NAME (CODE) HOLDER FLAG TOTAL PURCHASE AMOUNT TOTAL SALES VALUE STATUS
    1 Q2(Jul-Sep) 31012345678 EXAMPLE ONE MUTUAL FUND(120) First 1,35,000 0 Active
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    2 SFT-18(Pur) Purchase of mutual funds (SFT - 18) Example Registrar Pvt. Ltd - EXAMPLE TWO MUTUAL FUND(RMF)
    (AAAAC1234D)
    1 1,35,000
    SR. NO. QUARTER CLIENT ID AMC NAME (CODE) HOLDER FLAG TOTAL PURCHASE AMOUNT TOTAL SALES VALUE STATUS
    1 Q2(Jul-Sep) 477123456789 EXAMPLE TWO MUTUAL
    FUND(RMF)
    First 1,35,000 0 Active
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    3 SFT-18(Pur) Purchase of mutual funds (SFT - 18) Example Registrar Pvt. Ltd - EXAMPLE THREE MUTUAL FUND(129)
    (AAAAD1234E)
    2 50,000
    SR. NO. QUARTER CLIENT ID AMC NAME (CODE) HOLDER FLAG TOTAL PURCHASE AMOUNT TOTAL SALES VALUE STATUS
    1 Q2(Jul-Sep) 12345678901 EXAMPLE THREE MUTUAL
    FUND(129)
    First 25,000 0 Active
    2 Q1(Apr-Jun) 12345678901 EXAMPLE THREE MUTUAL
    FUND(129)
    First 25,000 0 Active
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    4 SFT-18(Pur) Purchase of mutual funds (SFT - 18) Example Registrar Pvt. Ltd - Example MF(127) (AAAAE1234F) 2 30,000
    Download ID : AAAAA1234A123456789012 Generation Date : 25/12/2026, 03:10:11 IP Address : 10.20.30.40
    Page 1 of 2
    """

    static let second = """
    PAN Name Tax Year (T.Y.)
    AAAAA1234A EXAMPLE PERSON 2026-27
    SR. NO. QUARTER CLIENT ID AMC NAME (CODE) HOLDER FLAG TOTAL PURCHASE AMOUNT TOTAL SALES VALUE STATUS
    1 Q2(Jul-Sep) 12345678902 Example MF(127) First 15,000 0 Active
    2 Q1(Apr-Jun) 12345678902 Example MF(127) First 15,000 0 Active
    Part B7-Any other information in relation to sub-rule (2) of rule 114-I
    SR. NO. INFORMATION CODE INFORMATION DESCRIPTION INFORMATION SOURCE COUNT AMOUNT
    No Transactions Present
    Part B3-Information relating to payment of taxes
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
    1 2026-27 Corporation
    Tax Payment
    TDS on Rent of
    Property / TDS
    on Sale of
    Property / TDS
    on Payments
    to Resident
    Contractors
    and
    Professionals /
    TDS on
    transfer of
    Virtual Digital
    Asset
    55,000 0 0 0 55,000 0001234 28/10/2026 12344 26102800012344SBIN
    2 2026-27 Income Tax
    (Other than
    Companies)
    Advance Tax 25,000 0 0 0 25,000 0001234 14/09/2026 12345 26091400012345SBIN
    3 2025-26 Income Tax
    (Other than
    Companies)
    Self
    Assessment
    60,000 0 0 7,970 67,970 0001234 04/07/2026 12346 26070400012346SBIN
    Note - For financial year 2022-23 and earlier, details of tax payments are available in both Form 26AS on the TRACES portal and Annual Information Statement (AIS) on the Compliance Portal. If there is any variation
    between the tax payment information shown in Form 26AS and AIS, taxpayers are advised to rely on Form 26AS on the TRACES portal for filing their income tax returns and for other tax compliance purposes.
    However, from Financial Year 2023-24, details of Tax Payments are available only in AIS.
    Part B4-Information relating to demand and refund
    Refund
    SR. NO. FINANCIAL YEAR MODE NATURE OF REFUND REFUND AMOUNT DATE OF PAYMENT
    No Transactions Present
    Download ID : AAAAA1234A123456789012 Generation Date : 25/12/2026, 03:10:11 IP Address : 10.20.30.40
    Page 2 of 2
    """

    static var pages: [String] { [first, second] }

    static func changed(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        XCTAssertTrue(pages.contains { $0.contains(old) }, "the fixture has no \(old)", file: file, line: line)
        return pages.map { $0.replacingOccurrences(of: old, with: new) }
    }
}

final class AnnualInformationStatementFullLayoutTests: XCTestCase {
    private typealias Statement = AnnualInformationStatement

    private func read(_ pages: [String] = AISFullFixture.pages) throws -> AnnualInformationStatement {
        try AnnualInformationStatementReader.read(pages: pages, expecting: "2026-27")
    }

    private func assertRefused(_ pages: [String], _ expected: TaxDocumentError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try read(pages), file: file, line: line) {
            XCTAssertEqual($0 as? TaxDocumentError, expected, file: file, line: line)
        }
    }

    func testReadsSalaryAndBothKindsOfDividend() throws {
        let statement = try read()
        XCTAssertEqual(statement.salary.map(\.source), ["EXAMPLE SOFTWARE PRIVATE LIMITED"])
        XCTAssertEqual(statement.salary.map(\.amount), [2_400_000])
        XCTAssertEqual(statement.salary.map(\.taxDeducted), [312_000])
        XCTAssertEqual(statement.salary.first?.entries.count, 6)
        XCTAssertEqual(statement.dividends.map(\.source), ["EXAMPLE COMPANY LIMITED", "EXAMPLE MUTUAL FUND"])
        XCTAssertEqual(statement.dividends.map(\.amount), [450, 12])
        XCTAssertEqual(statement.dividends.last?.entries.map(\.amount), [2, 2, 2, 2, 2, 2])
        XCTAssertEqual(statement.otherDeductions, [])
        XCTAssertEqual(statement.savingsInterest, [])
        XCTAssertEqual(statement.depositInterest, [])
    }

    /// The owner bought: the tax he deducted is the seller's credit, never his own.
    func testAPropertyBoughtIsTaxPaidByTheOwner() throws {
        let statement = try read()
        XCTAssertEqual(statement.propertyTax.map(\.side), [.paidByOwner, .paidByOwner])
        XCTAssertEqual(statement.propertyTax.map(\.reportedIn), [.deduction, .challan])
        XCTAssertEqual(statement.propertyTax.map(\.tax), [55_000, 55_000])
        XCTAssertEqual(statement.propertyTax.map(\.date), ["2026-10-28", "2026-10-28"])
        XCTAssertEqual(statement.propertyTax.first?.source, "Purchase of immovable property", "not the buyer's own name")
    }

    func testAPropertySoldIsTheOwnersCreditAndAnUnknownSideIsRefused() throws {
        let sold = try read(AISFullFixture.changed("Purchase of immovable property (Section", "Sale of immovable property (Section"))
        XCTAssertEqual(sold.propertyTax.first?.side, .deductedFromOwner)
        assertRefused(AISFullFixture.changed("Purchase of immovable property (Section", "Immovable property (Section"),
                      .unreadable("A property entry in Part B1"))
    }

    func testTaxOnRentOfPropertyIsNotASaleOrPurchase() throws {
        let statement = try read(AISFullFixture.changed("Purchase of immovable property (Section", "Rent of immovable property (Section"))
        XCTAssertEqual(statement.otherDeductions.map(\.taxDeducted), [55_000])
        XCTAssertEqual(statement.propertyTax.map(\.reportedIn), [.challan])
    }

    func testReadsTheChallansAsThePaperSays() throws {
        let statement = try read()
        XCTAssertEqual(statement.payments,
                       [Statement.Payment(minorHead: .advanceTax, total: 25_000, date: "2026-09-14", financialYear: "2026-27")])
        XCTAssertEqual(statement.paymentsNotCounted,
                       [Statement.Payment(minorHead: .selfAssessment, total: 67_970, date: "2026-07-04", financialYear: "2025-26")])
        XCTAssertEqual(statement.paymentParts, 1)
        XCTAssertEqual(statement.unreadCodes, ["SFT-18(Pur)"])
    }

    /// A later form may number the parts differently, as this one did; their titles say what they hold.
    func testPartsAreKnownByTheirTitlesWhateverTheirNumbers() throws {
        var pages = AISFullFixture.changed("Part B3-Information relating to payment", "Part B9-Information relating to payment")
        pages = pages.map {
            $0.replacingOccurrences(of: "Part B1-", with: "Part B5-").replacingOccurrences(of: "Part B2-", with: "Part B6-")
        }
        XCTAssertEqual(try read(pages), try read())
    }

    func testAPartWithAnUnknownTitleIsRefused() {
        assertRefused(AISFullFixture.changed("Part B7-Any other information in relation to sub-rule (2) of rule 114-I",
                                             "Part B7-Information relating to something new"),
                      .unreadable("The title of Part B7"))
        assertRefused(AISFullFixture.changed("Part B3-Information relating to payment of taxes", "Part B3"),
                      .unreadable("The title of Part B3"))
    }

    func testNoPartForPaymentsIsNotTheSameAsNoPayments() throws {
        var pages = AISFullFixture.pages
        let from = try XCTUnwrap(pages[1].range(of: "Part B3-"))
        let to = try XCTUnwrap(pages[1].range(of: "Part B4-"))
        pages[1].removeSubrange(from.lowerBound..<to.lowerBound)
        let statement = try read(pages)
        XCTAssertEqual(statement.paymentParts, 0)
        XCTAssertEqual(statement.payments, [])

        let empty = try read(AISFullFixture.changed(String(AISFullFixture.second[from.lowerBound..<to.lowerBound]),
                                                    "Part B3-Information relating to payment of taxes\nNo Transactions Present\n"))
        XCTAssertEqual(empty.paymentParts, 1)
        XCTAssertEqual(empty.payments, [])
    }

    /// Self-assessment tax paid from April to July is usually the year before's, whatever the challan says.
    func testAnEarlySelfAssessmentPaymentIsFlagged() {
        func flagged(_ head: Statement.Payment.MinorHead, _ date: String) -> Bool {
            Statement.Payment(minorHead: head, total: 1, date: date, financialYear: "2026-27").mayBelongToPreviousYear
        }
        XCTAssertTrue(flagged(.selfAssessment, "2026-04-01"))
        XCTAssertTrue(flagged(.selfAssessment, "2026-07-31"))
        XCTAssertFalse(flagged(.selfAssessment, "2026-08-01"))
        XCTAssertFalse(flagged(.selfAssessment, "2027-05-10"), "after the year's end it can only be this year's")
        XCTAssertFalse(flagged(.advanceTax, "2026-06-15"))
    }

    func testNothingPersonalIsCarried() throws {
        let everything = String(describing: try read())
        for secret in ["AAAAA1234A", "MUMB12345D", "EXAMPLE PERSON", "Chowk", "Plot", "BTA1234567", "COLONY"] {
            XCTAssertFalse(everything.contains(secret), "\(secret) was kept")
        }
    }

    func testAPropertyRowRunsOverAPageBreak() throws {
        var pages = AISFullFixture.pages
        let cut = try XCTUnwrap(pages[0].range(of: "Chowk,Example City"))
        let rest = String(pages[0][cut.lowerBound...])
        pages[0] = String(pages[0][..<cut.lowerBound]) + "Page 1 of 3"
        pages.insert("PAN Name Tax Year (T.Y.)\nAAAAA1234A EXAMPLE PERSON 2026-27\n" + rest, at: 1)
        XCTAssertEqual(try read(pages), try read())
    }

    func testWhatCannotBeAttributedIsStillRefused() {
        // A figure after a note, a row hidden among a note's lines, and a property row that never gets its date.
        assertRefused(AISFullFixture.changed("compliance purposes.\nPart B2", "compliance purposes.\n99,999\nPart B2"),
                      .unattributed(part: "Part B1", page: 1))
        assertRefused(AISFullFixture.changed("However, from Financial",
                                             "4 2026-27 Income Tax Advance Tax of the year 9,000\nHowever, from Financial"),
                      .unattributed(part: "Part B3", page: 2))
        assertRefused(AISFullFixture.changed("28/10/2026 55,00,000 55,000 Active", "55,00,000 55,000 Active"),
                      .unattributed(part: "Part B1", page: 1))
        // A property row with no block it can be read against.
        assertRefused(AISFullFixture.changed("28/10/2026 55,00,000 55,000 Active", "28/10/2026 55,00,000 55,0O0 Active"),
                      .unreadable("A tax row in Part B1"))
    }
}
