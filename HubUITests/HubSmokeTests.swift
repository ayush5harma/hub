import XCTest

final class HubSmokeTests: XCTestCase {
    @MainActor func testTabsAndLocalEditsSurviveRelaunch() {
        let app = XCUIApplication.hub()
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.hubTabCount, 5)
        openTab("Finance", in: app)
        XCTAssertTrue(app.buttons["finance.repayment"].waitForExistence(timeout: 10))
        openTab("Health", in: app)
        XCTAssertTrue(app.buttons["health.sprint"].waitForExistence(timeout: 10))

        let toggle = openExampleToDo(in: app)
        guard let originalValue = toggle.value as? String else {
            XCTFail("Checklist button has no accessibility value")
            return
        }
        toggle.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", originalValue), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        let changedValue = toggle.value as? String

        app.terminate()
        app.launch()
        XCTAssertEqual(openExampleToDo(in: app).value as? String, changedValue)
    }

    @MainActor private func openTab(_ name: String, in app: XCUIApplication) {
        app.openArea(name)
    }

    /// Home > To-dos > the example plan's to-do, which moves under "Done" once ticked.
    @MainActor private func openExampleToDo(in app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.example-task"]
        if !row.waitForExistence(timeout: 3) {
            let done = app.buttons["home.todos.showDone"]
            if HomeNavigation.reveal(done, in: app) { done.tap() }
        }
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The example to-do is missing")
        row.tap()
        let toggle = app.buttons["journey.taskComplete"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        return toggle
    }
}
