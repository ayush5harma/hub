import XCTest

/// The update banner against the DEBUG fixture of two invented releases: the notes, Later, the Settings
/// rows, and no banner when the check is off. Nothing here reaches GitHub.
final class AppUpdateFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(fixture: String?, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub(updateFixture: fixture)
        app.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", "update-" + UUID().uuidString.prefix(8),
                                "-HubCardsStubBridge"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 60))
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor func testBannerNotesAndLater() {
        let app = launch(fixture: "newer")
        let notes = app.buttons["update.banner.whatsNew"]
        XCTAssertTrue(notes.waitForExistence(timeout: 20), "no banner for a newer release")
        XCTAssertTrue(app.staticTexts["Hub 99.0 is available"].exists)
        XCTAssertTrue(app.buttons["update.banner.update"].exists)
        XCTAssertTrue(app.buttons["update.banner.later"].exists)
        shot("update-banner")
        notes.tap()
        XCTAssertTrue(app.scrollViews["update.sheet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Sample changes"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
            "A bold sample item with inline code and a sample link")).firstMatch.exists, "marks and links read as text")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Hub 98.1")).firstMatch.exists)
        XCTAssertEqual(app.links.count, 0, "nothing in the notes can be opened")
        XCTAssertTrue(app.buttons["update.sheet.skip"].exists)
        XCTAssertTrue(app.buttons["update.sheet.releasePage"].exists)
        shot("update-sheet")
        app.navigationBars["What's New"].buttons["Done"].tap()

        let later = app.buttons["update.banner.later"]
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        later.tap()
        XCTAssertTrue(notes.waitForNonExistence(timeout: 10), "Later leaves the banner up")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 20))
        XCTAssertFalse(notes.waitForExistence(timeout: 3), "coming back to the front is not a new start")
    }

    @MainActor func testSettingsCheckShowsTheOfferAndSkipHidesIt() {
        let app = launch(fixture: "newer")
        XCTAssertTrue(app.buttons["update.banner.whatsNew"].waitForExistence(timeout: 20))
        app.buttons["hub.avatar"].tap()
        let toggle = app.switches["settings.update.automatic"]
        XCTAssertTrue(app.reveal(toggle))
        XCTAssertEqual(toggle.value as? String, "1", "on by default")
        let check = app.buttons["settings.update.check"]
        XCTAssertTrue(app.reveal(check))
        check.tap()
        let status = app.staticTexts["settings.update.status"]
        XCTAssertTrue(app.reveal(status))
        XCTAssertTrue(status.label.hasPrefix("Hub 99.0 is available"), status.label)
        shot("update-settings")
        let notes = app.buttons["settings.update.whatsNew"]
        XCTAssertTrue(app.reveal(notes))
        notes.tap()
        let skip = app.buttons["update.sheet.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        XCTAssertTrue(notes.waitForNonExistence(timeout: 10))
        XCTAssertTrue(status.label.hasPrefix("You skipped Hub 99.0"), status.label)
        app.buttons["settings.done"].tap()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["update.banner.whatsNew"].exists)
    }

    @MainActor func testNoBannerWhenTheCheckIsOff() {
        let app = launch(fixture: nil)
        XCTAssertFalse(app.buttons["update.banner.whatsNew"].waitForExistence(timeout: 5))
    }

    @MainActor func testNotesAtTheLimitOpenAndCloseWithoutStalling() {
        let app = launch(fixture: "long")
        let notes = app.buttons["update.banner.whatsNew"]
        XCTAssertTrue(notes.waitForExistence(timeout: 20))
        notes.tap()
        XCTAssertTrue(app.buttons["update.sheet.skip"].waitForExistence(timeout: 15), "the notes did not open")
        app.swipeUp()
        app.navigationBars["What's New"].buttons["Done"].tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 15), "the notes did not close")
    }

    /// The three buttons and the notes' two must be whole at the largest text size in the dark.
    @MainActor func testTheBannerAndSheetAtTheLargestTextInTheDark() {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        let app = launch(fixture: "newer", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let width = app.windows.firstMatch.frame.width
        for name in ["update.banner.whatsNew", "update.banner.update", "update.banner.later"] {
            let button = app.buttons[name]
            XCTAssertTrue(app.reveal(button), name)
            app.bringClear(button)
            XCTAssertTrue(button.frame.minX >= 0 && button.frame.maxX <= width, "\(name) \(button.frame)")
        }
        shot("update-banner-large-dark")
        let notes = app.buttons["update.banner.whatsNew"]
        XCTAssertTrue(app.reveal(notes))
        app.bringClear(notes)
        notes.tap()
        for name in ["update.sheet.skip", "update.sheet.releasePage"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 10), name)
            XCTAssertTrue(button.frame.minX >= 0 && button.frame.maxX <= width, "\(name) \(button.frame)")
        }
        shot("update-sheet-large-dark")
    }
}
