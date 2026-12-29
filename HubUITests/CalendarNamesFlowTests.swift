import XCTest

/// Connections on an empty plan: the calendars to leave alone and where new events go. No launch here asks for
/// Calendar or Reminders access, so no list of a person's own is read or written.
final class CalendarNamesFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor func testAnEmptyPlanLeavesNoCalendarAloneAndTakesOneTyped() {
        // A release build's first start: a blank plan, in a sandbox of its own.
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupWipe",
                                "-HubBackupSandbox", "names-" + String(UUID().uuidString.prefix(8))]
        app.launch()
        let fresh = app.buttons["firstRun.fresh"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 40))
        fresh.tap()
        let go = app.buttons["firstRun.continue"]
        XCTAssertTrue(go.waitForExistence(timeout: 30))
        app.reveal(go)
        go.tap()
        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
        app.open(URL(string: "hub://connections")!)
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 15))

        let calendarPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Destination calendar'")).firstMatch
        XCTAssertTrue(app.reveal(calendarPicker))
        XCTAssertTrue(calendarPicker.label.contains("default calendar"), calendarPicker.label)
        let listPicker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Destination list'")).firstMatch
        XCTAssertTrue(listPicker.exists)

        let row = app.buttons["connections.leftAlone"]
        XCTAssertTrue(app.reveal(row))
        XCTAssertTrue(row.label.contains("None"), row.label)
        app.bringClear(row)
        row.tap()
        let field = app.textFields["leftAlone.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Example shared")
        app.buttons["leftAlone.add"].tap()
        let toggle = app.switches["leftAlone.toggle.Example shared"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertEqual(app.alerts.count, 0, "nothing here asks for system access")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("Example shared"), row.label)
    }
}
