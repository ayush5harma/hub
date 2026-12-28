import XCTest

/// Backup & restore > Export profile folder on the sample plan, then the same folder imported on an empty
/// install. `HubTestExportFolder` stands in for the system picker and `HubTestProfileFolder` for the folder
/// picker; both name a place the simulator and this test can reach.
final class ProfileExportFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ arguments: [String], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication.hub()
        let sandbox = "export-" + UUID().uuidString.prefix(8)
        app.launchArguments += ["-HubBackupSandbox", sandbox, "-HubPlanEphemeral", sandbox, "-HubCardsEphemeral"] + arguments
        app.launchEnvironment.merge(environment) { _, new in new }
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

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        app.openArea("Today")
        let avatar = app.buttons["hub.avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 60))
        avatar.tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 30))
    }

    @MainActor private func openExport(_ app: XCUIApplication) {
        // A Form builds a row only as it nears the screen, so scroll before asking for it.
        let backup = app.buttons["settings.backup"]
        XCTAssertTrue(app.reveal(backup))
        backup.tap()
        let row = app.buttons["backup.export"]
        XCTAssertTrue(app.reveal(row))
        shot("export-0-backup")
        row.tap()
        XCTAssertTrue(app.buttons["export.now"].waitForExistence(timeout: 30))
    }

    /// Every amount the Finance overview draws.
    @MainActor private func figures(_ app: XCUIApplication) -> Set<String> {
        app.openArea("Finance")
        let amounts = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "₹"))
        XCTAssertTrue(amounts.firstMatch.waitForExistence(timeout: 30))
        sleep(1)
        return Set(amounts.allElementsBoundByIndex.map(\.label))
    }

    @MainActor func testExportThenImportOnAnEmptyInstallKeepsTheFigures() throws {
        let place = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("export-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: place) }

        // The demo plan names one paper; the stand-in for a build that holds it makes the export whole.
        var app = launch(["-HubDemoRich"], environment: [
            "HubTestExportFolder": place.path, "HubTestDocumentName": HomeDocumentsFlowTests.documentName,
            "HubTestDocumentBase64": HomeDocumentsFlowTests.fictionalPDF().base64EncodedString()])
        let before = figures(app)
        openSettings(app)
        let name = app.textFields["settings.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30))
        name.tap()
        name.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        name.typeText("Meera Rao\n")
        openExport(app)
        shot("export-1-screen")
        app.buttons["export.now"].tap()
        let path = element("export.path", in: app)
        XCTAssertTrue(app.reveal(path), "no folder was written")
        XCTAssertFalse(element("export.note", in: app).exists, "something was left out")
        let folder = path.label
        shot("export-2-saved")
        app.terminate()

        app = launch(["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupWipe"],
                     environment: ["HubTestProfileFolder": folder])
        let restore = app.buttons["firstRun.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 60))
        restore.tap()
        let profile = app.buttons["firstRun.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 30))
        profile.tap()
        app.buttons["profile.choose"].tap()
        XCTAssertTrue(element("profile.row.plan", in: app).waitForExistence(timeout: 60))
        shot("export-3-preview")
        let confirm = app.buttons["profile.confirm"]
        XCTAssertTrue(app.reveal(confirm))
        confirm.tap()
        // The report is taller than the screen and a Form builds only what is near it, so Continue, at its
        // foot, is what says the import ran.
        let proceed = app.buttons["profile.continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.reveal(proceed))
        proceed.tap()

        XCTAssertEqual(figures(app), before)
        shot("export-4-finance")
        openSettings(app)
        XCTAssertEqual(app.textFields["settings.name"].value as? String, "Meera Rao")
    }

    /// A build made from a profile keeps papers inside the app; here the DEBUG stand-in for one does. Its
    /// backup, picked on the first screen of a build without it, brings the paper along.
    @MainActor func testAPaperTheOldBuildHeldArrivesThroughABackup() {
        let file = "move-" + UUID().uuidString.prefix(8)
        var app = launch(["-HubDemoRich", "-HubBackupFile", file], environment: [
            "HubTestDocumentName": HomeDocumentsFlowTests.documentName,
            "HubTestDocumentBase64": HomeDocumentsFlowTests.fictionalPDF().base64EncodedString()])
        openSettings(app)
        let backup = app.buttons["settings.backup"]
        XCTAssertTrue(app.reveal(backup))
        backup.tap()
        let protect = app.switches["backup.usePassword"]
        XCTAssertTrue(app.reveal(protect))
        protect.switches.firstMatch.tap()
        let now = app.buttons["backup.now"]
        XCTAssertTrue(app.reveal(now))
        now.tap()
        XCTAssertTrue(element("backup.notice", in: app).waitForExistence(timeout: 60))
        app.terminate()

        app = launch(["-HubBackupWipe", "-HubShowRestoreOffer", "-HubBackupFile", file])
        let restore = app.buttons["firstRun.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 60))
        restore.tap()
        // Both ways in are on this one sheet.
        let fromBackup = app.buttons["firstRun.restoreBackup"]
        XCTAssertTrue(fromBackup.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["firstRun.profile"].exists)
        shot("export-6-bring-back")
        fromBackup.tap()
        let confirm = app.buttons["restore.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 60))
        confirm.tap()

        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        let row = app.buttons["home.document.sanction"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "the paper did not arrive")
        XCTAssertTrue(row.label.contains("In Hub"), row.label)
        row.tap()
        XCTAssertTrue(app.buttons["home.documentViewer.share"].waitForExistence(timeout: 30), "the paper does not open")
    }

    /// The system's own "Save to Files" takes a folder.
    @MainActor func testTheFilePickerSavesTheFolder() {
        let app = launch(["-HubDemoRich"])
        openSettings(app)
        openExport(app)
        app.buttons["export.now"].tap()
        let move = app.buttons["Move"].firstMatch, save = app.buttons["Save"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 30) || save.waitForExistence(timeout: 30), app.debugDescription)
        shot("export-5-picker")
        (move.exists ? move : save).tap()
        // Each export carries its time, so a folder an earlier run left is not asked about. Files' own
        // "Replace" question is outside what this test can query (29 Dec 2026).
        let saved = element("export.done", in: app)
        if !saved.waitForExistence(timeout: 30) { shot("export-fail-picker") }
        XCTAssertTrue(saved.exists, app.debugDescription)
    }
}
