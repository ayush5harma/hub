import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the loan statement reader against the bank's real export, which never enters the
/// repository. Skipped unless HUB_LOAN_STATEMENT_FILE names the .xlsx:
///
///     HUB_LOAN_STATEMENT_FILE=<file> swift test --package-path Core --filter LoanStatementCheckTests
///
/// Prints counts, kinds, dates, the account's last four digits and the final balance: no other amount,
/// no name and no description. A failure is the reader's own message, which names a row and date only.
final class LoanStatementCheckTests: XCTestCase {
    func testRealStatement() throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_LOAN_STATEMENT_FILE"] else {
            throw XCTSkip("Set HUB_LOAN_STATEMENT_FILE to check a private loan statement.")
        }
        do {
            let statement = try LoanStatementParser.parse(Data(contentsOf: URL(fileURLWithPath: path)))
            for line in Self.report(statement) { print("loan check \(line)") }
        } catch let error as LoanStatementError {
            XCTFail(error.localizedDescription)
        } catch let error as XLSXError {
            XCTFail(error.localizedDescription)
        } catch {
            // A file-system error would repeat the private file's path.
            XCTFail("The file could not be read.")
        }
    }

    /// The report on the fictional fixture, so the check is known to work before it meets the real file.
    func testReportOnTheFixtureCarriesNoNameAndOnlyTheFinalBalance() throws {
        let lines = Self.report(try LoanStatementParser.parse(Data(contentsOf: loanFixtureURL)))
        XCTAssertEqual(lines.prefix(5), ["account ending 7890", "statement date 2026-11-30", "period 2026-09-22 to 2026-11-30",
                                         "final balance 4708949.49", "memo rows 3"])
        XCTAssertTrue(lines.contains("release: 2"))
        XCTAssertTrue(lines.contains("2026-11-20 payment"))
        let text = lines.joined(separator: "\n")
        XCTAssertFalse(text.contains("EXAMPLE") || text.contains("30412") || text.contains("50000"), text)
    }

    static func report(_ statement: LoanStatement) -> [String] {
        var lines = [
            "account ending \(statement.accountLast4 ?? "not found")",
            "statement date \(statement.statementDate)",
            "period \(statement.periodFrom) to \(statement.periodTo)",
            "final balance \(String(format: "%.2f", statement.outstanding))",
            "memo rows \(statement.memoRows)",
            "unpaid charges: \(statement.unpaidCharges > 0 ? "yes" : "no")",
            "interest taken back from before the statement: \(statement.reversedBeforeStatement > 0 ? "yes" : "no")",
            "months without interest: \(statement.monthsWithoutInterest.joined(separator: " "))"
        ]
        for (kind, entries) in Dictionary(grouping: statement.entries, by: { $0.kind.rawValue }).sorted(by: { $0.key < $1.key }) {
            lines.append("\(kind): \(entries.count)")
        }
        return lines + statement.entries.map { "\($0.date) \($0.kind.rawValue)" }
    }
}
