import XCTest

/// The house walkthrough on the fictional -HubDemoRich seed: its card on Move-in, the player and
/// four rooms, a room becoming current when tapped, a linked item opening from a room, "Watch at"
/// on an item, and an item marked Already in the house moving to its own section. The demo clip is
/// 80 seconds, with rooms at 0, 20, 40 and 60: a query takes a second or two while the clip plays.
final class WalkthroughFlowTests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app), "Move-in shopping did not open")
        return app
    }

    @MainActor private func openWalkthrough(_ app: XCUIApplication) {
        let card = app.buttons["home.moveIn.walkthrough"]
        XCTAssertTrue(HomeNavigation.reveal(card, in: app), "The walkthrough card is missing")
        XCTAssertTrue(card.label.contains("4 rooms"), card.label)
        card.tap()
        XCTAssertTrue(app.navigationBars["House walkthrough"].waitForExistence(timeout: 10))
    }

    /// Waits for an element of the rooms list; a tap then scrolls it into view by itself. A hand-made
    /// swipe or drag on this list did not move it while the video played (measured), and a swipe on the
    /// app lands on the player.
    @MainActor private func inRooms(_ element: XCUIElement) -> Bool {
        element.waitForExistence(timeout: 10)
    }

    @MainActor private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
    }

    @MainActor func testPlayerFourRoomsAndTheCurrentRoom() {
        let app = launch()
        openWalkthrough(app)
        XCTAssertTrue(app.descendants(matching: .any)["walkthrough.player"].waitForExistence(timeout: 10), "The player is missing")
        XCTAssertFalse(app.descendants(matching: .any)["walkthrough.missingFile"].exists, "The demo clip should be found")

        let rooms = ["living", "kitchen", "bathroom", "bedroom"]
        for room in rooms {
            XCTAssertTrue(inRooms(app.buttons["walkthrough.room.\(room)"]), "Missing room \(room)")
        }
        XCTAssertTrue(app.buttons["walkthrough.room.living"].label.contains("starts at 0 seconds"), app.buttons["walkthrough.room.living"].label)
        XCTAssertTrue(app.buttons["walkthrough.room.bathroom"].label.contains("starts at 40 seconds"))

        let kitchen = app.buttons["walkthrough.room.kitchen"]
        XCTAssertTrue(inRooms(kitchen))
        kitchen.tap()
        XCTAssertTrue(app.staticTexts["walkthrough.room.kitchen.current"].waitForExistence(timeout: 5), "Tapping a room should make it current")
        XCTAssertFalse(app.staticTexts["walkthrough.room.living.current"].exists, "Only one room is current")
        XCTAssertTrue(app.descendants(matching: .any)["walkthrough.room.kitchen.present"].exists, "What the kitchen shows is listed")
        XCTAssertTrue(app.descendants(matching: .any)["walkthrough.room.kitchen.missing"].exists, "What was not seen is listed")
    }

    @MainActor func testALinkedItemOpensFromItsRoomAndBackComesBack() {
        let app = launch()
        openWalkthrough(app)
        let item = app.buttons["walkthrough.item.mi-geyser-bath"]
        XCTAssertTrue(inRooms(item), "The bathroom's geyser row is missing")
        XCTAssertTrue(item.label.contains("Shortlisted"), item.label)
        item.tap()
        XCTAssertTrue(app.navigationBars["Bathroom geyser, 15 L"].waitForExistence(timeout: 10))
        back(app)
        XCTAssertTrue(app.navigationBars["House walkthrough"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["walkthrough.player"].exists)
    }

    @MainActor func testWatchAtOpensTheWalkthroughAtTheMoment() {
        let app = launch()
        let row = app.buttons["home.moveIn.item.mi-geyser-bath"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        XCTAssertTrue(app.navigationBars["Bathroom geyser, 15 L"].waitForExistence(timeout: 10))
        let note = app.staticTexts["home.moveIn.houseNote"]
        XCTAssertTrue(HomeNavigation.reveal(note, in: app), "The walkthrough note is missing")
        XCTAssertTrue(note.label.contains("no geyser is fitted"), note.label)
        let watch = app.buttons["home.moveIn.watchAt"]
        XCTAssertTrue(HomeNavigation.reveal(watch, in: app))
        XCTAssertEqual(watch.label, "Watch the walkthrough at 45 seconds")
        watch.tap()
        XCTAssertTrue(app.navigationBars["House walkthrough"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["walkthrough.room.bathroom.current"].waitForExistence(timeout: 5),
                      "Second 45 is in the bathroom, which starts at 40")
    }

    @MainActor func testMarkingAnItemAlreadyInTheHouseMovesItAndChangesTheTotals() {
        let app = launch()
        let summary = app.descendants(matching: .any)["home.moveIn.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        let before = summary.label
        let section = app.otherElements["home.moveIn.inHouse.section"]
        XCTAssertTrue(HomeNavigation.reveal(section, in: app), "The demo already has one item in the house")
        XCTAssertTrue(section.buttons["home.moveIn.item.mi-chimney"].exists, "The chimney is already in the house")
        XCTAssertFalse(section.buttons["home.moveIn.item.mi-sofa"].exists)

        let sofa = app.buttons["home.moveIn.item.mi-sofa"]
        XCTAssertTrue(HomeNavigation.reveal(sofa, in: app))
        sofa.tap()
        XCTAssertTrue(app.navigationBars["Three-seat sofa"].waitForExistence(timeout: 10))
        let inHouse = app.buttons["home.moveIn.status.inHouse"]
        XCTAssertTrue(HomeNavigation.reveal(inHouse, in: app))
        XCTAssertEqual(inHouse.label.hasPrefix("Already in the house"), true, inHouse.label)
        inHouse.tap()
        XCTAssertTrue(inHouse.isSelected)
        XCTAssertFalse(app.buttons["home.moveIn.markBought"].exists, "Nothing to buy once it is in the house")
        back(app)

        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertNotEqual(summary.label, before, "The sofa's budget leaves the totals")
        let moved = app.otherElements["home.moveIn.inHouse.section"]
        XCTAssertTrue(HomeNavigation.reveal(moved, in: app))
        XCTAssertTrue(moved.buttons["home.moveIn.item.mi-sofa"].waitForExistence(timeout: 5), "The sofa moves to Already in the house")
        XCTAssertTrue(moved.buttons["home.moveIn.item.mi-chimney"].exists)
        let counts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 already in the house'")).firstMatch
        for _ in 0..<8 where !counts.exists { app.swipeDown() }
        XCTAssertTrue(counts.exists, "the summary's Items row counts it")
    }
}
