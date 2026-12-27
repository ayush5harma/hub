import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the held-money working against a real statement, which never enters the repository.
/// Skipped unless HUB_HELD_CHECK_XLSX (the bank's .xlsx) and
/// HUB_HELD_CHECK_ENTRY (a HeldMoney entry as JSON, with the pay date in a sibling key `payOn`; the entry
/// may also sit under an `entry` key beside `payOn`) are set.
///
/// HUB_HELD_CHECK_EXPECT="key=value,..." compares the keys rows, credits, monthCredit.<yyyy-MM>,
/// monthModel.<yyyy-MM>, herGross.<yyyy-MM> and amountToPay. A value passes when the result, rounded to as
/// many decimals as the expected value is written with, equals it ("1697" to the rupee, "1697.25" to the
/// paisa). HUB_HELD_EXPORT_OUT=<file> writes the statement the entry would keep (merged with the one it
/// already has, as an import in the app does) as JSON, mode 0600, for the private data group.
///
/// Prints key names, pass or fail, and warning kinds only, never a value.
final class HeldMoneyCheckTests: XCTestCase {
    func testRealStatement() throws {
        let env = ProcessInfo.processInfo.environment
        guard let xlsx = env["HUB_HELD_CHECK_XLSX"], let entryPath = env["HUB_HELD_CHECK_ENTRY"] else {
            if env["HUB_HELD_CHECK_EXPECT"] != nil || env["HUB_HELD_EXPORT_OUT"] != nil {
                XCTFail("HUB_HELD_CHECK_EXPECT and HUB_HELD_EXPORT_OUT need HUB_HELD_CHECK_XLSX and HUB_HELD_CHECK_ENTRY.")
            }
            throw XCTSkip("Set HUB_HELD_CHECK_XLSX and HUB_HELD_CHECK_ENTRY to check a private statement.")
        }
        let (entry, payOn) = try HeldMoneyCheck.entry(Data(contentsOf: URL(fileURLWithPath: entryPath)))
        let run = try HeldMoneyCheck.run(xlsx: Data(contentsOf: URL(fileURLWithPath: xlsx)), entry: entry, payOn: payOn,
                                         importedOn: HealthEngine.dateString(Date()))
        print("held check: statement read and checked: pass")
        for warning in run.settlement.warnings { print("held check warning: \(HeldMoneyCheck.kind(warning))") }

        if let expect = env["HUB_HELD_CHECK_EXPECT"] {
            let results = HeldMoneyCheck.compare(expect, with: HeldMoneyCheck.values(run))
            for result in results { print("held check \(result.key): \(result.passed ? "pass" : "FAIL")") }
            let failed = results.filter { !$0.passed }.map(\.key)
            XCTAssertTrue(failed.isEmpty, "failed keys: \(failed.joined(separator: ", "))")
        }
        if let out = env["HUB_HELD_EXPORT_OUT"] {
            try HeldMoneyCheck.export(run.entry.statement, to: out)
            print("held check export: written, mode 0600")
        }
    }

    // The helper on the fictional fixture, so the check is known to work before it meets the real file.

