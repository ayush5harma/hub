import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the statement and broker readers against a real file, which never enters the repository.
/// Skipped unless both of these are set:
///
///     HUB_DOC_CHECK_KIND           sbi, idfc, indusind, groww-gains or indmoney-tax
///     HUB_DOC_CHECK_FILE           path to the .xlsx
///
/// and optionally:
///
///     HUB_DOC_CHECK_PASSWORD_FILE  path to a file holding the password, readable by the owner alone (0600);
///                                  a password is never taken from a command line or the environment
///     HUB_DOC_CHECK_EXPECT         "key=value,..." (no commas inside a value). A number passes when the
///                                  result, rounded to as many decimals as the expected value is written with,
///                                  equals it (as in HeldMoneyCheck.compare); dates and text must match exactly.
///
/// Keys for sbi, idfc and indusind: rows, closingBalance, savingsInterestTotal, depositInterestTotal,
/// taxPaymentsTotal, dividendsTotal, savingsInterestCount, depositInterestCount, taxPaymentsCount,
/// dividendsCount, depositTaxWithheldTotal, periodFrom, periodTo (yyyy-MM-dd), accountLast4.
///
/// Keys for groww-gains: rows (trades), periodFrom, periodTo, shortTerm, longTerm, intraday, equityShortTerm,
/// otherShortTerm, equityLongTerm, otherLongTerm, dividendsTotal, shortTermInstruments, longTermInstruments,
/// buybackShortTerm, buybackLongTerm. The equity and other split is the reader's guess from the names;
/// shortTerm and longTerm are the two trade sections and leave buybacks out.
///
/// Keys for indmoney-tax: taxYear (2026-27), shortTerm, longTerm, equityShortTerm, otherShortTerm,
/// equityLongTerm, otherLongTerm, indianDividends, usDividends, usTaxWithheld, rows (US dividend rows).
///
/// Prints key names with pass or FAIL, and counts, never a value.
///
///     HUB_DOC_CHECK_KIND=sbi HUB_DOC_CHECK_FILE=... HUB_DOC_CHECK_PASSWORD_FILE=... \
///         swift test --package-path Core --filter DocumentCheckTests
final class DocumentCheckTests: XCTestCase {
    func testRealDocument() throws {
        let env = ProcessInfo.processInfo.environment
        guard let kind = env["HUB_DOC_CHECK_KIND"], let path = env["HUB_DOC_CHECK_FILE"] else {
            if ["KIND", "FILE", "PASSWORD_FILE", "EXPECT"].contains(where: { env["HUB_DOC_CHECK_\($0)"] != nil }) {
                XCTFail("A document check needs both HUB_DOC_CHECK_KIND and HUB_DOC_CHECK_FILE.")
            }
            throw XCTSkip("Set HUB_DOC_CHECK_KIND and HUB_DOC_CHECK_FILE to check a private file.")
        }
        let report: DocumentCheck.Report
        do {
            report = try DocumentCheck.report(kind: kind, file: path, passwordFile: env["HUB_DOC_CHECK_PASSWORD_FILE"])
        } catch {
            // The readers' messages name rows and headings, never what is in them.
            return XCTFail("doc check: refused: \(error.localizedDescription)")
        }
        print("doc check \(kind): read and checked: pass")
        print("doc check counts: \(report.counts.map { "\($0.name) \($0.count)" }.joined(separator: ", "))")
        guard let expect = env["HUB_DOC_CHECK_EXPECT"] else { return }
        let results = DocumentCheck.compare(expect, with: report)
        for result in results { print("doc check \(result.key): \(result.passed ? "pass" : "FAIL")") }
        let failed = results.filter { !$0.passed }.map(\.key)
        XCTAssertTrue(failed.isEmpty && !results.isEmpty, "failed keys: \(failed.joined(separator: ", "))")
    }

    // The helper on fictional files, so the check is known to work before it meets a real one.

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("doc-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ data: Data, mode: Int = 0o600) throws -> String {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url.path
    }

    private func assertPasses(_ expect: String, _ report: DocumentCheck.Report, line: UInt = #line) {
        let results = DocumentCheck.compare(expect, with: report)
        XCTAssertEqual(results.count, expect.split(separator: ",").count, line: line)
        XCTAssertEqual(results.filter { !$0.passed }.map(\.key), [], line: line)
    }

