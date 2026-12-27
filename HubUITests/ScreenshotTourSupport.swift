import XCTest

/// Shared plumbing for the opt-in screenshot tours. A tour is skipped unless the runner receives
/// HUB_SCREENSHOT_DIR (pass TEST_RUNNER_HUB_SCREENSHOT_DIR=/path to xcodebuild), so ordinary test
/// runs stay fast. HUB_CONTENT_SIZE (a UIContentSizeCategory name) applies to every launch;
/// appearance is the simulator's own (scripts/screenshot_tour.sh switches it between runs).
/// Tours assert nothing about content, so the same tour can record a build before and after a
/// design change.
class ScreenshotTourCase: XCTestCase {
    private(set) var directory: URL?

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["HUB_SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_HUB_SCREENSHOT_DIR to record screenshots")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        continueAfterFailure = true
    }

    /// Every tour launch starts from the bundled seed in a temporary plan directory, so one test's
    /// edits (or an earlier run's) never show up in another test's screenshots.
    @MainActor func launchApp(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "tour-" + UUID().uuidString.prefix(8)]
        // simctl ui content_size is unreliable on some hosts; a launch argument sets Dynamic Type directly.
        if let size = ProcessInfo.processInfo.environment["HUB_CONTENT_SIZE"], !size.isEmpty {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    @MainActor func shot(_ name: String, _ app: XCUIApplication) {
        guard let directory else { return }
        let bytes = XCUIScreen.main.screenshot().pngRepresentation
        try? bytes.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
    }

    /// Waits until the element stops moving: a sheet shot straight after the tap catches it
    /// mid-presentation (the audit's 18-tools was half way up the screen).
    @MainActor func settle(_ element: XCUIElement, timeout: TimeInterval = 6) {
        guard element.waitForExistence(timeout: timeout) else { return }
        let deadline = Date().addingTimeInterval(timeout)
        var last = element.frame
        var stableReads = 0
        while Date() < deadline, stableReads < 2 {
            usleep(200_000)
            let now = element.frame
            stableReads = now == last ? stableReads + 1 : 0
            last = now
        }
    }

    /// Scrolls about half a screen with no fling: a drag from the trailing margin (clear of cards
    /// and charts) that holds before lifting, so a tour lands on the same offset every run. A plain
    /// swipeUp flings a varying distance: between two runs of an unchanged UI on 16 Nov, 237 of
    /// 279 shots differed, nearly all by scroll offset.
    @MainActor func scrollDown(_ app: XCUIApplication, by fraction: CGFloat = 0.55) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.8))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.8 - fraction))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(800), thenHoldForDuration: 0.4)
        sleep(1)
    }

    /// A root tab on either idiom (`hubTab`); an area is taken back to its root.
    @MainActor func switchTab(_ name: String, in app: XCUIApplication) {
        if ["Home", "Finance", "Health"].contains(name) { app.openArea(name); return }
        let tab = app.hubTab(name)
        if tab.waitForExistence(timeout: 3) { tab.tap() }
        _ = app.navigationBars[name].waitForExistence(timeout: 10)
    }

    /// Scrolls up, then down, until the element is hittable, then taps it.
    @MainActor @discardableResult func open(_ element: XCUIElement, in app: XCUIApplication, settleOn destination: XCUIElement? = nil) -> Bool {
        for _ in 0..<5 {
            if element.exists && element.isHittable { break }
            app.swipeDown()
        }
        for _ in 0..<14 {
            if element.exists && element.isHittable { break }
            app.swipeUp()
        }
        guard element.exists && element.isHittable else { return false }
        element.tap()
        if let destination { settle(destination) } else { sleep(1) }
        return true
    }

    @MainActor func tapFirst(_ element: XCUIElement, in app: XCUIApplication) {
        guard element.waitForExistence(timeout: 3) else { return }
        element.tap()
        sleep(1)
    }

    @MainActor func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.element(boundBy: 0)
        if button.exists { button.tap() }
        sleep(1)
    }

    /// Dismisses a sheet through its Done or Cancel button, whichever it has.
    @MainActor func dismissSheet(_ app: XCUIApplication) {
        for title in ["Done", "Cancel"] {
            let button = app.navigationBars.buttons[title].firstMatch
            if button.exists { button.tap(); sleep(1); return }
        }
        app.swipeDown(velocity: .fast)
        sleep(1)
    }
}
