import XCTest

/// Today on the fictional rich sample: the overdue count is the one the full list shows, a row opens
/// its page whose button does the act, and the page holds up at the largest text size and in the dark.
final class TodayFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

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
