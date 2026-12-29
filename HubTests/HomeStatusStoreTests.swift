import Foundation
import ImageIO
import PDFKit
import UIKit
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

    @MainActor func testDeletesAndTypedOptionsPersist() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.data.tasks = [JourneyTask(id: "t1", stage: .funds, title: "Pay", detail: ""),
                            JourneyTask(id: "t2", stage: .funds, title: "File", detail: "")]
        store.data.moveIn = MoveInPlan(month: "2027-01", items: [MoveInItem(id: "lamp", category: "Lamp", title: "Lamp")])
        try store.applyHomeSetup { try $0.savingConstructionPayment(Self.payment("p1"), today: "2026-11-02") }
        try store.applyHomeSetup { try $0.removingTask(id: "t1") }
        try store.applyHomeSetup { try $0.removingPayment(id: "p1", today: "2026-11-02") }
        try store.applyHomeSetup { try $0.removingQuestion(id: "q1", today: "2026-11-02") }
        store.saveMoveInOption("lamp", option: MoveInOption(id: "o1", name: "Shop lamp", priceINR: 900), today: "2026-11-02")
        store.setMoveInPriceAndNote("lamp", priceINR: 850, note: "Paid in cash")

        let restored = PlanStore(directory: directory).data
        XCTAssertEqual(restored.tasks.map(\.id), ["t2"])
        XCTAssertFalse(restored.payments.contains { $0.id == "p1" })
        XCTAssertEqual(restored.homeStatus?.construction?.paymentIDs, [])
        XCTAssertEqual(restored.homeStatus?.questions, [])
        XCTAssertEqual(restored.moveIn?.item("lamp")?.options.map(\.name), ["Shop lamp"])
        XCTAssertEqual(restored.moveIn?.item("lamp")?.priceINR, 850)
        XCTAssertEqual(restored.moveIn?.item("lamp")?.note, "Paid in cash")
    }

    /// The payment form edits through this one chain, so a refused amount writes nothing.
    @MainActor func testARefusedPaymentEditLeavesThePlanAsItWas() throws {
        let store = store(in: try temporaryDirectory())
        try store.applyHomeSetup { try $0.savingPayment(Self.payment("p1"), today: "2026-11-02") }
        for amount in [0, 1e30] {
            var edited = Self.payment("p1")
            edited.grossAmount = amount
            XCTAssertThrowsError(try store.applyHomeSetup {
                try $0.savingPayment(edited, today: "2026-11-02").countingPayment(id: "p1", againstAgreement: true, today: "2026-11-02")
            })
        }
        XCTAssertEqual(store.data.payments.first { $0.id == "p1" }?.grossAmount, 1_000)
    }

    @MainActor func testDeletingACheckedToDoSaysItsMutationRowGoes() {
        XCTAssertTrue(JourneyTaskEditor.deleteMessage(linked: false, mutationRow: true).contains("Ownership, Mutation"))
        XCTAssertFalse(JourneyTaskEditor.deleteMessage(linked: true, mutationRow: false).contains("Mutation"))
    }

    private static func payment(_ id: String) -> PaymentMilestone {
        var payment = PaymentMilestone()
        payment.id = id
        payment.grossAmount = 1_000
        return payment
    }

    /// A photo is kept as a PDF, so everything that opens an attached PDF opens it.
    func testAPhotoBecomesAOnePagePDFNoLargerThanTheLimit() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Wider than the limit, with a see-through corner, as a screenshot or a scan can be.
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4_000, height: 2_000), format: format).pngData { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2_000, height: 2_000))
        }
        let picked = try PickedPDF(file: picture, named: "scan of deed.png")
        XCTAssertEqual(picked.name, "scan of deed.pdf")
        let document = try XCTUnwrap(PDFDocument(data: picked.data))
        XCTAssertEqual(document.pageCount, 1)
        let page = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(page.width, 842, accuracy: 1)
        XCTAssertEqual(page.height, 421, accuracy: 1)
        // Packed as JPEG: raw pixels of this size would be several megabytes.
        XCTAssertLessThan(picked.data.count, 1_000_000)
        // The see-through half reads as paper, not as black.
        let drawn = try XCTUnwrap(document.page(at: 0)).thumbnail(of: CGSize(width: 842, height: 421), for: .mediaBox)
        XCTAssertGreaterThan(try brightness(drawn, x: 0.75, y: 0.5), 0.9)
        XCTAssertLessThan(try brightness(drawn, x: 0.25, y: 0.5), 0.5)

        XCTAssertEqual(try PickedPDF(photo: picture, named: "").name, "Photo.pdf")
    }

    func testWhatIsNeitherAPDFNorAPictureIsRefused() {
        XCTAssertThrowsError(try PickedPDF(file: Data("not a paper".utf8), named: "note.txt")) { error in
            XCTAssertEqual(error.localizedDescription, "That file is not a PDF or a photo that opens.")
        }
        XCTAssertThrowsError(try PickedPDF(photo: Data("not a photo".utf8), named: ""))
        XCTAssertThrowsError(try PickedPDF(photo: Data(count: PickedPDF.sizeLimit + 1), named: "")) { error in
            XCTAssertEqual(error.localizedDescription, "That file is over 30 MB. Attach a smaller copy.")
        }
    }

    /// The brightness of the pixel at a point given as a share of the picture's size, 0 to 1.
    private func brightness(_ image: UIImage, x: Double, y: Double) throws -> Double {
        let source = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(source, in: CGRect(x: -Double(source.width) * x, y: -Double(source.height) * (1 - y),
                                        width: Double(source.width), height: Double(source.height)))
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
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
