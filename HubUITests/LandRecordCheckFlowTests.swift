import XCTest

/// The land-record live check on the fictional demo seed with the stubbed portal (LandRecordStub):
/// invented owners, the demo person listed with a share; the stub accepts only the code ABCDE.
final class LandRecordCheckFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor private func openLandToDo(_ app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-land"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo to-do with a land-record check is missing")
        return row
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Must match the fictional demo seed (scripts/make_demo_rich_seed.py): one earlier answer, name not listed.
    @MainActor func testCheckNowShowsTheStubbedRecordAndTheOwnersDisclosure() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubLandStub"]
        app.launch()
        let row = openLandToDo(app)
        XCTAssertTrue(row.label.contains("MP Bhulekh: your name is not on the record yet"), "The row lacks the seeded answer: \(row.label)")
        row.tap()

        let checkNow = app.buttons["todo.live.checkNow"]
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app), "The live status block has no Check now")
        let listed = element("todo.live.land.listed", in: app)
        XCTAssertTrue(listed.label.contains("Not on the record yet"), listed.label)
        XCTAssertTrue(element("todo.live.land.place", in: app).label.contains("Survey 123/4"))
        XCTAssertFalse(element("todo.live.land.ownersList", in: app).exists, "no owners list before a check made on this screen")

        checkNow.tap()
        let onRecord = NSPredicate(format: "label CONTAINS %@", "On the record")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: onRecord, object: listed)], timeout: 10), .completed,
                       "Check now brought no listing in: \(listed.label)")
        XCTAssertTrue(element("todo.live.land.share", in: app).label.contains("123/4: 9/186"))
        XCTAssertTrue(element("todo.live.land.owners", in: app).label.contains("3"))
        XCTAssertTrue(element("todo.live.land.area", in: app).label.contains("0.0917"))
        XCTAssertTrue(element("todo.live.land.use", in: app).label.contains("Agriculture"))
        XCTAssertTrue(element("todo.live.changed", in: app).exists, "Being listed is called out as a change")
        XCTAssertFalse(element("todo.live.error", in: app).exists)
        XCTAssertFalse(element("todo.live.captcha.field", in: app).exists, "the automatic reading needed no typing")
        XCTAssertTrue(checkNow.isEnabled)

        let owners = element("todo.live.land.ownersList", in: app)
        XCTAssertTrue(HomeNavigation.reveal(owners, in: app), "The owners disclosure is missing after a check")
        XCTAssertFalse(app.staticTexts["Sample Owner One"].exists, "collapsed until opened")
        owners.tap()
        XCTAssertTrue(app.staticTexts["Sample Owner One"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Shown for this visit only. Hub does not save other owners’ names."].exists)
    }

    @MainActor func testAnUnreadableCodeAsksForTypingAndAWrongCodeBringsANewOne() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubLandStubManual"]
        app.launch()
        let row = openLandToDo(app)
        row.tap()

        // The Form is lazy: a row scrolled out of view is not in the hierarchy, so each read reveals it first.
        func shown(_ id: String) -> XCUIElement {
            let item = element(id, in: app)
            XCTAssertTrue(HomeNavigation.reveal(item, in: app), "\(id) is missing")
            return item
        }
        let checkNow = shown("todo.live.checkNow")
        checkNow.tap()
        let image = element("todo.live.captcha.image", in: app)
        XCTAssertTrue(image.waitForExistence(timeout: 10), "The typed-code step never appeared")
        XCTAssertTrue(image.label.contains("Code to type"), image.label)
        XCTAssertTrue(image.label.contains("New code"), image.label)
        let field = app.textFields["todo.live.captcha.field"]
        XCTAssertTrue(HomeNavigation.reveal(field, in: app))
        XCTAssertTrue(shown("todo.live.captcha.new").exists)
        XCTAssertFalse(shown("todo.live.captcha.submit").isEnabled, "nothing typed yet")
        XCTAssertTrue(shown("todo.live.land.listed").label.contains("Not on the record yet"), "nothing recorded while waiting")

        XCTAssertTrue(HomeNavigation.reveal(field, in: app))
        field.tap()
        field.typeText("ZZZZZ\n")
        let error = shown("todo.live.error")
        XCTAssertTrue(error.label.contains("not accepted"), error.label)
        XCTAssertTrue(shown("todo.live.captcha.image").exists, "a new image is shown for another try")
        XCTAssertTrue(shown("todo.live.land.listed").label.contains("Not on the record yet"), "a wrong code records nothing")

        shown("todo.live.captcha.new").tap()
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element("todo.live.error", in: app))], timeout: 5),
                       .completed, "New code clears the sentence")
        XCTAssertTrue(shown("todo.live.captcha.image").exists)

        XCTAssertTrue(HomeNavigation.reveal(field, in: app))
        field.tap()
        field.typeText("ABCDE\n")
        let listed = shown("todo.live.land.listed")
        let onRecord = NSPredicate(format: "label CONTAINS %@", "On the record")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: onRecord, object: listed)], timeout: 10), .completed,
                       "The right code did not complete the check: \(listed.label)")
        XCTAssertFalse(element("todo.live.captcha.field", in: app).exists, "the typed-code step is gone once the check completes")
        XCTAssertFalse(element("todo.live.error", in: app).exists)
        XCTAssertTrue(shown("todo.live.checkNow").isEnabled)
    }

    /// Closing the to-do while a check runs stops it, so no answer lands after the screen is gone.
    @MainActor func testLeavingTheToDoStopsItsLandCheck() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubLandStub", "-HubLandStubDelay", "4"]
        app.launch()
        let row = openLandToDo(app)
        row.tap()
        let checkNow = app.buttons["todo.live.checkNow"]
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app))
        checkNow.tap()
        XCTAssertFalse(checkNow.isEnabled, "The check is running")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // The stub's first call takes 4 s and the second 0.3 s; waiting 8 s covers both with room to spare.
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "your name is on the record"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 8), .timedOut, "A closed screen's check still landed: \(row.label)")

        row.tap()
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app))
        XCTAssertTrue(element("todo.live.land.listed", in: app).label.contains("Not on the record yet"))
        XCTAssertFalse(element("todo.live.error", in: app).exists, "a cancelled check is not an error")
    }
}
