import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the PDF text readers against a real file's text, which never enters the repository.
/// Skipped unless HUB_TAXDOC_CHECK_KIND (payroll, payslip or ais) and
/// HUB_TAXDOC_CHECK_TEXT (a UTF-8 file of the PDF's text as PDFKit gives it, pages separated by a form feed,
/// U+000C) are set. Keep that file outside the repository and mode 0600.
///
/// HUB_TAXDOC_CHECK_EXPECT="key=value,..." compares, with figures written without thousands separators:
/// - payroll: taxYear, asOfMonth, regime (new or old), taxableIncome, totalTax, taxPaidToDate, annualBalance,
///   monthlyInstalment, payrollDiffers (true or false)
/// - payslip: month, incomeTax, totalEarnings, totalDeductions, netPay
/// - ais: taxYear, salaryTDS, salaryTotal, salarySources, dividendSources, dividendsTotal, dividendsTaxDeducted,
///   savingsSources, savingsInterestTotal, depositSources, depositInterestTotal, otherInterestTotal,
///   otherDeductionSources, advanceTaxTotal, selfAssessmentTotal, paymentsCount, paymentsNotCounted,
///   paymentParts (0: no part is titled payment of taxes, so payments were not looked for), propertyTaxCount,
///   unreadCodes
/// A figure passes when the result, rounded to as many decimals as the expected value is written with, equals
/// it; a word must match exactly, ignoring case.
///
/// Prints key names, pass or fail, and counts only, never a value. A refused file prints which check refused
/// it: the label, or the part and page.
final class TaxDocumentTextCheckTests: XCTestCase {
    func testRealDocument() throws {
        let env = ProcessInfo.processInfo.environment
        guard let kindName = env["HUB_TAXDOC_CHECK_KIND"], let path = env["HUB_TAXDOC_CHECK_TEXT"] else {
            if env["HUB_TAXDOC_CHECK_KIND"] != nil || env["HUB_TAXDOC_CHECK_TEXT"] != nil || env["HUB_TAXDOC_CHECK_EXPECT"] != nil {
                XCTFail("The tax document check needs both HUB_TAXDOC_CHECK_KIND and HUB_TAXDOC_CHECK_TEXT.")
            }
            throw XCTSkip("Set HUB_TAXDOC_CHECK_KIND and HUB_TAXDOC_CHECK_TEXT to check a private document.")
        }
        guard let kind = TaxDocumentCheck.kinds[kindName] else {
            return XCTFail("HUB_TAXDOC_CHECK_KIND must be payroll, payslip or ais.")
        }
        let pages = TaxDocumentCheck.pages(try String(contentsOfFile: path, encoding: .utf8))
        print("taxdoc check: pages \(pages.count)")
        let detected = TaxDocumentDetector.kind(ofPDFText: pages) == kind
        print("taxdoc check detected: \(detected ? "pass" : "FAIL")")
        XCTAssertTrue(detected, "the text was not recognised as that kind of document")

        let values: TaxDocumentCheck.Values
        do {
            values = try TaxDocumentCheck.values(kind, pages: pages)
        } catch let error as TaxDocumentError {
            return XCTFail("refused: \(TaxDocumentCheck.kind(error))")
        }
        print("taxdoc check: document read and checked: pass")
        for (name, count) in values.counts { print("taxdoc check count \(name): \(count)") }

        if let expect = env["HUB_TAXDOC_CHECK_EXPECT"] {
            let results = TaxDocumentCheck.compare(expect, with: values, kind: kind)
            for result in results { print("taxdoc check \(result.key): \(result.passed ? "pass" : "FAIL")") }
            let failed = results.filter { !$0.passed }.map(\.key)
            XCTAssertTrue(failed.isEmpty, "failed keys: \(failed.joined(separator: ", "))")
        }
    }

    // The helper on the fictional fixtures, so the check is known to work before it meets a real file.

    private func assertAllPass(_ expect: String, _ kind: DetectedDocument, _ pages: [String], keys: Int,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        // Through the form feeds of the text file, as the real check reads it.
        let values = try TaxDocumentCheck.values(kind, pages: TaxDocumentCheck.pages(pages.joined(separator: "\u{000C}")))
        let results = TaxDocumentCheck.compare(expect, with: values, kind: kind)
        XCTAssertEqual(results.count, keys, file: file, line: line)
        XCTAssertEqual(results.filter { !$0.passed }.map(\.key), [], file: file, line: line)
    }

