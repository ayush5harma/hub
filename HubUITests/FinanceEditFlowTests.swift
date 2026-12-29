import XCTest

/// Changing what is already in Finance, on the fictional demo seed (scripts/make_demo_rich_seed.py): roadmap
/// lines and assumptions, a planned prepayment, a holding, a job lead and a payment of held money. Each test
/// makes the change the way a person does and reads the saved figure back off the screen.
final class FinanceEditFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Whether the keys are really up. A hidden keyboard still "exists", with no height.
    @MainActor private func keyboardIsUp(_ app: XCUIApplication) -> Bool {
        let keyboard = app.keyboards.firstMatch
        return keyboard.exists && keyboard.frame.height > 100
    }

    /// Scrolls until the element lies between the sheet's bar and the keys. On a landscape iPad the keys cover
    /// the app's middle, where `reveal` starts its swipes, so those move nothing (measured 2026-12-29): the drag
    /// has to start above the keys.
    @MainActor private func scrollForm(_ app: XCUIApplication, to target: XCUIElement) {
        let window = app.windows.firstMatch.frame
        // The keyboard's frame starts below the iPad's shortcut bar (461 against about 406), which takes
        // drags and taps as the keys do.
        let keys = app.keyboards.firstMatch.frame.minY - 60
        let bars = app.navigationBars
        let top = bars.count > 0 ? bars.element(boundBy: bars.count - 1).frame.maxY : 0
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: window.width / 2, dy: keys - 24))
        let high = origin.withOffset(CGVector(dx: window.width / 2, dy: keys - 184))
        for _ in 0..<14 {
            var back = false
            if target.exists {
                let frame = target.frame
                if frame.minY >= top, frame.maxY <= keys - 4 { return }
                back = frame.minY < top
            }
            (back ? high : low).press(forDuration: 0.05, thenDragTo: back ? low : high,
                                      withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.3)
        }
    }

    /// Scrolled to, with or without the keys up.
    @MainActor private func bring(_ app: XCUIApplication, _ target: XCUIElement) -> Bool {
        if XCUIApplication.isPad, keyboardIsUp(app) {
            scrollForm(app, to: target)
            return target.exists
        }
        guard app.reveal(target, attempts: 16) else { return false }
        app.bringClear(target)
        return true
    }

    @MainActor private func tap(_ app: XCUIApplication, _ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(bring(app, target), "\(target) is not on the page", file: file, line: line)
        target.tap()
    }

    @MainActor private func open(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, element(app, identifier), file: file, line: line)
    }

    /// Replaces what a field holds: the caret is put at the end and the old text deleted.
    @MainActor private func type(_ app: XCUIApplication, _ identifier: String, _ text: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let field = element(app, identifier)
        // A field far down a form does not exist until the form is scrolled to it, so the wait only gives
        // the sheet time to open.
        _ = field.waitForExistence(timeout: 5)
        // A field under the navigation bar still counts as hittable, and the tap lands on the bar.
        XCTAssertTrue(bring(app, field), "\(identifier) cannot be reached", file: file, line: line)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30), "No keyboard for \(identifier)", file: file, line: line)
        if let old = field.value as? String, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    /// Turns a switch over and checks that it did. A tap on a Toggle's row changes nothing, so the control
    /// itself is tapped; the tap was seen not to land in one run (2026-12-29), so it gets one more try at the
    /// row's trailing edge, where the switch is drawn.
    @MainActor private func toggle(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.switches[identifier].firstMatch
        XCTAssertTrue(bring(app, row), "No switch \(identifier)", file: file, line: line)
        let turned = NSPredicate(format: "value != %@", row.value as? String ?? "")
        for attempt in 0..<2 {
            let control = row.switches.firstMatch
            if attempt == 0, control.exists {
                control.tap()
            } else {
                row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            }
            if XCTWaiter().wait(for: [expectation(for: turned, evaluatedWith: row)], timeout: 5) == .completed { return }
        }
        XCTFail("\(identifier) did not turn over", file: file, line: line)
    }

    /// Turning "Repeat monthly" on moves to the months, above the keys: typing goes there with no tap and
    /// no scroll.
    @MainActor private func typeMonths(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = element(app, "roadmap.editor.months")
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: focused, evaluatedWith: field)], timeout: 20), .completed,
                       "The months field is not focused", file: file, line: line)
        sleep(1)
        shot("roadmap-repeat-focus")
        XCTAssertTrue(keyboardIsUp(app), "The months field has no keys", file: file, line: line)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY,
                                 "The months field is under the keys", file: file, line: line)
        field.typeText(text)
    }

    /// What a field or switch holds, scrolled to first.
    @MainActor private func value(_ app: XCUIApplication, _ target: XCUIElement, file: StaticString = #filePath,
                                  line: UInt = #line) -> String? {
        XCTAssertTrue(bring(app, target), "\(target) is not in the form", file: file, line: line)
        return target.value as? String
    }

    @MainActor private func rows(_ app: XCUIApplication, containing text: String) -> XCUIElementQuery {
        // A row is one element without the button trait, so `buttons` does not find it.
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                             "roadmap.event.", text))
    }

    @MainActor private func assertCount(_ query: XCUIElementQuery, _ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let settled = expectation(for: NSPredicate(format: "count == %d", count), evaluatedWith: query)
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 10), .completed, "\(query.count) rows, not \(count)",
                       file: file, line: line)
    }

    @MainActor private func openRoadmap(_ app: XCUIApplication) {
        open(app, "roadmap.card")
        XCTAssertTrue(app.navigationBars["Money roadmap"].waitForExistence(timeout: 10))
    }

    /// The editor, from a row's choices: Details and edit, then Edit on the item's page.
    @MainActor private func edit(_ app: XCUIApplication, _ row: XCUIElement) {
        tap(app, row)
        let details = app.buttons["Details and edit"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let edit = app.navigationBars.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        XCTAssertTrue(element(app, "roadmap.editor.title").waitForExistence(timeout: 10))
    }

    @MainActor private func saveEditorAndClose(_ app: XCUIApplication) {
        app.buttons["roadmap.editor.save"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
    }

    @MainActor func testAMonthlyLineIsRepeatedChangedFromOneMonthOnAndDeleted() {
        let app = launch()
        openRoadmap(app)
        app.buttons["roadmap.todo.add"].tap()
        type(app, "roadmap.editor.title", "Sample dues")
        type(app, "roadmap.editor.amount", "1500")
        toggle(app, "roadmap.editor.repeats")
        let save = app.buttons["roadmap.editor.save"]
        XCTAssertFalse(save.isEnabled, "How many months is not said yet")
        typeMonths(app, "3")
        XCTAssertTrue(save.isEnabled)
        shot("roadmap-new-repeat")
        save.tap()

        open(app, "roadmap.options.allData")
        let dues = rows(app, containing: "Sample dues")
        assertCount(dues, 3)
        XCTAssertEqual(rows(app, containing: "1,500").count, 3)

        // From the second month on: the first keeps the old figure.
        edit(app, dues.element(boundBy: 1))
        type(app, "roadmap.editor.amount", "1750")
        tap(app, app.buttons["This and later ones"].firstMatch)
        shot("roadmap-edit-later")
        saveEditorAndClose(app)
        assertCount(rows(app, containing: "1,750"), 2)
        XCTAssertEqual(rows(app, containing: "1,500").count, 1)

        // Note, time and the alert are saved on one line, and the alert can be turned off again.
        edit(app, dues.element(boundBy: 0))
        type(app, "roadmap.editor.note", "Sample note")
        toggle(app, "roadmap.editor.time.on")
        toggle(app, "roadmap.editor.remind")
        saveEditorAndClose(app)
        edit(app, dues.element(boundBy: 0))
        // In the order they sit, since the form builds a row only once it is near the screen.
        XCTAssertEqual(value(app, app.switches["roadmap.editor.time.on"].firstMatch), "1")
        XCTAssertEqual(value(app, app.switches["roadmap.editor.remind"].firstMatch), "1")
        XCTAssertEqual(value(app, element(app, "roadmap.editor.note")), "Sample note")
        toggle(app, "roadmap.editor.remind")
        saveEditorAndClose(app)
        edit(app, dues.element(boundBy: 0))
        XCTAssertEqual(value(app, app.switches["roadmap.editor.remind"].firstMatch), "0")

        // Deleted from the editor: asked first, then gone along with its page.
        open(app, "roadmap.editor.delete")
        let confirm = app.buttons["roadmap.editor.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        assertCount(dues, 2)

        // And from the row's own choices.
        tap(app, dues.element(boundBy: 0))
        app.buttons["Delete"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Delete"].firstMatch.tap()
        assertCount(dues, 1)
    }

    @MainActor func testAnAssumptionIsAddedConfirmedAndDeleted() {
        let app = launch()
        openRoadmap(app)
        open(app, "roadmap.assumption.add")
        let save = app.buttons["roadmap.assumption.editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "No text yet")
        type(app, "roadmap.assumption.editor.text", "Sample assumption text")
        shot("assumption-editor")
        save.tap()

        let added = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                     "roadmap.assumption.own-assumption-", "Sample assumption")).firstMatch
        XCTAssertTrue(app.reveal(added))
        XCTAssertTrue(added.label.contains("To confirm"), added.label)
        tap(app, added)
        let editButton = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                                                          "roadmap.assumption.own-assumption-", ".edit")).firstMatch
        tap(app, editButton)
        open(app, "roadmap.assumption.editor.status")
        app.buttons["Confirmed"].firstMatch.tap()
        save.tap()
        XCTAssertTrue(app.reveal(added))
        XCTAssertFalse(added.label.contains("To confirm"), added.label)

        tap(app, editButton)
        open(app, "roadmap.assumption.editor.delete")
        let confirm = app.buttons["roadmap.assumption.editor.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(added.waitForNonExistence(timeout: 10))
    }

    @MainActor func testAPlannedPrepaymentIsDeletedAfterAsking() {
        let app = launch()
        open(app, "finance.repayment")
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10))
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND NOT identifier ENDSWITH %@",
                                                     "loan.todo.demo-prepay", ".done")).firstMatch
        XCTAssertTrue(app.reveal(first, attempts: 16), "The demo plans prepayments")
        let row = app.buttons[first.identifier]
        tap(app, row)
        app.buttons["Delete"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        shot("prepayment-delete")
        alert.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Cancel keeps it")
        tap(app, row)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
    }

    @MainActor func testAHoldingsNameInvestedStatusAndNoteAreChanged() {
        let app = launch()
        open(app, "finance.holdings")
        open(app, "investments.holding.demo-hold-fund")
        type(app, "investments.edit.name", "Sample renamed fund")
        type(app, "investments.edit.invested", "")
        open(app, "investments.edit.status")
        app.buttons["Document verified"].firstMatch.tap()
        type(app, "investments.edit.note", "Sample checked")
        shot("holding-editor")
        app.buttons["investments.edit.save"].tap()

        let holding = element(app, "investments.holding.demo-hold-fund")
        XCTAssertTrue(app.reveal(holding))
        XCTAssertTrue(holding.label.contains("Sample renamed fund"), holding.label)
        tap(app, holding)
        XCTAssertTrue(element(app, "investments.edit.name").waitForExistence(timeout: 10))
        let invested = element(app, "investments.edit.invested")
        XCTAssertTrue(app.reveal(invested))
        XCTAssertEqual(invested.value as? String, invested.placeholderValue, "Left empty it stays unknown, not zero")
        XCTAssertTrue(app.reveal(element(app, "investments.edit.note")))
        XCTAssertEqual(element(app, "investments.edit.note").value as? String, "Sample checked")
    }

    @MainActor func testAJobIsTypedCorrectedAndDeleted() {
        let app = launch()
        open(app, "finance.jobSwitch.row")
        open(app, "finance.jobSwitch.add")
        let save = app.buttons["finance.jobSwitch.add.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        type(app, "finance.jobSwitch.add.company", "Sample Typed Works")
        type(app, "finance.jobSwitch.add.role", "Sample Engineer")
        type(app, "finance.jobSwitch.add.posting", "https://example.com/typed/1")
        XCTAssertTrue(save.isEnabled)
        shot("job-add")
        save.tap()

        let added = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Typed Works")).firstMatch
        tap(app, added)
        type(app, "finance.jobSwitch.detail.company", "Sample Corrected Works")
        type(app, "finance.jobSwitch.detail.pay", "Sample pay")
        shot("job-detail")
        app.buttons["finance.jobSwitch.detail.save"].tap()
        let corrected = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Corrected Works")).firstMatch
        XCTAssertTrue(app.reveal(corrected))
        XCTAssertTrue(corrected.label.contains("Sample pay"), corrected.label)

        tap(app, corrected)
        open(app, "finance.jobSwitch.detail.delete")
        let confirm = app.buttons["finance.jobSwitch.detail.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(corrected.waitForNonExistence(timeout: 10))
    }

    @MainActor func testAPaymentOfHeldMoneyIsCorrected() {
        let app = launch()
        open(app, "finance.card.held")
        open(app, "held.payment.open")
        type(app, "held.payment.amount", "50000")
        app.buttons["held.payment.save"].tap()
        let paid = element(app, "held.split.paid")
        XCTAssertTrue(paid.waitForExistence(timeout: 10))

        open(app, "held.payment.open")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "held.payment.row.")).firstMatch
        tap(app, row)
        type(app, "held.payment.edit.amount", "40000")
        shot("held-payment-edit")
        app.buttons["held.payment.edit.save"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("40,000"), row.label)
        app.buttons["held.payment.cancel"].tap()
        XCTAssertTrue(app.reveal(paid))
        XCTAssertTrue(paid.label.contains("40,000"), paid.label)
    }

    /// A first run with no profile and nothing typed: each new or changed form opens and saves there.
    @MainActor func testTheFormsSaveOnAnEmptyPlan() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupSandbox",
                                "finance-edits-" + String(UUID().uuidString.prefix(8)), "-HubBackupWipe"]
        app.launch()
        let fresh = app.buttons["firstRun.fresh"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 40))
        fresh.tap()
        XCTAssertTrue(app.buttons["firstRun.continue"].waitForExistence(timeout: 30))
        app.reveal(app.buttons["firstRun.continue"])
        app.buttons["firstRun.continue"].tap()
        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
        app.openArea("Finance")

        // Held money: a new entry, a payment, then the payment changed.
        element(app, "finance.menu").tap()
        app.buttons["finance.menu.addHeld"].tap()
        type(app, "held.edit.person", "Sample Person")
        type(app, "held.edit.amount", "10000")
        type(app, "held.edit.account", "Savings")
        type(app, "held.edit.tax", "31.2")
        type(app, "held.edit.slab.rate", "3")
        app.buttons["held.edit.save"].tap()
        open(app, "finance.card.held")
        open(app, "held.payment.open")
        type(app, "held.payment.amount", "500")
        app.buttons["held.payment.save"].tap()
        open(app, "held.payment.open")
        tap(app, app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "held.payment.row.")).firstMatch)
        type(app, "held.payment.edit.amount", "400")
        app.buttons["held.payment.edit.save"].tap()
        app.buttons["held.payment.cancel"].tap()
        app.openArea("Finance")

        // A holding: added, then its details changed.
        open(app, "finance.holdings")
        open(app, "investments.addFirst")
        type(app, "investments.edit.name", "Sample fund")
        type(app, "investments.edit.value", "5000")
        app.buttons["investments.edit.save"].tap()
        let holding = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "investments.holding.")).firstMatch
        tap(app, holding)
        type(app, "investments.edit.invested", "4000")
        type(app, "investments.edit.source", "Sample passbook")
        app.buttons["investments.edit.save"].tap()
        // The row says how sure the figure is; the source shows in the sheet.
        tap(app, holding)
        let source = element(app, "investments.edit.source")
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue(app.reveal(source))
        XCTAssertEqual(source.value as? String, "Sample passbook")
        app.buttons["investments.edit.save"].tap()
        app.openArea("Finance")

        // The roadmap: set up, a line with a note repeated, and an assumption.
        openRoadmap(app)
        open(app, "roadmap.setup")
        type(app, "roadmap.setup.amount", "100000")
        app.buttons["roadmap.setup.save"].tap()
        let addLine = app.buttons["roadmap.todo.add"]
        XCTAssertTrue(addLine.waitForExistence(timeout: 10))
        addLine.tap()
        type(app, "roadmap.editor.title", "Sample bill")
        type(app, "roadmap.editor.note", "Sample note")
        toggle(app, "roadmap.editor.repeats")
        typeMonths(app, "2")
        app.buttons["roadmap.editor.save"].tap()
        open(app, "roadmap.assumption.add")
        type(app, "roadmap.assumption.editor.text", "Sample assumption text")
        app.buttons["roadmap.assumption.editor.save"].tap()
        XCTAssertTrue(app.reveal(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sample assumption")).firstMatch))
        open(app, "roadmap.options.allData")
        assertCount(rows(app, containing: "Sample bill"), 2)
        app.openArea("Finance")

        // A job: the search set up, then one typed in.
        open(app, "finance.jobSwitch.row")
        open(app, "finance.jobSwitch.setUp")
        // Setting up opens the search's own sheet; nothing is needed from it here.
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        open(app, "finance.jobSwitch.add")
        type(app, "finance.jobSwitch.add.company", "Sample Works")
        type(app, "finance.jobSwitch.add.role", "Sample Engineer")
        type(app, "finance.jobSwitch.add.posting", "https://example.com/typed/2")
        app.buttons["finance.jobSwitch.add.save"].tap()
        XCTAssertTrue(app.reveal(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sample Works")).firstMatch))
    }
}
