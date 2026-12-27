import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the whole import on real files, which never enter the repository: every file found is read
/// through `DocumentIntake`, planned by `ImportPlanner`, merged, and the year estimated. Skipped unless
///
///     HUB_PLAN_CHECK_DIR            a folder holding any of: payroll.txt, payslip.txt, ais.txt (the PDF's text
///                                   as PDFKit gives it, pages separated by a form feed), sbi.xlsx, idfc.xlsx,
///                                   indusind.xlsx, groww.xlsx, indmoney.xlsx
///
/// and optionally:
///
///     HUB_PLAN_CHECK_PASSWORD_FILE  a file holding sbi.xlsx's password, readable by the owner alone (0600)
///     HUB_PLAN_CHECK_ANSWERS        "yyyy-MM-dd:amount=advance|lastYear|property|other,..." for the questions
///                                   about money sent to the tax department
///     HUB_PLAN_CHECK_MANUAL         "kind:amount,..." lines entered by hand, such as "otherInterest:26795"
///     HUB_PLAN_CHECK_EXPECT         "key=value,..." compared as HeldMoneyCheck.compare does
///     HUB_PLAN_CHECK_TODAY          yyyy-MM-dd, the day of the import and the estimate; today when absent
///     HUB_PLAN_CHECK_YEAR           the tax year; 2026-27 when absent
///
/// Keys: totalIncome, totalTax, leftToPay, equityShortTerm and equityLongTerm (after losses are set off) come
/// from the estimate; salaryTaxable, interestTotal, dividendsTotal (Indian and foreign) and otherGains are the
/// record's own figures, without anything expected later; otherExpected is what the estimate adds for the rest
/// of the year; paymentsCounted, questionsOpen and crossChecks are counts; warnings counts the estimate's.
///
/// It also imports everything a second time, which must change nothing, and checks the record would be saved. Prints key names, pass or FAIL, and
/// counts, never a value.
///
///     HUB_PLAN_CHECK_DIR=... HUB_PLAN_CHECK_PASSWORD_FILE=... swift test --package-path Core --filter ImportPlanCheckTests
final class ImportPlanCheckTests: XCTestCase {
    func testRealFiles() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["HUB_PLAN_CHECK_DIR"] else {
            if ["PASSWORD_FILE", "ANSWERS", "MANUAL", "EXPECT", "TODAY", "YEAR", "OUT"].contains(where: { env["HUB_PLAN_CHECK_\($0)"] != nil }) {
                XCTFail("The import check needs HUB_PLAN_CHECK_DIR.")
            }
            throw XCTSkip("Set HUB_PLAN_CHECK_DIR to check private files.")
        }
        let result = try ImportPlanCheck.run(
            folder: folder, passwordFile: env["HUB_PLAN_CHECK_PASSWORD_FILE"], answers: env["HUB_PLAN_CHECK_ANSWERS"],
            manual: env["HUB_PLAN_CHECK_MANUAL"], year: env["HUB_PLAN_CHECK_YEAR"] ?? "2026-27",
            today: env["HUB_PLAN_CHECK_TODAY"] ?? ImportPlanCheck.today())
        for line in result.printed { print("plan check \(line)") }
        XCTAssertTrue(result.refused.isEmpty, "refused: \(result.refused.joined(separator: ", "))")
        XCTAssertTrue(result.secondImportSame, "a second import changed the record")
        XCTAssertTrue(result.saves, "the record the import makes would be refused on saving")
        // The figures go to a private file, never to the log: the integrator reconciles them by hand and the
        // record is what the private data group for the phone is built from.
        if let out = env["HUB_PLAN_CHECK_OUT"], let record = result.record {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let body = try encoder.encode(ImportPlanCheck.Export(numbers: result.numbers, record: record))
            XCTAssertTrue(FileManager.default.createFile(atPath: out, contents: body, attributes: [.posixPermissions: 0o600]))
            print("plan check export: written")
        }
        guard let expect = env["HUB_PLAN_CHECK_EXPECT"] else { return }
        let results = HeldMoneyCheck.compare(expect, with: result.numbers)
        for result in results { print("plan check \(result.key): \(result.passed ? "pass" : "FAIL")") }
        let failed = results.filter { !$0.passed }.map(\.key)
        XCTAssertTrue(failed.isEmpty && !results.isEmpty, "failed keys: \(failed.joined(separator: ", "))")
    }

    // The helper on fictional files, so the check is known to work before it meets real ones.

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("plan-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ data: Data) throws {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func text(_ pages: [String]) -> Data { Data(pages.joined(separator: "\u{000C}").utf8) }

    func testTheWholeImportOnFictionalFiles() throws {
        try file("payroll.txt", text(PayrollFixture.pages()))
        try file("payslip.txt", text(PayslipFixture.pages()))
        try file("ais.txt", text(AISFixture.pages))
        try file("sbi.xlsx", TestOfficeEncryptor.encrypt(TestWorkbook.make("Sheet1", BankFixture.sbi()), password: "Fictional-1"))
        try file("idfc.xlsx", TestWorkbook.make("Account Statement", BankFixture.idfc()))
        try file("indusind.xlsx", TestWorkbook.make("FullStatementReport_2026-12-25", BankFixture.indusInd()))
        try file("groww.xlsx", TestWorkbook.make("Sheet1", BrokerFixture.groww()))
        try file("indmoney.xlsx", BrokerFixture.indmoney())
        try file("password", Data("Fictional-1\n".utf8))

        let result = try ImportPlanCheck.run(
            folder: folder.path, passwordFile: folder.appendingPathComponent("password").path,
            answers: "2026-07-07:25000=advance,2026-09-14:15000=property,2026-06-15:3000=other",
            manual: "otherInterest:26795", year: "2026-27", today: "2026-12-26")
        XCTAssertEqual(result.refused, [])
        XCTAssertTrue(result.secondImportSame)
        XCTAssertTrue(result.saves)
        // Worked by hand from the fixtures. Interest: SBI 4,299, IDFC 250, IndusInd 2,418, the AIS's three payers
        // with no statement 65,234, and 26,795 by hand. Still expected: IndusInd's 654 over 96 of 92 days.
        // Equity short term is a net loss, which comes off the other gains and then long term (72,000 - 3,572.30).
        // Tax: 2,00,000 on 20 L, 25% on the 1,03,829.68 above, no gains tax under the exemption, and cess.
        let expect = "salaryTaxable=2000000,interestTotal=98996,dividendsTotal=4151.25,equityShortTerm=0,"
            + "equityLongTerm=68427.70,otherGains=1500,otherExpected=682.43,totalIncome=2172257,totalTax=234996,"
            + "leftToPay=0,paymentsCounted=5,questionsOpen=1"
        let results = HeldMoneyCheck.compare(expect, with: result.numbers)
        XCTAssertEqual(results.count, 12)
        XCTAssertEqual(results.filter { !$0.passed }.map(\.key), [])
        XCTAssertNotNil(result.numbers["crossChecks"])
        XCTAssertNotNil(result.numbers["warnings"])
        // Nothing printed carries a figure of the files.
        let printed = result.printed.joined(separator: "\n")
        for figure in ["208000", "2000000", "98996", "25000", "40000", "Example", "EXAMPLE"] {
            XCTAssertFalse(printed.contains(figure), figure)
        }
    }

    func testARefusedOrWronglyNamedFileIsNamedByItsKind() throws {
        try file("sbi.xlsx", TestWorkbook.make("Account Statement", BankFixture.idfc()))
        try file("groww.xlsx", Data("not a workbook".utf8))
        let result = try ImportPlanCheck.run(folder: folder.path, passwordFile: nil, answers: nil, manual: nil,
                                             year: "2026-27", today: "2026-12-26")
        XCTAssertEqual(result.refused, ["sbi.xlsx", "groww.xlsx"].sorted())
    }

    func testBadAnswersAndHandLinesAreRefusedWithoutEchoingThem() {
        for (answers, manual) in [("2026-07-07:25000=perhaps", nil), ("2026-07-07=advance", nil), (nil, "salary:1"),
                                  (nil, "otherInterest:1,23")] as [(String?, String?)] {
            XCTAssertThrowsError(try ImportPlanCheck.run(folder: folder.path, passwordFile: nil, answers: answers,
                                                         manual: manual, year: "2026-27", today: "2026-12-26")) {
                XCTAssertFalse($0.localizedDescription.contains("25000"))
            }
        }
    }
}

