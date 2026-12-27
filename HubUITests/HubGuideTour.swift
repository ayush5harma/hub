import XCTest

/// Opt-in screenshots of the in-app help on the fictional rich seed: What's new, the Search
/// entry, the Guide's contents, the Ask Hub and privacy chapters, one area chapter, Settings >
/// Help and one page's "How to use this page". Run with scripts/screenshot_tour.sh --only HubGuideTour.
final class HubGuideTour: ScreenshotTourCase {
    @MainActor func testRecordGuide() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge", "-HubShowWhatsNew"])
        let proceed = app.buttons["whatsNew.continue"]
        settle(proceed, timeout: 60)
        sleep(1)
        shot("guide-01-whats-new", app)
        proceed.tap()
        _ = proceed.waitForNonExistence(timeout: 10)

        switchTab("Search", in: app)
        sleep(1)
        shot("guide-02-search-entry", app)
        let row = app.buttons["search.guide"]
        app.reveal(row)
        open(row, in: app, settleOn: app.navigationBars["How to use Hub"])
        sleep(1)
        shot("guide-03-contents", app)

        // The two chapters 3.1 added: Ask Hub, and what leaves the phone.
        open(app.buttons["guide.chapter.ask-hub"], in: app, settleOn: app.navigationBars["Ask Hub and Siri"])
        sleep(1)
        shot("guide-03a-ask-hub-chapter", app)
        scrollDown(app)
        shot("guide-03b-ask-hub-chapter-scrolled", app)
        back(app)
        open(app.buttons["guide.chapter.privacy"], in: app, settleOn: app.navigationBars["Your hub and privacy"])
        sleep(1)
        shot("guide-03c-privacy-chapter", app)
        scrollDown(app)
        shot("guide-03d-privacy-what-is-sent", app)
        back(app)

        open(app.buttons["guide.chapter.finance"], in: app, settleOn: app.navigationBars["Finance"])
        sleep(1)
        shot("guide-04-finance-chapter", app)
        scrollDown(app)
        sleep(1)
        shot("guide-05-finance-chapter-scrolled", app)

        let loan = app.buttons["guide.open.category-home-loan"]
        app.reveal(loan)
        open(loan, in: app, settleOn: app.navigationBars["Home loan"])
        let help = app.buttons["page.howTo"]
        app.reveal(help, attempts: 16)
        help.tap()
        sleep(1)
        shot("guide-06-page-help-home-loan", app)

        // A link rather than the avatar: after the scroll the tab bar is minimised and the
        // avatar sits on a root the Search stack is no longer showing.
        app.open(URL(string: "hub://settings")!)
        _ = app.navigationBars["Settings"].waitForExistence(timeout: 10)
        let settingsGuide = app.buttons["settings.guide"]
        app.reveal(settingsGuide)
        sleep(1)
        shot("guide-07-settings-help", app)
    }
}
