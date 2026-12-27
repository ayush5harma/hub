import Foundation
import XCTest
import HubCore
@testable import Hub

/// What the Cards screens say about Core's facts that need words: why a cycle cannot be checked yet,
/// and dates inside Core's reasons. Example cards and the synthetic statement only.
@MainActor final class CardsDisplayTests: XCTestCase {
    /// A date in another year than today's carries its year, so "today" is pinned to the fixtures' year
    /// or the expected wording would change on 1 January.
    override func invokeTest() {
        HubFormat.$todayOverride.withValue("2026-11-15") { super.invokeTest() }
    }

    private func importedFixture() throws -> (CardsWorkspace, CardRulesCatalog) {
        let workspace = CardsWorkspace().seeded(with: try CardsSeed.bundledExample())
        let result = try CardImporter.importStatement(StatementFixture.extraction, into: workspace, cardId: "axis-airtel",
                                                      importedAt: "2026-11-15T09:00:00Z", model: "sonnet")
        return (result.workspace, try CardRulesCatalog.bundled())
    }

    private func summary(today: String) throws -> CardSummary {
        let (workspace, catalog) = try importedFixture()
        let profile = try XCTUnwrap(workspace.profile(id: "axis-airtel"))
        return CardSummary(profile: profile, workspace: workspace, catalog: catalog, today: today)
    }

    func testAnEndedCycleInsideItsCreditLagSaysWhenItCanBeChecked() throws {
        let summary = try summary(today: "2026-11-15")
        XCTAssertNil(summary.lastChecked)
        let waiting = try XCTUnwrap(summary.waiting, "the cycle to 11 Nov has ended but cannot be checked")
        XCTAssertEqual(waiting.cycle.end, "2026-11-11")
        XCTAssertEqual(summary.uncheckableText(waiting), "cycle to 11 Nov: rewards for this cycle can post until 12 Dec 2026")
    }

    func testAnEndedCycleWithNoLaterStatementSaysSo() throws {
        let summary = try summary(today: "2027-01-20")
        let waiting = try XCTUnwrap(summary.waiting)
        XCTAssertEqual(summary.uncheckableText(waiting),
                       "cycle to 11 Nov: no statement imported yet that is late enough to carry this cycle's credit")
    }

    func testAStatementInCreditHasNothingToPayInTheHeadline() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = CardsStore(directory: url, seed: (try CardsSeed.bundledExample(), false))
        let result = try CardImporter.importStatement(StatementFixture.creditBalanceExtraction, into: store.workspace, cardId: "axis-airtel",
                                                      importedAt: "2026-11-15T09:00:00Z", model: "sonnet")
        try store.replace(with: result.workspace)
        let headline = CardsOverview(store: store, today: "2026-11-15").headline
        XCTAssertEqual(headline, "Airtel Axis is ₹1,101 in credit: nothing to pay by Wed, 2 Dec")
    }

    func testTheCardPageLeadsWithTheBillPastItsDateThenTheNextOne() throws {
        let ahead = try summary(today: "2026-11-30")
        XCTAssertEqual(ahead.payment?.date, "2026-12-02")
        XCTAssertEqual(CardText.dueTiming("2026-12-02", today: "2026-11-30"), "In 2 days")
        XCTAssertEqual(CardText.dueTiming("2026-12-02", today: "2026-12-02"), "Today")
        let past = try summary(today: "2026-12-05")
        XCTAssertEqual(past.payment?.date, "2026-12-02", "the imported bill, not the next cycle's estimate")
        XCTAssertEqual(past.payment?.amountINR, ahead.payment?.amountINR)
        XCTAssertEqual(CardText.dueTiming("2026-12-02", today: "2026-12-05"), "Overdue if not paid · 3 days ago")
    }

    func testCardsAreListedByWhatIsDueSoonestAndOnesWithNoDateLast() {
        func summary(_ id: String, statementDay: Int?, offset: Int?) -> CardSummary {
            let profile = CardProfile(id: id, productKey: "none", nickname: id, statementDay: statementDay, dueOffsetDays: offset)
            return CardSummary(profile: profile, workspace: CardsWorkspace(), catalog: CardRulesCatalog(), today: "2026-11-15")
        }
        let cards = [summary("no-date", statementDay: nil, offset: nil), summary("december", statementDay: 25, offset: 20),
                     summary("november", statementDay: 1, offset: 20), summary("no-date-either", statementDay: nil, offset: nil)]
        XCTAssertEqual(CardsOverview.byPaymentDate(cards).map(\.id), ["november", "december", "no-date", "no-date-either"])
    }

    func testRoutesReadAfterVia() {
        XCTAssertEqual(CardText.route(.airtelThanks), "via Airtel Thanks")
        XCTAssertEqual(CardText.route(.cardDirect), "via the card directly")
        XCTAssertEqual(CardText.route(nil), "Route not stated")
        XCTAssertFalse(CardText.choosablePaidVia.contains(.unknown), "only a newer hub's value decodes to unknown")
    }

    func testTheRulesSummarySaysWhichRulesStackOnBase() throws {
        let axis = try XCTUnwrap(try CardRulesCatalog.bundled().ruleSet(for: "axis-airtel"))
        let partner = try XCTUnwrap(axis.rule(id: "partner-zomato-blinkit"))
        XCTAssertTrue(CardRulesSummary.line(partner).hasSuffix(": 10% back, on top of base"), CardRulesSummary.line(partner))
        let district = try XCTUnwrap(axis.rule(id: "partner-district"))
        XCTAssertFalse(CardRulesSummary.line(district).contains("on top of base"), "District value back replaces base")
    }

    func testReasonsShowDatesAsTheScreensDo() {
        XCTAssertEqual(CardText.reason("rewards can post until 2026-12-12"), "rewards can post until 12 Dec 2026")
        XCTAssertEqual(CardText.reason("from 2026-01-02 to 2026-02-01"), "from 2 Jan 2026 to 1 Feb 2026")
        XCTAssertEqual(CardText.reason("a reward rate on this card is not known"), "a reward rate on this card is not known")
    }
}