    private let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ExampleSavingsStatement.xlsx")
    private let entryJSON = #"""
        {"payOn": "2026-06-20", "id": "held-check", "person": "Example Person", "accountLabel": "Example savings",
         "principal": 100000, "heldFrom": "2026-04-10", "taxRatePercent": 31.2,
         "rateTables": [{"effectiveFrom": "2026-01-01", "slabs": [{"upTo": 100000, "ratePercent": 3.65}, {"ratePercent": 7.3}]}]}
        """#

    func testCheckComparesByKeyAtTheWrittenPrecision() throws {
        let (entry, payOn) = try HeldMoneyCheck.entry(Data(entryJSON.utf8))
        XCTAssertEqual(payOn, "2026-06-20")
        let run = try HeldMoneyCheck.run(xlsx: Data(contentsOf: fixture), entry: entry, payOn: payOn, importedOn: "2026-06-21")
        let values = HeldMoneyCheck.values(run)
        let toPay = try XCTUnwrap(values["amountToPay"])
        let april = try XCTUnwrap(values["herGross.2026-04"])
        let expect = "rows=12, credits=2,monthCredit.2026-04=1588,monthCredit.2026-05=1697,monthModel.2026-04=1588,"
            + "monthModel.2026-05=1697,herGross.2026-04=\(String(format: "%.2f", april)),amountToPay=\(Int(toPay))"
        let results = HeldMoneyCheck.compare(expect, with: values)
        XCTAssertEqual(results.count, 8)
        XCTAssertTrue(results.allSatisfy(\.passed), "\(results.filter { !$0.passed }.map(\.key))")

        let wrong = HeldMoneyCheck.compare("rows=13,herGross.2026-04=\(String(format: "%.2f", april + 0.01)),monthCredit.2026-07=1,size=1", with: values)
        XCTAssertEqual(wrong.map(\.passed), [false, false, false, false], "a wrong count, a paisa off, a month not there, an unknown key")

        let nested = try HeldMoneyCheck.entry(Data(#"{"payOn": "2026-06-20", "entry": \#(entryJSON.replacingOccurrences(of: #""payOn": "2026-06-20", "#, with: ""))}"#.utf8))
        XCTAssertEqual(nested.0, entry)
    }

    func testExportWritesTheKeptStatementPrivately() throws {
        let (entry, payOn) = try HeldMoneyCheck.entry(Data(entryJSON.utf8))
        let run = try HeldMoneyCheck.run(xlsx: Data(contentsOf: fixture), entry: entry, payOn: payOn, importedOn: "2026-06-21")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("statement.json")
        try Data("old".utf8).write(to: out)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: out.path)
        try HeldMoneyCheck.export(run.entry.statement, to: out.path)

        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: out.path)[.posixPermissions] as? Int)
        XCTAssertEqual(mode & 0o777, 0o600)
        let data = try Data(contentsOf: out)
        XCTAssertEqual(try JSONDecoder().decode(HeldMoneyStatement.self, from: data), run.entry.statement)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("EXAMPLE"), "no particulars or payees")
    }
}

enum HeldMoneyCheck {
    struct Run {
        let statement: SavingsStatement
        let entry: HeldMoney
        let settlement: HeldMoneySettlement
    }

    struct CheckError: Error, CustomStringConvertible {
        let description: String
    }

    static func entry(_ data: Data) throws -> (HeldMoney, String) {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payOn = object["payOn"] as? String, HeldDay.number(payOn) != nil else {
            throw CheckError(description: "The entry file needs a payOn date (yyyy-MM-dd) beside the entry.")
        }
        let body = try object["entry"].map { try JSONSerialization.data(withJSONObject: $0) } ?? data
        let entry = try JSONDecoder().decode(HeldMoney.self, from: body)
        try HeldMoneyEngine.validate([entry])
        return (entry, payOn)
    }

    static func run(xlsx: Data, entry: HeldMoney, payOn: String, importedOn: String) throws -> Run {
        let statement = try SavingsStatementParser.parse(xlsx)
        let kept = try statement.kept(heldFrom: entry.heldFrom, importedOn: importedOn)
        var entry = entry
        entry.statement = try entry.statement.map { try $0.merged(with: kept) } ?? kept
        try HeldMoneyEngine.validate([entry])
        return Run(statement: statement, entry: entry, settlement: HeldMoneyEngine.settlement(entry, payOn: payOn))
    }

    static func values(_ run: Run) -> [String: Double] {
        var values: [String: Double] = [
            "rows": Double(run.statement.transactionCount),
            "credits": Double(run.statement.interestCredits.count),
            "amountToPay": run.settlement.amountToPay
        ]
        for credit in run.statement.interestCredits {
            if let month = HeldMoneyEngine.creditMonth(credit.date) { values["monthCredit.\(month)", default: 0] += credit.amount }
        }
        for month in run.settlement.months {
            values["herGross.\(month.month)"] = month.herGross
            if let modelled = month.modelled { values["monthModel.\(month.month)"] = modelled }
        }
        return values
    }

    /// One result per expected key, in the order given.
    static func compare(_ expect: String, with values: [String: Double]) -> [(key: String, passed: Bool)] {
        expect.split(separator: ",").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.first, !key.isEmpty else { return nil }
            guard parts.count == 2, let expected = Double(parts[1]), let actual = values[key] else { return (key, false) }
            let decimals = parts[1].split(separator: ".").dropFirst().first?.count ?? 0
            let scale = pow(10, Double(decimals))
            return (key, (actual * scale).rounded(.toNearestOrAwayFromZero) == (expected * scale).rounded(.toNearestOrAwayFromZero))
        }
    }

    /// The warning's kind and, for a month's mismatch, the month; never an amount.
    static func kind(_ warning: HeldMoneyWarning) -> String {
        switch warning {
        case .statementMissing: "statementMissing"
        case .statementStartsAfterHeldFrom: "statementStartsAfterHeldFrom"
        case .estimatedDays: "estimatedDays"
        case .shortfall: "shortfall"
        case .modelMismatch(let month, _, _): "modelMismatch \(month)"
        case .creditIgnored: "creditIgnored"
        case .payDateBeforeHeldFrom: "payDateBeforeHeldFrom"
        case .rateTableMissing: "rateTableMissing"
        case .rateTableStartsAfterHeldFrom: "rateTableStartsAfterHeldFrom"
        case .overpaid: "overpaid"
        }
    }

    /// Written through open(2) with mode 0600 and fchmod, so an existing file never holds the statement under
    /// its old permissions, and a symlink at the path is refused rather than followed.
    static func export(_ statement: HeldMoneyStatement?, to path: String) throws {
        guard let statement else { throw CheckError(description: "No statement to export.") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(statement)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CheckError(description: "Could not open the export file (errno \(errno)).") }
        defer { close(fd) }
        guard fchmod(fd, 0o600) == 0 else { throw CheckError(description: "Could not make the export file private.") }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard written == data.count else { throw CheckError(description: "The export file was not written in full.") }
    }
}
