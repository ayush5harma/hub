import XCTest

/// Ask Hub on Home with the fictional demo plan and the stub hub: a suggested question gets the
/// stub's answer and one to-do card, and Apply moves that to-do (the stub proposes the first open
/// to-do with no linked reminder, a week out, so no Reminders prompt appears).
final class AskHubFlowTests: XCTestCase {
    private let todo = "home.todo.demo-task-mutation"

    @MainActor func testAskingOnHomeAndApplyingATodoMoveChangesTheTodo() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()

        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons[todo]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo to-do is missing")
        let before = row.label

        HomeNavigation.openHomeRoot(in: app)
        let open = app.buttons["askHub.open.home"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "Ask Hub is missing from Home")
        open.tap()

        let suggestion = app.buttons["askHub.suggestion.1"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10))
        // Each control at least 44 points each way (they measured 34 to 36 tall, Dec 2026).
        for id in ["askHub.close", "askHub.send"] {
            let frame = app.buttons[id].frame
            XCTAssertTrue(frame.height >= 44 && frame.width >= 44, "\(id) is \(frame.size)")
        }
        suggestion.tap()

        let answer = app.staticTexts["askHub.answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 20), "No answer arrived")
        XCTAssertTrue(answer.label.hasPrefix("Stub answer for Home"), answer.label)
        let provider = app.descendants(matching: .any)["askHub.provider"]
        XCTAssertTrue(provider.exists, "The provider badge is missing")
        XCTAssertTrue(provider.label.contains("Claude via your Hub"), provider.label)

        let apply = app.buttons["askHub.action.0.apply"]
        XCTAssertTrue(app.reveal(apply), "The to-do card has no Apply")
        for button in [apply, app.buttons["askHub.action.0.skip"]] {
            XCTAssertTrue(button.frame.height >= 44 && button.frame.width >= 44, "\(button.identifier) is \(button.frame.size)")
        }
        apply.tap()
        let result = app.descendants(matching: .any)["askHub.action.0.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Apply showed no result")
        XCTAssertTrue(result.label.contains("Moved"), result.label)
        XCTAssertFalse(app.buttons["askHub.action.0.apply"].exists, "An applied card must not offer Apply again")

        app.buttons["askHub.close"].tap()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertNotEqual(row.label, before, "The to-do's date did not change")
    }
}
