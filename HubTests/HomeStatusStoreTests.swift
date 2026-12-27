import Foundation
import XCTest
import HubCore
@testable import Hub

/// The three Home status edits the redesigned Home pages make: each must persist like any other
/// edit, and a stale id or an unreal day must leave the saved plan alone.
final class HomeStatusStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A fictional status, so the tests do not depend on what the bundled seed carries.
    private static let status = HomeStatus(
        asOf: "2026-11-01",
        loan: HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-10-22",
                             sanctionedAmount: 5_000_000, annualRate: 8, rateBasis: "Fictional", tenureMonths: 240,
                             moratoriumMonths: 12, emi: 40_000, firstEMIDate: "2027-11-10",
                             draws: [HomeDraw(id: "d1", plannedDate: "2026-11-05", amount: 1_000_000, status: .unconfirmed),
                                     HomeDraw(id: "d2", plannedDate: "2026-12-20", amount: 2_000_000)]),
        construction: HomeConstruction(builder: "Example Builders", agreementDate: "2026-10-20", contractAmount: 2_000_000,
                                       stages: [ConstructionStage(id: "s1", title: "Foundation", amount: 500_000, condition: "Plinth")]),
        questions: [HomeQuestion(id: "q1", title: "Was the draw released?")])

    @MainActor private func store(in directory: URL) -> PlanStore {
        let store = PlanStore(directory: directory)
        store.data.homeStatus = Self.status
        return store
    }

    @MainActor func testMarkingADrawDrawnRecordsTheDayAndSurvivesRestart() throws {
        let directory = try temporaryDirectory()
        store(in: directory).setDrawStatus("d1", .drawn, on: "2026-11-07")

        let draw = try XCTUnwrap(PlanStore(directory: directory).data.homeStatus?.loan?.draws.first { $0.id == "d1" })
        XCTAssertEqual(draw.status, .drawn)
        XCTAssertEqual(draw.drawnOn, "2026-11-07")
    }

    @MainActor func testMovingADrawBackToPlannedClearsItsDay() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.setDrawStatus("d1", .drawn, on: "2026-11-07")
        store.setDrawStatus("d1", .planned)

        let draw = try XCTUnwrap(PlanStore(directory: directory).data.homeStatus?.loan?.draws.first { $0.id == "d1" })
        XCTAssertEqual(draw.status, .planned)
        XCTAssertNil(draw.drawnOn)
    }

    @MainActor func testStageStatusAndQuestionTickPersist() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.setStageStatus("s1", .complete)
        store.setQuestionResolved("q1", true)

        let restored = try XCTUnwrap(PlanStore(directory: directory).data.homeStatus)
        XCTAssertEqual(restored.construction?.stages.first?.status, .complete)
        XCTAssertEqual(restored.questions.first?.resolved, true)

        store.setQuestionResolved("q1", false)
        XCTAssertEqual(PlanStore(directory: directory).data.homeStatus?.questions.first?.resolved, false)
    }

    @MainActor func testStaleIdsAndUnrealDaysChangeNothing() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.setDrawStatus("missing", .drawn, on: "2026-11-07")
        store.setDrawStatus("d1", .drawn, on: "2026-02-30")
        store.setStageStatus("missing", .complete)
        store.setQuestionResolved("missing", true)

        XCTAssertEqual(store.data.homeStatus, Self.status)
        XCTAssertEqual(PlanStore(directory: directory).data.homeStatus, Self.status)
    }

    @MainActor func testAPlanWithoutHomeStatusStaysWithout() throws {
        let store = PlanStore(directory: try temporaryDirectory())
        store.data.homeStatus = nil
        store.setDrawStatus("d1", .drawn, on: "2026-11-07")
        store.setStageStatus("s1", .complete)
        store.setQuestionResolved("q1", true)
        store.recordLoanRate(effectiveFrom: "2026-12-01", annualRate: 8.5, note: nil, checkedOn: "2026-12-02")
        store.markLoanRateChecked(on: "2026-12-02")
        XCTAssertNil(store.data.homeStatus)
    }

    // MARK: Loan rate

    @MainActor private func store(in directory: URL, payoffRate: Double?) -> PlanStore {
        let store = store(in: directory)
        var finance = store.financeWorkspace
        finance.repayment.annualRate = payoffRate
        store.financeWorkspace = finance
        return store
    }

    @MainActor func testARecordedRateChangePersistsOnTheLoanAlone() throws {
        let directory = try temporaryDirectory()
        store(in: directory, payoffRate: 8).recordLoanRate(effectiveFrom: "2026-12-01", annualRate: 8.5,
                                                           note: "Fictional repo change", checkedOn: "2026-12-02")

        let restored = PlanStore(directory: directory)
        let loan = try XCTUnwrap(restored.data.homeStatus?.loan)
        XCTAssertEqual(loan.rateChanges, [HomeLoanRateChange(id: "2026-12-01-rate", effectiveFrom: "2026-12-01", annualRate: 8.5,
                                                             note: "Fictional repo change")])
        XCTAssertEqual(loan.rateCheckedOn, "2026-12-02")
        XCTAssertEqual(loan.annualRate, 8, "the sanction's rate stays on record")
        XCTAssertEqual(loan.rate(on: "2026-12-06"), 8.5)
        XCTAssertEqual(restored.data.financeWorkspace?.repayment.annualRate, 8, "the loan is the one place the rate is kept")
    }

    @MainActor func testNoChangeOnlyStampsTheCheckAndBadInputChangesNothing() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory, payoffRate: 8)
        store.markLoanRateChecked(on: "2026-12-02")
        let restored = PlanStore(directory: directory)
        XCTAssertEqual(restored.data.homeStatus?.loan?.rateCheckedOn, "2026-12-02")
        XCTAssertNil(restored.data.homeStatus?.loan?.rateChanges)
        XCTAssertEqual(restored.data.financeWorkspace?.repayment.annualRate, 8)

        let before = store.data.homeStatus
        store.recordLoanRate(effectiveFrom: "2026-10-01", annualRate: 8.5, note: nil, checkedOn: "2026-12-02")  // before the sanction
        store.recordLoanRate(effectiveFrom: "2026-12-01", annualRate: 120, note: nil, checkedOn: "2026-12-02")
        store.markLoanRateChecked(on: "2026-12-32")
        store.removeLoanRate(id: "missing")
        XCTAssertEqual(store.data.homeStatus, before)
        XCTAssertEqual(store.data.financeWorkspace?.repayment.annualRate, 8)
    }

    @MainActor func testRemovingAMistakenChangePersists() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory, payoffRate: 8)
        store.recordLoanRate(effectiveFrom: "2026-12-01", annualRate: 85, note: "Mistyped", checkedOn: "2026-12-02")
        store.removeLoanRate(id: "2026-12-01-rate")

        let restored = PlanStore(directory: directory)
        let loan = try XCTUnwrap(restored.data.homeStatus?.loan)
        XCTAssertNil(loan.rateChanges)
        XCTAssertEqual(loan.rateCheckedOn, "2026-12-02", "the check itself was real")
        XCTAssertEqual(loan.rate(on: "2026-12-06"), 8)
        XCTAssertEqual(restored.data.financeWorkspace?.repayment.annualRate, 8)
    }
}

