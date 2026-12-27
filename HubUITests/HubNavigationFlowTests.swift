import XCTest

/// The tabs (Today, Home, Finance, Health, Search): launch, ticking a to-do, each area, search,
/// Add a paper, Settings from the avatar and the hub:// links, old ones included.
final class HubNavigationFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "nav-" + UUID().uuidString.prefix(8), "-HubCardsEphemeral"] + extra
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 20))
        return app
    }

    @MainActor private func open(_ link: String, in app: XCUIApplication) {
        app.open(URL(string: link)!)
    }

    @MainActor private func arrives(_ link: String, at title: String, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        open(link, in: app)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(link) did not reach \(title)",
                      file: file, line: line)
    }

    @MainActor func testLaunchLandsOnTodayWithFiveTabsAndSettingsFromTheAvatar() {
        let app = launch()
        XCTAssertEqual(app.hubTabCount, 5)
        XCTAssertTrue(app.staticTexts["today.headline"].exists)
        // Left to right in a bar, top to bottom in the iPad's landscape sidebar, so each tab's
        // position is its minX plus minY.
        let order = ["Today", "Home", "Finance", "Health", "Search"].map { app.hubTab($0).frame }.map { $0.minX + $0.minY }
        XCTAssertEqual(order, order.sorted(), "tabs out of order: \(order)")
        XCTAssertEqual(Set(order).count, 5, "tabs drawn on top of each other: \(order)")
        app.buttons["hub.avatar"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["settings.connections"].exists)
        app.buttons["settings.done"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
    }

    @MainActor func testEachTabOpensItsArea() {
        let app = launch()
        for (area, marker) in [("Home", "home.menu"), ("Finance", "finance.menu"), ("Health", "health.menu")] {
            app.openTab(area)
            XCTAssertTrue(app.navigationBars[area].waitForExistence(timeout: 10), area)
            XCTAssertTrue(app.buttons[marker].firstMatch.waitForExistence(timeout: 10), "\(area) has no menu")
        }
        app.openTab("Today")
        let row = app.buttons["today.area.finance"]
        XCTAssertTrue(app.reveal(row))
        row.tap()
        XCTAssertTrue(app.navigationBars["Finance"].waitForExistence(timeout: 10))
    }

    @MainActor func testATickOnTodayRemovesTheRowAndUndoBringsItBack() {
        let app = launch()
        let row = app.buttons["today.todo.roadmap:e-premium"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the example premium of 3 Nov is overdue")
        // The year is written once it is no longer the current one.
        XCTAssertTrue(row.label.range(of: "3 Nov( 2026)? · ", options: .regularExpression) != nil && row.label.contains("late"), row.label)
        let tick = app.buttons["today.todo.roadmap:e-premium.tick"]
        XCTAssertTrue(app.reveal(tick))
        app.bringClear(tick)
        tick.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "a ticked item stays on the list")
        let undo = app.buttons["today.todo.undo"]
        XCTAssertTrue(app.reveal(undo))
        app.bringClear(undo)
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Undo did not bring it back")
    }

    @MainActor func testSearchFindsLoanTaxAndJob() {
        let app = launch()
        app.openTab("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        for (word, id) in [("loan", "page.home-loan"), ("tax", "page.tax"), ("job", "page.job-switch")] {
            field.tap()
            let text = field.value as? String ?? ""
            if !text.isEmpty && text != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
            }
            field.typeText(word)
            XCTAssertTrue(app.buttons["search.result.\(id)"].waitForExistence(timeout: 10), "\(word) did not find \(id)")
        }
        app.buttons["search.result.page.job-switch"].tap()
        XCTAssertTrue(app.navigationBars["Job switch"].waitForExistence(timeout: 10))
    }

    /// With nothing typed, Search is also a map of the pages; a tile opens its page.
    @MainActor func testSearchListsThePagesByAreaBeforeAnythingIsTyped() {
        let app = launch()
        app.openTab("Search")
        for id in ["status", "move-in"] {
            XCTAssertTrue(app.reveal(app.buttons["search.page.\(id)"]), "no tile for \(id)")
        }
        let tile = app.buttons["search.page.status"]
        for _ in 0..<6 where !tile.isHittable { app.swipeDown() }
        tile.tap()
        XCTAssertTrue(app.navigationBars["House status"].waitForExistence(timeout: 10))
    }

    /// The rich demo holds money for someone, so the bank statement has its row too.
    @MainActor func testAddAPaperListsItsRowsAndOpensAnImporter() {
        let app = launch(["-HubDemoRich", "-HubCardsStubBridge"])
        app.openTab("Search")
        app.buttons["search.addPaper"].tap()
        XCTAssertTrue(app.navigationBars["Add a paper"].waitForExistence(timeout: 10))
        for paper in ["cardStatement", "bankStatement", "loanStatement", "taxPapers"] {
            XCTAssertTrue(app.reveal(app.buttons["addPaper.\(paper)"]), "no row for \(paper)")
        }
        let card = app.buttons["addPaper.cardStatement"]
        XCTAssertTrue(app.reveal(card))
        card.tap()
        XCTAssertTrue(app.buttons["cards.import.pick"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let tax = app.buttons["addPaper.taxPapers"]
        XCTAssertTrue(tax.waitForExistence(timeout: 10))
        tax.tap()
        XCTAssertTrue(app.buttons["tax.import.pick"].waitForExistence(timeout: 10))
    }

    @MainActor func testEveryAreaMenuOpensAddAPaper() {
        let app = launch()
        for area in ["Home", "Finance", "Health"] {
            app.openArea(area)
            app.buttons["\(area.lowercased()).menu"].firstMatch.tap()
            let add = app.buttons["\(area.lowercased()).menu.addPaper"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 10), "\(area) menu has no Add a paper")
            add.tap()
            XCTAssertTrue(app.navigationBars["Add a paper"].waitForExistence(timeout: 10))
            app.buttons["addPaper.done"].tap()
            XCTAssertTrue(app.navigationBars[area].waitForExistence(timeout: 10))
        }
    }

    @MainActor func testAreaLinks() {
        let app = launch()
        arrives("hub://home", at: "Home", in: app)
        arrives("hub://finance", at: "Finance", in: app)
        arrives("hub://health", at: "Health", in: app)
        arrives("hub://today", at: "Today", in: app)
    }

    @MainActor func testLinksSavedByEarlierVersions() {
        let app = launch()
        arrives("hub://insights/finance", at: "Finance", in: app)
        arrives("hub://summary", at: "Today", in: app)
        arrives("hub://outlook/debt-free", at: "Home loan", in: app)
        arrives("hub://browse", at: "Search", in: app)
        arrives("hub://insights/move-in", at: "Move-in shopping", in: app)
        arrives("hub://outlook", at: "Today", in: app)
    }

    @MainActor func testLinkToolInItsAreasTab() {
        let app = launch(["-HubCardsStubBridge"])
        arrives("hub://whichCard", at: "Which card", in: app)
        XCTAssertTrue(app.hubTab("Finance").isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Cards & rewards"].waitForExistence(timeout: 10))
        // The Cards tool is the category page now: its link lands there once, one step from Finance.
        arrives("hub://cards", at: "Cards & rewards", in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Finance"].waitForExistence(timeout: 10))
    }

    @MainActor func testSettingsLinks() {
        let app = launch()
        arrives("hub://connections", at: "Connections", in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        app.buttons["settings.done"].tap()
        arrives("hub://settings", at: "Settings", in: app)
    }
}
