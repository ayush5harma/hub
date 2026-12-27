import XCTest

/// The fit of each job against the résumé, on the demo seed with the fit stub (-HubFitStub): of five invented
/// jobs three are rated, and the stub rates the other two and the two a stub search (-HubJobStub) brings.
/// TEST_RUNNER_HUB_SHOTS names a folder on the Mac to save pictures into.
final class JobFitFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ arguments: [String], size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"] + arguments
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        app.openArea("Finance")
        openJobs(app)
        return app
    }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func open(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, identifier)
        XCTAssertTrue(app.reveal(target), "\(identifier) is not on the page", file: file, line: line)
        app.bringClear(target)
        target.tap()
    }

    @MainActor private func openJobs(_ app: XCUIApplication) {
        open(app, "finance.jobSwitch.row")
        XCTAssertTrue(element(app, "finance.jobSwitch.headline").waitForExistence(timeout: 20), "Job switch did not open")
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, timeout: TimeInterval = 20,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "exists == true AND label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: timeout), .completed,
                       "\"\(element.exists ? element.label : "nothing")\" lacks \(text)", file: file, line: line)
    }

    /// A job's row, by the company its label starts with.
    @MainActor private func job(_ app: XCUIApplication, _ company: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier BEGINSWITH %@",
                                         company + ",", "finance.jobSwitch.lead.")).firstMatch
    }

    /// The companies from the top of the page down.
    @MainActor private func order(_ app: XCUIApplication, _ companies: [String]) -> [String] {
        for company in companies {
            XCTAssertTrue(job(app, company).waitForExistence(timeout: 20), "\(company) is not listed")
        }
        return companies.sorted { job(app, $0).frame.minY < job(app, $1).frame.minY }
    }

    /// Opening the page sends nothing; the button that says it sends the résumé does.
    @MainActor private func send(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = element(app, "finance.jobSwitch.fit.send")
        XCTAssertTrue(button.waitForExistence(timeout: 20), "The page should offer to rate", file: file, line: line)
        XCTAssertTrue(button.label.hasPrefix("Send my résumé"), button.label, file: file, line: line)
        XCTAssertFalse(element(app, "finance.jobSwitch.fit.rating").exists, "nothing is sent before the tap", file: file, line: line)
        XCTAssertTrue(app.reveal(button), file: file, line: line)
        app.bringClear(button)
        button.tap()
    }

    @MainActor private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
    }

    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor func testRatingsArriveWithoutMovingRowsAndOrderTheListOnTheNextVisit() {
        // Long enough that the state before the answer is still there to look at on a loaded Mac: with 6 s the
        // ratings had arrived first (27 Dec 2026, load average over 500).
        let app = launch(["-HubFitStub", "-HubJobStub", "-HubFitStubDelay", "30"])
        // The stub search has brought its two jobs before the tap, so one tap takes all four.
        XCTAssertTrue(job(app, "Stub Harbour Systems").waitForExistence(timeout: 30))
        send(app)
        let working = element(app, "finance.jobSwitch.fit.rating")
        XCTAssertTrue(working.waitForExistence(timeout: 20), "It should say what it is doing")
        assertShows(working, "against your résumé")

        let orbit = "Fictional Orbit Works", cloud = "Example Cloudworks"
        XCTAssertEqual(order(app, [orbit, cloud]), [cloud, orbit], "rated first, unrated last")
        XCTAssertFalse(job(app, orbit).label.contains("Fit "), "not rated yet")

        // Both the seed's unrated jobs and the two the search brought, in as many requests as it takes.
        assertShows(job(app, orbit), "Fit 86 · Strong", timeout: 180)
        assertShows(job(app, "Stub Harbour Systems"), "Fit 72 · Good", timeout: 180)
        assertShows(job(app, "Stub Meadow Analytics"), "Fit 40 · rated on the title only", timeout: 180)
        assertShows(job(app, "Placeholder Analytics"), "Fit 66 · Good", timeout: 180)
        XCTAssertTrue(working.waitForNonExistence(timeout: 90))
        XCTAssertEqual(order(app, [orbit, cloud]), [cloud, orbit], "no row moves while ratings arrive")

        back(app)
        openJobs(app)
        XCTAssertEqual(order(app, [cloud, orbit, "Stub Harbour Systems", "Stub Meadow Analytics"]),
                       [orbit, "Stub Harbour Systems", cloud, "Stub Meadow Analytics"])
    }

    @MainActor func testALeadSaysWhyItScoredThatAndCanBeRatedAgain() {
        let app = launch(["-HubFitStub"])
        assertShows(job(app, "Sample Ledger Labs"), "Fit 82 · Strong")
        open(app, "finance.jobSwitch.lead.demo-lead-2")

        let chip = element(app, "finance.jobSwitch.detail.fit")
        XCTAssertTrue(app.reveal(chip), "The sheet should open on the job's fit")
        assertShows(chip, "Fit 82 · Strong")
        for (identifier, text) in [("finance.jobSwitch.detail.fit.summary", "close match"),
                                   ("finance.jobSwitch.detail.fit.basis", "posting's page"),
                                   ("finance.jobSwitch.detail.fit.match.0", "Six years of backend work"),
                                   ("finance.jobSwitch.detail.fit.gap.0", "Kafka")] {
            let line = element(app, identifier)
            XCTAssertTrue(app.reveal(line), "\(identifier) is missing")
            assertShows(line, text)
        }

        open(app, "finance.jobSwitch.detail.fit.rate")
        XCTAssertTrue(app.reveal(chip))
        assertShows(chip, "Fit 84 · Strong")
        let match = element(app, "finance.jobSwitch.detail.fit.match.0")
        XCTAssertTrue(app.reveal(match))
        assertShows(match, "Stub match")
        app.buttons["Cancel"].firstMatch.tap()
        assertShows(job(app, "Sample Ledger Labs"), "Fit 84 · Strong")
    }

    @MainActor func testAChangedRésuméIsSaidAndRatedAgainOnlyWhenAsked() {
        let app = launch(["-HubFitStub", "-HubFitStubNewResume"])
        // The unrated two are rated against the new résumé; the three kept ratings stay as they were.
        send(app)
        assertShows(job(app, "Fictional Orbit Works"), "Fit 86 · Strong")
        XCTAssertFalse(job(app, "Fictional Orbit Works").label.contains("older"))
        assertShows(job(app, "Sample Ledger Labs"), "Fit 82 · Strong · older résumé")

        element(app, "finance.jobSwitch.update").tap()
        let again = app.buttons["Send my résumé and rate 3 jobs again"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10), "The menu should say how many it will send")
        again.tap()
        assertShows(job(app, "Sample Ledger Labs"), "Fit 84 · Strong")
        XCTAssertFalse(job(app, "Sample Ledger Labs").label.contains("older"))

        element(app, "finance.jobSwitch.update").tap()
        XCTAssertTrue(app.buttons["Paste jobs"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Send my résumé and rate")).firstMatch.exists)
    }

    @MainActor func testWithoutARésuméThePageAsksForOneAndRatesNothing() {
        let app = launch(["-HubJobStub", "-HubResumeEmpty"])
        assertShows(element(app, "finance.jobSwitch.fit.addResume"), "Add your résumé")
        XCTAssertTrue(job(app, "Stub Harbour Systems").waitForExistence(timeout: 20), "The search should still run")
        XCTAssertFalse(job(app, "Stub Harbour Systems").label.contains("Fit "))
        XCTAssertFalse(element(app, "finance.jobSwitch.fit.rating").exists)
        open(app, "finance.jobSwitch.lead.demo-lead-5")
        let none = element(app, "finance.jobSwitch.detail.fit.none")
        XCTAssertTrue(app.reveal(none))
        assertShows(none, "Add your résumé")
        XCTAssertFalse(element(app, "finance.jobSwitch.detail.fit.rate").exists)
    }

    @MainActor private func pictures(_ name: String, _ size: String) {
        let app = launch(["-HubFitStub", "-HubFitStubNewResume", "-HubJobStub", "-HubFitStubDelay", "8"], size: size)
        XCTAssertTrue(job(app, "Stub Harbour Systems").waitForExistence(timeout: 30))
        send(app)
        XCTAssertTrue(element(app, "finance.jobSwitch.fit.rating").waitForExistence(timeout: 20))
        shot("\(name)-01-rating")
        assertShows(job(app, "Stub Meadow Analytics"), "Fit 40", timeout: 90)
        back(app)
        openJobs(app)
        shot("\(name)-02-top")
        let window = app.windows.firstMatch.frame
        for (index, company) in ["Fictional Orbit Works", "Stub Harbour Systems", "Example Cloudworks",
                                 "Stub Meadow Analytics", "Sample Ledger Labs", "Demo Freight Systems"].enumerated() {
            let row = job(app, company)
            XCTAssertTrue(app.reveal(row), "\(company) should be reachable")
            app.bringClear(row)
            XCTAssertGreaterThanOrEqual(row.frame.minX, window.minX)
            XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX)
            XCTAssertTrue(row.label.contains("Fit "), row.label)
            shot("\(name)-03-row\(index)")
        }
        let ledger = job(app, "Sample Ledger Labs")
        XCTAssertTrue(app.reveal(ledger))
        app.bringClear(ledger)
        ledger.tap()
        let chip = element(app, "finance.jobSwitch.detail.fit")
        XCTAssertTrue(app.reveal(chip))
        app.bringClear(chip)
        shot("\(name)-04-sheet")
        for (number, identifier) in ["finance.jobSwitch.detail.fit.rate", "finance.jobSwitch.detail.fit.gap.0"].enumerated() {
            let part = element(app, identifier)
            XCTAssertTrue(app.reveal(part))
            app.bringClear(part)
            shot("\(name)-0\(5 + number)-sheet")
        }
    }

    @MainActor func testRowsAndSheetAtTheDefaultTextSize() { pictures("default", "UICTContentSizeCategoryL") }

    @MainActor func testRowsAndSheetAtTheLargestTextSize() { pictures("largest", "UICTContentSizeCategoryAccessibilityXXXL") }
}
