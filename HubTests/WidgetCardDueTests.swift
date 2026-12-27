import Foundation
import XCTest
import HubCore
@testable import Hub

/// The widget's optional card-due line: added without breaking snapshots written before it existed.
final class WidgetCardDueTests: XCTestCase {
    private func section(cardDue: HubSnapshot.NextEvent?) -> HubSnapshot.Section {
        HubSnapshot.Section(headline: "₹10,000 EMI", detail: "First payment 1 Feb 2027", cardDue: cardDue)
    }

    func testCardDueRoundTripsAndOlderSnapshotsStillDecode() throws {
        let due = HubSnapshot.NextEvent(title: "Example card", date: "2026-12-02", amount: nil, direction: "outflow")
        let snapshot = HubSnapshot(home: section(cardDue: nil), finance: section(cardDue: due), health: section(cardDue: nil))
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(HubSnapshot.self, from: data)
        XCTAssertEqual(decoded.finance.cardDue?.title, "Example card")
        XCTAssertNil(decoded.finance.cardDue?.amount, "no printed amount stays no amount, never 0")

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["home", "finance", "health"] {
            var part = try XCTUnwrap(object[key] as? [String: Any])
            part.removeValue(forKey: "cardDue")
            object[key] = part
        }
        let older = try JSONDecoder().decode(HubSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(older.finance.cardDue)
    }

    /// The snapshot lives in a keychain group the widget shares, so it carries the card's nickname and
    /// date only; an estimated date is marked as one.
    func testTheCardDueLineCarriesNoAmountAndMarksAnEstimatedDate() throws {
        let printed = CardStatement(id: "s1", cardId: "printed", kind: .monthly, periodStart: "2026-10-12", periodEnd: "2026-11-11",
                                    statementDate: "2026-11-11", dueDate: "2026-12-01", totals: CardStatementTotals(totalDue: 4_400),
                                    importedAt: "", reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        let workspace = CardsWorkspace(profiles: [
            CardProfile(id: "printed", productKey: "axis-airtel", nickname: "Example card"),
            CardProfile(id: "guessed", productKey: "kiwi-neon", nickname: "Estimated card", statementDay: 20, dueOffsetDays: 15,
                        datesEstimated: true),
        ], statements: [printed])
        let dues = CardSchedule.upcoming(workspace, today: "2026-11-15").filter { $0.kind == .due }
        let fromStatement = PlanStore.cardDueEvent(try XCTUnwrap(dues.first { $0.cardId == "printed" }))
        XCTAssertEqual(fromStatement.date, "2026-12-01")
        XCTAssertNil(fromStatement.amount, "the printed total due stays out of the shared snapshot")
        XCTAssertNil(fromStatement.estimated)
        let estimated = PlanStore.cardDueEvent(try XCTUnwrap(dues.first { $0.cardId == "guessed" }))
        XCTAssertEqual(estimated.estimated, true)
        let json = String(decoding: try JSONEncoder().encode(section(cardDue: fromStatement)), as: UTF8.self)
        XCTAssertFalse(json.contains("4400"), json)
    }
}
