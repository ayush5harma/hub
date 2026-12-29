import XCTest

/// The first run's three ways in, what a blank start shows, and switching an area off.
/// `-HubFirstRun` starts blank as a release build does; the sandbox keeps the run off the
/// simulator's own plan and `-HubBackupWipe` off its settings.
final class FirstRunFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private let run = "first-" + UUID().uuidString.prefix(8)

    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupSandbox", run, "-HubBackupWipe"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["firstRun.fresh"].waitForExistence(timeout: 40))
        return app
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func flip(_ identifier: String, _ app: XCUIApplication) {
        let toggle = app.switches[identifier]
        XCTAssertTrue(app.reveal(toggle), identifier)
        toggle.switches.firstMatch.tap()
    }

    @MainActor func testStartFreshAsksWhatToKeepAndListsWhatToSetUp() {
        let app = launch()
        XCTAssertTrue(app.buttons["firstRun.sample"].exists && app.buttons["firstRun.restore"].exists)
        shot("welcome")
        app.buttons["firstRun.fresh"].tap()
        XCTAssertTrue(app.buttons["firstRun.continue"].waitForExistence(timeout: 30))
        shot("welcome-areas")
        flip("firstRun.area.health", app)
        app.reveal(app.buttons["firstRun.continue"])
        app.buttons["firstRun.continue"].tap()

        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
        XCTAssertFalse(app.hubTab("Health").exists, "an area not kept has no tab")
        let house = app.buttons["today.setup.house"]
        XCTAssertTrue(app.reveal(house))
        XCTAssertFalse(app.buttons["today.area.health"].exists)
        XCTAssertFalse(app.buttons["today.sample.leave"].exists)
        shot("today-blank")
        XCTAssertFalse(app.buttons["today.setup.card"].exists, "three at a time")
        let dismiss = app.buttons["today.setup.dismiss.house"]
        XCTAssertTrue(app.reveal(dismiss))
        app.bringClear(dismiss)
        dismiss.tap()
        XCTAssertTrue(app.buttons["today.setup.card"].waitForExistence(timeout: 10))
        XCTAssertFalse(house.exists)
        let loan = app.buttons["today.setup.loan"]
        XCTAssertTrue(app.reveal(loan))
        app.bringClear(loan)
        loan.tap()
        XCTAssertTrue(app.hubTab("Finance").isSelected, "a set-up row opens the page that adds it")
        shot("setup-loan-page")
    }

    @MainActor func testTheSampleIsShownAndLeftWithoutAnythingSaved() {
        let app = launch()
        app.buttons["firstRun.sample"].tap()
        let leave = app.buttons["today.sample.leave"]
        XCTAssertTrue(leave.waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["today.sample.tour"].exists)
        XCTAssertFalse(app.buttons["today.setup.house"].exists)
        shot("today-sample")
        app.openArea("Home")
        shot("home-sample")
        app.openArea("Today")
        XCTAssertTrue(app.reveal(leave))
        app.bringClear(leave)
        leave.tap()
        XCTAssertTrue(app.buttons["firstRun.sample"].waitForExistence(timeout: 30), "nothing was saved, so it asks again")
    }

    @MainActor func testRestoreOffersABackupOrAProfile() {
        let app = launch()
        app.buttons["firstRun.restore"].tap()
        XCTAssertTrue(app.buttons["firstRun.restoreBackup"].waitForExistence(timeout: 30))
        shot("welcome-restore")
        app.buttons["firstRun.profile"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["profile.import"].firstMatch.waitForExistence(timeout: 30))
    }

    /// The profile door: an import that succeeds ends first run on Today.
    @MainActor func testImportingAProfileEndsOnToday() throws {
        try UISourceTree.require("template/profile")
        let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../template/profile").standardizedFileURL
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupSandbox", run, "-HubBackupWipe"]
        app.launchEnvironment["HubTestProfileFolder"] = template.path
        app.launch()
        let restore = app.buttons["firstRun.restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 40))
        restore.tap()
        XCTAssertTrue(app.buttons["firstRun.profile"].waitForExistence(timeout: 30))
        app.buttons["firstRun.profile"].tap()
        XCTAssertTrue(app.buttons["profile.choose"].waitForExistence(timeout: 30))
        app.buttons["profile.choose"].tap()
        let confirm = app.buttons["profile.confirm"]
        XCTAssertTrue(app.reveal(confirm))
        app.bringClear(confirm)
        confirm.tap()
        let go = app.buttons["profile.continue"]
        XCTAssertTrue(app.reveal(go))
        app.bringClear(go)
        shot("welcome-imported")
        go.tap()
        XCTAssertTrue(app.staticTexts["today.headline"].waitForExistence(timeout: 40))
        XCTAssertFalse(app.buttons["firstRun.fresh"].exists)
        shot("today-imported")
    }

    /// The new screens at the largest text size: each control can still be reached.
    @MainActor func testTheNewScreensAtTheLargestTextSize() {
        let text = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        var app = launch(text)
        shot("largest-welcome")
        let fresh = app.buttons["firstRun.fresh"]
        XCTAssertTrue(app.reveal(fresh))
        fresh.tap()
        XCTAssertTrue(app.switches["firstRun.area.home"].waitForExistence(timeout: 30))
        shot("largest-welcome-areas")
        let next = app.buttons["firstRun.continue"]
        XCTAssertTrue(app.reveal(next))
        next.tap()
        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
        let house = app.buttons["today.setup.house"]
        XCTAssertTrue(app.reveal(house))
        app.bringClear(house)
        shot("largest-today-blank")
        XCTAssertTrue(app.reveal(app.buttons["today.setup.dismiss.house"]))
        app.terminate()

        app = launch(text)
        let sample = app.buttons["firstRun.sample"]
        XCTAssertTrue(app.reveal(sample))
        sample.tap()
        XCTAssertTrue(app.buttons["today.sample.leave"].waitForExistence(timeout: 40))
        shot("largest-today-sample")
        app.buttons["hub.avatar"].firstMatch.tap()
        let areas = app.buttons["settings.areas"]
        XCTAssertTrue(app.reveal(areas))
        areas.tap()
        XCTAssertTrue(app.switches["areas.home"].waitForExistence(timeout: 30))
        shot("largest-settings-areas")
    }

    @MainActor func testSwitchingAnAreaOffRemovesItEverywhere() {
        let app = launch()
        app.buttons["firstRun.sample"].tap()
        let avatar = app.buttons["hub.avatar"].firstMatch
        XCTAssertTrue(avatar.waitForExistence(timeout: 40))
        // The choice outlives the launch, so the settings are emptied again however this test ends.
        addTeardownBlock { @MainActor in
            let clean = XCUIApplication.hub()
            clean.launchArguments += ["-HubBackupSandbox", "areas-clean", "-HubBackupWipe"]
            clean.launch()
            _ = clean.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 30)
            clean.terminate()
        }
        XCTAssertTrue(app.hubTab("Finance").exists)
        avatar.tap()
        let areas = app.buttons["settings.areas"]
        XCTAssertTrue(app.reveal(areas))
        areas.tap()
        flip("areas.money", app)
        shot("settings-areas")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["settings.done"].tap()
        XCTAssertFalse(app.hubTab("Finance").exists)
        XCTAssertFalse(app.buttons["today.area.finance"].exists)
        let money = NSPredicate(format: "identifier BEGINSWITH %@", "today.todo.roadmap:")
        XCTAssertFalse(app.buttons.matching(money).firstMatch.exists, "no money to-do with money off")
        shot("today-without-money")
        app.openTab("Search")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("roadmap")
        XCTAssertFalse(app.buttons["search.result.page.roadmap"].waitForExistence(timeout: 3))
    }
}