enum ImportPlanCheck {
    struct Result {
        var numbers: [String: Double] = [:]
        var printed: [String] = []
        var refused: [String] = []
        var secondImportSame = true
        var saves = true
        var record: TaxYearRecord?
    }
    struct Export: Encodable { var numbers: [String: Double]; var record: TaxYearRecord }

    private static let files: [(name: String, bank: BankName?)] = [
        ("payroll.txt", nil), ("payslip.txt", nil), ("ais.txt", nil), ("sbi.xlsx", .sbi), ("idfc.xlsx", .idfcFirst),
        ("indusind.xlsx", .indusInd), ("groww.xlsx", nil), ("indmoney.xlsx", nil)
    ]

    static func today() -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Whether the file read is what its name says it is.
    private static func matches(_ document: ImportedDocument, _ name: String, _ bank: BankName?) -> Bool {
        switch document {
        case .payrollStatement: name == "payroll.txt"
        case .payslip: name == "payslip.txt"
        case .annualInformationStatement: name == "ais.txt"
        case .bankStatement(let statement): statement.bank == bank
        case .growwGains: name == "groww.xlsx"
        case .indmoneyTaxReport: name == "indmoney.xlsx"
        }
    }

    private static func answers(_ text: String?) throws -> [(date: String, amount: Double, answer: ImportAnswer)] {
        let words: [String: ImportAnswer] = ["advance": .advanceTax, "lastYear": .lastYearsReturn,
                                             "property": .propertyPurchase, "other": .somethingElse]
        return try (text ?? "").split(separator: ",").map { pair in
            let sides = pair.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            let key = (sides.first ?? "").split(separator: ":").map(String.init)
            guard sides.count == 2, key.count == 2, let amount = Double(key[1]), let answer = words[sides[1]] else {
                throw DocumentCheck.CheckError("HUB_PLAN_CHECK_ANSWERS is date:amount=advance|lastYear|property|other.")
            }
            return (key[0], amount, answer)
        }
    }

