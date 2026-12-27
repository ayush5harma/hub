import XCTest

/// Screens of the tabs on the fictional rich seed (-HubDemoRich), opt-in like every tour: Today and
/// its lists, each area tab, Search and Add a paper.
final class HubNavigationTour: ScreenshotTourCase {
    @MainActor func testRecordNavigation() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsEphemeral", "-HubCardsStubBridge"])
        settle(app.navigationBars["Today"], timeout: 30)
        sleep(1)
        shot("n01-today", app)
        scrollDown(app)
        shot("n02-today-scrolled", app)
        scrollDown(app)
        shot("n03-today-end", app)

        app.open(URL(string: "hub://today")!)
        if open(app.buttons["today.seeAll"], in: app, settleOn: app.navigationBars["To do"]) {
            shot("n04-home-to-do", app)
        }
        app.open(URL(string: "hub://today")!)
        for (index, area) in ["Home", "Finance", "Health"].enumerated() {
            app.openArea(area)
            sleep(1)
            shot("n1\(index)-\(area.lowercased())", app)
        }

        app.openArea("Home")
        app.buttons["home.menu"].firstMatch.tap()
        sleep(1)
        shot("n20-home-update-menu", app)
        app.buttons["home.menu.addPaper"].firstMatch.tap()
        settle(app.navigationBars["Add a paper"])
        shot("n21-add-a-paper", app)
        for (index, paper) in ["cardStatement", "loanStatement", "taxPapers"].enumerated() {
            let row = app.buttons["addPaper.\(paper)"]
            guard app.reveal(row) else { continue }
            row.tap()
            sleep(2)
            shot("n2\(index + 2)-\(paper)", app)
            if paper == "taxPapers" { app.buttons["tax.import.close"].firstMatch.tap() } else { back(app) }
            sleep(1)
        }
        app.buttons["addPaper.done"].firstMatch.tap()

        app.openTab("Search")
        sleep(1)
        shot("n30-search-empty", app)
        let field = app.searchFields.firstMatch
        for (index, word) in ["loan", "tax", "job"].enumerated() where field.waitForExistence(timeout: 5) {
            field.tap()
            let clear = field.buttons.firstMatch
            if clear.exists { clear.tap() }
            field.typeText(word)
            sleep(1)
            shot("n3\(index + 1)-search-\(word)", app)
        }

        app.open(URL(string: "hub://settings")!)
        settle(app.navigationBars["Settings"])
        shot("n40-settings", app)
    }
}
