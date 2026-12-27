import XCTest

/// The résumé in Job switch, on the demo's fictional résumé (Alex Rivers) with the stub hub
/// (-HubResumeStub), which rewords the summary, swaps two points and draws its own PDF.
final class ResumeFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 15), .completed, "\"\(element.label)\" lacks \(text)", file: file, line: line)
    }

    @MainActor private func open(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(app, identifier)
        XCTAssertTrue(app.reveal(target), "\(identifier) is not on the screen", file: file, line: line)
        target.tap()
    }

    /// A row of the earlier versions or the job copies, or the menu on one; their ids are made at random.
    @MainActor private func copy(_ app: XCUIApplication, _ prefix: String, menu: Bool = false) -> XCUIElement {
        let format = menu ? "identifier BEGINSWITH %@ AND identifier ENDSWITH '.menu'"
                          : "identifier BEGINSWITH %@ AND NOT identifier ENDSWITH '.menu'"
        return app.buttons.matching(NSPredicate(format: format, prefix)).firstMatch
    }

    @MainActor private func openPage(_ arguments: [String] = ["-HubResumeStub"]) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"] + arguments
        app.launch()
        app.openArea("Finance")
        open(app, "finance.jobSwitch.row")
        open(app, "finance.jobSwitch.resume")
        XCTAssertTrue(element(app, "resume.status").waitForExistence(timeout: 15), "The résumé page did not open")
        return app
    }

    /// The system preview shows the PDF under its own file name.
    @MainActor private func assertPreviews(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // BEGINSWITH: the page's own Share button, still in the tree underneath, also carries the name.
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 30), "No preview of \(name)\n\(app.debugDescription)", file: file, line: line)
        let close = app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "The preview cannot be closed\n\(app.debugDescription)", file: file, line: line)
        // A tap while the preview is still drawing is dropped (seen on a loaded Mac, 27 Dec 2026).
        for _ in 0..<3 where close.exists {
            sleep(2)
            close.tap()
            _ = close.waitForNonExistence(timeout: 5)
        }
        XCTAssertFalse(close.exists, "The preview did not close", file: file, line: line)
    }

    @MainActor private func send(_ app: XCUIApplication) {
        open(app, "resume.update.example.0")
        open(app, "resume.update.send")
        XCTAssertTrue(element(app, "resume.update.summary").waitForExistence(timeout: 30), "No answer\n\(app.debugDescription)")
    }

    @MainActor func testPreviewUpdateKeepAndRestore() {
        let app = openPage()
        assertShows(element(app, "resume.status"), "1 page")
        assertShows(element(app, "resume.check"), "reads cleanly")
        XCTAssertTrue(element(app, "resume.share").isHittable, "Share is on the first screen")
        XCTAssertTrue(element(app, "resume.update").isHittable, "Update with AI is on the first screen")

        element(app, "resume.thumbnail").tap()
        assertPreviews(app, "Alex Rivers - Resume")

        open(app, "resume.update")
        assertShows(element(app, "resume.update.rule"), "facts list")
        send(app)
        XCTAssertTrue(element(app, "resume.update.preview").exists)
        let reworded = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                                             "Before: Backend engineer", "Now: Platform engineer"))
            .firstMatch
        XCTAssertTrue(app.reveal(reworded), "What changed should read as before and now\n\(app.debugDescription)")
        let moved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Moved")).firstMatch
        XCTAssertTrue(moved.exists, "The swapped point should be listed as moved")
        XCTAssertTrue(app.reveal(element(app, "resume.update.check")))
        open(app, "resume.update.keepMain")

        XCTAssertTrue(element(app, "resume.status").waitForExistence(timeout: 15), "Keeping closes the sheet")
        let earlier = copy(app, "resume.version.")
        XCTAssertTrue(app.reveal(earlier), "The first copy should be under Earlier versions")
        assertShows(earlier, "First copy")

        app.bringClear(copy(app, "resume.version.", menu: true))
        copy(app, "resume.version.", menu: true).tap()
        let restore = app.buttons["Restore as my résumé"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        restore.tap()
        assertShows(copy(app, "resume.version."), "Make the summary shorter")
    }

    @MainActor func testACopyForOneJobLeavesTheMainAndCanBeDeleted() {
        let app = openPage()
        open(app, "resume.update")
        open(app, "resume.update.job")
        let job = app.buttons["Sample Ledger Labs · Backend Engineer"]
        XCTAssertTrue(job.waitForExistence(timeout: 10), "Open leads are offered\n\(app.debugDescription)")
        job.tap()
        send(app)
        open(app, "resume.update.keepJob")

        XCTAssertTrue(element(app, "resume.status").waitForExistence(timeout: 15))
        let tailored = copy(app, "resume.job.")
        XCTAssertTrue(app.reveal(tailored), "The copy should be under For specific jobs")
        assertShows(tailored, "Sample Ledger Labs")
        XCTAssertFalse(copy(app, "resume.version.").exists, "The main résumé did not change")
        app.bringClear(tailored)
        tailored.tap()
        assertPreviews(app, "Alex Rivers - Resume - Sample Ledger Labs")

        copy(app, "resume.job.", menu: true).tap()
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        XCTAssertTrue(tailored.waitForNonExistence(timeout: 10))
    }

    @MainActor func testAHubThatCannotBuildAndABuildThatFailsSaySo() {
        let old = openPage([])
        open(old, "resume.update")
        open(old, "resume.update.example.0")
        open(old, "resume.update.send")
        let error = element(old, "resume.update.error")
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        assertShows(error, "cannot build PDFs yet")
        XCTAssertTrue(element(old, "resume.update.connection").exists)
        old.terminate()

        let failing = openPage(["-HubResumeStub", "-HubResumeStubFail", "compile"])
        open(failing, "resume.update")
        open(failing, "resume.update.example.0")
        open(failing, "resume.update.send")
        XCTAssertTrue(element(failing, "resume.update.error").waitForExistence(timeout: 15))
        assertShows(element(failing, "resume.update.error"), "could not build a PDF")
        open(failing, "resume.update.log")
        let log = failing.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Undefined control sequence")).firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 10), "The log is behind the disclosure")
    }

    @MainActor func testAHubThatDoesNotBuildPDFsStillUpdatesTheSource() {
        let app = openPage(["-HubResumeStub", "-HubResumeStubNoPDF"])
        XCTAssertTrue(app.reveal(element(app, "resume.noBuilds")), "The page says why Rebuild PDF is not offered")
        element(app, "resume.files").tap()
        XCTAssertTrue(element(app, "resume.files.bringIn").waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "resume.files.rebuild").exists, "Rebuild PDF is not offered")
        // A tap outside closes the menu.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9)).tap()
        XCTAssertTrue(element(app, "resume.files.bringIn").waitForNonExistence(timeout: 10))

        open(app, "resume.update")
        send(app)
        XCTAssertTrue(app.reveal(element(app, "resume.update.noPDF")), "The sheet says the preview was not refreshed")
        XCTAssertFalse(element(app, "resume.update.preview").exists)
        XCTAssertFalse(element(app, "resume.update.error").exists, "No PDF is not a failure")
        open(app, "resume.update.keepMain")
        XCTAssertTrue(element(app, "resume.status").waitForExistence(timeout: 15))
        assertShows(element(app, "resume.status"), "LaTeX source only, no PDF")
    }

    @MainActor func testTheLargestTextSizeKeepsEveryActionReachable() {
        let app = openPage(["-HubResumeStub", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let width = app.windows.firstMatch.frame.width
        for identifier in ["resume.status", "resume.share", "resume.update", "resume.thumbnail"] {
            let target = element(app, identifier)
            XCTAssertTrue(app.reveal(target), "\(identifier) is out of reach")
            XCTAssertLessThanOrEqual(target.frame.maxX, width + 1, "\(identifier) runs off the screen")
        }
        open(app, "resume.update")
        send(app)
        for identifier in ["resume.update.keepMain", "resume.update.discard"] {
            XCTAssertTrue(app.reveal(element(app, identifier), attempts: 25), "\(identifier) is out of reach")
        }
        element(app, "resume.update.discard").tap()
        XCTAssertTrue(element(app, "resume.update.send").waitForExistence(timeout: 10), "Discard goes back to asking")
    }

    @MainActor func testAPhoneWithNoResumeAsksForOneAndSearchFindsThePage() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubResumeStub", "-HubResumeEmpty"]
        app.launch()
        app.openTab("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("resume")
        open(app, "search.result.page.resume")
        assertShows(element(app, "resume.status"), "Add your résumé")
        XCTAssertTrue(element(app, "resume.bringIn").isHittable)
        XCTAssertFalse(element(app, "resume.update").exists)
    }
}
