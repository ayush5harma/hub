import XCTest

/// A money roadmap, a card and a health sprint set up from nothing, and no hub-only control without a hub.
/// `-HubBlankSetup` empties a throwaway run; no launch here connects a hub. Everything typed is invented.
final class SetUpFromBlankFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let largest = "UICTContentSizeCategoryAccessibilityXXXL"

    @MainActor private func launch(blank: Bool = true, size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "blank-" + UUID().uuidString.prefix(8), "-HubCardsEphemeral"]
        if blank { app.launchArguments += ["-HubBlankSetup"] }
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func first(prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier].firstMatch
        _ = button.waitForExistence(timeout: 10)
        XCTAssertTrue(app.reveal(button), "\(identifier) cannot be reached", file: file, line: line)
        app.bringClear(button)
        button.tap()
    }

    @MainActor private func type(_ text: String, into identifier: String, in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let field = element(identifier, in: app)
        _ = field.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(field), "\(identifier) cannot be reached", file: file, line: line)
        // At the trailing edge, or the cursor lands in front of a right-aligned value that is already there.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(text)
    }

    @MainActor private func setUpRoadmap(_ app: XCUIApplication, pictures: String? = nil) {
        app.openArea("Finance")
        tap("roadmap.card", in: app)
        XCTAssertTrue(app.buttons["roadmap.setup"].waitForExistence(timeout: 10), "an empty roadmap offers Set up")
        if let pictures { shot("roadmap-empty-\(pictures)") }
        tap("roadmap.setup", in: app)
        type("250000", into: "roadmap.setup.amount", in: app)
        type("100000", into: "roadmap.setup.floor", in: app)
        if let pictures { shot("roadmap-setup-\(pictures)") }
        tap("roadmap.setup.save", in: app)
        XCTAssertTrue(element("roadmap.lowest", in: app).waitForExistence(timeout: 10), "the roadmap is shown")
    }

    @MainActor private func addCard(_ app: XCUIApplication, pictures: String? = nil) {
        app.openArea("Finance")
        tap("cards.card", in: app)
        XCTAssertTrue(app.buttons["cards.add"].waitForExistence(timeout: 10), "an empty cards page offers to add one")
        if let pictures { shot("cards-empty-\(pictures)") }
        tap("cards.add", in: app)
        type("Blue card", into: "cards.editor.name", in: app)
        type("4321", into: "cards.editor.last4", in: app)
        if let pictures { shot("cards-editor-\(pictures)") }
        tap("cards.editor.save", in: app)
        let row = first(prefix: "cards.summary.", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the new card is listed")
        XCTAssertTrue(row.label.contains("Blue card"), row.label)
    }

    @MainActor private func setUpSprint(_ app: XCUIApplication, pictures: String? = nil) {
        app.openArea("Health")
        XCTAssertTrue(app.buttons["health.setup"].waitForExistence(timeout: 10), "an empty sprint offers Set up")
        if let pictures { shot("health-empty-\(pictures)") }
        tap("health.setup", in: app)
        type("42", into: "health.setup.days", in: app)
        if let pictures { shot("health-setup-\(pictures)") }
        tap("health.setup.save", in: app)
        XCTAssertFalse(app.buttons["health.setup"].waitForExistence(timeout: 2))
        tap("health.edit", in: app)
        tap("health.block.add", in: app)
        type("Morning walk", into: "health.block.name", in: app)
        if let pictures { shot("health-block-\(pictures)") }
        tap("health.block.save", in: app)
        let block = first(prefix: "health.edit.block.", in: app)
        XCTAssertTrue(block.waitForExistence(timeout: 10), "the block is listed")
        if let pictures { shot("health-edit-\(pictures)") }
    }

    @MainActor func testARoadmapIsSetUpFromNothing() {
        let app = launch()
        setUpRoadmap(app)
        tap("roadmap.update", in: app)
        XCTAssertTrue(app.buttons["roadmap.update.floor"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["roadmap.update.ai"].exists, "no hub, no Update with AI")
    }

    @MainActor func testACardIsAddedEditedAndRemovedByHand() {
        let app = launch()
        addCard(app)
        let row = first(prefix: "cards.summary.", in: app)
        app.bringClear(row)
        row.tap()
        tap("cards.edit", in: app)
        type(" Plus", into: "cards.editor.name", in: app)
        tap("cards.editor.save", in: app)
        XCTAssertTrue(app.navigationBars.staticTexts["Blue card Plus"].waitForExistence(timeout: 10)
                      || app.staticTexts["Blue card Plus"].exists, "the new name is shown")
        tap("cards.edit", in: app)
        tap("cards.editor.remove", in: app)
        tap("cards.editor.confirmRemove", in: app)
        XCTAssertTrue(app.navigationBars["Cards & rewards"].waitForExistence(timeout: 10), "back on the list")
        XCTAssertFalse(first(prefix: "cards.summary.", in: app).exists)
        XCTAssertTrue(app.buttons["cards.add"].exists)
    }

    @MainActor func testASprintWithOneBlockIsSetUpAndShowsItOnTheHealthPage() {
        let app = launch()
        setUpSprint(app)
        app.openArea("Health")
        let block = element("health.sprint", in: app)
        XCTAssertTrue(block.waitForExistence(timeout: 10))
        XCTAssertTrue(block.label.contains("Day 1 of 42"), block.label)
        let today = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "health.block.")).firstMatch
        XCTAssertTrue(app.reveal(today), "today lists the block")
        XCTAssertTrue(today.label.contains("Morning walk"), today.label)
    }

    @MainActor func testNoHubOnlyControlShowsWithoutAHub() {
        let app = launch(blank: false)
        app.openArea("Finance")
        tap("finance.menu", in: app)
        XCTAssertTrue(app.buttons["finance.menu.balance"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["finance.menu.ai"].exists)
        XCTAssertFalse(app.buttons["finance.menu.cardStatement"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()

        tap("roadmap.card", in: app)
        tap("roadmap.update", in: app)
        XCTAssertTrue(app.buttons["roadmap.update.balance"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["roadmap.update.ai"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()

        app.openArea("Finance")
        tap("finance.repayment", in: app)
        tap("loan.update", in: app)
        XCTAssertTrue(app.buttons["Upload loan statement"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loan.update.ai"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()

        app.openArea("Finance")
        tap("finance.holdings", in: app)
        tap("investments.update", in: app)
        XCTAssertTrue(app.buttons["investments.menu.values"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["investments.menu.ai"].exists)
        XCTAssertFalse(app.buttons["investments.menu.indmoney"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()

        app.openArea("Finance")
        tap("cards.card", in: app)
        XCTAssertTrue(app.buttons["cards.add"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["cards.import"].exists)
        tap("cards.rules", in: app)
        XCTAssertTrue(element("cards.rulesView", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["cards.rules.refresh"].exists)

        // The one way left to the importer, from Add a paper, says why it cannot read a file.
        app.openTab("Search")
        tap("search.addPaper", in: app)
        tap("addPaper.cardStatement", in: app)
        XCTAssertTrue(element("cards.import.needsHub", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["cards.import.pick"].exists)
    }

    @MainActor func testSetUpAtTheDefaultTextSize() { setUpAll(size: "UICTContentSizeCategoryL", name: "default") }

    @MainActor func testSetUpAtTheLargestTextSize() { setUpAll(size: largest, name: "largest") }

    /// Every set-up sheet can be filled in and saved at this size; pictures when the run asks for them.
    @MainActor private func setUpAll(size: String, name: String) {
        let app = launch(size: size)
        setUpRoadmap(app, pictures: name)
        shot("roadmap-made-\(name)")
        addCard(app, pictures: name)
        shot("cards-listed-\(name)")
        setUpSprint(app, pictures: name)
    }
}
