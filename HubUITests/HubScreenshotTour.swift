import XCTest

/// Opt-in visual QA (see ScreenshotTourCase): walks the main surfaces on the bundled example seed
/// and writes PNGs. HubScreenshotTourExtra adds the drill-ins this tour skips and the same walk on
/// the fictional rich seed (-HubDemoRich).
final class HubScreenshotTour: ScreenshotTourCase {
    @MainActor func testRecordMainSurfaces() throws {
        recordMainSurfaces(launchApp())
    }

    /// The same walk on the fictional rich seed: Health, the loan chart and the lists have content.
    @MainActor func testRecordRichMainSurfaces() throws {
        recordMainSurfaces(launchApp(["-HubDemoRich", "-HubCardsStubBridge"]), prefix: "rich-")
    }

    /// The main walk; the rich-seed test runs it again with a prefix.
    @MainActor func recordMainSurfaces(_ app: XCUIApplication, prefix: String = "") {
        let shot: (String, XCUIApplication) -> Void = { name, app in self.shot(prefix + name, app) }
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        shot("01-home", app)
        scrollDown(app)
        shot("02-home-scrolled", app)
        scrollDown(app)
        shot("03-home-bottom", app)

        if open(app.buttons["home.category.ownership"], in: app) {
            if open(app.buttons["home.purchaseRecord"], in: app) {
                shot("04-purchase-record", app)
                scrollDown(app)
                shot("05-purchase-record-scrolled", app)
                back(app)
            }
            back(app)
        }

        switchTab("Finance", in: app)
        shot("08-finance", app)
        scrollDown(app)
        shot("09-finance-scrolled", app)
        if open(app.buttons["finance.repayment"], in: app) {
            shot("10-repayment", app)
            scrollDown(app)
            shot("11-repayment-scrolled", app)
            back(app)
        }

        switchTab("Health", in: app)
        shot("12-health", app)
        scrollDown(app)
        shot("13-health-scrolled", app)
        scrollDown(app)
        shot("14-health-bottom", app)
        if open(app.buttons["health.routines.toggle"], in: app, settleOn: app.navigationBars["Today"]) {
            shot("15-health-today", app)
            back(app)
        }

        switchTab("Home", in: app)
        app.open(URL(string: "hub://connections")!)
        if app.navigationBars["Connections"].waitForExistence(timeout: 10) {
            shot("17-connections", app)
            back(app)
        }
    }

    @MainActor func testRecordRoadmapSurfaces() throws {
        let app = launchApp()
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        switchTab("Finance", in: app)
        shot("roadmap-01-finance", app)
        guard open(app.buttons["roadmap.card"], in: app) else {
            XCTFail("The roadmap card was not reachable from Finance")
            return
        }
        shot("roadmap-02-top", app)
        scrollDown(app)
        shot("roadmap-03-months", app)
        scrollDown(app)
        shot("roadmap-04-months-2", app)
        scrollDown(app)
        scrollDown(app)
        shot("roadmap-05-assumptions-alerts", app)
        let alerts = app.buttons["roadmap.alerts"]
        if alerts.exists && alerts.isHittable {
            alerts.tap()
            settle(app.navigationBars.firstMatch)
            sleep(1)
            shot("roadmap-06-alerts-sheet", app)
        }
    }

