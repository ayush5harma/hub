import XCTest

/// Back up, start again as on a reinstalled phone, restore. The sandbox stands in for the app's
/// container and `-HubBackupFile` for the share sheet and the file picker.
final class BackupFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let file = "ui-" + UUID().uuidString.prefix(8)

    @MainActor private func launch(_ extra: [String], sandbox: String) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubBackupSandbox", sandbox, "-HubPlanEphemeral", sandbox, "-HubCardsEphemeral",
                                "-HubBackupFile", file] + extra
        app.launch()
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String, _ app: XCUIApplication) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func openBackup(_ app: XCUIApplication) {
        let avatar = app.buttons["hub.avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 40))
        avatar.tap()
        XCTAssertTrue(app.buttons["settings.done"].waitForExistence(timeout: 30))
        // Scroll before asking whether the row exists: a Form builds a row only as it nears the screen, and at the
        // largest text size this one starts pages down (waiting for it first failed every run, 26 Dec 2026).
        let row = app.buttons["settings.backup"]
        XCTAssertTrue(app.reveal(row))
        shot("settings", app)
        row.tap()
        XCTAssertTrue(app.buttons["backup.now"].waitForExistence(timeout: 30))
    }

    @MainActor private func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        field.typeText(text)
    }

    @MainActor func testBackUpReinstallAndRestoreWithAPassword() {
        var app = launch([], sandbox: "first-" + file)
        let avatar = app.buttons["hub.avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 40))
        avatar.tap()
        let name = app.textFields["settings.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30))
        name.tap()
        name.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        name.typeText("Meera Rao\n")
        app.buttons["settings.done"].tap()

        openBackup(app)
        XCTAssertEqual(app.staticTexts["backup.status"].label, "Not backed up yet")
        shot("backup-never", app)
        // A password is asked for unless it is switched off.
        XCTAssertFalse(app.buttons["backup.now"].isEnabled)
        type("open sesame 42", into: app.secureTextFields["backup.password"])
        type("open sesame 42\n", into: app.secureTextFields["backup.passwordAgain"])
        let now = app.buttons["backup.now"]
        XCTAssertTrue(app.reveal(now))
        now.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.notice"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["backup.status"].label.hasPrefix("Last backup"))
        shot("backup-done", app)
        app.terminate()

        // A new phone: nothing in the container, no settings.
        app = launch(["-HubBackupWipe", "-HubShowRestoreOffer"], sandbox: "second-" + file)
        let restore = app.buttons["firstRun.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 40))
        shot("first-run", app)
        restore.tap()
        app.buttons["firstRun.restoreBackup"].tap()
        type("wrong password", into: app.secureTextFields["restore.password"])
        app.buttons["restore.open"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["restore.problem"].firstMatch.waitForExistence(timeout: 30))
        shot("restore-wrong-password", app)
        let password = app.secureTextFields["restore.password"]
        password.tap()
        password.typeText("open sesame 42")
        app.buttons["restore.open"].tap()
        let confirm = app.buttons["restore.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["restore.date"].label.hasPrefix("Backup of "))
        shot("restore-preview", app)
        confirm.tap()

        openBackup(app)
        XCTAssertTrue(app.staticTexts["backup.status"].label.hasPrefix("Last backup"))
        XCTAssertTrue(app.reveal(app.buttons["backup.undo"]))
        shot("backup-restored", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertEqual(app.textFields["settings.name"].value as? String, "Meera Rao")
    }

    @MainActor func testStartFreshOpensTheApp() {
        let app = launch(["-HubBackupWipe", "-HubShowRestoreOffer"], sandbox: "fresh-" + file)
        let fresh = app.buttons["firstRun.fresh"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 40))
        fresh.tap()
        let next = app.buttons["firstRun.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 30))
        XCTAssertTrue(app.reveal(next))
        next.tap()
        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
    }

    @MainActor func testPagesAtTheDefaultTextSize() { pictures("default", "UICTContentSizeCategoryL") }

    @MainActor func testPagesAtTheLargestTextSize() { pictures("largest", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// Pictures of the pages on the fictional demo seed, and that each control can still be reached.
    @MainActor private func pictures(_ suffix: String, _ size: String) {
        let text = ["-UIPreferredContentSizeCategoryName", size]
        var app = launch(["-HubDemoRich"] + text, sandbox: suffix + file)
        openBackup(app)
        shot("demo-backup-\(suffix)", app)
        let protect = app.switches["backup.usePassword"]
        XCTAssertTrue(app.reveal(protect))
        protect.switches.firstMatch.tap()
        shot("demo-backup-no-password-\(suffix)", app)
        let now = app.buttons["backup.now"]
        XCTAssertTrue(app.reveal(now))
        now.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.notice"].firstMatch.waitForExistence(timeout: 30))
        app.swipeUp()
        shot("demo-backup-middle-\(suffix)", app)
        let plan = app.buttons["backup.planFile"]
        XCTAssertTrue(app.reveal(plan))
        shot("demo-backup-bottom-\(suffix)", app)
        plan.tap()
        XCTAssertTrue(app.buttons["settings.prepareExport"].waitForExistence(timeout: 30))
        shot("demo-plan-file-\(suffix)", app)
        app.terminate()

        app = launch(["-HubBackupWipe", "-HubShowRestoreOffer"] + text, sandbox: "offer-" + suffix + file)
        XCTAssertTrue(app.buttons["firstRun.restore"].waitForExistence(timeout: 30))
        shot("demo-first-run-\(suffix)", app)
        app.buttons["firstRun.restore"].tap()
        XCTAssertTrue(app.buttons["firstRun.restoreBackup"].waitForExistence(timeout: 30))
        app.buttons["firstRun.restoreBackup"].tap()
        XCTAssertTrue(app.buttons["restore.confirm"].waitForExistence(timeout: 30))
        shot("demo-restore-preview-\(suffix)", app)
    }
}
