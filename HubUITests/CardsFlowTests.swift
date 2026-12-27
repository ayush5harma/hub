import XCTest

/// Cards & rewards end to end on the example seed. Every launch passes -HubCardsEphemeral, so cards.json
/// lives in a fresh temporary directory: each test starts from the fake example cards and never
/// touches the simulator's saved cards. The hub is the DEBUG stub (-HubCardsStubBridge) and the
/// statement is the synthetic in-memory PDF (-HubCardsTestStatement).
final class CardsFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// - Parameter shortRows: how many statement extractions the stub hub returns short this launch.
    @MainActor private func launch(stub: Bool = false, shortRows: Int = 0) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubCardsEphemeral"]
        // The masked text is shown on its own screen before the first send; NO makes every launch a first one.
        if stub { app.launchArguments += ["-HubCardsStubBridge", "-HubCardsTestStatement", "-cards.statementTextShown", "NO"] }
        if shortRows > 0 { app.launchArguments += ["-HubCardsStubShortRows", "\(shortRows)"] }
        app.launch()
        return app
    }

    /// From Cards to the review of the synthetic statement through the stub hub.
    @MainActor private func importFixture(_ app: XCUIApplication) {
        app.buttons["cards.import"].tap()
        XCTAssertTrue(app.navigationBars["Import statement"].waitForExistence(timeout: 10))
        app.buttons["cards.import.fixture"].tap()
        let password = app.secureTextFields["cards.import.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        password.tap()
        password.typeText("fixture")
        app.buttons["cards.import.unlock"].tap()
        let send = app.buttons["cards.import.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        reveal(send, in: app)
        send.tap()
        confirmSend(app)
    }

    /// The first send stops on the screen with the whole text that would leave the phone.
    @MainActor private func confirmSend(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Text to be sent"].waitForExistence(timeout: 10), "the text is shown first")
        app.buttons["cards.import.confirmSend"].tap()
    }

    @MainActor private func openCards(_ app: XCUIApplication) {
        app.openArea("Finance")
        let card = app.buttons["cards.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Finance shows the Cards card")
        reveal(card, in: app)
        card.tap()
        XCTAssertTrue(app.navigationBars["Cards & rewards"].waitForExistence(timeout: 10))
    }

    @MainActor func testCardsCardIsVisibleWithTheExampleSeed() {
        let app = launch()
        app.openArea("Finance")
        let card = app.buttons["cards.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(card.label.contains("Cards & rewards"))
        XCTAssertTrue(card.label.contains("Next"), "the example seed has card dates, so the row says the next one: \(card.label)")
        card.tap()
        XCTAssertTrue(app.navigationBars["Cards & rewards"].waitForExistence(timeout: 10))
        let axis = app.buttons["cards.summary.axis-airtel"]
        XCTAssertTrue(axis.waitForExistence(timeout: 5))
        reveal(axis, in: app)
        axis.tap()
        XCTAssertTrue(app.navigationBars["Airtel Axis"].waitForExistence(timeout: 10))
    }

    /// The card a row opens says what is owed and when, before anything about rewards.
    @MainActor func testACardPageLeadsWithItsDueDate() {
        let app = launch()
        openCards(app)
        let axis = app.buttons["cards.summary.axis-airtel"]
        XCTAssertTrue(axis.waitForExistence(timeout: 10))
        app.reveal(axis)
        axis.tap()
        let due = app.descendants(matching: .any).matching(identifier: "finance.cardDue").firstMatch
        XCTAssertTrue(due.waitForExistence(timeout: 10))
        XCTAssertTrue(due.label.hasPrefix("Payment due "), due.label)
    }

    /// The example cards have no statements, so a bill can be recorded once its usual statement day has
    /// passed: true of at least one of them on all but a couple of days a month.
    @MainActor func testRecordingABillAsPaidAndTakingItBack() throws {
        let app = launch()
        openCards(app)
        let tick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cards.record.'")).firstMatch
        guard tick.waitForExistence(timeout: 10) else { throw XCTSkip("No example card has a billed bill today") }
        app.reveal(tick)
        let card = tick.identifier.replacingOccurrences(of: "cards.record.", with: "")
        let row = app.buttons["cards.summary.\(card)"]
        XCTAssertTrue(row.label.contains("Amount not known"), row.label)
        let before = row.label
        tick.tap()
        let amount = app.textFields["cards.pay.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText("3293")
        app.buttons["cards.pay.save"].tap()
        let undo = app.buttons["cards.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["cards.record.\(card)"].exists, "the paid bill leaves the list")
        XCTAssertNotEqual(row.label, before, "the row has moved on to the next bill")
        app.reveal(row)
        row.tap()
        let payment = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cards.payment.'")).firstMatch
        XCTAssertTrue(app.reveal(payment))
        XCTAssertTrue(payment.label.contains("3,293"), payment.label)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        app.reveal(undo)
        undo.tap()
        XCTAssertTrue(app.buttons["cards.record.\(card)"].waitForExistence(timeout: 10), "undone, it is owed again")
    }

    @MainActor func testWhichCardRanksTheBestTwoPerSpendType() {
        let app = launch()
        openCards(app)
        app.buttons["cards.advisor"].tap()
        XCTAssertTrue(app.navigationBars["Which card"].waitForExistence(timeout: 10))
        let amazonBest = app.descendants(matching: .any).matching(identifier: "cards.advice.amazon.0").firstMatch
        XCTAssertTrue(amazonBest.waitForExistence(timeout: 10))
        XCTAssertTrue(amazonBest.label.contains("Amazon Pay ICICI"), "Amazon spend goes on Amazon Pay ICICI: \(amazonBest.label)")
        let upi = app.descendants(matching: .any).matching(identifier: "cards.advice.upi-scan.0").firstMatch
        reveal(upi, in: app)
        XCTAssertTrue(upi.label.contains("Kiwi"), "a UPI scan needs the RuPay card: \(upi.label)")
    }

    @MainActor func testImportWithTheStubHubUnlocksMasksReviewsAndSaves() {
        let app = launch(stub: true)
        openCards(app)
        app.buttons["cards.import"].tap()
        XCTAssertTrue(app.navigationBars["Import statement"].waitForExistence(timeout: 10))
        app.buttons["cards.import.fixture"].tap()

        let password = app.secureTextFields["cards.import.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 10), "the synthetic statement is locked")
        password.tap()
        password.typeText("wrong")
        app.buttons["cards.import.unlock"].tap()
        XCTAssertTrue(app.staticTexts["cards.import.error"].waitForExistence(timeout: 5))
        password.tap()
        password.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "fixture")
        app.buttons["cards.import.unlock"].tap()

        let detected = app.staticTexts["cards.import.detected"]
        XCTAssertTrue(detected.waitForExistence(timeout: 10))
        XCTAssertTrue(detected.label.contains("Airtel Axis"), detected.label)
        let masked = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "2 name or address matches and 1 card number masked")).firstMatch
        XCTAssertTrue(masked.exists, "name, address line and card number are masked before sending")

        let send = app.buttons["cards.import.send"]
        reveal(send, in: app)
        send.tap()
        confirmSend(app)
        XCTAssertTrue(app.staticTexts["Reconciles with the printed total due"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["AMAZON PAY INDIA"].exists, "the review lists the extracted rows")
        // A menu picker is a button whose label or value is the selection, depending on the OS version.
        XCTAssertTrue(app.buttons.allElementsBoundByIndex.contains { ($0.label + " " + (($0.value as? String) ?? "")).contains("via Airtel Thanks") },
                      "the inferred Airtel Thanks route is shown, editable, beside the category")
        let save = app.buttons["cards.import.save"]
        reveal(save, in: app)
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cards.import.saved"].waitForExistence(timeout: 10))
    }

    @MainActor func testAShortExtractionWarnsAndSavesOnlyThroughSaveAnyway() {
        let app = launch(stub: true, shortRows: 99)
        openCards(app)
        importFixture(app)
        let warning = app.descendants(matching: .any)["cards.import.short"]
        XCTAssertTrue(warning.waitForExistence(timeout: 20), "a short extraction is flagged on the review")
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "The hub returned 4 of about 6 rows")).firstMatch
        XCTAssertTrue(text.exists, "the warning names the counts")
        XCTAssertTrue(app.buttons["cards.import.runAgain"].exists)
        let saveAnyway = app.buttons["cards.import.saveAnyway"]
        reveal(saveAnyway, in: app)
        XCTAssertFalse(app.buttons["cards.import.save"].exists, "no plain Save past a short extraction")
        saveAnyway.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cards.import.saved"].waitForExistence(timeout: 10))
    }

    @MainActor func testRunExtractionAgainReplacesAShortResult() {
        let app = launch(stub: true, shortRows: 1)
        openCards(app)
        importFixture(app)
        let warning = app.descendants(matching: .any)["cards.import.short"]
        XCTAssertTrue(warning.waitForExistence(timeout: 20))
        let again = app.buttons["cards.import.runAgain"]
        reveal(again, in: app)
        again.tap()
        XCTAssertTrue(app.staticTexts["Reconciles with the printed total due"].waitForExistence(timeout: 20),
                      "the second, full extraction replaced the short one")
        XCTAssertFalse(warning.exists, "the warning went with the short result")
        let save = app.buttons["cards.import.save"]
        reveal(save, in: app)
        XCTAssertFalse(app.buttons["cards.import.saveAnyway"].exists)
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cards.import.saved"].waitForExistence(timeout: 10))
    }

    @MainActor func testRulesRefreshShowsADiffThenApproveAndUndo() {
        let app = launch(stub: true)
        openCards(app)
        let rules = app.buttons["cards.rules"]
        reveal(rules, in: app)
        rules.tap()
        XCTAssertTrue(app.navigationBars["Card rules"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["cards.rules.bundled.axis-airtel"].waitForExistence(timeout: 5))
        app.buttons["cards.rules.refresh"].tap()

        let proposal = app.descendants(matching: .any)["cards.rules.proposal.axis-airtel"]
        XCTAssertTrue(proposal.waitForExistence(timeout: 20))
        let change = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "amount INR")).firstMatch
        XCTAssertTrue(change.exists, "the changed cap is shown field by field")
        let failed = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Couldn't verify")).firstMatch
        reveal(failed, in: app)
        XCTAssertTrue(failed.exists, "the card the stub could not read says so")

        let approve = app.buttons["cards.rules.approve.axis-airtel"]
        reveal(approve, in: app)
        approve.tap()
        let undo = app.buttons["cards.rules.undo.axis-airtel"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "an approved override can be undone")
        XCTAssertFalse(proposal.exists)
        reveal(undo, in: app)
        undo.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cards.rules.bundled.axis-airtel"].waitForExistence(timeout: 10))
    }

    @MainActor func testCardDatesSheetOffersPreviewBeforeAnyAccessOrWrite() {
        let app = launch()
        openCards(app)
        let row = app.buttons["cards.reminders"]
        reveal(row, in: app)
        row.tap()
        XCTAssertTrue(app.navigationBars["Card dates"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["cards.reminders.preview"].exists)
        XCTAssertFalse(app.buttons["cards.reminders.apply"].exists, "Apply is never offered before a preview")
        XCTAssertEqual(app.alerts.count, 0, "opening the sheet must not ask for Reminders access")
        // Deliberately no preview: that would ask for permission and read the owner's reminders.
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) {
        // Content above the viewport (a card that moved up after an approve) is found by going to
        // the top first, then down.
        for _ in 0..<4 {
            if element.exists && element.isHittable { break }
            app.swipeDown()
        }
        for _ in 0..<14 {
            if element.exists && element.isHittable { break }
            app.swipeUp()
        }
        clearOfBars(element, in: app)
        XCTAssertTrue(element.exists && element.isHittable, "Expected reachable control", file: file, line: line)
    }

    /// isHittable stays true for a control under the collapsed navigation bar or the floating tab
    /// bar, and a tap there lands on the bar: an Approve tap once did nothing that way. A slow drag
    /// (no fling) moves the control into the band between the bars.
    @MainActor private func clearOfBars(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 {
            guard element.exists else { return }
            let frame = element.frame
            let nav = app.navigationBars.firstMatch, tabs = app.tabBars.firstMatch
            let top = nav.exists ? nav.frame.maxY : app.frame.minY
            let bottom = tabs.exists ? tabs.frame.minY : app.frame.maxY
            let margin: CGFloat = 40
            let delta: CGFloat
            if frame.minY < top { delta = top - frame.minY + margin }
            else if frame.maxY > bottom { delta = -(frame.maxY - bottom + margin) }
            else { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)))
        }
    }
}
