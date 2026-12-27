import XCTest
@testable import HubCore

/// The Tax page's first figures, its to-do list and its papers, on the fictional demo plan
/// (scripts/make_demo_rich_seed.py). The demo's tax figures are worked by hand in TaxYearFlowTests.
final class TaxHeadlineTests: XCTestCase {
    private func demo() throws -> FinanceWorkspace {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let plan = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf:
            root.appendingPathComponent("Hub/Resources/DemoRichPlan.json")))
        return try XCTUnwrap(plan.financeWorkspace)
    }

    func testTheThreeLinesAreTheEnginesAndAddUpToWhatIsLeft() throws {
        let record = try XCTUnwrap(demo().taxYear)
        let estimate = TaxEngine.estimate(record, today: "2026-12-25")!
        let headline = TaxPage.headline(record, estimate)
        XCTAssertEqual(headline.totalTax, estimate.totalTax)
        XCTAssertEqual(headline.fromSalary, estimate.payrollTax)
        XCTAssertEqual(headline.paidBesides, estimate.otherCredits)
        XCTAssertEqual(headline.leftToPay, estimate.leftToPay)
        XCTAssertEqual(headline.totalTax ?? 0, 362_648, accuracy: 0.5)
        XCTAssertEqual(headline.fromSalary, 312_000)
        XCTAssertEqual(headline.paidBesides, 10_000)
        XCTAssertEqual(headline.leftToPay ?? 0, 40_648, accuracy: 0.5)
        XCTAssertEqual(headline.salaryCutSoFar, 208_000)
        XCTAssertFalse(headline.paidByOthersToo)
    }

    func testWithoutSalaryFiguresTheTotalIsNotKnownRatherThanSmall() throws {
        var record = try XCTUnwrap(demo().taxYear)
        record.salary = nil
        record.payments = []
        let headline = TaxPage.headline(record, TaxEngine.estimate(record, today: "2026-12-25")!)
        XCTAssertNil(headline.totalTax)
        XCTAssertNil(headline.fromSalary)
        XCTAssertNil(headline.leftToPay)
        XCTAssertNil(headline.paidBesides, "no payment on record is not a zero paid")
    }

    func testToDoIsTheOpenTaxItemsByDateAndKeepsOneJustTicked() throws {
        var roadmap = try XCTUnwrap(demo().roadmap)
        XCTAssertEqual(TaxPage.todos(roadmap).map(\.id), ["e-tax-dec", "demo-tax-proofs", "adv-tax-mar"])
        let index = try XCTUnwrap(roadmap.events.firstIndex { $0.id == "demo-tax-proofs" })
        roadmap.events[index].status = .done
        XCTAssertEqual(TaxPage.todos(roadmap).map(\.id), ["e-tax-dec", "adv-tax-mar"])
        XCTAssertEqual(TaxPage.todos(roadmap, alsoShowing: ["demo-tax-proofs"]).map(\.id), ["e-tax-dec", "demo-tax-proofs", "adv-tax-mar"])
        XCTAssertTrue(TaxPage.todos(nil).isEmpty)
    }

    func testPapersListWhatIsOnFileAndMissingAndFlagThoseOver45Days() throws {
        let record = try XCTUnwrap(demo().taxYear)
        let papers = TaxPage.papers(record, today: "2026-12-25")
        XCTAssertEqual(papers.map(\.type), [.payslip, .employerStatement, .annualStatement, .capitalGains, .bankInterest])
        XCTAssertNil(papers[0].title, "the demo has no payslip")
        XCTAssertEqual(papers[1].coversTo, "2026-11-30")
        XCTAssertEqual(papers[1].addedOn, "2026-12-01")
        XCTAssertFalse(papers[1].isOld)
        XCTAssertTrue(papers[2].isOld, "covers to 30 Sep, 86 days before")
        XCTAssertFalse(papers[3].isOld)
    }
}