    func testAProtectedStatementIsOpenedWithThePasswordInAPrivateFile() throws {
        let locked = TestOfficeEncryptor.encrypt(TestWorkbook.make("Sheet1", BankFixture.sbi()), password: "Fictional-1")
        let statement = try file("statement.xlsx", locked)
        let password = try file("password", Data("Fictional-1\n".utf8))
        let report = try DocumentCheck.report(kind: "sbi", file: statement, passwordFile: password)
        assertPasses("rows=7,closingBalance=140612,savingsInterestTotal=2535,depositInterestTotal=1764,taxPaymentsTotal=40000.00,"
                     + "dividendsTotal=450,savingsInterestCount=1,taxPaymentsCount=2,periodFrom=2026-04-01,periodTo=2026-12-25,accountLast4=2345",
                     report)
        XCTAssertEqual(report.counts.map(\.name), ["rows", "savingsInterest", "depositInterest", "taxPayments", "dividends"])
        XCTAssertEqual(DocumentCheck.compare("rows=8,periodTo=2026-12-24,closingBalance=140612.01,size=1,rows", with: report).map(\.passed),
                       [false, false, false, false, false])

        let open = try file("open", Data("Fictional-1".utf8), mode: 0o644)
        XCTAssertThrowsError(try DocumentCheck.report(kind: "sbi", file: statement, passwordFile: open), "others can read it")
        XCTAssertThrowsError(try DocumentCheck.report(kind: "sbi", file: statement, passwordFile: nil), "no password")
        XCTAssertThrowsError(try DocumentCheck.report(kind: "idfc", file: statement, passwordFile: password), "another bank's")
        XCTAssertThrowsError(try DocumentCheck.report(kind: "payslip", file: statement, passwordFile: password), "unknown kind")
    }

    func testEveryOtherKindOffersItsKeys() throws {
        let idfc = try file("idfc.xlsx", TestWorkbook.make("Account Statement", BankFixture.idfc()))
        assertPasses("rows=3,savingsInterestTotal=250,taxPaymentsTotal=3000", try DocumentCheck.report(kind: "idfc", file: idfc))
        let indus = try file("indus.xlsx", TestWorkbook.make("FullStatementReport_2026-12-25", BankFixture.indusInd()))
        assertPasses("rows=4,closingBalance=49418,depositInterestTotal=1764,depositTaxWithheldTotal=176,periodFrom=2025-12-01",
                     try DocumentCheck.report(kind: "indusind", file: indus))
        let groww = try file("groww.xlsx", TestWorkbook.make("Sheet1", BrokerFixture.groww()))
        assertPasses("rows=6,shortTerm=5432.10,longTerm=12345.60,intraday=-1.20,equityShortTerm=4432.10,otherShortTerm=1000,"
                     + "equityLongTerm=12000,otherLongTerm=345.6,dividendsTotal=1500.5,shortTermInstruments=2,periodTo=2026-12-24,"
                     + "buybackShortTerm=0,buybackLongTerm=0",
                     try DocumentCheck.report(kind: "groww-gains", file: groww))
        let indmoney = try file("indmoney.xlsx", BrokerFixture.indmoney())
        assertPasses("rows=2,taxYear=2026-27,shortTerm=-9500,longTerm=60150,equityShortTerm=-10000,otherShortTerm=500,"
                     + "equityLongTerm=60000,otherLongTerm=150,indianDividends=150,usDividends=2500.75,usTaxWithheld=625.19",
                     try DocumentCheck.report(kind: "indmoney-tax", file: indmoney))
    }
}

enum DocumentCheck {
    struct Report {
        var numbers: [String: Double] = [:]
        var texts: [String: String] = [:]
        var counts: [(name: String, count: Int)] = []
    }

    struct CheckError: Error, LocalizedError {
        let errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    private static let banks: [String: BankName] = ["sbi": .sbi, "idfc": .idfcFirst, "indusind": .indusInd]

    static func report(kind: String, file: String, passwordFile: String? = nil) throws -> Report {
        guard banks[kind] != nil || kind == "groww-gains" || kind == "indmoney-tax" else {
            throw CheckError("HUB_DOC_CHECK_KIND is sbi, idfc, indusind, groww-gains or indmoney-tax.")
        }
        // Foundation's own message would name the file, and a statement's file name can carry the account.
        guard var data = try? Data(contentsOf: URL(fileURLWithPath: file)) else { throw CheckError("The file could not be read.") }
        if XLSXReader.isEncrypted(data) {
            guard let passwordFile else { throw CheckError("The file is password protected: set HUB_DOC_CHECK_PASSWORD_FILE.") }
            data = try OfficeCrypto.decrypt(data, password: password(at: passwordFile))
        }
        if let bank = banks[kind] { return try statement(data, of: bank) }
        return kind == "groww-gains" ? try groww(data) : try indmoney(data)
    }