    func testEveryDocumentedKeyComparesOnTheFixtures() throws {
        try assertAllPass("taxYear=2026-27,asOfMonth=2026-11,regime=NEW,taxableIncome=2000000,totalTax=208000,"
            + "taxPaidToDate=138664, annualBalance=69336,monthlyInstalment=17334,payrollDiffers=false",
            .payrollStatement, PayrollFixture.pages(), keys: 9)
        try assertAllPass("month=2026-11,incomeTax=17334,totalEarnings=180000,totalDeductions=19334,netPay=160666",
                          .payslip, PayslipFixture.pages(), keys: 5)
        try assertAllPass("taxYear=2026-27,salaryTDS=312000,salaryTotal=2400000,salarySources=1,dividendSources=2,"
            + "dividendsTotal=12950,dividendsTaxDeducted=1250,savingsSources=2,savingsInterestTotal=41234,depositSources=1,"
            + "depositInterestTotal=24000,otherInterestTotal=0,otherDeductionSources=0,advanceTaxTotal=25000,"
            + "selfAssessmentTotal=67970,paymentsCount=2,paymentsNotCounted=1,paymentParts=1,propertyTaxCount=0,unreadCodes=1",
            .annualInformationStatement, AISFixture.pages, keys: 20)
    }

    func testAWrongValueFailsAndNoPartOfAValueIsEchoed() throws {
        let values = try TaxDocumentCheck.values(.payslip, pages: PayslipFixture.pages())
        let results = TaxDocumentCheck.compare("netPay=160667,month=2026-10,size=1,incomeTax=17,334", with: values, kind: .payslip)
        XCTAssertEqual(results.map(\.passed), [false, false, false, false, false])
        XCTAssertEqual(results.map(\.key), ["netPay", "month", "unrecognised pair", "incomeTax", "unrecognised pair"],
                       "a figure written with a comma must not have its tail printed as a key")
    }

    func testARefusalNamesTheCheckAndNoYear() {
        XCTAssertEqual(TaxDocumentCheck.kind(.unattributed(part: "Part B2", page: 3)), "unattributed Part B2 page 3")
        XCTAssertEqual(TaxDocumentCheck.kind(.missing("INCOME TAX")), "missing INCOME TAX")
        XCTAssertEqual(TaxDocumentCheck.kind(.noRulesForTaxYear("2027-28")), "noRulesForTaxYear")
    }
}

enum TaxDocumentCheck {
    static let kinds: [String: DetectedDocument] = ["payroll": .payrollStatement, "payslip": .payslip,
                                                     "ais": .annualInformationStatement]

    struct Values {
        var numbers: [String: Double] = [:]
        var words: [String: String] = [:]
        /// What was read, counted, for the printout.
        var counts: [(name: String, count: Int)] = []
    }

    private static let keys: [DetectedDocument: Set<String>] = [
        .payrollStatement: ["taxYear", "asOfMonth", "regime", "taxableIncome", "totalTax", "taxPaidToDate",
                            "annualBalance", "monthlyInstalment", "payrollDiffers"],
        .payslip: ["month", "incomeTax", "totalEarnings", "totalDeductions", "netPay"],
        .annualInformationStatement: ["taxYear", "salaryTDS", "salaryTotal", "salarySources", "dividendSources",
                                      "dividendsTotal", "dividendsTaxDeducted", "savingsSources", "savingsInterestTotal",
                                      "depositSources", "depositInterestTotal", "otherInterestTotal",
                                      "otherDeductionSources", "advanceTaxTotal", "selfAssessmentTotal", "paymentsCount",
                                      "paymentsNotCounted", "paymentParts", "propertyTaxCount", "unreadCodes"]
    ]

    static func pages(_ text: String) -> [String] {
        text.split(separator: "\u{000C}", omittingEmptySubsequences: false).map(String.init)
    }

