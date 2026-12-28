import XCTest

/// Today on the fictional rich sample: the overdue count is the one the full list shows, a row opens
/// its page whose button does the act, and the page holds up at the largest text size and in the dark.
final class TodayFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// A test that turned the device leaves it upright for the next.
    override func tearDown() {
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        super.tearDown()
    }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", "today-" + UUID().uuidString.prefix(8),
                                "-HubCardsStubBridge"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 40))
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    /// Rows of a list whose date line says they are late; the circles share the rows' prefix.
    @MainActor private func late(_ prefix: String, in app: XCUIApplication) -> Int {
        let rows = NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier ENDSWITH '.tick' AND label CONTAINS ' late'",
                               prefix)
        return app.buttons.matching(rows).count
    }

    @MainActor func testTheOverdueCountIsTheOneTheFullListShows() {
        let app = launch()
        let headline = app.staticTexts["today.headline"].label
        let count = Int(headline.prefix { $0.isNumber }) ?? 0
        XCTAssertTrue(count > 0 && headline.contains("overdue"), headline)
        shot("today")
        let all = app.buttons["today.seeAll"]
        XCTAssertTrue(app.reveal(all))
        all.tap()
        XCTAssertTrue(app.navigationBars["To do"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["todoList.roadmap:e-premium"].waitForExistence(timeout: 10))
        XCTAssertEqual(late("todoList.", in: app), count, headline)
        shot("today-all")
    }

    @MainActor func testARowOpensItsPageAndTheButtonDoesTheAct() {
        let app = launch()
        let row = app.buttons["today.todo.roadmap:e-premium"]
        XCTAssertTrue(app.reveal(row))
        app.bringClear(row)
        row.tap()
        XCTAssertTrue(app.staticTexts["todo.detail.title"].waitForExistence(timeout: 10))
        shot("todo-detail")
        let act = app.buttons["todo.detail.act"]
        XCTAssertTrue(app.reveal(act))
        app.bringClear(act)
        act.tap()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 10))
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "the to-do stays after it is done")
    }

    /// The full list's rows, without their circles.
    @MainActor private func listRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'todoList.' AND NOT identifier ENDSWITH '.tick' AND NOT identifier ENDSWITH '.undo'"))
    }

    @MainActor private func openList(_ app: XCUIApplication) {
        let all = app.buttons["today.seeAll"]
        XCTAssertTrue(app.reveal(all))
        app.bringClear(all)
        all.tap()
        XCTAssertTrue(listRows(app).firstMatch.waitForExistence(timeout: 10))
    }

    /// On a wide iPad the button is still on screen after the act, so a second tap has somewhere to
    /// land; it must not record the next item. On a narrow page the first tap leaves it.
    @MainActor func testPayingTwiceRecordsOnePayment() {
        let app = launch()
        if XCUIApplication.isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        openList(app)
        let interest = listRows(app).matching(NSPredicate(format: "label BEGINSWITH 'Loan interest'")).firstMatch
        XCTAssertTrue(app.reveal(interest))
        let before = listRows(app).count
        interest.tap()
        let act = app.buttons["todo.detail.act"]
        XCTAssertTrue(act.waitForExistence(timeout: 10))
        XCTAssertEqual(act.label, "I paid it")
        let spot = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: act.frame.midX, dy: act.frame.midY))
        act.doubleTap()
        if XCUIApplication.isPad {
            // A later tap where the button was: nothing else may have moved under it.
            sleep(2)
            XCTAssertTrue(app.staticTexts["todo.detail.closed"].exists, "the column is not the closed item")
            spot.tap()
        }
        XCTAssertTrue(interest.waitForNonExistence(timeout: 10), "the interest is still listed")
        XCTAssertEqual(listRows(app).count, before - 1, "one payment, so one row fewer")
    }

    /// Wide iPad pages only: a page under the two-column width pushes, as the iPhone does.
    @MainActor private func openSplit(_ app: XCUIApplication, _ orientation: UIDeviceOrientation) throws {
        try XCTSkipUnless(XCUIApplication.isPad, "the list and its detail sit side by side on iPad only")
        XCUIDevice.shared.orientation = orientation
        openList(app)
        XCTAssertTrue(app.staticTexts["todo.detail.title"].waitForExistence(timeout: 10), "no second column")
    }

    @MainActor func testTheFirstRowIsSelectedAndStaysAfterItsAct() throws {
        try XCTSkipUnless(XCUIApplication.isPad)
        let app = launch()
        try openSplit(app, .landscapeLeft)
        let first = listRows(app).firstMatch
        let title = app.staticTexts["todo.detail.title"]
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(first.label.hasPrefix(title.label), "\(first.label) is not \(title.label)")
        let name = title.label
        app.buttons["todo.detail.act"].tap()
        XCTAssertTrue(app.staticTexts["todo.detail.closed"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["todo.detail.closed"].label, "Done")
        XCTAssertEqual(title.label, name, "the column moved on by itself")
        XCTAssertFalse(app.buttons["todo.detail.act"].exists)
    }

    @MainActor func testASkippedLineSaysSkipped() throws {
        try XCTSkipUnless(XCUIApplication.isPad)
        let app = launch()
        try openSplit(app, .landscapeLeft)
        let row = app.buttons["todoList.roadmap:e-premium"]
        XCTAssertTrue(app.reveal(row))
        row.tap()
        XCTAssertTrue(row.isSelected)
        let skip = app.buttons["todo.detail.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        let closed = app.staticTexts["todo.detail.closed"]
        XCTAssertTrue(closed.waitForExistence(timeout: 10))
        XCTAssertEqual(closed.label, "Skipped")
    }

    /// Recording the act on the page the column opened takes the item off the list; the page has
    /// to stay where the person is.
    @MainActor func testTheActsPageStaysUpOnceTheItemIsRecorded() throws {
        try XCTSkipUnless(XCUIApplication.isPad)
        let app = launch()
        try openSplit(app, .landscapeLeft)
        let bill = listRows(app).matching(NSPredicate(
            format: "identifier BEGINSWITH 'todoList.cardDue:' AND NOT identifier CONTAINS 'typed-'")).firstMatch
        XCTAssertTrue(app.reveal(bill))
        app.bringClear(bill)
        bill.tap()
        let act = app.buttons["todo.detail.act"]
        XCTAssertTrue(act.waitForExistence(timeout: 10))
        XCTAssertEqual(act.label, "Record it as paid")
        act.tap()
        let paid = app.buttons["finance.cardDue.markPaid"]
        XCTAssertTrue(app.reveal(paid))
        paid.tap()
        let amount = app.textFields["cards.pay.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        if (amount.value as? String ?? "").allSatisfy({ !$0.isNumber }) {
            amount.tap()
            amount.typeText("3293")
        }
        app.buttons["cards.pay.save"].tap()
        let payment = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cards.payment.'")).firstMatch
        XCTAssertTrue(app.reveal(payment), "the card's page was taken down")
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["todo.detail.closed"].waitForExistence(timeout: 10))
    }

    /// Turning an 11-inch iPad upright leaves one column: a chosen item is pushed, one the page
    /// chose is not, and turning back keeps it. A 13-inch is two columns either way.
    @MainActor func testTurningTheDeviceKeepsAChosenItem() throws {
        try XCTSkipUnless(XCUIApplication.isPad)
        let app = launch()
        try openSplit(app, .landscapeLeft)
        let title = app.staticTexts["todo.detail.title"]

        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        try XCTSkipIf(app.windows.firstMatch.frame.width >= 864 + 16, "this iPad is wide upright too")
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "a row nobody chose was pushed")

        XCUIDevice.shared.orientation = .landscapeLeft
        let row = app.buttons["todoList.roadmap:e-premium"]
        XCTAssertTrue(app.reveal(row))
        row.tap()
        XCTAssertEqual(title.label, "Example insurance premium")

        // Leaving the app and coming back changes nothing.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Example insurance premium")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["todoList.roadmap:e-premium"].waitForNonExistence(timeout: 10), "not pushed")
        XCTAssertEqual(title.label, "Example insurance premium")

        // Turned while the pushed page covers the list: it stays until the person goes back.
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        XCTAssertFalse(app.buttons["todoList.roadmap:e-premium"].isHittable, "the list changed under the page")
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(title.label, "Example insurance premium")
    }

    @MainActor func testTickingOnTodayAndUndoing() {
        let app = launch()
        let row = app.buttons["today.todo.roadmap:e-premium"]
        let tick = app.buttons["today.todo.roadmap:e-premium.tick"]
        XCTAssertTrue(app.reveal(tick))
        app.bringClear(tick)
        tick.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "the ticked row stays")
        let undo = app.buttons["today.todo.undo"]
        XCTAssertTrue(app.reveal(undo))
        app.bringClear(undo)
        shot("today-ticked")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "undo does not bring the row back")
    }

    /// One balance: changed on Finance's own figure, read by Today.
    @MainActor func testTheBalanceChangedOnFinanceIsTheOneTodayShows() {
        let app = launch()
        app.openTab("Finance")
        let figure = app.buttons["finance.card.bankCash"]
        XCTAssertTrue(figure.waitForExistence(timeout: 15))
        app.bringClear(figure)
        figure.tap()
        let amount = app.textFields["balance.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "650000")
        shot("balance-edit")
        app.buttons["balance.save"].tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 10))
        XCTAssertTrue(figure.label.contains("6,50,000"), figure.label)
        app.openTab("Today")
        let tile = app.buttons["today.area.finance"]
        XCTAssertTrue(app.reveal(tile))
        XCTAssertTrue(tile.label.contains("6,50,000"), tile.label)
    }

    @MainActor func testTodayInTheDarkAndAtTheLargestTextSize() {
        // The dark pass sets the whole phone dark, as the person would.
        for (name, extra) in [("dark", []),
                              ("largest", ["-UIPreferredContentSizeCategoryName",
                                           "UICTContentSizeCategoryAccessibilityXXXL"])] {
            if name == "dark" { XCUIDevice.shared.appearance = .dark }
            defer { XCUIDevice.shared.appearance = .light }
            let app = launch(extra)
            shot("\(name)-today-1")
            app.swipeUp()
            shot("\(name)-today-2")
            app.swipeUp()
            shot("\(name)-today-3")
            app.swipeUp()
            shot("\(name)-today-4")
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
            let all = app.buttons["today.seeAll"]
            XCTAssertTrue(app.reveal(all))
            app.bringClear(all)
            all.tap()
            XCTAssertTrue(app.navigationBars["To do"].waitForExistence(timeout: 10))
            shot("\(name)-all")
            let row = app.buttons["todoList.roadmap:e-premium"]
            XCTAssertTrue(app.reveal(row))
            app.bringClear(row)
            row.tap()
            XCTAssertTrue(app.staticTexts["todo.detail.title"].waitForExistence(timeout: 10))
            shot("\(name)-detail")
            app.terminate()
        }
    }
}
