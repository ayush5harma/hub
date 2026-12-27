import XCTest

/// "Update with AI" on the fictional demo plan with the stub hub: paste, send, untick one change, apply, and
/// see the roadmap and a holding changed. Also what it says with no hub set up, and pictures of the sheet.
final class UpdateWithAIFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The first two coming to-dos of the demo seed, which the stub moves and completes.
    private let moved = "roadmap.todo.roadmap:do-deposit"
    private let kept = "roadmap.todo.roadmap:do-sips"
    private let holding = "investments.holding.demo-hold-fund"
    private let message = "Fictional Bank: the deposit check moved. Index fund is now worth 842500."

    @MainActor private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich"] + extra
        app.launch()
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func openFinance(_ row: String, in app: XCUIApplication) {
        app.openArea("Finance")
        let link = app.buttons[row]
        XCTAssertTrue(app.reveal(link), "\(row) is not on the Finance page")
        app.bringClear(link)
        link.tap()
    }

    @MainActor private func openSheet(menu: String, item: String, in app: XCUIApplication) {
        let update = app.buttons[menu].firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 20), "\(menu) is missing")
        update.tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Update with AI is not in the menu")
        entry.tap()
        XCTAssertTrue(app.navigationBars["Update with AI"].waitForExistence(timeout: 10))
    }

    @MainActor private func type(_ text: String, in app: XCUIApplication) {
        let field = app.descendants(matching: .any)["updateAI.text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        let keyboardDone = app.buttons["updateAI.keyboardDone"]
        XCTAssertTrue(keyboardDone.waitForExistence(timeout: 10), "Nothing puts the keyboard away")
        keyboardDone.tap()
    }

    @MainActor private func send(in app: XCUIApplication) {
        let send = app.buttons["updateAI.send"]
        XCTAssertTrue(app.reveal(send))
        send.tap()
    }

    @MainActor private func change(_ id: Int, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["updateAI.change.\(id)"].firstMatch
    }

    @MainActor private func balanceChange(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'updateAI.change.' AND label CONTAINS 'Bank balance'"))
            .firstMatch
    }

    @MainActor private func done(in app: XCUIApplication) -> String {
        let line = app.staticTexts["updateAI.done"]
        XCTAssertTrue(line.waitForExistence(timeout: 10), "Apply showed no line")
        return line.label
    }

    @MainActor func testPasteSendUntickApplyChangesTheRoadmapAndAHolding() {
        UIPasteboard.general.string = message
        let app = launch(["-HubCardsStubBridge"])
        openFinance("roadmap.card", in: app)
        let movedRow = app.buttons[moved], keptRow = app.buttons[kept]
        XCTAssertTrue(app.reveal(movedRow), "The demo to-do is missing")
        let movedBefore = movedRow.label
        XCTAssertTrue(app.reveal(keptRow))
        let keptBefore = keptRow.label

        openSheet(menu: "roadmap.update", item: "roadmap.update.ai", in: app)
        let paste = app.buttons["updateAI.paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 10), "Paste is missing")
        XCTAssertTrue(paste.frame.height >= 44 && paste.frame.width >= 44, "Paste is \(paste.frame.size)")
        paste.tap()
        let field = app.descendants(matching: .any)["updateAI.text"].firstMatch
        XCTAssertTrue(field.wait(for: \.stringValue, toEqual: message, timeout: 10), "Paste put in: \(field.stringValue)")
        send(in: app)

        let first = change(0, in: app), second = change(1, in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20), "No changes were proposed")
        XCTAssertEqual(first.value as? String, "Ticked")
        XCTAssertEqual(second.value as? String, "Ticked")
        // The bank balance is one account's until the owner says it is the total.
        let balance = balanceChange(in: app)
        XCTAssertTrue(app.reveal(balance), "No bank balance was proposed")
        XCTAssertEqual(balance.value as? String, "Not ticked")
        let balanceBefore = balance.label
        XCTAssertTrue(balanceBefore.contains("Tick this only if ₹84,250 is the total."), balanceBefore)
        // Money roadmap offers no holding change, so the stub's holding value is not there.
        XCTAssertFalse(change(3, in: app).exists)
        XCTAssertTrue(app.reveal(second))
        second.tap()
        XCTAssertEqual(second.value as? String, "Not ticked")
        let apply = app.buttons["updateAI.apply"]
        XCTAssertTrue(app.reveal(apply))
        XCTAssertEqual(apply.label, "Apply 1 change")
        apply.tap()
        XCTAssertTrue(done(in: app).hasPrefix("Saved 1 change: "), done(in: app))
        XCTAssertTrue(app.buttons["updateAI.undo"].exists)
        app.buttons["updateAI.close"].tap()

        XCTAssertTrue(app.reveal(movedRow))
        XCTAssertNotEqual(movedRow.label, movedBefore, "The ticked move was not saved")
        XCTAssertTrue(app.reveal(keptRow))
        XCTAssertEqual(keptRow.label, keptBefore, "The unticked change was saved")

        // Asked again, the hub's balance still replaces the same saved figure, so it was not applied. Ticked, it is.
        openSheet(menu: "roadmap.update", item: "roadmap.update.ai", in: app)
        type(message, in: app)
        send(in: app)
        XCTAssertTrue(app.buttons["updateAI.apply"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.reveal(balance))
        XCTAssertEqual(balance.label, balanceBefore, "The unticked balance was saved")
        balance.tap()
        XCTAssertEqual(balance.value as? String, "Ticked")
        XCTAssertTrue(app.reveal(app.buttons["updateAI.apply"]))
        app.buttons["updateAI.apply"].tap()
        XCTAssertTrue(done(in: app).contains("bank balance"), done(in: app))
        app.buttons["updateAI.close"].tap()

        openSheet(menu: "roadmap.update", item: "roadmap.update.ai", in: app)
        type(message, in: app)
        send(in: app)
        XCTAssertTrue(app.staticTexts["updateAI.answer"].waitForExistence(timeout: 20))
        XCTAssertFalse(balance.exists, "The ticked balance was not saved, so it is proposed again")
        app.buttons["updateAI.close"].tap()

        openFinance("finance.holdings", in: app)
        let fund = app.descendants(matching: .any)[holding].firstMatch
        XCTAssertTrue(app.reveal(fund), "The demo fund is missing")
        XCTAssertTrue(fund.label.contains("₹8,20,000"), fund.label)
        openSheet(menu: "investments.update", item: "investments.menu.ai", in: app)
        type(message, in: app)
        send(in: app)
        XCTAssertTrue(change(0, in: app).waitForExistence(timeout: 20), "No holding change was proposed")
        XCTAssertFalse(change(1, in: app).exists)
        XCTAssertTrue(app.reveal(apply))
        apply.tap()
        XCTAssertEqual(done(in: app), "Saved 1 change: Example index fund.")
        app.buttons["updateAI.close"].tap()
        XCTAssertTrue(app.reveal(fund))
        XCTAssertTrue(fund.label.contains("₹8,42,500"), fund.label)
    }

    @MainActor func testUndoTakesTheBatchBack() {
        let app = launch(["-HubCardsStubBridge"])
        openFinance("finance.holdings", in: app)
        let fund = app.descendants(matching: .any)[holding].firstMatch
        openSheet(menu: "investments.update", item: "investments.menu.ai", in: app)
        type(message, in: app)
        send(in: app)
        let apply = app.buttons["updateAI.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 20))
        XCTAssertTrue(app.reveal(apply))
        apply.tap()
        let undo = app.buttons["updateAI.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reveal(undo))
        undo.tap()
        XCTAssertEqual(done(in: app), "Undone. Your plan is as it was.")
        app.buttons["updateAI.close"].tap()
        XCTAssertTrue(app.reveal(fund))
        XCTAssertTrue(fund.label.contains("₹8,20,000"), fund.label)
    }

    /// Only a hub can read the pasted text, so without one the menus do not offer it.
    @MainActor func testWithNoHubUpdateWithAIIsNotOffered() {
        let app = launch([])
        openFinance("finance.repayment", in: app)
        let update = app.buttons["loan.update"].firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 20))
        update.tap()
        XCTAssertTrue(app.buttons["Upload loan statement"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["loan.update.ai"].exists)
    }

    @MainActor func testSheetAtTheDefaultTextSize() { pictures("default", "UICTContentSizeCategoryL") }

    @MainActor func testSheetAtTheLargestTextSize() { pictures("largest", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// Pictures of the Finance entry, the empty sheet, the preview and the result, and that Apply is reachable.
    @MainActor private func pictures(_ suffix: String, _ size: String) {
        let app = launch(["-HubCardsStubBridge", "-UIPreferredContentSizeCategoryName", size])
        app.openArea("Finance")
        let menu = app.buttons["finance.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        XCTAssertTrue(app.buttons["finance.menu.ai"].firstMatch.waitForExistence(timeout: 10))
        shot("menu-\(suffix)")
        app.buttons["finance.menu.ai"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Update with AI"].waitForExistence(timeout: 10))
        shot("sheet-\(suffix)")
        type(message, in: app)
        send(in: app)
        XCTAssertTrue(change(0, in: app).waitForExistence(timeout: 20))
        shot("preview-\(suffix)")
        let apply = app.buttons["updateAI.apply"]
        XCTAssertTrue(app.reveal(apply))
        XCTAssertTrue(apply.frame.height >= 44)
        shot("preview-bottom-\(suffix)")
        apply.tap()
        XCTAssertTrue(app.reveal(app.buttons["updateAI.undo"]))
        shot("done-\(suffix)")
        app.buttons["updateAI.close"].tap()

        openFinance("finance.holdings", in: app)
        openSheet(menu: "investments.update", item: "investments.menu.ai", in: app)
        type(message, in: app)
        send(in: app)
        XCTAssertTrue(change(0, in: app).waitForExistence(timeout: 20))
        shot("preview-holding-\(suffix)")
    }
}

private extension XCUIElement {
    var stringValue: String { value as? String ?? "" }
}
