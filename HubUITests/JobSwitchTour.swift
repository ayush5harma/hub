import XCTest

/// Opt-in screenshots of the job pages on the demo seed: the page with what the stub hub found, the paste
/// box and its review, the pay page, and the page with no hub.
final class JobSwitchTour: ScreenshotTourCase {
    @MainActor private func openPage(_ arguments: [String], message: String? = nil) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich"] + arguments
        if let size = ProcessInfo.processInfo.environment["HUB_CONTENT_SIZE"], !size.isEmpty {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        if let message { app.launchEnvironment["HubTestJobLeads"] = message }
        app.launch()
        app.openArea("Finance")
        _ = open(app.descendants(matching: .any)["finance.jobSwitch.row"].firstMatch, in: app,
                 settleOn: app.descendants(matching: .any)["finance.jobSwitch.headline"].firstMatch)
        sleep(3)
        return app
    }

    @MainActor func testJobPages() {
        let app = openPage(["-HubCardsStubBridge", "-HubJobStub"], message: "Two roles a friend sent me")
        shot("01-page", app)
        for number in 2...4 {
            scrollDown(app)
            shot("0\(number)-page", app)
        }
        app.descendants(matching: .any)["finance.jobSwitch.update"].firstMatch.tap()
        sleep(1)
        shot("05-update-menu", app)
        app.buttons["Paste jobs"].firstMatch.tap()
        sleep(2)
        shot("06-paste", app)
        tapFirst(app.buttons["finance.jobSwitch.paste.read"], in: app)
        sleep(3)
        shot("07-review", app)
        scrollDown(app)
        shot("08-review", app)
        dismissSheet(app)
        if open(app.descendants(matching: .any)["finance.jobSwitch.pay"].firstMatch, in: app) { shot("09-pay", app) }
    }

    @MainActor func testWithoutAHub() {
        let app = openPage([])
        tapFirst(app.buttons["finance.jobSwitch.search.find"], in: app)
        sleep(2)
        shot("10-no-hub", app)
    }
}