    /// Cards on the example seed with the stub hub and the synthetic statement; nothing is saved
    /// outside a temporary directory (-HubCardsEphemeral).
    @MainActor func testRecordCardsSurfaces() throws {
        // The first extraction comes back short, so the review shows its warning before a run again.
        let app = launchApp(["-HubCardsEphemeral", "-HubCardsStubBridge", "-HubCardsTestStatement", "-HubCardsStubShortRows", "1"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        switchTab("Finance", in: app)
        shot("cards-01-finance", app)
        guard open(app.buttons["cards.card"], in: app) else {
            XCTFail("The cards card was not reachable from Finance")
            return
        }
        shot("cards-02-list", app)
        scrollDown(app)
        shot("cards-03-list-scrolled", app)
        if open(app.buttons["cards.summary.axis-airtel"], in: app) {
            shot("cards-04-detail", app)
            scrollDown(app)
            shot("cards-05-detail-scrolled", app)
            back(app)
        }
        if open(app.buttons["cards.advisor"], in: app) {
            shot("cards-06-which-card", app)
            scrollDown(app)
            shot("cards-06b-which-card-food", app)
            back(app)
        }
        if open(app.buttons["cards.import"], in: app) {
            tapFirst(app.buttons["cards.import.fixture"], in: app)
            let password = app.secureTextFields["cards.import.password"]
            if password.waitForExistence(timeout: 5) {
                shot("cards-07-import-password", app)
                password.tap()
                password.typeText("fixture")
                tapFirst(app.buttons["cards.import.unlock"], in: app)
                shot("cards-08-import-summary", app)
                if open(app.buttons["cards.import.send"], in: app) {
                    confirmFirstSend(app)
                    _ = app.descendants(matching: .any)["cards.import.short"].waitForExistence(timeout: 20)
                    shot("cards-09-import-review-short", app)
                    scrollDown(app)
                    shot("cards-09b-import-review-short-rows", app)
                    scrollDown(app)
                    shot("cards-09c-import-review-short-save", app)
                    // Back to the top and settled first: a tap during a scroll's deceleration only stops it.
                    for _ in 0..<3 { app.swipeDown() }
                    sleep(1)
                    if open(app.buttons["cards.import.runAgain"], in: app) {
                        _ = app.staticTexts["Reconciles with the printed total due"].waitForExistence(timeout: 20)
                        shot("cards-09d-import-review", app)
                        scrollDown(app)
                        shot("cards-09e-import-review-rows", app)
                    }
                }
            }
            back(app)
        }
        let rules = app.staticTexts["Rules"].firstMatch
        if open(rules, in: app) {
            tapFirst(app.buttons["cards.rules.refresh"], in: app)
            _ = app.descendants(matching: .any)["cards.rules.proposal.axis-airtel"].waitForExistence(timeout: 20)
            shot("cards-10-rules-proposal", app)
            scrollDown(app)
            shot("cards-11-rules-status", app)
        }
    }

    /// After a saved import: the review of a statement in credit (signs corrected), then the Cards
    /// list and card detail with that statement in, whose cycle is still inside its credit lag.
    @MainActor func testRecordCardsAfterImport() throws {
        let app = launchApp(["-HubCardsEphemeral", "-HubCardsStubBridge", "-HubCardsTestStatement", "-HubCardsStubCreditBalance"])
        _ = app.navigationBars["Home"].waitForExistence(timeout: 60)
        switchTab("Finance", in: app)
        guard open(app.buttons["cards.card"], in: app), open(app.buttons["cards.import"], in: app) else {
            XCTFail("Import was not reachable from Finance")
            return
        }
        tapFirst(app.buttons["cards.import.fixture"], in: app)
        let password = app.secureTextFields["cards.import.password"]
        guard password.waitForExistence(timeout: 5) else { return XCTFail("The synthetic statement did not ask for its password") }
        password.tap()
        password.typeText("fixture")
        tapFirst(app.buttons["cards.import.unlock"], in: app)
        guard open(app.buttons["cards.import.send"], in: app) else { return XCTFail("Send was not reachable") }
        confirmFirstSend(app)
        _ = app.descendants(matching: .any)["cards.import.signsCorrected"].waitForExistence(timeout: 20)
        shot("cards-after-01-review-signs-corrected", app)
        scrollDown(app)
        shot("cards-after-02-review-rows", app)
        guard open(app.buttons["cards.import.save"], in: app) else { return XCTFail("Save was not reachable") }
        back(app)
        shot("cards-after-03-list", app)
        if open(app.buttons["cards.summary.axis-airtel"], in: app) {
            shot("cards-after-04-detail", app)
            scrollDown(app)
            shot("cards-after-05-detail-statements", app)
            scrollDown(app)
            shot("cards-after-06-detail-rows", app)
            scrollDown(app)
            shot("cards-after-07-detail-rules", app)
        }
    }
}

/// The first send on a simulator stops on the screen that shows the text.
@MainActor private func confirmFirstSend(_ app: XCUIApplication) {
    let confirm = app.buttons["cards.import.confirmSend"]
    if confirm.waitForExistence(timeout: 3) { confirm.tap() }
}