    private static func handLines(_ text: String?, year: String, today: String) throws -> [TaxIncomeLine] {
        try (text ?? "").split(separator: ",").enumerated().map { index, pair in
            let parts = pair.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let kind = TaxLineKind(rawValue: parts[0]), let amount = Double(parts[1]),
                  let end = TaxYearSpan.end(year) else {
                throw DocumentCheck.CheckError("HUB_PLAN_CHECK_MANUAL is kind:amount, with a kind of income line.")
            }
            return TaxIncomeLine(id: "manual:\(index)", kind: kind, label: "Entered by hand \(index)",
                                 entries: [TaxDatedAmount(date: end, amount: amount)],
                                 source: TaxSource(kind: .manual, importedOn: today))
        }
    }

    static func run(folder: String, passwordFile: String?, answers text: String?, manual: String?, year: String,
                    today: String) throws -> Result {
        let answers = try answers(text)
        var start = TaxYearRecord(year: year)
        start.lines = try handLines(manual, year: year, today: today)
        var result = Result()
        var documents: [ImportFile] = []
        let password = try passwordFile.map(DocumentCheck.password(at:))

        for (name, bank) in files {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                let data = try Data(contentsOf: url)
                let document = name.hasSuffix(".txt")
                    ? try DocumentIntake.read(pdfPages: TaxDocumentCheck.pages(String(decoding: data, as: UTF8.self)),
                                              expectingYear: year)
                    : try DocumentIntake.read(workbook: data, password: password, expectingYear: year)
                guard matches(document, name, bank) else {
                    result.refused.append(name)
                    result.printed.append("\(name): read as another kind of file: FAIL")
                    continue
                }
                documents.append(ImportFile(fileName: name, document: document))
            } catch let error as DocumentIntakeError {
                // The readers name labels, rows and headings, never what is in them.
                result.refused.append(name)
                result.printed.append("\(name): refused: \(error.localizedDescription)")
            }
        }
        result.refused.sort()
        result.printed.append("files read: \(documents.count)")

