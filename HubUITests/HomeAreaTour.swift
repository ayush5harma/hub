import XCTest

/// Opt-in screenshots of Home, Search and Settings on the fictional rich seed: the area page
/// and every category page, top and scrolled. Run with scripts/screenshot_tour.sh --only HomeAreaTour.
final class HomeAreaTour: ScreenshotTourCase {
    @MainActor func testRecordHomeArea() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        _ = app.navigationBars["Today"].waitForExistence(timeout: 60)
        switchTab("Home", in: app)
        sleep(1)
        shot("home-01-area", app)
        app.swipeUp(); sleep(1)
        shot("home-02-area-scrolled", app)
        app.swipeUp(); sleep(1)
        shot("home-03-area-scrolled-2", app)
        app.swipeUp(); sleep(1)
        shot("home-04-area-bottom", app)

        let pages: [(id: String, title: String, scrolls: Int)] = [
            ("status", "House status", 2), ("ownership", "Ownership", 1), ("loan-draws", "Loan & draws", 3),
            ("construction", "Construction", 3), ("todos", "To-dos", 1), ("handover", "Handover", 1),
            ("move-in", "Move-in shopping", 3),
        ]
        for (index, page) in pages.enumerated() {
            guard HomeNavigation.openCategory(page.id, title: page.title, in: app) else { continue }
            sleep(1)
            let number = String(format: "%02d", 10 + index * 5)
            shot("home-\(number)-\(page.id)", app)
            for scroll in 0..<page.scrolls {
                app.swipeUp(); sleep(1)
                shot("home-\(number)-\(page.id)-\(scroll + 2)", app)
            }
        }
        guard HomeNavigation.openPurchaseRecord(in: app) else { return }
        sleep(1)
        shot("home-60-purchase-record", app)
        for scroll in 0..<4 {
            app.swipeUp(); sleep(1)
            shot("home-60-purchase-record-\(scroll + 2)", app)
        }
    }

    @MainActor func testRecordSearchAndSettings() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        switchTab("Search", in: app)
        sleep(1)
        shot("search-01", app)
        for scroll in 0..<3 {
            scrollDown(app)
            shot("search-01-\(scroll + 2)", app)
        }
        for _ in 0..<4 { app.swipeDown() }
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("loan")
            sleep(1)
            shot("search-02-results", app)
        }
        let settings = app.navigationBars["Settings"]
        app.open(URL(string: "hub://settings")!)
        guard settings.waitForExistence(timeout: 10) else { return }
        record("settings-01", app)
        // Reached as a person does: a second link over the open sheet draws a half-made page.
        for (name, row, title) in [("connections", "settings.connections", "Connections"),
                                   ("bridge", "settings.hubConnection", "Hub connection")] {
            // Opened afresh each time: a swipe down at the top of a sheet puts the sheet away.
            app.open(URL(string: "hub://today")!)
            app.open(URL(string: "hub://settings")!)
            guard settings.waitForExistence(timeout: 10),
                  open(app.buttons[row], in: app, settleOn: app.navigationBars[title]) else { continue }
            record("\(name)-01", app)
        }
    }

    @MainActor private func record(_ name: String, _ app: XCUIApplication) {
        sleep(1)
        shot(name, app)
        for scroll in 0..<3 {
            scrollDown(app)
            shot("\(name)-\(scroll + 2)", app)
        }
    }
}
