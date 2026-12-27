import XCTest

/// Screenshots of the redesigned Health pages on the fictional -HubDemoRich seed: the area page,
/// then each page. Opt-in like every tour (see ScreenshotTourCase); it
/// asserts nothing, so the same walk records any build.
final class HubHealthTour: ScreenshotTourCase {
    @MainActor func testHealthPages() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        switchTab("Health", in: app)
        sleep(1)
        shot("01-area", app)
        scrollShots(app, prefix: "02-area", count: 3)
        for _ in 0..<6 { app.swipeDown() }

        if open(app.buttons["health.routines.toggle"], in: app, settleOn: app.navigationBars["Today"]) {
            shot("10-today", app)
            scrollShots(app, prefix: "11-today", count: 3)
            back(app)
        }
        if open(app.buttons["health.checkpoint"], in: app, settleOn: app.navigationBars["Checkpoints"]) {
            shot("30-checkpoints", app)
            scrollShots(app, prefix: "31-checkpoints", count: 2)
            for _ in 0..<4 { app.swipeDown() }
            if open(app.buttons["health.restart"], in: app, settleOn: app.navigationBars["Sprint start"]) {
                shot("32-sprint-start", app)
                dismissSheet(app)
            }
            back(app)
        }
        if open(app.buttons["health.planApps"], in: app, settleOn: app.navigationBars["Plan & apps"]) {
            shot("40-plan-apps", app)
            scrollShots(app, prefix: "41-plan-apps", count: 2)
            back(app)
        }
    }

    @MainActor private func scrollShots(_ app: XCUIApplication, prefix: String, count: Int) {
        for index in 1...count {
            app.swipeUp()
            sleep(1)
            shot("\(prefix)-\(index)", app)
        }
    }
}
