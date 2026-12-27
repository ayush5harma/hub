import XCTest

/// The short tour the integration is checked by: Today, each area tab and one category page per
/// area, on the fictional rich seed. The area tours cover every page; this one is quick enough to
/// run in every mode after each merge.
final class IntegratedTour: ScreenshotTourCase {
    @MainActor func testRecordIntegratedScreens() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        settle(app.navigationBars["Today"], timeout: 60)
        shot("i01-today", app)
        scrollDown(app)
        shot("i02-today-scrolled", app)

        let areas: [(name: String, category: String, title: String)] = [
            ("Home", "status", "House status"), ("Finance", "home-loan", "Home loan"), ("Health", "today", "Today"),
        ]
        for (index, area) in areas.enumerated() {
            let number = 10 + index * 10
            app.openArea(area.name)
            sleep(1)
            shot("i\(number)-\(area.name.lowercased())-area", app)
            app.open(URL(string: "hub://\(area.name.lowercased())")!)
            let row = app.buttons[area.name == "Home" ? "home.category.status" : area.name == "Finance" ? "finance.repayment" : "health.routines.toggle"]
            if app.reveal(row) {
                row.tap()
                settle(app.navigationBars[area.title])
                shot("i\(number + 1)-\(area.category)", app)
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
        }
    }
}
