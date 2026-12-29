import XCTest

/// Backup & restore > Import a profile folder, with the invented folder in template/profile. The simulator
/// reads it straight from the repository on this Mac; `HubTestProfileFolder` and `HubTestPlanUpdate` stand in
/// for the system pickers, and the sandbox keeps the plan and cards out of the simulator's own.
final class ProfileImportFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try UISourceTree.require("template/profile")
    }

    private let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../template/profile").standardizedFileURL

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        let sandbox = "profile-" + UUID().uuidString.prefix(8)
        app.launchArguments += ["-HubBackupSandbox", sandbox, "-HubPlanEphemeral", sandbox, "-HubCardsEphemeral"] + extra
        app.launchEnvironment["HubTestProfileFolder"] = template.path
        app.launchEnvironment["HubTestPlanUpdate"] = template.appendingPathComponent("plan/updates/2027-02-01-registration-booked.json").path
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

    @MainActor private func openImport(_ app: XCUIApplication) {
        let avatar = app.buttons["hub.avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 60))
        avatar.tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 30))
        // A Form builds a row only as it nears the screen, so scroll before asking for it.
        let backup = app.buttons["settings.backup"]
        XCTAssertTrue(app.reveal(backup))
        backup.tap()
        let row = app.buttons["backup.profile"]
        XCTAssertTrue(app.reveal(row))
        row.tap()
        XCTAssertTrue(app.buttons["profile.choose"].waitForExistence(timeout: 30))
    }

    @MainActor private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor private func assertRow(_ id: String, says text: String, in app: XCUIApplication) {
        let row = element("profile.row.\(id)", in: app)
        XCTAssertTrue(app.reveal(row), id)
        XCTAssertTrue(row.label.contains(text), "\(id): \(row.label)")
    }

    @MainActor func testImportTheTemplateThenApplyItsUpdate() {
        let app = launch()
        openImport(app)
        shot("1-choose")
        app.buttons["profile.choose"].tap()

        XCTAssertTrue(element("profile.row.plan", in: app).waitForExistence(timeout: 60))
        shot("2-preview")
        assertRow("plan", says: "3 roadmap items", in: app)
        assertRow("cards", says: "2", in: app)
        assertRow("documents", says: "2", in: app)
        assertRow("resume", says: "yes", in: app)
        assertRow("hub", says: "hub.example.com", in: app)
        let confirm = app.buttons["profile.confirm"]
        XCTAssertTrue(app.reveal(confirm))
        shot("3-confirm")
        confirm.tap()
        XCTAssertTrue(element("profile.done", in: app).waitForExistence(timeout: 30))
        shot("4-imported")

        let choose = app.buttons["profile.update.choose"]
        XCTAssertTrue(app.reveal(choose))
        choose.tap()
        let apply = app.buttons["profile.update.apply"]
        XCTAssertTrue(app.reveal(apply))
        let checks = element("profile.update.checks", in: app)
        XCTAssertTrue(checks.label.contains("Makes 1 check, then changes 2 places in: Home, To-dos."), checks.label)
        shot("5-update")
        apply.tap()
        let result = element("profile.update.result", in: app)
        XCTAssertTrue(app.reveal(result))
        XCTAssertEqual(result.label, "Applied.")
        // The same file again is refused.
        XCTAssertTrue(app.reveal(choose))
        choose.tap()
        XCTAssertTrue(app.reveal(apply))
        apply.tap()
        XCTAssertTrue(app.reveal(result))
        XCTAssertTrue(result.label.hasPrefix("This update was already applied"), result.label)

        // What came in is what the app now shows, and its papers open from the app's own storage.
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let done = app.buttons["settings.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 30))
        done.tap()
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        let paper = app.buttons["home.document.loan-letter"]
        XCTAssertTrue(HomeNavigation.reveal(paper, in: app))
        XCTAssertTrue(paper.label.contains("In Hub"), paper.label)
        paper.tap()
        XCTAssertTrue(app.navigationBars["Loan sanction letter"].waitForExistence(timeout: 30))
        shot("6-document")
    }

    /// At the largest text size the preview still reaches its button.
    @MainActor func testThePreviewAtTheLargestTextSize() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openImport(app)
        shot("ax-1-choose")
        let choose = app.buttons["profile.choose"]
        XCTAssertTrue(app.reveal(choose))
        choose.tap()
        XCTAssertTrue(element("profile.row.plan", in: app).waitForExistence(timeout: 60))
        shot("ax-2-preview")
        let confirm = app.buttons["profile.confirm"]
        XCTAssertTrue(app.reveal(confirm, attempts: 30))
        XCTAssertTrue(confirm.frame.height >= 44)
        shot("ax-3-confirm")
    }
}
