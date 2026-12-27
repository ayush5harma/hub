import XCTest
import HubCore
@testable import Hub

/// Which card dates become reminders and which Hub reminders are closed. The EventKit write itself
/// needs the system permission and goes through Preview then Apply by hand, like the roadmap's.
final class CardRemindersTests: XCTestCase {
    func testExampleCardsGiveMarkedRemindersForCreditCardsOnly() throws {
        let workspace = CardsWorkspace().seeded(with: try CardsSeed.bundledExample())
        let reminders = CardSchedule.reminders(workspace, today: "2026-11-15")
        XCTAssertFalse(reminders.isEmpty)
        XCTAssertFalse(reminders.contains { $0.item.cardId == "sbi-debit" }, "debit cards have no statement or due date")
        for reminder in reminders {
            let marker = try XCTUnwrap(CardSchedule.parseMarker(reminder.marker))
            XCTAssertEqual(reminder.marker.absoluteString, "hub://finance/cards/\(marker.cardId)/\(marker.kind.rawValue)/\(marker.date)")
            XCTAssertGreaterThanOrEqual(marker.date, "2026-11-15")
            XCTAssertEqual(reminder.time, "09:00")
        }
        XCTAssertEqual(reminders.map(\.date), reminders.map(\.date).sorted(), "soonest first")
    }

    func testOnlyFutureHubCardMarkersThatAreNoLongerWantedAreClosed() {
        let wanted = CardSchedule.marker(cardId: "axis-airtel", kind: .due, date: "2026-12-02")
        let moved = CardSchedule.marker(cardId: "axis-airtel", kind: .due, date: "2026-12-01")
        let past = CardSchedule.marker(cardId: "axis-airtel", kind: .statement, date: "2026-11-12")
        let roadmap = URL(string: "hub://finance/roadmap/e-premium")!
        let other = URL(string: "https://example.com/not-hub")!
        let closed = CardReminderPlanner.superseded(open: [wanted, moved, past, roadmap, other], wanted: [wanted], today: "2026-11-15")
        XCTAssertEqual(closed, [moved], "past dates, roadmap reminders and foreign URLs are never touched")
    }
}
