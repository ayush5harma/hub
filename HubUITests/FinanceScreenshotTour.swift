import XCTest

/// Opt-in visual QA of the redesigned Finance pages on the fictional -HubDemoRich seed (see
/// ScreenshotTourCase). Records the Finance page and each category page, with and without scrolling.
final class FinanceScreenshotTour: ScreenshotTourCase {
    @MainActor private func openFinance() -> XCUIApplication {
        let app = launchApp(["-HubDemoRich", "-HubCardsEphemeral", "-HubCardsStubBridge"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        switchTab("Finance", in: app)
        _ = app.buttons["finance.card.cash"].waitForExistence(timeout: 20)
        return app
    }

    @MainActor func testRecordFinancePages() throws {
        let app = openFinance()
        shot("finance-01-top", app)
        app.swipeUp()
        shot("finance-02-middle", app)
        app.swipeUp()
        shot("finance-03-bottom", app)

        if open(app.buttons["roadmap.card"], in: app) {
            _ = app.otherElements["hub.chart"].waitForExistence(timeout: 10)
            shot("roadmap-01-top", app)
            app.swipeUp()
            shot("roadmap-02-sections", app)
            app.swipeUp()
            shot("roadmap-03-months", app)
            app.swipeUp()
            app.swipeUp()
            shot("roadmap-04-bottom", app)
            let alerts = app.buttons["roadmap.alerts"]
            if open(alerts, in: app) {
                settle(app.navigationBars["Roadmap alerts"])
                shot("roadmap-05-alerts-sheet", app)
                app.buttons["Done"].tap()
            }
            back(app)
        }
        if open(app.buttons["finance.repayment"], in: app) {
            _ = app.otherElements["hub.chart"].waitForExistence(timeout: 10)
            shot("loan-01-top", app)
            let full = app.segmentedControls.buttons["Full term"]
            if full.exists { full.tap(); shot("loan-02-full-term", app) }
            app.swipeUp()
            shot("loan-03-goal-plans", app)
            app.swipeUp()
            shot("loan-04-loan-tools", app)
            app.swipeUp()
            app.swipeUp()
            shot("loan-05-bottom", app)
            back(app)
        }
        if open(app.buttons["cards.card"], in: app) {
            shot("cards-01-top", app)
            app.swipeUp()
            shot("cards-02-tools", app)
            let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cards.summary.'")).firstMatch
            if open(card, in: app) {
                _ = app.otherElements["hub.chart"].waitForExistence(timeout: 10)
                shot("card-01-top", app)
                app.swipeUp()
                shot("card-02-sections", app)
                app.swipeUp()
                shot("card-03-more", app)
                back(app)
            }
            back(app)
        }
        if open(app.buttons["finance.holdings"], in: app) {
            shot("holdings-01-top", app)
            app.swipeUp()
            shot("holdings-02-lots", app)
            back(app)
        }
    }

    /// Every page the redesign changed, a few screens of each, for looking at by eye. Text size comes from
    /// TEST_RUNNER_HUB_CONTENT_SIZE, dark from the simulator's own appearance.
    @MainActor func testRecordRedesignedPages() throws {
        let app = openFinance()
        record("finance", app, screens: 3)
        let pages = [("roadmap", "roadmap.card"), ("loan", "finance.repayment"), ("cards", "cards.card"),
                     ("investments", "finance.holdings"), ("tax", "finance.card.tax"), ("held", "finance.card.held")]
        for (name, row) in pages {
            switchTab("Finance", in: app)
            guard open(app.buttons[row], in: app) else { XCTFail("\(row) cannot be reached"); continue }
            record(name, app, screens: name == "roadmap" || name == "loan" ? 5 : 3)
            guard name == "cards" else { continue }
            switchTab("Finance", in: app)
            _ = open(app.buttons["cards.card"], in: app)
            if open(app.buttons["cards.summary.axis-airtel"], in: app) {
                record("card", app, screens: 2)
                for _ in 0..<3 { app.swipeDown() }
                if open(app.buttons["finance.cardDue.markPaid"], in: app) {
                    shot("card-pay-sheet", app)
                    // Left open, the sheet keeps the next page from being reached.
                    app.buttons["Cancel"].firstMatch.tap()
                }
            }
        }
    }

    @MainActor private func record(_ name: String, _ app: XCUIApplication, screens: Int) {
        sleep(1)
        if name == "roadmap" {
            // The whole chart, which the half-screen steps below cut in two.
            scrollDown(app, by: 0.3)
            shot("roadmap-chart", app)
        }
        for screen in 1...screens {
            shot("\(name)-\(screen)", app)
            if screen < screens { scrollDown(app) }
        }
    }
}
