import XCTest

/// Ownership opens things in Hub or says it cannot, on the fictional demo seed: the video document
/// plays, a PDF still opens, a document with no copy is a plain row, and the old Files and Photos
/// buttons (which only reached each app's top level) are gone. The Mutation section lists the to-dos
/// with a live check, with the portals stubbed (-HubDemoRich turns both stubs on).
final class OwnershipOpenFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor private func openOwnership(_ app: XCUIApplication) {
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
    }

    @MainActor private func launchDemo() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        return app
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Must match the fictional demo seed (scripts/make_demo_rich_seed.py): DemoWalkthrough.mp4 ships in every build.
    @MainActor func testTheVideoDocumentOpensThePlayer() {
        let app = launchDemo()
        openOwnership(app)
        let row = app.buttons["home.document.walk-video"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo video document is missing or is not a button")
        XCTAssertTrue(row.label.contains("In Hub"), row.label)
        row.tap()
        XCTAssertTrue(app.navigationBars["Walkthrough video"].waitForExistence(timeout: 10))
        XCTAssertTrue(element("home.documentViewer.video", in: app).waitForExistence(timeout: 10), "No player")
        XCTAssertTrue(element("home.documentViewer", in: app).exists)
        XCTAssertFalse(app.buttons["home.documentViewer.share"].exists, "Share is for PDFs")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "video-viewer"
        shot.lifetime = .keepAlways
        add(shot)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Ownership"].waitForExistence(timeout: 10))
    }

    @MainActor func testAPDFDocumentStillOpensWithShare() {
        let app = HomeDocumentsFlowTests.launchWithDocument()
        openOwnership(app)
        let row = app.buttons["home.document.sanction"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        XCTAssertTrue(app.navigationBars["Sanction letter and key facts"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.documentViewer.share"].waitForExistence(timeout: 5))
        XCTAssertFalse(element("home.documentViewer.video", in: app).exists)
    }

    @MainActor func testADocumentWithNoCopyIsAPlainRow() {
        let app = launchDemo()
        openOwnership(app)
        let row = element("home.document.deed", in: app)
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertFalse(app.buttons["home.document.deed"].exists, "A document with no copy must not be a button")
        XCTAssertTrue(row.label.contains("Not in Hub"), row.label)
        XCTAssertTrue(row.label.contains("Original kept at Files: Fictional house folder/1. Sale deed.pdf"), row.label)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "plain-rows"
        shot.lifetime = .keepAlways
        add(shot)
        row.tap()
        XCTAssertFalse(app.navigationBars["Sale deed"].waitForExistence(timeout: 3), "Nothing should open")
        XCTAssertTrue(app.navigationBars["Ownership"].exists)
        XCTAssertEqual(app.state, .runningForeground, "Hub did not hand over to Files or Photos")
    }

    /// Must match the fictional demo seed: one RCMS to-do and one land-record to-do, neither finished.
    /// -HubLandStub answers "listed", which finishes the land record without ticking the to-do.
    @MainActor func testMutationListsTheLiveCheckToDosAndShowsWhenOneIsDone() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubRCMSStub", "-HubLandStub"]
        app.launch()
        openOwnership(app)
        let rcms = app.buttons["home.ownership.live.demo-task-mutation"]
        let land = app.buttons["home.ownership.live.demo-task-land"]
        XCTAssertTrue(HomeNavigation.reveal(land, in: app), "The land-record to-do is not listed")
        XCTAssertTrue(rcms.exists, "The RCMS to-do is not listed")
        XCTAssertTrue(element("home.ownership.mutation", in: app).exists)
        XCTAssertLessThan(rcms.frame.minY, land.frame.minY, "Plan order")
        XCTAssertFalse(app.buttons["home.ownership.live.demo-task-bills"].exists, "Only to-dos with a live check")
        XCTAssertTrue(rcms.label.contains("RCMS: In process"), rcms.label)
        XCTAssertTrue(rcms.label.contains("Checked "), rcms.label)
        XCTAssertTrue(rcms.label.hasSuffix("In progress"), rcms.label)
        XCTAssertTrue(land.label.contains("your name is not on the record yet"), land.label)
        XCTAssertTrue(land.label.hasSuffix("In progress"), land.label)
        let state = element("home.ownership.live.demo-task-land.state", in: app)
        XCTAssertTrue(state.exists, "No state element")
        XCTAssertEqual(state.label, "In progress")

        land.tap()
        let checkNow = app.buttons["todo.live.checkNow"]
        XCTAssertTrue(HomeNavigation.reveal(checkNow, in: app), "The tap did not land on the to-do's live status")
        let listed = element("todo.live.land.listed", in: app)
        XCTAssertTrue(listed.label.contains("Not on the record yet"), listed.label)
        checkNow.tap()
        let onRecord = NSPredicate(format: "label CONTAINS %@", "On the record")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: onRecord, object: listed)], timeout: 10), .completed,
                       "Check now brought no listing in: \(listed.label)")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(HomeNavigation.reveal(land, in: app))
        XCTAssertTrue(land.label.hasSuffix("Done"), land.label)
        XCTAssertEqual(state.label, "Done")
        XCTAssertTrue(rcms.label.hasSuffix("In progress"), "The other to-do is unchanged: \(rcms.label)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "mutation"
        shot.lifetime = .keepAlways
        add(shot)

        // Done comes from the stored answer; the to-do itself is still not ticked.
        land.tap()
        let tick = app.buttons["journey.taskComplete"]
        XCTAssertTrue(HomeNavigation.reveal(tick, in: app))
        XCTAssertEqual(tick.value as? String, "Not completed")
    }

    /// The owner's own tick counts as Done even where the portal never says so.
    @MainActor func testATickedToDoShowsDoneInMutation() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubRCMSStub"]
        app.launch()
        openOwnership(app)
        let rcms = app.buttons["home.ownership.live.demo-task-mutation"]
        XCTAssertTrue(HomeNavigation.reveal(rcms, in: app))
        XCTAssertTrue(rcms.label.hasSuffix("In progress"), rcms.label)
        rcms.tap()
        let tick = app.buttons["journey.taskComplete"]
        XCTAssertTrue(HomeNavigation.reveal(tick, in: app))
        tick.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(HomeNavigation.reveal(rcms, in: app), "A ticked to-do stays listed")
        XCTAssertTrue(rcms.label.hasSuffix("Done"), rcms.label)
    }

    @MainActor func testTheOpenFilesAndOpenPhotosButtonsAreGone() {
        let app = launchDemo()
        openOwnership(app)
        // The page is a lazy stack: look at every screenful on the way down to About.
        for _ in 0..<8 {
            XCTAssertFalse(app.buttons["home.openFiles"].exists)
            XCTAssertFalse(app.buttons["home.openPhotos"].exists)
            XCTAssertFalse(app.staticTexts["Open the originals"].exists)
            app.swipeUp()
        }
    }
}
