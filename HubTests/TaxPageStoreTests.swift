import Foundation
import XCTest
import HubCore
@testable import Hub

/// The saves the tax page makes: they persist like any other edit, one that would fail plan validation is
/// refused, the reminder changes only when asked, and an example seed's figures never fill a saved plan.
/// Fictional figures throughout.
final class TaxPageStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private static let record = TaxYearRecord(
        year: "2026-27",
        salary: TaxSalary(taxableIncome: 2_400_000, taxForYear: 312_000, taxCutToDate: 208_000, asOfMonth: "2026-11",
                          source: TaxSource(kind: .manual, importedOn: "2026-12-01")))

    private static let reminder = RoadmapEvent(id: "adv-tax-mar", date: "2027-03-15", title: "Example advance tax", kind: .tax,
                                               direction: .outflow, amount: 30_000, status: .toConfirm, remind: true)

    @MainActor func testAHandChangeSurvivesRestartAndAnInvalidOneIsRefused() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        XCTAssertTrue(store.saveTaxYear(TaxYearRecord(year: "2026-27")), "the empty year the page starts")
        XCTAssertTrue(store.saveTaxYear(Self.record))
        var draft = TaxLineDraft(year: "2026-27", today: "2026-12-25")
        draft.label = "Example Post Office"
        draft.amount = 10_000
        XCTAssertTrue(store.changeTaxYear { draft.applied(to: $0, today: "2026-12-25") })
        XCTAssertEqual(PlanStore(directory: directory).financeWorkspace.taxYear?.lines.map(\.label), ["Example Post Office"])

        var broken = Self.record
        broken.year = "soon"
        XCTAssertFalse(store.saveTaxYear(broken))
        XCTAssertFalse(store.changeTaxYear { $0 }, "nothing changed, nothing saved")
        XCTAssertEqual(store.financeWorkspace.taxYear?.lines.count, 1)
    }

    @MainActor func testTheReminderChangesOnlyWhenTheOfferIsApplied() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        var finance = store.financeWorkspace
        finance.roadmap = FinanceRoadmap(asOf: "2026-12-01", events: [Self.reminder])
        store.financeWorkspace = finance
        store.saveTaxYear(Self.record)
        var draft = TaxLineDraft(year: "2026-27", today: "2026-12-25")
        draft.label = "Example Post Office"
        draft.amount = 100_000
        store.changeTaxYear { draft.applied(to: $0, today: "2026-12-25") }
        XCTAssertEqual(store.financeWorkspace.roadmap?.events, [Self.reminder], "saving figures leaves the reminder alone")

        let record = try XCTUnwrap(store.financeWorkspace.taxYear)
        let offer = try XCTUnwrap(TaxPage.advanceOffer(record, roadmap: store.financeWorkspace.roadmap, today: "2026-12-25"))
        XCTAssertEqual(offer.amount, 31_200, "30% and 4% cess on 1,00,000")
        XCTAssertTrue(store.applyAdvanceOffer(offer))
        let saved = try XCTUnwrap(PlanStore(directory: directory).financeWorkspace.roadmap?.events.first)
        XCTAssertEqual(saved.amount, 31_200)
        XCTAssertEqual(saved.status, .toConfirm)
        XCTAssertEqual(saved.date, "2027-03-15")
    }

    @MainActor func testTheExampleSeedsTaxYearNeverFillsASavedPlan() {
        var seed = PlanData()
        var finance = FinanceWorkspace()
        finance.taxYear = Self.record
        seed.financeWorkspace = finance
        let example = PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: false)
        XCTAssertNil(example.financeWorkspace?.taxYear)
        let personal = PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: true)
        XCTAssertEqual(personal.financeWorkspace?.taxYear, Self.record)
    }
}
