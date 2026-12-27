import Foundation
import XCTest
@testable import HubCore

/// Opt-in check of the schedule against a lender's printed table. Skipped unless
/// HUB_SCHEDULE_CHECK_PLAN (a plan JSON with homeStatus.loan) and HUB_SCHEDULE_CHECK_EXPECT are set.
/// EXPECT is comma-separated key=value pairs for any of `keys` below; amounts may carry ₹ and
/// grouping commas are not allowed inside a pair (write 52500.00), lastDate is YYYY-MM-DD. Each is
/// asserted to the paisa. Prints and fails with key names only, never the private values.
final class HomeLoanScheduleCheckTests: XCTestCase {
    static let keys = ["moratoriumMonthlyInterest", "dueAtEMIStart", "firstEMIPrincipal", "firstEMIInterest", "duePenultimate",
                       "lastInterest", "lastInstalment", "totalInterest", "totalPayable", "lastDate"]

    func testScheduleMatchesThePrintedTable() throws {
        let env = ProcessInfo.processInfo.environment
        guard let planPath = env["HUB_SCHEDULE_CHECK_PLAN"], let expectList = env["HUB_SCHEDULE_CHECK_EXPECT"] else {
            throw XCTSkip("Set HUB_SCHEDULE_CHECK_PLAN and HUB_SCHEDULE_CHECK_EXPECT to check a private loan.")
        }
        let plan = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: URL(fileURLWithPath: planPath)))
        let loan = try XCTUnwrap(plan.homeStatus?.loan, "the plan has no homeStatus.loan")
        let schedule: HomeLoanSchedule
        switch HomeLoanSchedule.make(loan) {
        case .success(let made): schedule = made
        case .failure(let error): return XCTFail("no schedule: \(error)")
        }
        let actual = Self.figures(schedule)

        var matched: [String] = [], mismatched: [String] = [], unknown: [String] = []
        for pair in expectList.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let have = actual[parts[0]] else {
                unknown.append(parts.first ?? "?")
                continue
            }
            let want = parts[0] == "lastDate" ? parts[1] : Self.normalised(parts[1])
            if want == have { matched.append(parts[0]) } else { mismatched.append(parts[0]) }
        }
        print("schedule check: matched \(matched.count) of \(matched.count + mismatched.count): \(matched.joined(separator: ", "))"
              + (mismatched.isEmpty ? "" : "; did not match: \(mismatched.joined(separator: ", "))")
              + (unknown.isEmpty ? "" : "; unknown keys: \(unknown.joined(separator: ", "))"))
        XCTAssertTrue(mismatched.isEmpty, "did not match: \(mismatched.joined(separator: ", "))")
        XCTAssertTrue(unknown.isEmpty, "unknown keys: \(unknown.joined(separator: ", "))")
        XCTAssertFalse(matched.isEmpty, "nothing to compare")
    }

    /// Every key as a canonical string: amounts with two decimals, the date as written.
    static func figures(_ schedule: HomeLoanSchedule) -> [String: String] {
        let rows = schedule.rows
        let firstEMI = rows[schedule.moratoriumMonths + 1]
        let penultimate = rows[rows.count - 2]
        let amounts: [String: Decimal] = [
            "moratoriumMonthlyInterest": schedule.moratoriumMonthlyInterest ?? 0,
            "dueAtEMIStart": schedule.dueAtEMIStart,
            "firstEMIPrincipal": firstEMI.principal,
            "firstEMIInterest": firstEMI.interest,
            "duePenultimate": penultimate.amountDue,
            "lastInterest": rows[rows.count - 1].interest,
            "lastInstalment": schedule.lastInstalment,
            "totalInterest": schedule.totalInterest,
            "totalPayable": schedule.totalPayable,
        ]
        var result = amounts.mapValues(canonical)
        result["lastDate"] = schedule.lastDate
        return result
    }

    static func canonical(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    static func normalised(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "₹", with: "").replacingOccurrences(of: " ", with: "")
        guard let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else { return "unreadable" }
        return canonical(value)
    }
}
