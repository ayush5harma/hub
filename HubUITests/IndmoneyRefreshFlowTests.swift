import XCTest

/// Refresh from INDmoney with the debug stub (-HubIndmoneyStub: invented figures, no sign-in page, no network):
/// the menu entry, the three steps, the "access removed" line, and the figures arriving in Update with AI's box,
/// where nothing is sent until Send.
final class IndmoneyRefreshFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor func testTheFiguresReachTheUpdatePreviewAndAccessIsRemoved() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubIndmoneyStub"]
        app.launch()
        app.openArea("Finance")
        let row = app.buttons["finance.holdings"]
        XCTAssertTrue(app.reveal(row)); app.bringClear(row); row.tap()
        XCTAssertTrue(app.navigationBars["Investments"].waitForExistence(timeout: 10))

        app.buttons["investments.update"].tap()
        let entry = app.buttons["investments.menu.indmoney"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5)); entry.tap()
        let start = app.buttons["indmoney.continue"]
        XCTAssertTrue(start.waitForExistence(timeout: 10)); start.tap()

        let access = element(app, "indmoney.access")
        XCTAssertTrue(access.waitForExistence(timeout: 30), "the run did not finish")
        XCTAssertTrue(access.label.localizedCaseInsensitiveContains("removed"), access.label)
        XCTAssertFalse(element(app, "indmoney.error").exists)
        XCTAssertTrue(element(app, "indmoney.total.MF").exists)
        if let dir = ProcessInfo.processInfo.environment["HUB_SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("indmoney-result.png"))
        }

        app.buttons["indmoney.use"].tap()
        let box = element(app, "updateAI.text")
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the update preview did not open")
        XCTAssertTrue((box.value as? String ?? "").contains("Example Flexi Cap Fund"), "the figures are not in the box")
        XCTAssertTrue(app.buttons["updateAI.send"].isEnabled)
        XCTAssertFalse(element(app, "updateAI.answer").exists, "nothing is sent before Send")
        if let dir = ProcessInfo.processInfo.environment["HUB_SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("indmoney-in-update.png"))
        }
    }
}
