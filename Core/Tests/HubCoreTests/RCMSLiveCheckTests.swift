import Foundation
import XCTest
@testable import HubCore

/// Opt-in, for the owner or the session lead only: with HUB_RCMS_LIVE_REFERENCE set to a real
/// application number, runs the real client once against the live RCMS portal and prints which
/// result fields came back and whether the status is non-empty. It prints field names and pass/fail,
/// never a value, the number or the portal's text, so its output is safe to paste anywhere.
/// Skipped without the variable, so `swift test` never reaches the portal.
///
///   HUB_RCMS_LIVE_REFERENCE=<application number> swift test --package-path Core --filter RCMSLiveCheckTests
final class RCMSLiveCheckTests: XCTestCase {
    static let variable = "HUB_RCMS_LIVE_REFERENCE"

    func testTheLivePortalAnswersWithAStatus() async throws {
        guard let reference = ProcessInfo.processInfo.environment[Self.variable], !reference.isEmpty else {
            throw XCTSkip("Set \(Self.variable) to check the live RCMS portal once.")
        }
        let result: TaskLiveCheckResult
        do {
            result = try await RCMSStatusClient().check(reference: reference)
        } catch let error as RCMSCheckError {
            // The case name only: .pageChanged names a table or column, never a value from the page.
            let name: String = switch error {
            case .offline: "offline"
            case .httpStatus(let code): "httpStatus(\(code))"
            case .notFound: "notFound"
            case .pageChanged(let missing): "pageChanged(\(missing))"
            case .invalidReference: "invalidReference"
            }
            print("RCMS live check: FAIL \(name)")
            XCTFail("RCMS live check failed: \(name)")
            return
        } catch {
            print("RCMS live check: FAIL \(type(of: error))")
            XCTFail("RCMS live check failed: \(type(of: error))")
            return
        }
        let fields: [(String, Bool)] = [
            ("checkedAt", TaskLiveCheck.date(result.checkedAt) != nil), ("status", !result.status.isEmpty),
            ("stage", result.stage != nil), ("caseNumber", result.caseNumber != nil), ("court", result.court != nil),
            ("filedOn", result.filedOn != nil), ("orderDate", result.orderDate != nil),
            ("patwariReport", result.patwariReport != nil), ("patwariReportDate", result.patwariReportDate != nil),
            ("noticeServed", result.noticeServed != nil), ("noticeDate", result.noticeDate != nil),
        ]
        print("RCMS live check: present: " + fields.filter(\.1).map(\.0).joined(separator: ", "))
        print("RCMS live check: absent: " + fields.filter { !$0.1 }.map(\.0).joined(separator: ", "))
        print("RCMS live check: detailed view read: \(result.detailUnread == true ? "no" : "yes")")
        let statusPresent = !result.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let statusKnown = RCMSStatusPage.plain(result.status) != HTMLText.collapsed(result.status)
        print("RCMS live check: status non-empty: \(statusPresent ? "PASS" : "FAIL")")
        print("RCMS live check: status has a plain-English reading: \(statusKnown ? "yes" : "no")")
        XCTAssertTrue(statusPresent, "RCMS live check: the status came back empty")
    }
}
