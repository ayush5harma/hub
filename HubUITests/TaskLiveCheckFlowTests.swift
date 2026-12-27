import XCTest

/// A to-do with a live check, on the fictional demo seed with the stubbed portal (RCMSStatusStub):
/// the list row carries the last status, and Check now brings the stub's newer stage in.
final class TaskLiveCheckFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testCheckNowShowsTheStubbedStatusAndWhenItWasChecked() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubRCMSStub"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-mutation"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo to-do with a live check is missing")
        XCTAssertTrue(row.label.contains("RCMS: In process"), "The row lacks the seeded status: \(row.label)")
        row.tap()

        // Must match the fictional demo seed (scripts/make_demo_rich_seed.py): one earlier answer, no stage.
        let checkNow = app.buttons["todo.live.checkNow"]
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app), "The live status block has no Check now")
        let status = app.descendants(matching: .any)["todo.live.status"]
        XCTAssertTrue(status.label.contains("In process"), status.label)
        let stage = app.descendants(matching: .any)["todo.live.stage"]
        XCTAssertFalse(stage.exists, "The demo plan never checks by itself, so the seed's answer has no stage yet")
        let checked = app.staticTexts["todo.live.checked"]
        XCTAssertTrue(checked.label.hasPrefix("Checked "), checked.label)
        XCTAssertNotEqual(checked.label, "Checked just now")

        checkNow.tap()
        XCTAssertTrue(stage.waitForExistence(timeout: 10), "Check now brought no stage in")
        XCTAssertTrue(stage.label.contains("With the presiding officer"), stage.label)
        let justNow = NSPredicate(format: "label == %@", "Checked just now")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: justNow, object: checked)], timeout: 5), .completed,
                       "The check time did not move: \(checked.label)")
        XCTAssertTrue(app.descendants(matching: .any)["todo.live.changed"].exists, "A new stage is called out as a change")
        XCTAssertFalse(app.descendants(matching: .any)["todo.live.error"].exists)
        XCTAssertTrue(checkNow.isEnabled, "Check now is back once the answer is in")
    }

    /// Closing the to-do while a check runs stops it, so no answer lands after the screen is gone.
    @MainActor func testLeavingTheToDoStopsItsCheck() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubRCMSStub", "-HubRCMSStubDelay", "4"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-mutation"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo to-do with a live check is missing")
        row.tap()
        let checkNow = app.buttons["todo.live.checkNow"]
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app), "The live status block has no Check now")
        checkNow.tap()
        XCTAssertFalse(checkNow.isEnabled, "The check is running")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // The stub answers 4 s after the tap; waiting 7 s covers it with room to spare.
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "presiding officer"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 7), .timedOut, "A closed screen's check still landed: \(row.label)")

        row.tap()
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app))
        XCTAssertFalse(app.descendants(matching: .any)["todo.live.stage"].exists, "No stage came in")
        XCTAssertNotEqual(app.staticTexts["todo.live.checked"].label, "Checked just now")
        XCTAssertFalse(app.descendants(matching: .any)["todo.live.error"].exists, "A cancelled check is not an error")
    }
}
