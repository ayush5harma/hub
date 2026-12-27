import XCTest

/// The one-tap loan rate lookup on the demo seed (8.4% sanctioned: a repo rate of 6% plus 2.4) against the stub
/// hub: an unchanged rate is stamped by the tap, a raised one waits for "Update rate", and Today reminds while
/// a check is due (-HubDemoRateDue).
final class LoanRateLookupFlowTests: XCTestCase {
    /// A day as the app shows and stores it, `back` days before today in the device's zone: "6 Dec 2026", "2026-12-06".
    private static func day(_ back: Int = 0) -> (text: String, iso: String) {
        let zone = TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: Calendar(identifier: .gregorian), timeZone: zone)
        let date = calendar.date(byAdding: .day, value: -back, to: Date())!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (date.formatted(style.day().month(.abbreviated).year()),
                String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))
    }

    @MainActor private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich"] + arguments
        app.launch()
        return app
    }

    @MainActor private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor private func openLoan(_ app: XCUIApplication) {
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
    }

    @MainActor func testOneTapStampsAnUnchangedRate() {
        let app = launch("-HubCardsStubBridge", "-HubRateStubDelay", "4")
        openLoan(app)
        let lookUp = app.buttons["home.loan.rate.lookup"]
        XCTAssertTrue(HomeNavigation.reveal(lookUp, in: app), "The lookup row is missing")
        let checked = element("home.loan.rateChecked", app)
        XCTAssertTrue(checked.label.contains("Not set"), checked.label)
        lookUp.tap()
        let progress = element("home.loan.rate.lookup.progress", app)
        XCTAssertTrue(progress.waitForExistence(timeout: 3), "No progress while the hub reads")
        XCTAssertTrue(progress.label.contains("Reading the central bank and Example Bank A pages"), progress.label)

        let line = element("home.loan.rate.lookup.line", app)
        XCTAssertTrue(line.waitForExistence(timeout: 15))
        XCTAssertEqual(line.label, "No change: your rate stays 8.4% a year.")
        let detail = element("home.loan.rate.lookup.detail", app)
        XCTAssertTrue(detail.label.contains("Repo 6% plus 2.4 points") && detail.label.contains("EBLR 9%")
                      && detail.label.contains("bank.example"), detail.label)
        for index in 0...1 {
            XCTAssertTrue(app.descendants(matching: .any)["home.loan.rate.lookup.source.\(index)"].firstMatch.exists)
        }
        XCTAssertFalse(app.buttons["home.loan.rate.lookup.apply"].exists)
        XCTAssertTrue(HomeNavigation.reveal(checked, in: app))
        XCTAssertTrue(checked.label.contains(Self.day().text), "The tap should record today's check: \(checked.label)")
        XCTAssertFalse(element("home.loan.rateHistory", app).exists)
    }

    @MainActor func testARaisedRateIsRecordedOnlyByUpdate() {
        let app = launch("-HubCardsStubBridge", "-HubRateStubChanged")
        openLoan(app)
        let lookUp = app.buttons["home.loan.rate.lookup"]
        XCTAssertTrue(HomeNavigation.reveal(lookUp, in: app))
        lookUp.tap()
        let apply = app.buttons["home.loan.rate.lookup.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 15), "A raised rate should offer Update rate")
        let from = Self.day(5)
        XCTAssertEqual(element("home.loan.rate.lookup.line", app).label,
                       "Repo is now 6.25%. Your rate becomes 8.65% from \(from.text).")
        XCTAssertTrue(element("home.loan.rate.inForce", app).label.contains("8.4% a year"), "Nothing saved before the tap")
        XCTAssertFalse(element("home.loan.rateHistory", app).exists)

        XCTAssertTrue(HomeNavigation.reveal(apply, in: app))
        apply.tap()
        let line = element("home.loan.rate.lookup.line", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "Rate updated to 8.65% from \(from.text).")
        XCTAssertFalse(apply.exists)
        let entry = element("home.loan.rateHistory.\(from.iso)-rate", app)
        XCTAssertTrue(HomeNavigation.reveal(entry, in: app), "The change should be in the history")
        XCTAssertTrue(entry.label.contains("8.65%") && entry.label.contains("Hub lookup")
                      && entry.label.contains("repo 6.25% (centralbank.example)"), entry.label)
        let inForce = element("home.loan.rate.inForce", app)
        XCTAssertTrue(HomeNavigation.reveal(inForce, in: app))
        XCTAssertTrue(inForce.label.contains("8.65% a year"), inForce.label)
    }

    /// Today lists a due rate check as a to-do; the row leads to Loan & draws, which looks the rate
    /// up, and once a change is recorded the to-do is gone.
    @MainActor func testTodayListsTheRateCheckWhileDue() {
        let app = launch("-HubCardsStubBridge", "-HubDemoRateDue", "-HubRateStubChanged")
        let all = app.buttons["today.seeAll"]
        XCTAssertTrue(app.reveal(all))
        all.tap()
        let row = app.buttons["todoList.loanRate:rate"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "A due check is a to-do")
        row.tap()
        let check = app.buttons["todo.detail.act"]
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        check.tap()
        XCTAssertTrue(app.navigationBars["Loan & draws"].waitForExistence(timeout: 10))
        let apply = app.buttons["home.loan.rate.lookup.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 20))
        XCTAssertTrue(HomeNavigation.reveal(apply, in: app))
        apply.tap()
        XCTAssertTrue(element("home.loan.rate.lookup.line", app).waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["To do"].waitForExistence(timeout: 10))
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "Recorded, so nothing is due")
    }

    @MainActor func testOpeningThePageLooksUpByItselfWhenDue() {
        let app = launch("-HubCardsStubBridge", "-HubDemoRateDue", "-HubRateStubChanged")
        openLoan(app)
        XCTAssertTrue(app.buttons["home.loan.rate.lookup.apply"].waitForExistence(timeout: 20),
                      "A due check should be looked up without a tap")
        let due = app.buttons["home.loan.rate.due.refresh"]
        XCTAssertTrue(HomeNavigation.reveal(due, in: app), "Still due until Update rate, with Refresh on the warning")
        XCTAssertTrue(element("home.loan.rateChecked", app).label.contains("Rate check due"))
    }

    @MainActor func testEnteringByHandStaysReachableAndWithoutAHubTheScreenSaysSo() {
        let withHub = launch("-HubCardsStubBridge")
        openLoan(withHub)
        let byHand = withHub.buttons["home.loan.rate.open"]
        XCTAssertTrue(HomeNavigation.reveal(byHand, in: withHub))
        XCTAssertTrue(byHand.label.contains("Enter it yourself"), byHand.label)
        byHand.tap()
        XCTAssertTrue(withHub.buttons["home.loan.rate.noChange"].waitForExistence(timeout: 10))
        XCTAssertTrue(withHub.textFields["home.loan.rate.value"].exists)
        withHub.terminate()

        let alone = launch()
        openLoan(alone)
        let caption = element("home.loan.rate.lookup.unavailable", alone)
        XCTAssertTrue(HomeNavigation.reveal(caption, in: alone))
        XCTAssertEqual(caption.label, "A connected Hub can look the rate up for you.")
        XCTAssertFalse(alone.buttons["home.loan.rate.lookup"].exists)
        XCTAssertTrue(alone.buttons["home.loan.rate.open"].label.contains("Check the rate"))
    }
}