        var used = Set<Int>()
        func run(on record: TaxYearRecord) -> (plans: [ImportPlan], record: TaxYearRecord) {
            let plans = ImportPlanner.plan(files: documents, importedOn: today, record: record, accounts: []).map { plan in
                plan.questions.reduce(plan) { plan, question in
                    guard let index = answers.firstIndex(where: {
                        $0.date == question.date && abs($0.amount - question.amount) < 0.005
                    }) else { return plan }
                    used.insert(index)
                    return ImportPlanner.answering(plan, question.id, with: answers[index].answer)
                }
            }
            return (plans, plans.reduce(record) { $0.merging($1.taxImport).record })
        }
        let first = run(on: start)
        for plan in first.plans {
            var states = (new: 0, changed: 0, unchanged: 0, notCounted: 0)
            for row in plan.rows {
                switch row.state {
                case .new: states.new += 1
                case .changed: states.changed += 1
                case .unchanged: states.unchanged += 1
                case .notCounted: states.notCounted += 1
                }
            }
            result.printed.append("\(plan.fileName): rows new \(states.new), changed \(states.changed), unchanged "
                + "\(states.unchanged), not counted \(states.notCounted); checks \(plan.crossChecks.count) "
                + "(warnings \(plan.crossChecks.filter(\.isWarning).count)); questions \(plan.questions.count); "
                + "hand-entry warnings \(plan.mergeWarnings.count); balance \(plan.accountUpdate == nil ? "no" : "yes")")
        }
        if used.count < answers.count { result.printed.append("answers that matched no question: \(answers.count - used.count)") }

        let again = run(on: first.record).record
        result.secondImportSame = again.salary == first.record.salary && again.payslips == first.record.payslips
            && again.lines == first.record.lines && again.payments == first.record.payments
        result.printed.append("second import changes nothing: \(result.secondImportSame ? "pass" : "FAIL")")

        let record = first.record
        result.record = record
        result.saves = (try? record.validate()) != nil
        result.printed.append("record passes the check made on saving: \(result.saves ? "pass" : "FAIL")")
        let estimate = TaxEngine.estimate(record, today: today)!
        func total(_ kinds: Set<TaxLineKind>) -> Double {
            record.lines.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.amount(in: record.year) }
        }
        let questions = first.plans.flatMap(\.questions)
        result.numbers = [
            "totalIncome": estimate.totalIncome, "totalTax": estimate.totalTax, "leftToPay": estimate.leftToPay,
            "salaryTaxable": record.salary?.taxableIncome ?? 0,
            "interestTotal": total([.savingsInterest, .depositInterest, .otherInterest]),
            "dividendsTotal": total([.dividend, .foreignDividend]),
            "equityShortTerm": estimate.equityShortTerm, "equityLongTerm": estimate.equityLongTerm,
            "otherGains": total([.otherGains]), "otherExpected": estimate.otherExpected,
            "paymentsCounted": Double(record.payments.filter(record.counts).count),
            "questionsOpen": Double(questions.filter { $0.answer == nil }.count),
            "crossChecks": Double(first.plans.reduce(0) { $0 + $1.crossChecks.count }),
            "warnings": Double(estimate.warnings.count)
        ]
        result.printed.append("counts: lines \(record.lines.count), payments \(record.payments.count), questions open "
            + "\(questions.filter { $0.answer == nil }.count) of \(questions.count), estimate warnings \(estimate.warnings.count)")
        return result
    }
}
