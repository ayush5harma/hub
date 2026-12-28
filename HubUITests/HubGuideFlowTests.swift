import XCTest

/// "How to use Hub" from each entry point, a page's own help, and the one-time What's new sheet.
final class HubGuideFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "guide-" + UUID().uuidString.prefix(8)] + extra
        app.launch()
        return app
    }

    @MainActor private func waitForToday(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 20))
    }

    @MainActor func testWhatsNewContinues() {
        let app = launch(["-HubShowWhatsNew"])
        let proceed = app.buttons["whatsNew.continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 20), "What's new did not show")
        let heading = app.staticTexts["whatsNew.sheet"].label
        XCTAssertTrue(heading.hasPrefix("What's New in Hub "), heading)
        XCTAssertNotEqual(heading, "What's New in Hub 3.2", "the heading names the version that ships the list (HubGuideTests pins which)")
        proceed.tap()
        XCTAssertTrue(proceed.waitForNonExistence(timeout: 10))
        waitForToday(app)
    }

    @MainActor func testWhatsNewOpensTheGuide() {
        let app = launch(["-HubShowWhatsNew"])
        let open = app.buttons["whatsNew.openGuide"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        XCTAssertTrue(app.navigationBars["How to use Hub"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["whatsNew.continue"].exists)
    }

    @MainActor func testGuideFromSearchOpensAChapterAndItsPage() {
        let app = launch()
        waitForToday(app)
        app.openTab("Search")
        let row = app.buttons["search.guide"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reveal(row))
        row.tap()
        XCTAssertTrue(app.navigationBars["How to use Hub"].waitForExistence(timeout: 10))
        let finance = app.buttons["guide.chapter.finance"]
        XCTAssertTrue(app.reveal(finance))
        finance.tap()
        XCTAssertTrue(app.navigationBars["Finance"].waitForExistence(timeout: 10))
        let loan = app.buttons["guide.open.category-home-loan"]
        XCTAssertTrue(app.reveal(loan), "the Home loan topic has no Open link")
        loan.tap()
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10))
    }

    @MainActor func testGuideAndWhatsNewFromSettings() {
        let app = launch()
        waitForToday(app)
        app.buttons["hub.avatar"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let guide = app.buttons["settings.guide"]
        XCTAssertTrue(app.reveal(guide))
        guide.tap()
        XCTAssertTrue(app.navigationBars["How to use Hub"].waitForExistence(timeout: 10))
        let whatsNew = app.buttons["guide.whatsNew"]
        XCTAssertTrue(app.reveal(whatsNew))
        whatsNew.tap()
        let named = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH %@", "What's new in ")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 10))
        XCTAssertNotEqual(named.identifier, "What's new in 3.2", "the page is named after the version that ships the list")
    }

    @MainActor func testSearchFindsAGuideTopic() {
        let app = launch()
        waitForToday(app)
        app.openTab("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("payslip")
        let topic = app.buttons["search.result.topic.add-a-paper"]
        XCTAssertTrue(topic.waitForExistence(timeout: 10), "search did not list the Add a paper topic")
        topic.tap()
        XCTAssertTrue(app.navigationBars["Getting around"].waitForExistence(timeout: 10))
    }

    @MainActor func testAPageShowsHowToUseIt() {
        let app = launch()
        waitForToday(app)
        app.openArea("Health")
        let help = app.buttons["page.howTo"]
        XCTAssertTrue(app.reveal(help, attempts: 16), "the Health overview has no How to use this page")
        XCTAssertEqual(help.label, "How to use this page")
    }
}