/// The words the loan pages and the rate sheet show, on a FICTIONAL 75 L loan.
@MainActor final class HomeLoanRateTextTests: XCTestCase {
    private func loan(_ changes: [HomeLoanRateChange]? = nil) -> HomeLoanStatus {
        HomeLoanStatus(lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-09-14", sanctionedAmount: 7_500_000,
                       annualRate: 8.4, rateBasis: "Fictional floating basis", tenureMonths: 240, moratoriumMonths: 12, emi: 71_480,
                       firstEMIDate: "2027-10-05", rateChanges: changes)
    }

    func testTheSheetSaysWhySaveIsOff() {
        let problem = { (day: String, rate: Double?) in HomeLoanRateSheet.problem(effectiveFrom: day, rate: rate, sanctionedOn: "2026-09-14") }
        XCTAssertNil(problem("2026-12-01", 8.9))
        XCTAssertNil(problem("2026-09-14", 0))
        XCTAssertEqual(problem("2026-12-01", nil), "Enter the new rate to save a change.")
        XCTAssertEqual(problem("2026-09-13", 8.9), "The new rate cannot start before the sanction on 14 Sep 2026.")
        XCTAssertEqual(problem("2026-12-01", 100.5), "Enter a rate from 0 to 100 percent.")
        XCTAssertEqual(problem("", 8.9), "Pick the day the new rate applies from.")
    }

