import XCTest

/// Investments on the demo seed (scripts/make_demo_rich_seed.py): four fictional holdings, one that can be
/// sold, two locked, one not sorted, and one over 45 days old. 8,20,000 + 5,00,000 + 6,40,000 + 1,50,000 is
/// 21,10,000.
final class InvestmentsFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\"\(element.label)\" lacks \(text)", file: file, line: line)
    }

    @MainActor private func open() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")
        let row = app.buttons["finance.holdings"]
        XCTAssertTrue(app.reveal(row))
        app.bringClear(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Investments"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor func testTheTotalTheGroupsAndSortingAHolding() {
        let app = open()
        let total = element(app, "investments.total")
        assertShows(total, "21,10,000")
        assertShows(total, "can be sold any time")
        assertShows(total, "1 older than 45 days")
        XCTAssertTrue(app.buttons["investments.update"].isHittable)

        // The unsorted holding is a to-do; sorting it takes it off the list and out of Not sorted yet.
        let sort = app.buttons["investments.todo.sort"]
        assertShows(sort, "Example gold bond")
        sort.tap()
        let group = app.buttons["investments.edit.group"]
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        let locked = app.buttons["Locked or long term"]
        XCTAssertTrue(locked.waitForExistence(timeout: 10))
        locked.tap()
        app.buttons["investments.edit.save"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        XCTAssertFalse(sort.exists)
        XCTAssertTrue(app.reveal(element(app, "investments.subtotal.locked")))
        assertShows(element(app, "investments.subtotal.locked"), "12,90,000")
        XCTAssertFalse(element(app, "investments.subtotal.unsorted").exists)

        let fund = element(app, "investments.holding.demo-hold-fund")
        XCTAssertTrue(app.reveal(fund))
        assertShows(fund, "Sell 1 Apr, goes to the loan")

        // Purchases are on record in the demo, so the selling estimate is offered.
        let estimate = app.buttons["finance.taxEstimate"]
        XCTAssertTrue(app.reveal(estimate))
        app.bringClear(estimate)
        estimate.tap()
        XCTAssertTrue(app.navigationBars["Selling estimate"].waitForExistence(timeout: 10))
    }

    @MainActor func testAddingAHoldingFromUpdate() {
        let app = open()
        app.buttons["investments.update"].tap()
        let values = app.buttons["investments.menu.values"]
        XCTAssertTrue(values.waitForExistence(timeout: 10))
        values.tap()
        let add = app.buttons["investments.add"]
        for _ in 0..<4 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        let save = app.buttons["investments.edit.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "No name or value yet")
        let name = app.textFields["investments.edit.name"]
        name.tap()
        name.typeText("Example savings bond")
        let value = app.textFields["investments.edit.value"]
        value.tap()
        value.typeText("90000")
        save.tap()
        app.buttons["investments.update.done"].tap()
        assertShows(element(app, "investments.total"), "22,00,000")
    }
}
