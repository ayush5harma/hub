import XCTest
import HubCore
@testable import Hub

/// The rules behind the wide to-do list (design review, 28 Dec 2026): what the right column shows,
/// that nothing moves it on by itself, how a finished item is named, when two columns are used and
/// how many to-dos Today shows.
@MainActor final class HubTodoSplitTests: XCTestCase {
    private let interest = OverdueItem(kind: .loanInterest, sourceID: "i1", title: "Loan interest", date: "2026-12-12", amount: 100)
    private let draw = OverdueItem(kind: .draw, sourceID: "d2", title: "Loan draw 2", date: "2026-12-17")

    func testTheFirstRowIsPickedOnceAndNeverMovedOn() {
        var choice = HubTodoChoice()
        choice.open(first: interest)
        // "I paid it": the interest leaves the list and the draw is now first. A second tap must not
        // find the draw's button under it.
        choice.open(first: draw)
        let shown = choice.shown(in: [draw])
        XCTAssertEqual(shown?.item, interest)
        XCTAssertEqual(shown?.listed, false)
    }

    func testOnlyAHandPickedItemIsPushedWhenThePageNarrows() {
        var choice = HubTodoChoice()
        choice.open(first: interest)
        XCTAssertNil(choice.pushedWhenNarrowed(from: [interest, draw]), "the page chose it, not the person")
        XCTAssertEqual(choice.pushedWhenNarrowed(from: [interest, draw], typedInto: [interest.id]), interest,
                       "a day was typed on it")
        choice.pick(draw, inSplit: true)
        XCTAssertEqual(choice.pushedWhenNarrowed(from: [interest, draw]), draw)
        XCTAssertNil(choice.pushedWhenNarrowed(from: [interest]), "a finished item is not opened again")
        // A tap on the narrow list already pushes; the split only shows it selected afterwards.
        choice.pick(interest, inSplit: false)
        XCTAssertNil(choice.pushedWhenNarrowed(from: [interest, draw]))
        XCTAssertEqual(choice.shown(in: [interest, draw])?.item, interest)
    }

    func testAListedItemIsDrawnWithItsPresentFigure() {
        var choice = HubTodoChoice()
        choice.open(first: interest)
        let smaller = OverdueItem(kind: .loanInterest, sourceID: "i1", title: "Loan interest", date: "2026-12-12", amount: 40)
        XCTAssertEqual(choice.shown(in: [smaller])?.item.amount, 40)
        XCTAssertEqual(choice.shown(in: [smaller])?.listed, true)
    }

    /// A card bill and the advance tax come back under the same id with a later date: that is the next
    /// one, not the one that was paid. An estimated day moving by a few days is the same bill.
    func testTheNextBillUnderTheSameIdIsNotTheOneShown() {
        let bill = OverdueItem(kind: .cardDue, sourceID: "c", title: "Card bill", date: "2026-12-20", amount: 10)
        let next = OverdueItem(kind: .cardDue, sourceID: "c", title: "Card bill", date: "2027-01-20", amount: 30)
        let moved = OverdueItem(kind: .cardDue, sourceID: "c", title: "Card bill", date: "2026-12-23", amount: 10)
        var choice = HubTodoChoice()
        choice.open(first: bill)
        XCTAssertEqual(choice.shown(in: [next])?.listed, false)
        XCTAssertEqual(choice.shown(in: [next])?.item, bill)
        XCTAssertEqual(choice.shown(in: [moved])?.listed, true)
    }

    /// A date moved past the two months takes a line off the list without paying it.
    func testAnUnlistedLineIsDrawnWithItsRecordsDate() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("todo-split-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = PlanStore(directory: folder, policy: .blank)
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [
            RoadmapEvent(id: "a", date: "2027-06-15", title: "Premium", direction: .outflow, amount: 25),
        ])
        store.data.financeWorkspace = finance
        let old = OverdueItem(kind: .roadmap, sourceID: "a", title: "Premium", date: "2026-12-15", amount: 10)
        let now = HubTodo.current(old, store: store, today: "2026-12-28")
        XCTAssertEqual(now.date, "2027-06-15")
        XCTAssertEqual(now.amount, 25)
    }

    func testASkippedEventSaysSkippedAndADoneOneDone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("todo-split-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = PlanStore(directory: folder, policy: .blank)
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [
            RoadmapEvent(id: "a", date: "2026-12-15", title: "Premium", direction: .outflow, amount: 10),
        ])
        store.data.financeWorkspace = finance
        let item = OverdueItem(kind: .roadmap, sourceID: "a", title: "Premium", date: "2026-12-15")
        store.setRoadmapStatus("a", .skipped)
        XCTAssertEqual(HubTodo.closedTitle(item, store: store), "Skipped")
        store.setRoadmapStatus("a", .done)
        XCTAssertEqual(HubTodo.closedTitle(item, store: store), "Done")
        XCTAssertEqual(HubTodo.closedTitle(draw, store: store), "Done")
    }

    func testTwoColumnsNeedAWideRegularIPadPageAtOrdinaryTextSizes() {
        let width = HubPageColumnsLayout.minimumWidth
        XCTAssertTrue(HubIPad.twoColumns(pad: true, regular: true, accessibilitySize: false, width: width))
        XCTAssertFalse(HubIPad.twoColumns(pad: true, regular: true, accessibilitySize: false, width: width - 1))
        XCTAssertFalse(HubIPad.twoColumns(pad: false, regular: true, accessibilitySize: false, width: 956), "a large iPhone on its side")
        XCTAssertFalse(HubIPad.twoColumns(pad: true, regular: false, accessibilitySize: false, width: width))
        XCTAssertFalse(HubIPad.twoColumns(pad: true, regular: true, accessibilitySize: true, width: width))
    }

    func testTodayShowsTenRowsOnlyWithTwoColumns() {
        XCTAssertEqual(HubTodayView.rows(twoColumns: false), 5)
        XCTAssertEqual(HubTodayView.rows(twoColumns: true), 10)
    }
}
