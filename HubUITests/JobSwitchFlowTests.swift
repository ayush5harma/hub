import XCTest

/// Job switch on the demo seed (scripts/make_demo_rich_seed.py): a fictional package of ₹24,00,000 fixed and
/// ₹1,50,000 in hand, a target of ₹36,00,000 and five jobs, two new and one with an interview. The stub hub
/// (-HubJobStub) finds two more and repeats the new one. The offer of ₹30,00,000 is worked by hand:
/// taxable ₹29,25,000 after the ₹75,000 standard deduction; slabs of ₹3,00,000 up to 24 L and 30% of the
/// ₹5,25,000 above, ₹4,57,500, and with 4% cess ₹4,75,800; so ₹2,10,350 a month, ₹60,350 more than now.
/// The clipboard of a UI test does not reach the app, so the message comes in the launch environment.
final class JobSwitchFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\"\(element.label)\" lacks \(text)", file: file, line: line)
    }

    @MainActor private func open(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, identifier)
        XCTAssertTrue(app.reveal(target), "\(identifier) is not on the page", file: file, line: line)
        app.bringClear(target)
        target.tap()
    }

    @MainActor private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
    }

    @MainActor private func launch(_ arguments: [String], message: String? = nil) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"] + arguments
        if let message { app.launchEnvironment["HubTestJobLeads"] = message }
        app.launch()
        app.openArea("Finance")
        open(app, "finance.jobSwitch.row")
        return app
    }

    @MainActor func testOpeningThePageBringsNewJobsAndTheSparkleAddsPastedOnes() {
        let app = launch(["-HubJobStub"], message: "Two roles a friend sent")

        assertShows(element(app, "finance.jobSwitch.search"), "2 new")
        assertShows(element(app, "finance.jobSwitch.headline"), "4 jobs need your answer")
        assertShows(element(app, "finance.jobSwitch.next"), "Interview at Demo Freight Systems")
        let found = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stub Harbour Systems")).firstMatch
        XCTAssertTrue(app.reveal(found), "What the hub found should be listed")

        open(app, "finance.jobSwitch.lead.demo-lead-1.shortlisted")
        assertShows(element(app, "finance.jobSwitch.headline"), "3 jobs need your answer")

        element(app, "finance.jobSwitch.update").tap()
        app.buttons["Paste jobs"].tap()
        let read = app.buttons["finance.jobSwitch.paste.read"]
        XCTAssertTrue(read.waitForExistence(timeout: 10), "The paste box did not open")
        read.tap()
        let count = element(app, "finance.jobSwitch.paste.count")
        XCTAssertTrue(count.waitForExistence(timeout: 10), "The message was not read")
        assertShows(count, "1 new job read")
        let link = app.textFields["finance.jobSwitch.paste.link.0"]
        XCTAssertTrue(app.reveal(link), "The posting without a link should ask for one")
        link.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30), "The field should take the keyboard")
        link.typeText("https://example.com/lantern/7")
        let add = app.buttons["finance.jobSwitch.paste.add"]
        assertShows(add, "Add 2")
        add.tap()

        for company in ["Stub Pasted Foundry", "Stub Lantern Labs"] {
            let added = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", company)).firstMatch
            XCTAssertTrue(app.reveal(added), "\(company) should be on the page")
        }
    }

    @MainActor func testAnOldHubSaysSoAndSetupHoldsTheBriefAndTheOffer() {
        let app = launch([])

        assertShows(element(app, "finance.jobSwitch.search"), "does not search")
        XCTAssertTrue(element(app, "finance.jobSwitch.search.setUp").exists, "It should say where to fix that")

        open(app, "finance.jobSwitch.assistants")
        open(app, "finance.jobSwitch.copyBrief")
        assertShows(element(app, "finance.jobSwitch.copyBrief"), "Copied")
        back(app)

        open(app, "finance.jobSwitch.pay")
        let target = element(app, "finance.jobSwitch.target")
        XCTAssertTrue(target.waitForExistence(timeout: 10), "The pay page did not open")
        assertShows(target, "36,00,000")
        assertShows(element(app, "finance.jobSwitch.current.inHand"), "1,50,000")
        assertShows(element(app, "finance.jobSwitch.payback"), "1,00,000 is owed")

        open(app, "finance.jobSwitch.offer")
        let fixed = app.textFields["finance.jobSwitch.offer.fixed"]
        XCTAssertTrue(fixed.waitForExistence(timeout: 10), "The offer check did not open")
        fixed.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30), "The field should take the keyboard")
        fixed.typeText("3000000")
        let inHand = element(app, "finance.jobSwitch.offer.inHand")
        XCTAssertTrue(app.reveal(inHand), "The estimate should be reachable")
        assertShows(inHand, "2,10,350")
        // One VoiceOver element, so the figure is never read without what it is.
        assertShows(inHand, "In hand a month")
        assertShows(element(app, "finance.jobSwitch.offer.tax"), "4,75,800")
        assertShows(element(app, "finance.jobSwitch.offer.change"), "+₹60,350")
        app.buttons["finance.jobSwitch.offer.done"].tap()
        XCTAssertTrue(target.waitForExistence(timeout: 10))
    }

    /// The shared ledger against the in-app stub sheet (LedgerStub): one lead and one suggestion, both invented.
    @MainActor func testConnectingTheSharedLedgerAndAnsweringIt() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubLedgerStub"]
        app.launch()
        app.openArea("Finance")
        open(app, "finance.jobSwitch.row")
        open(app, "finance.jobSwitch.sheet")

        let address = element(app, "finance.jobSwitch.ledger.address")
        XCTAssertTrue(app.reveal(address), "The shared ledger should offer to connect")
        app.bringClear(address)
        address.tap()
        address.typeText("https://script.google.com/macros/s/EXAMPLE/exec")
        open(app, "finance.jobSwitch.ledger.connect")
        let sheetRow = element(app, "finance.jobSwitch.ledger.open")
        XCTAssertTrue(sheetRow.waitForExistence(timeout: 10), "Connecting should name the sheet")
        assertShows(element(app, "finance.jobSwitch.ledger.sync"), "Last synced")
        back(app)

        let fromSheet = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sheet Example Works")).firstMatch
        XCTAssertTrue(app.reveal(fromSheet), "The sheet's lead should be listed")
        app.bringClear(fromSheet)
        fromSheet.tap()
        XCTAssertTrue(element(app, "finance.jobSwitch.detail.link").waitForExistence(timeout: 10))
        open(app, "finance.jobSwitch.detail.status")
        let applied = app.buttons["Applied"]
        XCTAssertTrue(applied.waitForExistence(timeout: 10))
        applied.tap()
        app.buttons["finance.jobSwitch.detail.save"].tap()
        XCTAssertTrue(app.reveal(app.staticTexts["Applied and interviews"]), "The job should be listed under its new status")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sheet Example Works, Applied"))
            .firstMatch.waitForExistence(timeout: 10))

        open(app, "finance.jobSwitch.sheet")
        let share = element(app, "finance.jobSwitch.ledger.share")
        XCTAssertTrue(app.reveal(share), "Sharing the agenda should be offered")
        app.bringClear(share)
        XCTAssertEqual(share.value as? String, "0", "Sharing is off until switched on")
        share.switches.firstMatch.tap()
        let on = expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: share)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 10), .completed)

        // The figures have their own switch, off until asked, and switching it off empties the tab.
        let figures = element(app, "finance.jobSwitch.ledger.snapshot")
        let state = element(app, "finance.jobSwitch.ledger.snapshot.state")
        XCTAssertTrue(app.reveal(figures), "Sharing the headline figures should be offered")
        app.bringClear(figures)
        XCTAssertEqual(figures.value as? String, "0", "Figures are not shared until switched on")
        figures.switches.firstMatch.tap()
        // Before the next scroll: the line about the tab is already there, saying it is empty.
        let sharing = expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: figures)
        XCTAssertEqual(XCTWaiter().wait(for: [sharing], timeout: 10), .completed, "The figures switch did not turn on")
        XCTAssertTrue(app.reveal(state), "The sync should say what it wrote")
        assertShows(state, "figures in the Snapshot tab")
        XCTAssertTrue(app.reveal(figures))
        app.bringClear(figures)
        figures.switches.firstMatch.tap()
        let cleared = expectation(for: NSPredicate(format: "label == %@", "The Snapshot tab is empty."), evaluatedWith: state)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 10), .completed)

        // The suggestion waits on Home; accepting it makes a to-do there.
        app.openArea("Home")
        let accept = element(app, "ledger.inbox.0123456789abcdef0123456789abcdef.accept")
        XCTAssertTrue(app.reveal(accept), "Home should show what the assistants suggest")
        app.bringClear(accept)
        accept.tap()
        XCTAssertTrue(accept.waitForNonExistence(timeout: 10), "An answered suggestion leaves the card")
        let task = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "home.comingUp.", "Pay the sample water bill")).firstMatch
        XCTAssertTrue(app.reveal(task), "The accepted to-do should be coming up on Home")
    }
}
