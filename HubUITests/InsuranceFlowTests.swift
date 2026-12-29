import XCTest

/// Insurance on the fictional rich sample and on an empty plan: add a quote, compare, choose; mark the
/// term cover's lien done; and save each form with nothing behind it. Everything typed is invented.
final class InsuranceFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ extra: [String], run: String = "insurance-" + String(UUID().uuidString.prefix(8))) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", run, "-HubCardsEphemeral"] + extra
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

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func labelled(_ prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    @MainActor private func tap(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier].firstMatch
        _ = button.waitForExistence(timeout: 10)
        XCTAssertTrue(app.reveal(button), "\(identifier) cannot be reached", file: file, line: line)
        app.bringClear(button)
        button.tap()
    }

    @MainActor private func type(_ text: String, into identifier: String, in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let field = element(identifier, in: app)
        _ = field.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(field), "\(identifier) cannot be reached", file: file, line: line)
        // At the trailing edge, or the cursor lands in front of a right-aligned value that is already there.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(text)
    }

    @MainActor private func openHealthCover(_ app: XCUIApplication) {
        app.openArea("Health")
        tap("health.cover.showAll", in: app)
        XCTAssertTrue(app.navigationBars["Health cover"].waitForExistence(timeout: 10))
    }

    @MainActor private func openTermCover(_ app: XCUIApplication) {
        app.openArea("Home")
        tap("home.term.showAll", in: app)
        XCTAssertTrue(app.navigationBars["Term cover"].waitForExistence(timeout: 10))
    }

    @MainActor func testAQuoteIsAddedComparedAndChosen() {
        let app = launch(["-HubDemoRich"])
        openHealthCover(app)
        shot("insurance-health")
        tap("cover.demo-cover-health.compare", in: app)
        XCTAssertTrue(app.navigationBars["Compare quotes"].waitForExistence(timeout: 10))
        let lowest = element("quote.demo-quote-b.yearlyPremium", in: app)
        XCTAssertTrue(lowest.waitForExistence(timeout: 10))
        XCTAssertTrue(lowest.label.contains("Lowest premium"), lowest.label)
        let check = element("quote.demo-quote-b.check", in: app)
        XCTAssertTrue(check.label.contains("Room rent is limited"), check.label)
        XCTAssertTrue(check.label.contains("You pay 10%"), check.label)
        shot("insurance-compare")

        tap("insurance.quote.add", in: app)
        type("Example Insurer F", into: "insurance.quote.insurer", in: app)
        type("1000000", into: "insurance.quote.amount", in: app)
        type("9000", into: "insurance.quote.premium", in: app)
        tap("insurance.quote.save", in: app)
        let added = labelled("Example Insurer F, Premium a year", in: app)
        XCTAssertTrue(added.waitForExistence(timeout: 10), "the new quote is in the comparison")
        XCTAssertTrue(added.label.contains("Lowest premium"), added.label)
        XCTAssertFalse(app.buttons["insurance.quote.add"].exists, "four quotes is the most")

        tap("quote.demo-quote-a.choose", in: app)
        let fill = app.buttons["Fill the cover from it"].firstMatch
        XCTAssertTrue(fill.waitForExistence(timeout: 10))
        fill.tap()
        let choice = app.buttons["quote.demo-quote-a.choose"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        XCTAssertEqual(choice.label, "Undo choice")

        app.navigationBars["Compare quotes"].buttons.element(boundBy: 0).tap()
        let product = element("cover.demo-cover-health.product", in: app)
        XCTAssertTrue(product.waitForExistence(timeout: 10), "the cover took the quote's insurer")
        XCTAssertTrue(product.label.contains("Example Insurer A"), product.label)
    }

    @MainActor func testTheTermCoverLienIsMarkedDone() {
        let run = "lien-" + String(UUID().uuidString.prefix(8))
        let app = launch(["-HubDemoRich"], run: run)
        openTermCover(app)
        let lien = element("cover.demo-cover-term.lien", in: app)
        XCTAssertTrue(lien.waitForExistence(timeout: 10))
        XCTAssertTrue(lien.label.contains("Lien: to do"), lien.label)
        let loan = element("cover.demo-cover-term.loanCheck", in: app)
        XCTAssertTrue(loan.label.contains("Short by"), loan.label)
        shot("insurance-term")

        tap("cover.demo-cover-term.lienDone", in: app)
        XCTAssertTrue(app.buttons["cover.demo-cover-term.lienDone"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(lien.label.contains("assigned to Example Bank A"), lien.label)

        app.terminate()
        app.launch()
        openTermCover(app)
        XCTAssertTrue(lien.waitForExistence(timeout: 10))
        XCTAssertTrue(lien.label.contains("assigned to Example Bank A"), "the lien stays done: \(lien.label)")
    }

    @MainActor func testTheFormsSaveOnAnEmptyPlan() {
        let app = launch(["-HubBlankSetup"])
        app.openArea("Health")
        tap("health.cover.add", in: app)
        tap("insurance.cover.save", in: app)
        XCTAssertTrue(app.buttons["health.cover.add"].waitForNonExistence(timeout: 10), "the cover is listed")

        openHealthCover(app)
        tap("insurance.call.add", in: app)
        type("Example advisor", into: "insurance.call.who", in: app)
        tap("insurance.call.save", in: app)
        let call = element("insurance.call", in: app)
        XCTAssertTrue(call.waitForExistence(timeout: 10))
        XCTAssertTrue(call.label.contains("Example advisor"), call.label)
        tap("insurance.call.done", in: app)
        XCTAssertTrue(app.buttons["insurance.call.done"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(call.label.contains("Done"), call.label)

        let compare = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.compare'")).firstMatch
        XCTAssertTrue(app.reveal(compare))
        app.bringClear(compare)
        compare.tap()
        tap("insurance.quote.add", in: app)
        tap("insurance.quote.save", in: app)
        XCTAssertTrue(element("insurance.compare.table", in: app).waitForExistence(timeout: 10), "an empty quote is kept")
        XCTAssertTrue(labelled("Quote 1, Premium a year: Not known", in: app).exists)

        openTermCover(app)
        tap("insurance.cover.add", in: app)
        tap("insurance.cover.save", in: app)
        let lien = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'cover.cover-' AND identifier ENDSWITH '.lien'")).firstMatch
        XCTAssertTrue(lien.waitForExistence(timeout: 10), "the new term cover has its card")
        XCTAssertTrue(lien.label.contains("No lien"), lien.label)
    }
}