    static func values(_ kind: DetectedDocument, pages: [String]) throws -> Values {
        var values = Values()
        switch kind {
        case .payrollStatement:
            let statement = try PayrollTaxStatementReader.read(pages: pages)
            values.words = ["taxYear": statement.taxYear, "asOfMonth": statement.asOfMonth, "regime": statement.regime.rawValue,
                            "payrollDiffers": String(statement.payrollDiffers)]
            values.numbers = ["taxableIncome": statement.taxableIncome, "totalTax": statement.totalTax,
                              "taxPaidToDate": statement.taxPaidToDate]
            values.numbers["annualBalance"] = statement.annualBalance
            values.numbers["monthlyInstalment"] = statement.monthlyInstalment
        case .payslip:
            let payslip = try PayslipReader.read(pages: pages)
            values.words = ["month": payslip.month]
            values.numbers = ["incomeTax": payslip.incomeTax, "totalEarnings": payslip.totalEarnings,
                              "totalDeductions": payslip.totalDeductions, "netPay": payslip.netPay]
        case .annualInformationStatement:
            let statement = try AnnualInformationStatementReader.read(pages: pages)
            func sum(_ amounts: [Double]) -> Double { amounts.reduce(0, +) }
            func paid(_ head: AnnualInformationStatement.Payment.MinorHead) -> Double {
                sum(statement.payments.filter { $0.minorHead == head }.map(\.total))
            }
            values.words = ["taxYear": statement.taxYear]
            values.counts = [("salarySources", statement.salary.count), ("dividendSources", statement.dividends.count),
                             ("savingsSources", statement.savingsInterest.count),
                             ("depositSources", statement.depositInterest.count),
                             ("otherDeductionSources", statement.otherDeductions.count),
                             ("paymentsCount", statement.payments.count),
                             ("paymentsNotCounted", statement.paymentsNotCounted.count),
                             ("paymentParts", statement.paymentParts),
                             ("propertyTaxCount", statement.propertyTax.count), ("unreadCodes", statement.unreadCodes.count)]
            values.numbers = Dictionary(uniqueKeysWithValues: values.counts.map { ($0.name, Double($0.count)) })
            values.numbers.merge([
                "salaryTDS": sum(statement.salary.map(\.taxDeducted)), "salaryTotal": sum(statement.salary.map(\.amount)),
                "dividendsTotal": sum(statement.dividends.map(\.amount)),
                "dividendsTaxDeducted": sum(statement.dividends.map(\.taxDeducted)),
                "savingsInterestTotal": sum(statement.savingsInterest.map(\.amount)),
                "depositInterestTotal": sum(statement.depositInterest.map(\.amount)),
                "otherInterestTotal": sum(statement.otherInterest.map(\.amount)),
                "advanceTaxTotal": paid(.advanceTax), "selfAssessmentTotal": paid(.selfAssessment)
            ]) { _, new in new }
        }
        return values
    }

    /// One result per pair, in the order given. A pair whose key is not one of the document's is reported without
    /// its text: "netPay=1,234" splits into a second pair that is part of a figure.
    static func compare(_ expect: String, with values: Values, kind: DetectedDocument) -> [(key: String, passed: Bool)] {
        expect.split(separator: ",").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, keys[kind]?.contains(parts[0]) == true else { return ("unrecognised pair", false) }
            if let word = values.words[parts[0]] { return (parts[0], word.lowercased() == parts[1].lowercased()) }
            return (parts[0], HeldMoneyCheck.compare(String(pair), with: values.numbers).allSatisfy(\.passed))
        }
    }

    /// Which check refused the file: the label, or the part and page; never a figure or a year.
    static func kind(_ error: TaxDocumentError) -> String {
        switch error {
        case .notThisDocument(let kind): "notThisDocument \(kind.rawValue)"
        case .missing(let what): "missing \(what)"
        case .unreadable(let what): "unreadable \(what)"
        case .conflicting(let what): "conflicting \(what)"
        case .doesNotAddUp(let what): "doesNotAddUp: \(what)"
        case .wrongTaxYear: "wrongTaxYear"
        case .noRulesForTaxYear: "noRulesForTaxYear"
        case .unattributed(let part, let page): "unattributed \(part) page \(page)"
        }
    }
}
