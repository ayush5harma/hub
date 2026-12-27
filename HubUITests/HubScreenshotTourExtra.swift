import XCTest

/// The drill-ins HubScreenshotTour skips (from the redesign audit's throwaway AuditExtraTour), and
/// the loan, sprint and purchase screens on the fictional rich seed. Opt-in like every tour.
final class HubScreenshotTourExtra: ScreenshotTourCase {
    @MainActor func testRecordExtraDrillIns() throws {
        let app = launchApp(["-HubCardsEphemeral", "-HubCardsStubBridge"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)

        let toolsButton = app.buttons["hub.tools"]
        if toolsButton.waitForExistence(timeout: 5) {
            toolsButton.tap()
            settle(app.navigationBars["Tools"])
            shot("x00-tools-sheet", app)
            scrollDown(app)
            shot("x00b-tools-sheet-scrolled", app)
            dismissSheet(app)
        }
        if open(app.buttons["home.category.ownership"], in: app) {
            if open(app.buttons["home.purchaseRecord"], in: app) {
                shot("x01-purchase-record", app)
                scrollDown(app)
                shot("x02-purchase-record-scrolled", app)
                back(app)
            }
            back(app)
        }

        switchTab("Finance", in: app)
        if open(app.staticTexts["Bank balance"].firstMatch, in: app) { shot("x10-balances-cards", app); back(app) }
        if open(app.staticTexts["Holdings, tax lots & liquidation"].firstMatch, in: app) { shot("x11-tax-lots", app); back(app) }

        switchTab("Health", in: app)
        if open(app.staticTexts["Milestones"].firstMatch, in: app) { shot("x12-health-milestones", app); back(app) }
        if open(app.staticTexts["Plan reference"].firstMatch, in: app) { shot("x13-health-plan-reference", app); back(app) }
    }

    /// Screens that only have content on the rich seed: the loan card and planner with the payoff
    /// chart, the sprint's weight trend, the review history and milestones, Purchase record.
    @MainActor func testRecordRichDrillIns() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        if open(app.buttons["home.category.ownership"], in: app) {
            if open(app.buttons["home.purchaseRecord"], in: app) { shot("r00a-purchase-record", app); back(app) }
            back(app)
        }

        switchTab("Finance", in: app)
        scrollDown(app); scrollDown(app)
        shot("r01-finance-loan-card", app)
        scrollDown(app)
        shot("r02-finance-loan-card-2", app)
        scrollDown(app)
        shot("r03-finance-tools-holdings", app)
        if open(app.buttons["finance.repayment"], in: app) {
            shot("r04-repayment-rich", app)
            scrollDown(app)
            shot("r05-repayment-rich-2", app)
            scrollDown(app)
            shot("r06-repayment-rich-3", app)
            back(app)
        }

        switchTab("Health", in: app)
        scrollDown(app)
        shot("r07-health-trend", app)
        scrollDown(app)
        shot("r08-health-trend-2", app)
        if open(app.staticTexts["Weekly review & history"].firstMatch, in: app) { shot("r09-health-review", app); back(app) }
        if open(app.staticTexts["Milestones"].firstMatch, in: app) { shot("r10-health-milestones", app); back(app) }
    }
}
