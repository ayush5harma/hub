import XCTest

/// The Form/List editors on the fictional rich seed: every screen that moved onto the field
/// kit (amounts led by the rupee sign, plan dates in a date picker, labels that stay on screen). Tools open
/// through their hub:// links, so the tour does not depend on where a category page puts them. Opt-in like
/// every tour; it asserts nothing, so a screen it cannot reach is simply missing from the run.
final class FormsScreenshotTour: ScreenshotTourCase {
    @MainActor private func launchRich() -> XCUIApplication {
        let app = launchApp(["-HubDemoRich", "-HubCardsEphemeral", "-HubCardsStubBridge", "-HubCardsTestStatement"])
        _ = app.hubTab("Today").waitForExistence(timeout: 60)
        return app
    }

    @MainActor private func open(_ tool: String, _ app: XCUIApplication) {
        app.open(URL(string: "hub://\(tool)")!)
        sleep(2)
    }

    @MainActor @discardableResult private func tap(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        guard element.waitForExistence(timeout: 5), HomeNavigation.reveal(element, in: app) else { return false }
        element.tap()
        sleep(1)
        return true
    }

    @MainActor private func cancelSheet(_ app: XCUIApplication) {
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists { cancel.tap(); sleep(1) }
    }

    @MainActor private func pages(_ prefix: String, _ count: Int, _ app: XCUIApplication) {
        shot(prefix + "-1", app)
        for page in 2...max(2, count) where page <= count {
            scrollDown(app)
            shot(prefix + "-\(page)", app)
        }
    }

    /// 6b Repayment planner and Balances & cards; 6c the offset calculator.
    @MainActor func testRecordFinanceForms() throws {
        let app = launchRich()
        open("repayment", app)
        pages("6b-repayment", 4, app)
        open("balances", app)
        shot("6b-balances-1", app)
        if tap(app.staticTexts["Example Rewards card"].firstMatch, app) { shot("6b-balances-2-card", app) }

        open("offset", app)
        shot("6c-offset", app)
    }

    /// 6f Tax lots, Evidence, Connections and Hub connection.
    @MainActor func testRecordToolForms() throws {
        let app = launchRich()
        open("tax", app)
        pages("6f-tax", 2, app)
        open("tax", app)
        if tap(app.buttons["money.addTaxLot"], app) {
            _ = app.navigationBars["Tax lot"].waitForExistence(timeout: 5)
            settle(app.navigationBars["Tax lot"])
            shot("6f-tax-lot", app)
            cancelSheet(app)
        }
        open("evidence", app)
        pages("6f-evidence", 3, app)
        open("connections", app)
        pages("6f-connections", 2, app)
        open("hubConnection", app)
        shot("6f-hub-connection", app)
    }

    /// 6g The statement import's review rows (stub bridge, fixture password) and the Health editors.
    @MainActor func testRecordImportAndHealthForms() throws {
        let app = launchRich()
        open("cardImport", app)
        shot("6g-import-1", app)
        if tap(app.buttons["cards.import.fixture"], app) {
            let password = app.secureTextFields["cards.import.password"]
            if password.waitForExistence(timeout: 10) {
                password.tap()
                password.typeText("fixture")
                tap(app.buttons["cards.import.unlock"], app)
                if tap(app.buttons["cards.import.send"], app) {
                    if app.buttons["cards.import.confirmSend"].waitForExistence(timeout: 3) { app.buttons["cards.import.confirmSend"].tap() }
                    sleep(4)
                    pages("6g-import-review", 4, app)
                }
            }
        }
        // Checkpoints, where Sprint start is: hub://milestones opens that category page itself.
        open("milestones", app)
        if tap(app.buttons["health.restart"], app) { shot("6g-health-sprint-start", app); cancelSheet(app) }
    }
}
