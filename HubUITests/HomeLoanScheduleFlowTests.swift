import XCTest

/// The bank's repayment schedule on the fictional demo seed (80 L at 8.4%, 12 months' moratorium,
/// EMI 76,250): Loan & draws leads with the bank's monthly interest, labels the drawn-amount
/// estimate, and opens the month-by-month table; Finance > Home loan links the same page.
final class HomeLoanScheduleFlowTests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        return app
    }

    @MainActor func testLoanAndDrawsLeadsWithTheBanksFigureAndOpensTheSchedule() {
        let app = launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let card = app.descendants(matching: .any)["home.loan.interest"]
        XCTAssertTrue(HomeNavigation.reveal(card, in: app), "The interest card is missing")
        XCTAssertTrue(card.label.contains("Bank's schedule"), card.label)
        XCTAssertTrue(card.label.contains("₹56,000"), "80 L x 8.4% / 1200 is 56,000 a month: \(card.label)")
        XCTAssertTrue(card.label.contains("drawn so far")
                      && (card.label.contains("Estimated") || card.label.contains("applied by the bank")),
                      "The figure on what is drawn must say where it is from: \(card.label)")

        let row = app.buttons["home.loan.schedule"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        XCTAssertTrue(app.navigationBars["Repayment schedule"].waitForExistence(timeout: 10))
        let summary = app.descendants(matching: .any)["home.schedule.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("₹86,72,000"), "Due when EMIs start: 80 L plus 12 x 56,000: \(summary.label)")
        XCTAssertTrue(summary.label.contains("× 227"), summary.label)
        XCTAssertTrue(app.descendants(matching: .any)["home.schedule.month.0"].exists)
        let firstEMI = app.descendants(matching: .any)["home.schedule.month.13"]
        XCTAssertTrue(HomeNavigation.reveal(firstEMI, in: app), "The first EMI row is missing")
        XCTAssertTrue(firstEMI.label.contains("₹76,250") && firstEMI.label.contains("₹60,704"), firstEMI.label)
    }

    @MainActor func testFinanceHomeLoanLinksTheBanksSchedule() {
        let app = launch()
        app.openArea("Finance")
        let tile = app.buttons["finance.repayment"]
        XCTAssertTrue(app.reveal(tile))
        tile.tap()
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10))
        let row = app.buttons["finance.bankSchedule"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        XCTAssertTrue(app.navigationBars["Repayment schedule"].waitForExistence(timeout: 10))
    }
}

/// Opt-in screenshots of the schedule (see ScreenshotTourCase): the interest card, the page top,
/// the first EMI rows and the last year.
final class HomeLoanScheduleTour: ScreenshotTourCase {
    @MainActor func testRecordSchedule() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        guard HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app) else { return }
        let card = app.descendants(matching: .any)["home.loan.interest"]
        if HomeNavigation.reveal(card, in: app) { sleep(1); shot("schedule-01-interest-card", app) }
        let row = app.buttons["home.loan.schedule"]
        guard HomeNavigation.reveal(row, in: app) else { return }
        row.tap()
        sleep(1)
        shot("schedule-02-top", app)
        app.swipeUp(); sleep(1)
        shot("schedule-03-moratorium", app)
        app.swipeUp(); app.swipeUp(); sleep(1)
        shot("schedule-04-emis", app)
        for _ in 0..<60 { app.swipeUp(velocity: .fast) }
        sleep(1)
        shot("schedule-05-end", app)
    }
}
