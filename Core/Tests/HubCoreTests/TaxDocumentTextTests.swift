import Foundation
import XCTest
@testable import HubCore

/// Every name, employer, identifier and figure in these fixtures is invented.
final class TaxDocumentTextTests: XCTestCase {
    func testAmountsAreReadOnlyInTheGroupingAllowed() {
        XCTAssertEqual(TaxPDFText.amount("2,000,000.00", [.western]), 2_000_000)
        XCTAssertEqual(TaxPDFText.amount("24,00,000", [.indian]), 2_400_000)
        XCTAssertEqual(TaxPDFText.amount("1,23,45,678", [.indian]), 12_345_678)
        XCTAssertEqual(TaxPDFText.amount("17334.00", [.western]), 17_334)
        XCTAssertEqual(TaxPDFText.amount("160666", [.indian]), 160_666)
        XCTAssertEqual(TaxPDFText.amount("0", [.indian]), 0)
        XCTAssertEqual(TaxPDFText.amount("7,970", [.indian]), 7_970)
        XCTAssertNil(TaxPDFText.amount("24,00,000", [.western]), "Indian grouping where western is expected")
        XCTAssertNil(TaxPDFText.amount("2,400,000", [.indian]), "western grouping where Indian is expected")
    }

    func testGarbageIsNotAnAmount() {
        for token in ["", " ", "-", ".", "abc", "12a", "1,00,00", "1,0000", "12,34", ",100", "100,", "1.234", "-100", "+100",
                      "(100)", "1e5", "nan", "inf", "0x10", "2,000,00O.00", "1000000000000000", "१००"] {
            XCTAssertNil(TaxPDFText.amount(token, [.western, .indian]), "\(token) was read as an amount")
        }
    }

    func testDatesAndYears() {
        XCTAssertEqual(TaxPDFText.month("Nov", "2026"), "2026-11")
        XCTAssertEqual(TaxPDFText.month("September", "2026"), "2026-09")
        XCTAssertNil(TaxPDFText.month("Nov.ember", "2026"))
        XCTAssertNil(TaxPDFText.month("Total", "2026"))
        XCTAssertEqual(TaxPDFText.day("30/09/2026"), "2026-09-30")
        XCTAssertNil(TaxPDFText.day("31/09/2026"))
        XCTAssertNil(TaxPDFText.day("2026-09-30"))
        XCTAssertEqual(TaxPDFText.taxYear("2026-2027"), "2026-27")
        XCTAssertEqual(TaxPDFText.taxYear("2026-27"), "2026-27")
        XCTAssertNil(TaxPDFText.taxYear("2026-28"))
        XCTAssertNil(TaxPDFText.taxYear("2026-2028"))
    }

    func testEachDocumentIsKnownByItsTitle() {
        XCTAssertEqual(TaxDocumentDetector.kind(ofPDFText: ["Income Tax Computation For The Tax Year 2026-2027\nStatement as of Nov 2026"]), .payrollStatement)
        XCTAssertEqual(TaxDocumentDetector.kind(ofPDFText: ["EXAMPLE SOFTWARE PRIVATE LIMITED\nPayslip for the month of  Nov 2026"]), .payslip)
        XCTAssertEqual(TaxDocumentDetector.kind(ofPDFText: ["Annual Information Statement (AIS - Form 168) Tax Year (T.Y.) 2026-27", "Part B1-x"]), .annualInformationStatement)
    }

    func testAnUnknownOrAmbiguousTextIsNoDocument() {
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: []))
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: [""]))
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: ["Statement of account"]))
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: ["Taxpayer Information Summary (TIS)"]))
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: ["Payslip for the month of Nov 2026\nAnnual Information Statement"]))
        XCTAssertNil(TaxDocumentDetector.kind(ofPDFText: ["Cover letter", "Payslip for the month of Nov 2026"]),
                     "a title on a later page does not name the file")
    }
}
