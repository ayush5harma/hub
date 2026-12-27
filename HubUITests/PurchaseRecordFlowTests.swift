import XCTest

/// Purchase record on the fictional rich seed: reached from Ownership, from search and from a link
/// saved for one of the removed purchase screens.
final class PurchaseRecordFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubPlanEphemeral", "record-" + UUID().uuidString.prefix(8)]
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor func testOwnershipOpensTheRecordWithPriceAndPayments() {
        let app = launch()
        XCTAssertTrue(HomeNavigation.openPurchaseRecord(in: app))
        let price = element("record.price", in: app)
        XCTAssertTrue(price.waitForExistence(timeout: 10))
        XCTAssertTrue(price.label.contains("₹") && price.label.contains("Registered"), price.label)
        for id in ["record.tds", "record.furniture", "record.check.layout", "record.sources"] {
            XCTAssertTrue(HomeNavigation.reveal(element(id, in: app), in: app), "Missing \(id)")
        }
        let research = app.buttons["record.research"]
        XCTAssertTrue(HomeNavigation.reveal(research, in: app))
        research.tap()
        XCTAssertTrue(app.navigationBars["Before you bought"].waitForExistence(timeout: 10))
    }

    @MainActor func testSearchFindsTheRecord() {
        let app = launch()
        app.openTab("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("TDS")
        let row = app.buttons["search.result.page.history"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Searching TDS does not offer Purchase record")
        row.tap()
        XCTAssertTrue(app.navigationBars["Purchase record"].waitForExistence(timeout: 10))
    }

    @MainActor func testALinkToARemovedScreenOpensTheRecord() {
        let app = launch()
        app.open(URL(string: "hub://deal")!)
        XCTAssertTrue(app.navigationBars["Purchase record"].waitForExistence(timeout: 15))
    }
}