    /// Refused unless it is a plain file that the owner alone can read; one trailing line break is dropped.
    static func password(at path: String) throws -> String {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw CheckError("The password file could not be opened.") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_mode & 0o077 == 0 else {
            throw CheckError("The password file must be a plain file that only its owner can read (chmod 600).")
        }
        guard let data = try handle.read(upToCount: 4_096), var text = String(data: data, encoding: .utf8) else {
            throw CheckError("The password file holds no password.")
        }
        if text.last?.isNewline == true { text.removeLast() }
        return text
    }

    private static func sum(_ amounts: [BankDatedAmount]) -> Double { amounts.reduce(0) { $0 + $1.amount } }

    private static func statement(_ data: Data, of bank: BankName) throws -> Report {
        let summary = try BankStatementReader.read(data)
        guard summary.bank == bank else { throw CheckError("The statement read is another bank's.") }
        var report = Report()
        report.numbers = ["rows": Double(summary.rows), "closingBalance": summary.closingBalance]
        report.texts = ["periodFrom": summary.periodFrom, "periodTo": summary.periodTo, "accountLast4": summary.accountLast4]
        report.counts = [("rows", summary.rows)]
        for (name, amounts) in [("savingsInterest", summary.savingsInterest), ("depositInterest", summary.depositInterest),
                                ("taxPayments", summary.taxPayments), ("dividends", summary.dividends)] {
            report.numbers["\(name)Total"] = sum(amounts)
            report.numbers["\(name)Count"] = Double(amounts.count)
            report.counts.append((name, amounts.count))
        }
        report.numbers["depositTaxWithheldTotal"] = sum(summary.depositTaxWithheld)
        return report
    }

    private static func groww(_ data: Data) throws -> Report {
        let gains = try BrokerReports.growwCapitalGains(data)
        var report = Report()
        report.numbers = ["rows": Double(gains.rows), "intraday": sum(gains.intraday), "dividendsTotal": gains.dividends,
                          "shortTermInstruments": Double(gains.shortTerm.count), "longTermInstruments": Double(gains.longTerm.count)]
        for (term, instruments) in [("ShortTerm", gains.shortTerm), ("LongTerm", gains.longTerm)] {
            report.numbers[term.prefix(1).lowercased() + term.dropFirst()] = instruments.reduce(0) { $0 + $1.gain }
            for (side, instrumentClass) in [("equity", BrokerInstrumentClass.equity), ("other", .other)] {
                report.numbers[side + term] = instruments.filter { $0.instrumentClass == instrumentClass }.reduce(0) { $0 + $1.gain }
            }
        }
        report.numbers["buybackShortTerm"] = gains.buybackShortTerm.reduce(0) { $0 + $1.gain }
        report.numbers["buybackLongTerm"] = gains.buybackLongTerm.reduce(0) { $0 + $1.gain }
        report.texts = ["periodFrom": gains.periodFrom, "periodTo": gains.periodTo]
        report.counts = [("trades", gains.rows), ("shortTermInstruments", gains.shortTerm.count),
                         ("longTermInstruments", gains.longTerm.count),
                         ("buybackInstruments", gains.buybackShortTerm.count + gains.buybackLongTerm.count)]
        return report
    }

    private static func indmoney(_ data: Data) throws -> Report {
        let tax = try BrokerReports.indmoneyTaxReport(data)
        var report = Report()
        report.numbers = [
            "rows": Double(tax.usDividends.count),
            "shortTerm": tax.equityShortTerm + tax.otherShortTerm, "longTerm": tax.equityLongTerm + tax.otherLongTerm,
            "equityShortTerm": tax.equityShortTerm, "otherShortTerm": tax.otherShortTerm,
            "equityLongTerm": tax.equityLongTerm, "otherLongTerm": tax.otherLongTerm,
            "indianDividends": tax.indianDividends, "usDividends": sum(tax.usDividends), "usTaxWithheld": sum(tax.usTaxWithheld)
        ]
        report.texts = ["taxYear": tax.taxYear]
        report.counts = [("usDividends", tax.usDividends.count), ("usTaxWithheld", tax.usTaxWithheld.count)]
        return report
    }

    /// One result per expected key, in the order given.
    static func compare(_ expect: String, with report: Report) -> [(key: String, passed: Bool)] {
        expect.split(separator: ",").flatMap { pair -> [(key: String, passed: Bool)] in
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first, let text = report.texts[key] else {
                return HeldMoneyCheck.compare(String(pair), with: report.numbers)
            }
            return [(key, parts.count == 2 && parts[1] == text)]
        }
    }
}
