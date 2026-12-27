import XCTest

/// Opt-in screenshots of the résumé on the demo seed: the section on Job switch, the page, the sheet as it
/// asks, waits, answers and fails, and the page with copies kept.
final class ResumeTour: ScreenshotTourCase {
    @MainActor private func find(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func openPage(_ arguments: [String], shootJobs: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"] + arguments
        if let size = ProcessInfo.processInfo.environment["HUB_CONTENT_SIZE"], !size.isEmpty {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        app.launch()
        app.openArea("Finance")
        _ = open(find(app, "finance.jobSwitch.row"), in: app, settleOn: find(app, "finance.jobSwitch.headline"))
        if shootJobs {
            sleep(1)
            shot("01-job-switch", app)
        }
        _ = open(find(app, "finance.jobSwitch.resume"), in: app, settleOn: find(app, "resume.status"))
        sleep(2)
        return app
    }

    @MainActor private func ask(_ app: XCUIApplication) {
        _ = app.reveal(find(app, "resume.update.example.0"))
        find(app, "resume.update.example.0").tap()
        _ = app.reveal(find(app, "resume.update.send"))
        find(app, "resume.update.send").tap()
    }

    @MainActor func testResume() {
        let app = openPage(["-HubResumeStub", "-HubResumeStubDelay", "4"], shootJobs: true)
        shot("02-page", app)
        _ = open(find(app, "resume.update"), in: app, settleOn: find(app, "resume.update.send"))
        sleep(1)
        shot("03-ask", app)
        ask(app)
        sleep(1)
        shot("04-waiting", app)
        _ = find(app, "resume.update.summary").waitForExistence(timeout: 30)
        sleep(1)
        shot("05-answer", app)
        for number in 6...8 {
            scrollDown(app)
            shot("0\(number)-answer", app)
        }
        _ = app.reveal(find(app, "resume.update.keepMain"), attempts: 25)
        find(app, "resume.update.keepMain").tap()
        sleep(2)
        shot("09-kept", app)
        scrollDown(app)
        shot("10-earlier", app)
        for _ in 0..<4 { app.swipeDown() }
        find(app, "resume.files").tap()
        sleep(1)
        shot("11-files", app)
    }

    @MainActor func testProblems() {
        let app = openPage(["-HubResumeStub", "-HubResumeStubFail", "compile"])
        _ = open(find(app, "resume.update"), in: app, settleOn: find(app, "resume.update.send"))
        ask(app)
        _ = find(app, "resume.update.error").waitForExistence(timeout: 20)
        sleep(1)
        shot("12-build-failed", app)
        app.terminate()
        let empty = XCUIApplication.hub()
        empty.launchArguments += ["-HubDemoRich", "-HubResumeEmpty"]
        if let size = ProcessInfo.processInfo.environment["HUB_CONTENT_SIZE"], !size.isEmpty {
            empty.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        empty.launch()
        empty.openArea("Finance")
        _ = open(find(empty, "finance.jobSwitch.row"), in: empty, settleOn: find(empty, "finance.jobSwitch.headline"))
        _ = open(find(empty, "finance.jobSwitch.resume"), in: empty, settleOn: find(empty, "resume.status"))
        sleep(1)
        shot("13-empty", empty)
    }
}
