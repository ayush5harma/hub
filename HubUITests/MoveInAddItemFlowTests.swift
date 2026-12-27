import XCTest

/// Adding a move-in item on the fictional rich seed with the stub hub: the item appears at once
/// with its research line, the stub hub's options arrive without a review, and the item can be
/// edited and deleted (delete asks first). Compiled with the app; run by the integrator.
final class MoveInAddItemFlowTests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app), "Move-in shopping did not open")
        return app
    }

    @MainActor private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing field \(field.identifier)")
        field.tap()
        field.typeText(text)
    }

    @MainActor func testAddedItemIsResearchedByTheStubHub() {
        let app = launch()
        let add = app.buttons["home.moveIn.addItem"]
        XCTAssertTrue(HomeNavigation.reveal(add, in: app))
        add.tap()

        let save = app.buttons["home.moveIn.add.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled, "Save waits for a name")
        type("Reading lamp", into: app.textFields["home.moveIn.add.name"])
        type("Study lights", into: app.textFields["home.moveIn.add.newCategory"])
        type("3500", into: app.textFields["home.moveIn.add.budget"])
        type("Clamps to a 3 cm desk edge", into: app.textViews["home.moveIn.add.needs"].exists
             ? app.textViews["home.moveIn.add.needs"] : app.textFields["home.moveIn.add.needs"])
        XCTAssertTrue(save.isEnabled)
        save.tap()

        let researchLine = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.moveIn.research.mi-reading-lamp-'")).firstMatch
        XCTAssertTrue(researchLine.waitForExistence(timeout: 10), "The new item should appear with its research line")
        XCTAssertTrue(HomeNavigation.reveal(researchLine, in: app))
        let checked = NSPredicate(format: "label BEGINSWITH 'Checked by your Hub'")
        expectation(for: checked, evaluatedWith: researchLine)
        waitForExpectations(timeout: 30)

        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.moveIn.item.mi-reading-lamp-'")).firstMatch
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        XCTAssertTrue(app.navigationBars["Reading lamp"].waitForExistence(timeout: 10))
        let stubOption = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier ENDSWITH '-stub-example-model'")).firstMatch
        XCTAssertTrue(HomeNavigation.reveal(stubOption, in: app), "The stub hub's option should be on the item")
        XCTAssertTrue(stubOption.label.contains("Claude via your Hub"), stubOption.label)

        let actions = app.buttons["home.moveIn.item.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.tap()
        app.buttons["home.moveIn.item.delete"].tap()
        // iOS 27 shows the dialog's row and its button as two nested buttons with one identifier.
        let confirm = app.buttons["home.moveIn.item.delete.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete asks first")
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "The deleted item leaves the list")
    }

    @MainActor func testEditChangesWhatWasTyped() {
        let app = launch()
        let row = app.buttons["home.moveIn.item.mi-lamp-demo"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        let actions = app.buttons["home.moveIn.item.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        app.buttons["home.moveIn.item.edit"].tap()

        let name = app.textFields["home.moveIn.add.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "Floor lamp")
        app.buttons["home.moveIn.add.save"].tap()
        XCTAssertTrue(app.navigationBars["Floor lamp"].waitForExistence(timeout: 10))
    }

    @MainActor func testEveryResearchStateReadsOnThePage() {
        let app = launch()
        let suggested = app.descendants(matching: .any)["home.moveIn.research.mi-shoe-rack-demo"]
        XCTAssertTrue(HomeNavigation.reveal(suggested, in: app))
        // With the stub hub connected the sweep replaces Apple's suggestions; either line is correct.
        XCTAssertTrue(suggested.label.hasPrefix("Suggested by Apple Intelligence") || suggested.label.contains("Hub"), suggested.label)
        let checked = app.descendants(matching: .any)["home.moveIn.research.mi-iron-demo"]
        XCTAssertTrue(HomeNavigation.reveal(checked, in: app))
        XCTAssertTrue(checked.label.hasPrefix("Checked by your Hub"), checked.label)
    }
}
