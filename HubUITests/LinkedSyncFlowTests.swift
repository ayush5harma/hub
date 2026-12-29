import XCTest

/// Dates taken in from Reminders, on screen: -HubScheduleStubMoved answers with the plan's own checkpoint
/// dates first and with two of them moved afterwards, so no Apple record is read or written.
@MainActor final class LinkedSyncFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubScheduleStubMoved"]
        app.launchEnvironment["HubDemoToday"] = "2026-11-16"
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ identifier: String) {
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), identifier)
        XCTAssertTrue(app.reveal(button), "\(identifier) cannot be reached")
        app.bringClear(button)
        button.tap()
    }

    private func checkpoint(_ id: String) -> XCUIElement {
        app.openArea("Health")
        tap("health.sprint")
        let row = app.descendants(matching: .any)["health.checkpoint.\(id)"].firstMatch
        XCTAssertTrue(app.reveal(row))
        return row
    }

    /// Nothing moves either way before this.
    private func agree() {
        tap("sync.consent.agree")
    }

    func testTheNoticeNamesTheChangesAndTheRowSaysWhereItCameFrom() {
        agree()
        let headline = element("today.dates.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 30))
        XCTAssertEqual(headline.label, "2 dates changed in Reminders")
        XCTAssertTrue(element("today.dates.line.0").label.hasPrefix("Week 4 weigh-in: "), element("today.dates.line.0").label)
        tap("today.dates.dismiss")
        XCTAssertTrue(headline.waitForNonExistence(timeout: 10))
        XCTAssertTrue(checkpoint("m1").label.contains("Date changed in Reminders on "), checkpoint("m1").label)
    }

    func testUndoTakesTheWholeBatchBack() {
        agree()
        let headline = element("today.dates.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 30))
        tap("today.dates.undo")
        XCTAssertTrue(headline.waitForNonExistence(timeout: 10))
        // The next pass must not take them in again.
        XCTAssertFalse(headline.waitForExistence(timeout: 5))
        XCTAssertFalse(checkpoint("m1").label.contains("Date changed"))
    }

    func testWritingWaitsForTheOneTimeYes() {
        let title = element("sync.consent.title")
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertFalse(element("today.dates.headline").waitForExistence(timeout: 5), "nothing is taken in before the yes")
        tap("sync.consent.agree")
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
    }

    func testTheSwitchIsOnAndCanBeTurnedOff() {
        app.openArea("Health")
        tap("health.planApps")
        tap("health.connections")
        let toggle = app.switches["connections.autoSync"].firstMatch
        XCTAssertTrue(app.reveal(toggle))
        app.bringClear(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
    }
}
