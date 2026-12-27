import XCTest
import HubCore
@testable import Hub

/// Opt-in check of the owner's own files through the app's reading path on iOS (PDFKit on the simulator is not
/// PDFKit on the Mac, and the Core checks are fed text extracted on the Mac). Set HUB_IMPORT_CHECK_DIR to a
/// folder of files (prefix with TEST_RUNNER_ under xcodebuild) and, for protected files, HUB_IMPORT_CHECK_PASSWORDS
/// to a private file of `file name=password` lines. Prints each file's name and what it was read as, never a
/// figure, a name or a password.
final class TaxImportRealFileCheckTests: XCTestCase {
    func testRealFilesReadOnThisPlatform() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["HUB_IMPORT_CHECK_DIR"], !folder.isEmpty else {
            throw XCTSkip("Set HUB_IMPORT_CHECK_DIR to check private files.")
        }
        var passwords: [String: String] = [:]
        if let path = env["HUB_IMPORT_CHECK_PASSWORDS"], let text = try? String(contentsOfFile: path, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 { passwords[parts[0]] = parts[1] }
            }
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder).filter { !$0.hasPrefix(".") }.sorted()
        XCTAssertFalse(names.isEmpty, "no files in the folder")
        var documents: [(String, ImportedDocument)] = []
        for name in names {
            let data = try Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name))
            var reading = await TaxImportReader.read(data, password: nil, year: "2026-27")
            if reading == .locked { reading = await TaxImportReader.read(data, password: passwords[name], year: "2026-27") }
            switch reading {
            case .read(let document):
                documents.append((name, document))
                print("import check \(name): read as \(Self.kind(document))")
            case .locked: XCTFail("import check \(name): locked and no password given")
            case .wrongPassword: XCTFail("import check \(name): wrong password")
            case .refused(let why): XCTFail("import check \(name): refused: \(why)")
            }
        }
        // The same files through the planner and the engine, as Apply would: counts only.
        let files = documents.map { ImportFile(fileName: $0.0, document: $0.1) }
        let plans = ImportPlanner.plan(files: files, importedOn: "2026-12-25", record: TaxYearRecord(year: "2026-27"),
                                       accounts: [])
        let record = plans.reduce(TaxYearRecord(year: "2026-27")) { $0.merging($1.taxImport).record }
        print("import check: files \(names.count), read \(documents.count), plans \(plans.count), lines \(record.lines.count), "
            + "payments \(record.payments.count), questions \(plans.reduce(0) { $0 + $1.questions.count })")
        if let expect = env["HUB_IMPORT_CHECK_EXPECT"] {
            // "lines=14,payments=34": the counts the Mac-side check gave for the same files.
            for pair in expect.split(separator: ",") {
                let parts = pair.split(separator: "=").map(String.init)
                guard parts.count == 2, let want = Int(parts[1]) else { XCTFail("bad expectation"); continue }
                let got: Int? = switch parts[0] {
                case "lines": record.lines.count
                case "payments": record.payments.count
                case "read": documents.count
                default: nil
                }
                XCTAssertEqual(got, want, "import check \(parts[0])")
                print("import check \(parts[0]): \(got == want ? "pass" : "FAIL")")
            }
        }
    }

    private static func kind(_ document: ImportedDocument) -> String {
        switch document {
        case .payrollStatement: "payroll statement"
        case .payslip: "payslip"
        case .annualInformationStatement: "annual information statement"
        case .bankStatement: "bank statement"
        case .growwGains: "broker gains report"
        case .indmoneyTaxReport: "consolidated tax report"
        }
    }
}
