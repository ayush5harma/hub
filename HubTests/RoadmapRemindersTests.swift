import XCTest
import HubCore
@testable import Hub

/// Which roadmap events become reminders, and when their alarm fires. The EventKit write itself
/// needs the system permission and is exercised through the Preview then Apply flow by hand.
final class RoadmapRemindersTests: XCTestCase {
    func testOnlyOpenFutureEventsThatAskForAlertsProduceReminders() {
        let roadmap = FinanceRoadmap(asOf: "2026-11-01", events: [
            RoadmapEvent(id: "emi", date: "2026-11-10", time: "09:30", title: "EMI", kind: .emi, direction: .outflow, amount: 79_401, remind: true),
            RoadmapEvent(id: "tax", date: "2026-12-15", title: "Advance tax", kind: .tax, direction: .outflow, status: .toConfirm, remind: true),
            RoadmapEvent(id: "quiet", date: "2026-11-20", title: "No alert", direction: .outflow),
            RoadmapEvent(id: "done", date: "2026-11-12", title: "Done", direction: .outflow, status: .done, remind: true),
            RoadmapEvent(id: "gone", date: "2026-11-13", title: "Skipped", direction: .outflow, status: .skipped, remind: true),
            RoadmapEvent(id: "past", date: "2026-11-02", title: "Past", direction: .outflow, remind: true)
        ])
        let items = RoadmapEngine.reminders(roadmap, today: "2026-11-06")
        XCTAssertEqual(items.map(\.eventID), ["emi", "tax"])
        let calendar = HealthEngine.calendar
        let emi = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: items[0].due)
        XCTAssertEqual([emi.year, emi.month, emi.day, emi.hour, emi.minute], [2026, 11, 10, 9, 30])
        let tax = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: items[1].due)
        XCTAssertEqual([tax.year, tax.month, tax.day, tax.hour, tax.minute], [2026, 12, 15, 9, 0], "no time means 09:00 India time")
    }

    @MainActor func testTheBundledExampleHasUpcomingAlertsAndAnOverdueItem() throws {
        let roadmap = try XCTUnwrap(PlanStore.bundledPlan().financeWorkspace?.roadmap)
        XCTAssertFalse(RoadmapEngine.reminders(roadmap, today: "2026-11-06").isEmpty)
        XCTAssertFalse(RoadmapEngine.overdue(roadmap, today: "2026-11-06").isEmpty)
    }

    @MainActor func testDisplayFormattingKeepsUnknownUnknown() {
        let roadmap = FinanceRoadmap(asOf: "2026-11-01", events: [
            RoadmapEvent(id: "a", date: "2026-11-10", title: "Bill", direction: .outflow, amount: 100)])
        let overview = RoadmapOverview(roadmap: roadmap, today: "2026-11-06")
        XCTAssertEqual(overview.troughValue, "Unknown", "no opening balance means no figure, not zero")
        XCTAssertEqual(overview.headline, "Bill ₹100 · \(HubFormat.weekdayDate("2026-11-10"))")
        XCTAssertEqual(HubFormat.monthYear("2026-12"), "Dec 2026")
    }

    @MainActor func testLowPointTileShowsItsDateFloorAndUnknownCaveat() {
        let roadmap = FinanceRoadmap(asOf: "2026-11-01",
            openingBalance: RoadmapBalance(amount: 400_000, asOf: "2026-11-01", source: "Test"), reserveFloor: 300_000,
            events: [
                RoadmapEvent(id: "tax", date: "2026-11-05", title: "Tax", kind: .tax, direction: .outflow),
                RoadmapEvent(id: "rent", date: "2026-11-20", title: "Rent", direction: .outflow, amount: 150_000),
                RoadmapEvent(id: "pay", date: "2026-11-28", title: "Pay", kind: .salary, direction: .inflow, amount: 400_000)])
        let overview = RoadmapOverview(roadmap: roadmap, today: "2026-11-06")
        XCTAssertEqual(overview.troughValue, "₹2.5 L")
        XCTAssertEqual(overview.troughDetail, "lowest point · \(HubFormat.shortDate("2026-11-20")) · below the ₹3 L floor · 1 amount unknown")
        XCTAssertTrue(overview.provenance.joined(separator: " ").contains("on or before that day"))
    }
}
