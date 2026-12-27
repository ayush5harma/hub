import XCTest

/// Health as a sprint coach (3.1, owner 26 Nov 2026) on the fictional -HubDemoRich seed: the area
/// page and the Today page show the day number, the day's blocks, the next checkpoint and a link
/// to the app that tracks each thing, and nothing to log or tick.
final class HealthCoachFlowTests: XCTestCase {
    private static let trackedThings = ["body", "sleep", "activity", "food", "medicines"]

    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Health")
        return app
    }

    @MainActor private func block(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "health.block.\(id)").firstMatch
    }

    @MainActor func testTheAreaPageIsASprintCoach() {
        let app = launch()
        let sprint = app.buttons["health.sprint"]
        XCTAssertTrue(sprint.waitForExistence(timeout: 10))
        XCTAssertTrue(sprint.label.contains("Day 27"), "the demo sprint is on day 27: \(sprint.label)")
        let anyBlock = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'health.block.'")).firstMatch
        XCTAssertTrue(app.reveal(anyBlock), "today's blocks are on the page")
        XCTAssertTrue(app.reveal(app.buttons["health.checkpoint"]), "the next checkpoint is on the page")
        for thing in Self.trackedThings {
            XCTAssertTrue(app.reveal(app.buttons["health.tracks.\(thing)"]), "no link for \(thing)")
        }
        XCTAssertFalse(app.buttons["health.log"].exists, "Hub no longer logs measurements")
        XCTAssertFalse(app.buttons["health.review"].exists, "the weight page is gone")
        XCTAssertFalse(app.buttons["health.quicklog.weight"].exists)
    }

    @MainActor func testTheTodayPageListsTheDaysBlocksAndTheApps() {
        let app = launch()
        let showAll = app.buttons["health.routines.toggle"]
        XCTAssertTrue(app.reveal(showAll))
        showAll.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.reveal(block("h2", in: app)), "the daily morning walk is a block every day")
        XCTAssertFalse(block("h8", in: app).exists, "a switched-off routine is not shown")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'health.routine.'")).firstMatch.exists,
                       "nothing on the day can be ticked")
        for thing in Self.trackedThings {
            XCTAssertTrue(app.reveal(app.buttons["health.tracks.\(thing)"]), "no link for \(thing)")
        }
    }
}
