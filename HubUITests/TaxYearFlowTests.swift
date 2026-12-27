import XCTest

/// Tax this year on the demo seed (scripts/make_demo_rich_seed.py), a fictional 2026-27 worked by hand under
/// the new regime: salary 24,00,000, whose tax of 3,12,000 payroll cuts; interest and dividends of 1,09,000,
/// so slab tax of 3,32,700; short-term gains of 30,000 at 20% and long-term gains of 2,05,000, of which
/// 80,000 is taxed at 12.5%; with 4% cess, 3,62,648. Less payroll and 10,000 of advance tax, ₹40,648 is left.
/// Another ₹10,000 of interest costs 30% and cess, ₹3,120. The seed's tax figures are not moved with the
/// launch day, so these hold on any day the test runs.
final class TaxYearFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\"\(element.label)\" lacks \(text)", file: file, line: line)
    }

    /// Types an amount over whatever the sheet's field holds.
    @MainActor private func enter(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // At its trailing edge, so the cursor lands after the last digit.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + text)
    }

    @MainActor func testTheCardThePageAndAFigureChangedByHand() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")

        let card = element(app, "finance.card.tax")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Finance should show the tax card")
        XCTAssertTrue(app.reveal(card))
        assertShows(card, "Tax this year")
        assertShows(card, "₹40,648 left to pay")
        app.bringClear(card)
        card.tap()

        let left = element(app, "tax.left")
        XCTAssertTrue(left.waitForExistence(timeout: 10), "The tax page did not open")
        assertShows(left, "Tax left to pay, 40,648 rupees")
        XCTAssertTrue(app.navigationBars["Tax 2026-27"].exists, "The title names the year")
        XCTAssertFalse(element(app, "tax.advance.offer").exists, "Nothing has changed yet")
        assertShows(element(app, "tax.line.total"), "3,62,648 rupees")
        assertShows(element(app, "tax.line.salary"), "3,12,000 rupees")
        assertShows(element(app, "tax.line.paid"), "10,000 rupees")
        XCTAssertFalse(element(app, "tax.split.totalTax").exists, "The working is closed until asked for")

        // Update, top right, is where papers are added or replaced.
        let upload = app.buttons["tax.import"]
        XCTAssertTrue(upload.isHittable)
        upload.tap()
        let close = app.buttons["tax.import.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()

        // A tax to-do is ticked in one tap, and a second tap takes it back.
        let tick = app.buttons["tax.todo.tick.demo-tax-proofs"]
        XCTAssertTrue(app.reveal(tick))
        app.bringClear(tick)
        tick.tap()
        assertShows(tick, "Not done")
        tick.tap()
        assertShows(tick, "Mark done")
        let todo = app.buttons["tax.todo.demo-tax-proofs"]
        app.bringClear(todo)
        todo.tap()
        XCTAssertTrue(element(app, "tax.todo.title").waitForExistence(timeout: 10), "The to-do opens")
        app.buttons["tax.todo.close"].tap()

        let ais = element(app, "tax.paper.annualInformationStatement")
        XCTAssertTrue(app.reveal(ais))
        assertShows(ais, "Older than 45 days")

        // The working.
        let how = app.buttons["tax.how"]
        XCTAssertTrue(app.reveal(how))
        app.bringClear(how)
        how.tap()
        let total = element(app, "tax.split.totalTax")
        XCTAssertTrue(app.reveal(total))
        assertShows(total, "3,62,648 rupees")
        assertShows(element(app, "tax.split.payroll"), "3,12,000 rupees")
        XCTAssertTrue(app.reveal(element(app, "tax.instalment.2026-12-15")))
        let certificate = element(app, "tax.row.line.hand:line-1")
        XCTAssertTrue(app.reveal(certificate))
        assertShows(certificate, "Typed by hand")
        assertShows(certificate, "15,000 rupees")

        // A figure added by hand raises what is left.
        let add = app.buttons["tax.add"]
        XCTAssertTrue(app.reveal(add))
        app.bringClear(add)
        add.tap()
        let name = app.textFields["tax.edit.label"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let save = app.buttons["tax.edit.save"]
        XCTAssertFalse(save.isEnabled, "No name or amount yet")
        name.tap()
        name.typeText("Example Post Office")
        enter("10000", into: app.textFields["tax.edit.amount"])
        save.tap()

        XCTAssertTrue(app.reveal(left))
        assertShows(left, "43,768 rupees")
        // It moves the advance tax figure, so the roadmap's reminder is offered an update, and keeps its
        // amount until Apply.
        let offer = app.buttons["tax.advance.offer"]
        XCTAssertTrue(app.reveal(offer), "The reminder update should be offered")
        assertShows(offer, "43,768 rupees")

        // Changing it back to nothing restores the figure.
        let added = element(app, "tax.row.line.hand:line-2")
        XCTAssertTrue(app.reveal(added))
        app.bringClear(added)
        added.tap()
        enter("0", into: app.textFields["tax.edit.amount"])
        app.buttons["tax.edit.save"].tap()
        XCTAssertTrue(app.reveal(left))
        assertShows(left, "40,648 rupees")

        // The offer now carries the restored figure; applying it says what happens to the alert.
        XCTAssertTrue(app.reveal(offer))
        assertShows(offer, "40,648 rupees")
        app.bringClear(offer)
        offer.tap()
        let apply = app.buttons["tax.advance.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        apply.tap()
        XCTAssertTrue(app.buttons["tax.advance.alerts"].waitForExistence(timeout: 10), "The reminder asks for an alert")
        app.buttons["tax.advance.done"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "tax.advance.offer").exists, "The reminder now matches")
    }
}
