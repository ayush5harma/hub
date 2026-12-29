import Foundation
import XCTest
import HubCore
@testable import Hub

/// The app's side of insurance: that a write reaches the saved file, and that the words Core writes
/// agree with the app's own. Synthetic values only.
@MainActor final class InsuranceAppTests: XCTestCase {
    private func store() throws -> (PlanStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("insurance-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (PlanStore(directory: directory), directory)
    }

    func testAWriteIsSavedAndAnEmptyPartIsTakenOut() throws {
        let (store, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.editInsurance { $0.save(InsuranceCover(id: "c", kind: .term, assignmentStatus: .planned)) }
        XCTAssertNil(store.persistenceMessage)
        XCTAssertEqual(PlanStore(directory: directory).data.insurance?.covers.map(\.id), ["c"])
        try store.setAssignment(cover: "c", .done)
        XCTAssertEqual(store.insurance.cover("c")?.assignmentStatus, .done)
        try store.editInsurance { $0.removeCover("c") }
        XCTAssertNil(store.data.insurance)
    }

    func testAFigureThePlanWouldRefuseIsNotWritten() throws {
        let (store, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(try store.editInsurance { $0.save(InsuranceCover(id: "c", coverAmount: -1)) })
        XCTAssertNil(store.data.insurance)
    }

    func testASavedPlanWithAQuoteNoCoverHoldsStillOpens() throws {
        let (first, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        var plan = first.data
        plan.generalNotes = "Kept"
        plan.insurance = InsurancePlan(covers: [InsuranceCover(id: "c")], quotes: [InsuranceQuote(id: "o", coverID: "gone")])
        try JSONEncoder().encode(plan).write(to: directory.appendingPathComponent("plan.json"))
        let reopened = PlanStore(directory: directory)
        XCTAssertNil(reopened.recovery)
        XCTAssertEqual(reopened.data.generalNotes, "Kept")
        XCTAssertEqual(reopened.insurance.covers.map(\.id), ["c"])
        XCTAssertEqual(reopened.insurance.quotes, [])
    }

    func testCoreWordsAmountsAndTimesAsTheAppDoes() {
        XCTAssertEqual(Rupees.text(1_000_000), HubFormat.exactRupees(1_000_000))
        XCTAssertEqual(AdvisorCall.clockText("18:30"), HubFormat.time("18:30"))
        XCTAssertEqual(AdvisorCall.clockText("00:05"), HubFormat.time("00:05"))
    }

    func testEveryInsuranceToDoHasAPageAndACategory() {
        for kind in [OverdueKind.advisorCall, .coverDue, .termCoverDue, .coverLien] {
            XCTAssertEqual(HubTodo.category(kind).rawValue, kind.category)
            XCTAssertEqual(HubTodo.category(kind).area, kind.area == .home ? .home : .health)
        }
    }
}
