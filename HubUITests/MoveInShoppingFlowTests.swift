import XCTest

/// Move-in shopping on the fictional example plan: one list of what is to buy, a tick that marks an
/// item bought, an item takes a choice and Mark as Bought, the hub-less refresh offers the prompt to copy, and the stub hub's
/// answer is applied only once a change is approved.
final class MoveInShoppingFlowTests: XCTestCase {
    @MainActor private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "movein-" + UUID().uuidString.prefix(8)] + arguments
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app), "Move-in shopping did not open")
        return app
    }

    @MainActor func testOneListTicksAnItemBoughtAndItsPageUndoesIt() {
        let app = launch()
        let tick = app.buttons["home.moveIn.bought.mi-sofa"]
        XCTAssertTrue(HomeNavigation.reveal(tick, in: app))
        tick.tap()
        XCTAssertTrue(tick.waitForNonExistence(timeout: 5), "A bought item leaves To buy")
        let row = app.buttons["home.moveIn.item.mi-sofa"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("Bought"), row.label)
        row.tap()
        let undo = app.buttons["home.moveIn.status.shortlisted"]
        XCTAssertTrue(HomeNavigation.reveal(undo, in: app))
        undo.tap()
        XCTAssertTrue(undo.isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(HomeNavigation.reveal(tick, in: app), "Back in To buy once its status says so")
    }

    @MainActor func testListChoiceAndMarkBought() {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["home.moveIn.summary"].waitForExistence(timeout: 10))
        XCTAssertTrue(HomeNavigation.reveal(app.staticTexts["To buy"].firstMatch, in: app), "Missing the To buy list")
        for (id, category) in [("mi-geyser-bath", "Geyser"), ("mi-chimney", "Chimney"), ("mi-sofa", "Sofa"), ("mi-dining", "Dining table")] {
            let item = app.buttons["home.moveIn.item.\(id)"]
            XCTAssertTrue(HomeNavigation.reveal(item, in: app), "Missing \(id)")
            XCTAssertTrue(item.label.contains(category), item.label)
        }

        let row = app.buttons["home.moveIn.item.mi-sofa"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("To research"), row.label)
        row.tap()
        XCTAssertTrue(app.navigationBars["Three-seat sofa"].waitForExistence(timeout: 10))

        let choose = app.buttons["home.moveIn.option.mi-sofa-a.choose"]
        XCTAssertTrue(HomeNavigation.reveal(choose, in: app))
        choose.tap()
        XCTAssertTrue(app.buttons["Clear choice of Sample Comfort 3-seater"].waitForExistence(timeout: 5),
                      "Choosing should flip the button to Clear Choice")

        let bought = app.buttons["home.moveIn.markBought"]
        XCTAssertTrue(HomeNavigation.reveal(bought, in: app))
        bought.tap()
        XCTAssertTrue(bought.waitForNonExistence(timeout: 5), "Mark as Bought should go once the item is bought")
        XCTAssertTrue(app.buttons["home.moveIn.status.bought"].isSelected)

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("Bought"), row.label)
        XCTAssertTrue(row.label.contains("Chosen ₹38,500"), row.label)
    }

    @MainActor func testRefreshWithoutAHubOffersThePrompt() {
        let app = launch()
        let refresh = app.buttons["home.moveIn.refresh"]
        XCTAssertTrue(HomeNavigation.reveal(refresh, in: app))
        refresh.tap()
        XCTAssertTrue(app.staticTexts["home.moveIn.notConfigured"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["home.moveIn.prompt"].exists)
        XCTAssertTrue(app.staticTexts["home.moveIn.prompt"].label.contains("Geyser:"))
        let copy = app.buttons["home.moveIn.copyPrompt"]
        XCTAssertTrue(HomeNavigation.reveal(copy, in: app))
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 5))
    }

    @MainActor func testStubHubChangeAppliesOnlyOnceApproved() {
        let app = launch(["-HubCardsStubBridge"])
        let refresh = app.buttons["home.moveIn.refresh"]
        XCTAssertTrue(HomeNavigation.reveal(refresh, in: app))
        refresh.tap()
        let start = app.buttons["home.moveIn.refresh.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let change = app.switches["home.moveIn.change.mi-geyser-bath/mi-geyser-bath-a/price"]
        XCTAssertTrue(change.waitForExistence(timeout: 15), "The stub's price change should be listed")
        let apply = app.buttons["home.moveIn.refresh.apply"]
        XCTAssertTrue(HomeNavigation.reveal(apply, in: app))
        XCTAssertFalse(apply.isEnabled, "Nothing is approved yet")
        XCTAssertTrue(HomeNavigation.reveal(change, in: app))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(HomeNavigation.reveal(apply, in: app))
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons["home.moveIn.item.mi-geyser-bath"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("Chosen ₹10,990"), row.label)
    }
}

/// Opt-in screenshots of Move-in shopping on the fictional rich seed: the page top, the scroll
/// through its categories, an item and the refresh page. Run with TEST_RUNNER_HUB_SCREENSHOT_DIR.
final class MoveInShoppingTour: ScreenshotTourCase {
    @MainActor func testRecordMoveIn() throws {
        let app = launchApp(["-HubDemoRich"])
        let style = ProcessInfo.processInfo.environment["HUB_TOUR_STYLE"] ?? "light"
        guard HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app) else { return }
        sleep(1)
        shot("movein-\(style)-01-top", app)
        for scroll in 2...6 {
            scrollDown(app, by: 0.75); sleep(1)
            shot("movein-\(style)-0\(scroll)-scrolled", app)
        }
        let row = app.buttons["home.moveIn.item.mi-geyser-bath"]
        guard HomeNavigation.reveal(row, in: app) else { return }
        row.tap()
        sleep(1)
        shot("movein-\(style)-10-item", app)
        scrollDown(app, by: 0.75); sleep(1)
        shot("movein-\(style)-11-item-options", app)
        app.navigationBars.buttons.firstMatch.tap()
        let refresh = app.buttons["home.moveIn.refresh"]
        guard HomeNavigation.reveal(refresh, in: app) else { return }
        refresh.tap()
        sleep(1)
        shot("movein-\(style)-20-refresh", app)
        scrollDown(app, by: 0.75); sleep(1)
        shot("movein-\(style)-21-refresh-prompt", app)
    }
}