    func testTheScheduleNoteGivesTheNewEndAndTheEMIToKeepTheOldOne() throws {
        XCTAssertNil(HomeLoanSchedulePage.rateNote(try HomeLoanSchedule(loan: loan())))
        // Figures from Core's HomeLoanScheduleRateTests (independent reference).
        let rise = try HomeLoanSchedule(loan: loan([HomeLoanRateChange(id: "r", effectiveFrom: "2027-01-01", annualRate: 8.9)]))
        XCTAssertEqual(HomeLoanSchedulePage.rateNote(rise),
                       "The EMI stays ₹71,480 after the rate change, so the table now ends Nov 2048, 26 months later than the sanction's tenure. "
                       + "Keeping the original end date would need an EMI of about ₹74,286 from the first EMI.")
        let cut = try HomeLoanSchedule(loan: loan([HomeLoanRateChange(id: "c", effectiveFrom: "2027-01-01", annualRate: 7.9)]))
        XCTAssertEqual(HomeLoanSchedulePage.rateNote(cut),
                       "The EMI stays ₹71,480 after the rate change, so the table now ends Feb 2045, 19 months earlier than the sanction's tenure. "
                       + "Keeping the original end date would need an EMI of about ₹68,735 from the first EMI.")
        // A change after the first EMI: the higher EMI would start from that change's first EMI.
        let late = try HomeLoanSchedule(loan: loan([HomeLoanRateChange(id: "l", effectiveFrom: "2029-06-01", annualRate: 8.9)]))
        XCTAssertEqual(HomeLoanSchedulePage.rateNote(late),
                       "The EMI stays ₹71,480 after the rate change, so the table now ends Mar 2048, 18 months later than the sanction's tenure. "
                       + "Keeping the original end date would need an EMI of about ₹73,871 from 5 Jun 2029.")
    }

    func testTheRateRowNamesTheSanctionRateOnceAChangeIsInForce() {
        let floating = loan([HomeLoanRateChange(id: "r", effectiveFrom: "2026-12-01", annualRate: 8.9)])
        XCTAssertEqual(HomeLoanDrawsPage.rateDetail(floating, today: "2026-11-30"), "Fictional floating basis")
        XCTAssertEqual(HomeLoanDrawsPage.rateDetail(floating, today: "2026-12-01"), "Sanctioned at 8.4%\nFictional floating basis")
        XCTAssertEqual(HomeText.percent(floating.rate(on: "2026-12-06")), "8.9%")
    }

    func testTheRateInForceSaysSinceWhenOnlyOnceAChangeIsInForce() {
        let floating = loan([HomeLoanRateChange(id: "r", effectiveFrom: "2026-12-05", annualRate: 8.9)])
        XCTAssertNil(HomeText.rateSince(floating, today: "2026-12-04"))
        XCTAssertEqual(HomeText.rateSince(floating, today: "2026-12-05"), "Since 5 Dec 2026")
        XCTAssertNil(HomeText.rateSince(loan(), today: "2026-12-05"))
    }

    func testDeletingAChangeSaysWhichRateTakesItsPlace() {
        let first = HomeLoanRateChange(id: "a", effectiveFrom: "2026-12-01", annualRate: 8.9)
        let second = HomeLoanRateChange(id: "b", effectiveFrom: "2027-03-01", annualRate: 8.65)
        let floating = loan([second, first])
        XCTAssertEqual(HomeLoanRateSheet.deleteMessage(first, in: floating),
                       "The 8.9% from 1 Dec 2026 comes off the loan, and the 8.4% before it applies in its place. "
                       + "Delete only a change recorded by mistake.")
        XCTAssertEqual(HomeLoanRateSheet.deleteMessage(second, in: floating),
                       "The 8.65% from 1 Mar 2027 comes off the loan, and the 8.9% before it applies in its place. "
                       + "Delete only a change recorded by mistake.")
    }
}
