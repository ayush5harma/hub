import XCTest

/// The Home tab: the hero, the to-dos and two figures show, every category opens, and marking a draw
/// drawn goes through the store and survives a relaunch.
final class HomeAreaFlowTests: XCTestCase {
    private static let categories: [(id: String, title: String)] = [
        ("status", "House status"), ("ownership", "Ownership"), ("loan-draws", "Loan & draws"),
        ("construction", "Construction"), ("todos", "To-dos"), ("handover", "Handover"),
        ("move-in", "Move-in shopping"),
    ]

    @MainActor func testHomeShowsTheHeroAndOpensEveryCategory() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "home-" + UUID().uuidString.prefix(8)]
        app.launch()
        HomeNavigation.openHomeRoot(in: app)
        let hero = app.buttons["home.hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10), "The status hero is missing")
        XCTAssertTrue(hero.label.contains("Phase"), "The hero should speak the phase track: \(hero.label)")
        XCTAssertTrue(hero.label.contains("possession"), "and how far off the move is: \(hero.label)")
        for card in ["home.card.loanDrawn", "home.card.constructionPaid"] {
            XCTAssertTrue(HomeNavigation.reveal(app.buttons[card], in: app), "Missing card \(card)")
        }
        for category in Self.categories {
            XCTAssertTrue(HomeNavigation.openCategory(category.id, title: category.title, in: app), "\(category.title) did not open")
        }
    }

    @MainActor func testMarkingAnUnconfirmedDrawDrawnSurvivesRelaunch() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "draw-" + UUID().uuidString.prefix(8)]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let mark = app.buttons["home.draw.draw-2.edit"]
        XCTAssertTrue(HomeNavigation.reveal(mark, in: app), "The example's unconfirmed draw should offer Mark as Drawn")
        XCTAssertEqual(mark.label, "Mark as Drawn")
        mark.tap()
        let save = app.buttons["home.drawEditor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        XCTAssertTrue(HomeNavigation.reveal(mark, in: app))
        XCTAssertEqual(mark.label, "Edit")

        app.terminate()
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let restored = app.buttons["home.draw.draw-2.edit"]
        XCTAssertTrue(HomeNavigation.reveal(restored, in: app))
        XCTAssertEqual(restored.label, "Edit")
    }

    /// The example's third draw was planned for a day now past and is not drawn.
    @MainActor func testTheMissedDrawSaysOverdueAndOffersMarkAsDrawn() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "missed-" + UUID().uuidString.prefix(8)]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let mark = app.buttons["home.draw.draw-3.edit"]
        XCTAssertTrue(HomeNavigation.reveal(mark, in: app))
        XCTAssertEqual(mark.label, "Mark as Drawn")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Draw 3,' AND label CONTAINS 'Overdue'")).firstMatch
        XCTAssertTrue(row.exists, "The missed draw should say Overdue")
    }

    /// Each overdue row on the Home area opens its own item's page, not a page that may not list it.
    @MainActor func testAnOverdueRowOnHomeOpensThatItem() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "overdue-home-" + UUID().uuidString.prefix(8)]
        app.launch()
        HomeNavigation.openHomeRoot(in: app)
        let draw = app.buttons["home.overdue.draw:draw-3"]
        XCTAssertTrue(HomeNavigation.reveal(draw, in: app))
        XCTAssertTrue(draw.label.contains("late"), draw.label)
        draw.tap()
        let title = app.staticTexts["todo.detail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The draw's own to-do page")
        XCTAssertEqual(title.label, "Loan draw 3")
        XCTAssertTrue(app.buttons["todo.detail.act"].exists)
    }

    /// The next house step is a to-do, not a card of its own: it is ticked where it stands, and Undo
    /// brings it back.
    @MainActor func testTickingTheNextStepOnHomeCanBeUndone() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        HomeNavigation.openHomeRoot(in: app)
        // Its circle tells it from the Coming up rows, which list later to-dos under the same prefix.
        let circle = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.comingUp.task:' AND identifier ENDSWITH '.tick'")).firstMatch
        XCTAssertTrue(HomeNavigation.reveal(circle, in: app), "Missing the next house step")
        let id = String(circle.identifier.dropLast(".tick".count))
        let tick = app.buttons[id + ".tick"]
        XCTAssertGreaterThanOrEqual(min(tick.frame.width, tick.frame.height), 44)
        tick.tap()
        XCTAssertTrue(app.buttons[id].waitForNonExistence(timeout: 5) || app.buttons[id].identifier != id)
        let undo = app.buttons["home.overdue.undo"]
        XCTAssertTrue(HomeNavigation.reveal(undo, in: app))
        undo.tap()
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "Undo did not bring it back")
    }

    /// The last overdue row ticked must not take its Undo away with the list.
    @MainActor func testUndoStaysAfterTickingTheLastOverdueRowOnHome() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "last-tick-" + UUID().uuidString.prefix(8)]
        app.launch()
        // A draw cannot be ticked from a list, so the example's two late ones are marked drawn first,
        // which leaves two late questions and no dated to-do.
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        for draw in ["draw-2", "draw-3"] {
            let mark = app.buttons["home.draw.\(draw).edit"]
            XCTAssertTrue(HomeNavigation.reveal(mark, in: app))
            mark.tap()
            let save = app.buttons["home.drawEditor.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            save.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        }
        HomeNavigation.openHomeRoot(in: app)
        let first = app.buttons["home.overdue.question:q-draw-2.tick"]
        XCTAssertTrue(HomeNavigation.reveal(first, in: app))
        first.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        let row = app.buttons["home.overdue.question:q-receipts"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        let circles = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.tick' AND (identifier BEGINSWITH 'home.overdue.' OR identifier BEGINSWITH 'home.comingUp.')"))
        XCTAssertEqual(circles.count, 1, "this must be the last to-do on Home: \(circles.allElementsBoundByIndex.map(\.identifier))")
        app.buttons["home.overdue.question:q-receipts.tick"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let undo = app.buttons["home.overdue.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the last tick lost its way back")
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Undo did not bring it back")
    }

    /// A ticked row on Home's To-dos drops into the folded Done group, so it keeps its way back.
    @MainActor func testTickingOnHomesToDosCanBeUndone() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-mutation"]
        let tick = app.buttons["home.todo.demo-task-mutation.toggle"]
        XCTAssertTrue(HomeNavigation.reveal(tick, in: app))
        app.bringClear(tick)
        tick.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the ticked row stays")
        let undo = app.buttons["home.todos.undo"]
        XCTAssertTrue(HomeNavigation.reveal(undo, in: app), "no way back")
        app.bringClear(undo)
        undo.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Undo did not bring it back")
        XCTAssertFalse(undo.exists)
    }

    /// The full list behind Today's "Show all" names what is past its day, and a row opens its page.
    @MainActor func testTodaysFullListOpensAnOverdueToDoAndRoadmapEvent() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "overdue-" + UUID().uuidString.prefix(8), "-HubDemoRich"]
        app.launch()
        let all = app.buttons["today.seeAll"]
        XCTAssertTrue(app.reveal(all), "The demo has more to-dos than Today shows")
        all.tap()
        XCTAssertTrue(app.navigationBars["To do"].waitForExistence(timeout: 10))

        let todo = app.buttons["todoList.task:demo-task-mutation"]
        XCTAssertTrue(HomeNavigation.reveal(todo, in: app))
        XCTAssertTrue(todo.label.contains("late"), todo.label)
        todo.tap()
        let full = app.buttons["todo.detail.open"]
        XCTAssertTrue(app.reveal(full))
        full.tap()
        XCTAssertTrue(app.navigationBars["To-do"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["home.todo.title"].exists)

        app.open(URL(string: "hub://today")!)
        XCTAssertTrue(app.reveal(all))
        all.tap()
        let event = app.buttons["todoList.roadmap:e-premium"]
        XCTAssertTrue(HomeNavigation.reveal(event, in: app))
        event.tap()
        let done = app.buttons["todo.detail.act"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "The to-do's one button")
        XCTAssertTrue(app.reveal(done))
        done.tap()
        XCTAssertTrue(event.waitForNonExistence(timeout: 5), "A done event leaves the list")
    }
}
