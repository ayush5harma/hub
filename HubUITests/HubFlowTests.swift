import XCTest

final class HubFlowTests: XCTestCase {
    @MainActor func testConnectionsShowsPreviewControlsBeforeAnyPermissionOrWrite() {
        let app = XCUIApplication.hub()
        app.launch()
        app.open(URL(string: "hub://settings")!)
        let connections = app.buttons["settings.connections"]
        XCTAssertTrue(connections.waitForExistence(timeout: 10))
        connections.tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 10))
        let reminderPreview = app.buttons["connections.previewReminders"]
        reveal(reminderPreview, in: app)
        XCTAssertTrue(reminderPreview.isEnabled)
        XCTAssertTrue(app.buttons["Allow access & load lists"].exists)
        let calendarPreview = app.buttons["connections.previewCalendar"]
        reveal(calendarPreview, in: app)
        XCTAssertTrue(calendarPreview.isEnabled)
        XCTAssertTrue(app.buttons["Allow access & load calendars"].exists)
        XCTAssertFalse(app.buttons["connections.apply"].exists,
                       "Apply must not be offered before a preview has been reviewed")
        XCTAssertEqual(app.alerts.count, 0, "Opening Connections must not request system access")
        // Deliberately do not invoke permission, preview or Apply actions.
    }

    /// Finance opens on what needs doing: the example's premium is long past its date, is there without
    /// scrolling, and one tap on its circle records it done, with Undo beside it.
    @MainActor func testFinanceOpensOnDoNextAndAnOverdueItemTicks() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "due-" + String(UUID().uuidString.prefix(8)), "-HubCardsEphemeral"]
        app.launch()
        app.openArea("Finance")
        let premium = app.buttons["finance.next.roadmap:e-premium"]
        XCTAssertTrue(premium.waitForExistence(timeout: 15), "the example premium of 3 Nov is overdue")
        XCTAssertTrue(premium.isHittable, "due money is at the top of the page")
        XCTAssertTrue(premium.label.contains("days late"), premium.label)
        let tick = app.buttons["finance.next.roadmap:e-premium.tick"]
        XCTAssertGreaterThanOrEqual(min(tick.frame.width, tick.frame.height), 44)
        tick.tap()
        XCTAssertTrue(premium.waitForNonExistence(timeout: 5), "a done item leaves Do next")
        app.buttons["finance.next.undo"].tap()
        XCTAssertTrue(premium.waitForExistence(timeout: 5))
    }

    /// The whole path on the demo's actions: the to-do list, a tick, See all into the roadmap, an action's
    /// steps, then the lowest balance it leads with.
    @MainActor func testDoNextLeadsToToDoStepsAndCashFlow() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")
        let tick = app.buttons["finance.next.roadmap:do-epf.tick"]
        XCTAssertTrue(tick.waitForExistence(timeout: 15), "the demo's overdue action is in Do next")
        XCTAssertTrue(tick.isHittable)
        tick.tap()
        XCTAssertTrue(app.buttons["finance.next.roadmap:do-epf"].waitForNonExistence(timeout: 5))
        app.buttons["finance.next.seeAll"].tap()
        XCTAssertTrue(app.navigationBars["Money roadmap"].waitForExistence(timeout: 10))
        let deposit = app.buttons["roadmap.todo.roadmap:do-deposit"]
        XCTAssertTrue(deposit.waitForExistence(timeout: 10), "the roadmap lists what to do")
        deposit.tap()
        let step = app.descendants(matching: .any)["todo.detail.step.0"].firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["todo.detail.why"].firstMatch.exists)
        XCTAssertTrue(app.reveal(app.buttons["todo.detail.remind"]))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let lowest = app.descendants(matching: .any)["roadmap.lowest"].firstMatch
        XCTAssertTrue(lowest.waitForExistence(timeout: 10))
        XCTAssertTrue(lowest.label.contains("floor"), lowest.label)
    }

    /// A new item can be typed with its reason and steps, and lands in To do.
    @MainActor func testAddingSomethingToDoPutsItOnTheList() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "add-" + String(UUID().uuidString.prefix(8)), "-HubCardsEphemeral"]
        app.launch()
        app.openArea("Finance")
        let row = app.buttons["roadmap.card"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        app.reveal(row)
        row.tap()
        app.buttons["roadmap.todo.add"].tap()
        let title = app.descendants(matching: .any)["roadmap.editor.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        title.typeText("Example errand")
        app.buttons["roadmap.editor.save"].tap()
        let added = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Example errand'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 10), "today's new item is under This week")
    }

    /// One to-do list, one count: the number in Today's headline is the number of late rows on Finance
    /// and on the roadmap.
    @MainActor func testTheOverdueCountIsTheSameOnTodayFinanceAndTheRoadmap() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", "count-" + String(UUID().uuidString.prefix(8)),
                                "-HubCardsStubBridge"]
        app.launch()
        /// Late rows under a list's identifier prefix; the circles share the prefix.
        func late(_ prefix: String) -> Int {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier ENDSWITH '.tick' AND label CONTAINS ' late'",
                                             prefix)).count
        }

        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 40))
        let headline = app.staticTexts["today.headline"].label
        let onToday = Int(headline.prefix { $0.isNumber }) ?? 0
        XCTAssertTrue(onToday > 0 && headline.contains("overdue"), headline)

        app.openArea("Finance")
        let more = app.buttons["finance.next.showAll"]
        if more.waitForExistence(timeout: 10) {
            XCTAssertTrue(app.reveal(more))
            app.bringClear(more)
            more.tap()
        }
        XCTAssertEqual(late("finance.next."), onToday, "Finance")

        let card = app.buttons["roadmap.card"]
        XCTAssertTrue(app.reveal(card))
        app.bringClear(card)
        card.tap()
        XCTAssertTrue(app.navigationBars["Money roadmap"].waitForExistence(timeout: 10))
        let rest = app.buttons["roadmap.todo.moreOverdue"]
        if onToday > 5 {
            XCTAssertTrue(app.reveal(rest, attempts: 16))
            app.bringClear(rest)
            rest.tap()
        }
        XCTAssertEqual(late("roadmap.todo."), onToday, "Money roadmap")
    }

    @MainActor func testFinanceShowsBankCashWithItsDate() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "cash-" + String(UUID().uuidString.prefix(8)), "-HubCardsEphemeral"]
        app.launch()
        app.openArea("Finance")
        let bank = app.buttons["finance.card.bankCash"]
        XCTAssertTrue(bank.waitForExistence(timeout: 15))
        app.reveal(bank)
        app.bringClear(bank)
        XCTAssertTrue(bank.label.contains("5,00,000") && bank.label.contains("as of 1 Nov"), bank.label)
        bank.tap()
        XCTAssertTrue(app.textFields["balance.amount"].waitForExistence(timeout: 10), "the figure is changed where it is read")
    }

    /// The example roadmap has one overdue item; marking it done clears it from Overdue and it shows
    /// as done on its month's page; the state is restored so the other flows still see the example.
    @MainActor func testRoadmapOpensAndAnItemCanBeMarkedDoneAndRestored() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "road-" + String(UUID().uuidString.prefix(8)), "-HubCardsEphemeral"]
        app.launch()
        app.openArea("Finance")
        let card = app.buttons["roadmap.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Finance lists the money roadmap")
        reveal(card, in: app)
        card.tap()
        XCTAssertTrue(app.navigationBars["Money roadmap"].waitForExistence(timeout: 10))
        let row = app.buttons["roadmap.todo.roadmap:e-premium"]
        reveal(row, in: app)
        let overdue = app.staticTexts["Overdue"].firstMatch
        let wasOverdue = overdue.exists
        row.tap()
        let done = app.buttons["todo.detail.act"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        if wasOverdue {
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
            XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed, "a done item leaves Overdue")
        }
        // Its month page shows the new status. A past month is behind "Show all months".
        let all = app.buttons["roadmap.months.all"]
        if all.waitForExistence(timeout: 5) { reveal(all, in: app); all.tap() }
        let month = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Nov 2026'")).firstMatch
        reveal(month, in: app)
        app.bringClear(month) // the list above is shorter since the to-do list moved: the row can sit under the bar
        month.tap()
        let shown = app.descendants(matching: .any).matching(identifier: "roadmap.event.e-premium").firstMatch
        reveal(shown, in: app)
        XCTAssertTrue(shown.label.contains("done"), "the row shows its new status: \(shown.label)")
        // Restore.
        shown.tap()
        let planned = app.buttons["Back to planned"]
        XCTAssertTrue(planned.waitForExistence(timeout: 5))
        planned.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        if wasOverdue { XCTAssertTrue(overdue.waitForExistence(timeout: 5), "back to planned returns it to Overdue") }
    }

    /// The demo's balance ends far below zero: the headline says by how much and the chart is there.
    @MainActor func testTheRoadmapLeadsWithABalanceBelowZeroAndItsChart() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")
        let card = app.buttons["roadmap.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        reveal(card, in: app)
        card.tap()
        let lowest = app.descendants(matching: .any)["roadmap.lowest"].firstMatch
        XCTAssertTrue(lowest.waitForExistence(timeout: 10))
        XCTAssertTrue(lowest.label.contains("\u{2212}₹") && lowest.label.contains("below your"), lowest.label)
        XCTAssertTrue(app.reveal(app.descendants(matching: .any)["roadmap.range"].firstMatch))
    }

    @MainActor func testAPartSwitchedOffLeavesTheFinancePage() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "areas-" + String(UUID().uuidString.prefix(8)), "-HubCardsEphemeral",
                                "-hub.areas.hidden", "cards,tax"]
        app.launch()
        app.openArea("Finance")
        let loan = app.buttons["finance.repayment"]
        XCTAssertTrue(loan.waitForExistence(timeout: 15))
        XCTAssertTrue(app.reveal(app.buttons["finance.holdings"]))
        XCTAssertFalse(app.buttons["cards.card"].exists, "Cards is switched off")
        XCTAssertFalse(app.buttons["finance.card.tax"].exists, "Tax is switched off")
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) {
        // Both ways: a row can end up above the visible area.
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp() }
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeDown() }
        XCTAssertTrue(element.exists && element.isHittable, "Expected reachable control", file: file, line: line)
    }
}
