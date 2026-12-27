import XCTest

/// The loan account on the fictional demo seed: a statement balance of 40 L released plus one
/// unpaid month of interest; marking that month paid goes through the editor and the store.
final class HomeLoanAccountFlowTests: XCTestCase {
    @MainActor func testMarkingAMonthsInterestPaid() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let account = app.descendants(matching: .any)["home.loan.account"]
        XCTAssertTrue(HomeNavigation.reveal(account, in: app), "The loan account card is missing")
        XCTAssertTrue(account.label.contains("₹40,28,536.99"), account.label)
        XCTAssertTrue(account.label.contains("₹40,00,000 released + ₹28,536.99 interest added and not yet paid on that date"), account.label)
        XCTAssertFalse(account.label.contains("paid since"), account.label)
        // The unpaid month also leads the page, with its own way to mark it paid.
        let lead = app.buttons["home.loan.unpaid.interest-2.markPaid"]
        XCTAssertTrue(lead.exists, "The unpaid month should be named at the top")

        let paid = app.buttons["home.loan.interestEntry.interest-1"]
        XCTAssertTrue(HomeNavigation.reveal(paid, in: app))
        XCTAssertTrue(paid.label.contains("Paid on"), paid.label)
        let unpaid = app.buttons["home.loan.interestEntry.interest-2"]
        XCTAssertTrue(HomeNavigation.reveal(unpaid, in: app))
        XCTAssertTrue(unpaid.label.contains("Not paid yet"), unpaid.label)
        unpaid.tap()

        let mark = app.buttons["home.interestEditor.markPaid"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        mark.tap()
        let save = app.buttons["home.interestEditor.save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(HomeNavigation.reveal(unpaid, in: app))
        XCTAssertTrue(unpaid.label.contains("Paid on"), "The month should now read as paid: \(unpaid.label)")
        // The breakdown stays as on the statement's date and now says the month was paid since.
        XCTAssertTrue(account.label.contains("₹28,536.99 of it paid since"), account.label)
        XCTAssertTrue(account.label.contains("₹40,28,536.99"), "The statement's balance stays until the next statement")
        XCTAssertFalse(lead.exists, "Nothing unpaid is left to lead the page")
    }

    @MainActor func testAddingAMonthOpensAnEmptyEditor() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let add = app.buttons["home.loan.interestEntry.add"]
        XCTAssertTrue(HomeNavigation.reveal(add, in: app))
        add.tap()
        XCTAssertTrue(app.navigationBars["Add interest"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["home.interestEditor.save"].isEnabled, "No amount yet, so nothing to save")
        app.buttons["Cancel"].tap()
    }

    /// The amount is taken as typed: Save right after typing, with the keyboard still up, stores the new amount.
    @MainActor func testEditedAmountIsSavedWithoutLeavingTheField() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let row = app.buttons["home.loan.interestEntry.interest-1"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        row.tap()
        let field = app.textFields["home.interestEditor.amount"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // A tap in the middle puts the cursor at the start; tap the right end so the deletes clear the old amount.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let existing = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 2) + "1900.507")
        app.buttons["home.interestEditor.save"].tap()
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("₹1,900.51"), "The typed amount should be saved, to the paisa: \(row.label)")
    }
}

/// The floating rate on the demo seed (8.4% sanctioned, no check on record): No change records
/// today's check, then a new rate from today becomes the rate in force and joins the history.
final class HomeLoanRateFlowTests: XCTestCase {
    /// Today as the app shows and stores it: the device's zone, "6 Dec 2026" and "2026-12-06".
    private static var today: (text: String, iso: String) {
        let zone = TimeZone.current
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: Calendar(identifier: .gregorian), timeZone: zone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: Date())
        return (Date().formatted(style.day().month(.abbreviated).year()),
                String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))
    }

    /// The sanction's facts are closed until asked for.
    @MainActor private func openSanctionTerms(_ app: XCUIApplication) {
        let toggle = app.buttons["home.loan.sanction.toggle"]
        XCTAssertTrue(HomeNavigation.reveal(toggle, in: app), "The sanction terms have no row to open them")
        toggle.tap()
    }

    @MainActor func testNoChangeThenARecordedChange() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let today = Self.today

        let checked = app.descendants(matching: .any)["home.loan.rateChecked"].firstMatch
        XCTAssertTrue(HomeNavigation.reveal(checked, in: app), "The rate check row is missing")
        XCTAssertTrue(checked.label.contains("Rate checked") && checked.label.contains("Not set"), checked.label)
        let open = app.buttons["home.loan.rate.open"]
        XCTAssertTrue(HomeNavigation.reveal(open, in: app))
        open.tap()
        let noChange = app.buttons["home.loan.rate.noChange"]
        XCTAssertTrue(noChange.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["8.4% a year"].exists, "The sheet should show the rate in force")
        noChange.tap()
        XCTAssertTrue(HomeNavigation.reveal(checked, in: app))
        XCTAssertTrue(checked.label.contains("Rate checked") && checked.label.contains(today.text),
                      "No change should record today's check: \(checked.label)")
        XCTAssertFalse(app.descendants(matching: .any)["home.loan.rateHistory"].exists, "No change adds no history")

        XCTAssertTrue(HomeNavigation.reveal(open, in: app))
        open.tap()
        let save = app.buttons["home.loan.rate.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "No rate yet, so nothing to save")
        // At least 44 points each way (they measured 36 tall, Dec 2026), and the fields name themselves.
        for button in [save, app.navigationBars.buttons["Cancel"].firstMatch] {
            XCTAssertTrue(button.frame.height >= 44 && button.frame.width >= 44, "\(button.label) is \(button.frame.size)")
        }
        XCTAssertEqual(app.textFields["home.loan.rate.value"].label, "New rate")
        XCTAssertEqual(app.descendants(matching: .any)["home.loan.rate.note"].firstMatch.label, "Note")
        XCTAssertTrue(app.descendants(matching: .any)["home.loan.rate.problem"].firstMatch.exists, "The sheet should say why")
        let value = app.textFields["home.loan.rate.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("8.9")
        let note = app.descendants(matching: .any)["home.loan.rate.note"].firstMatch
        note.tap()
        note.typeText("Fictional repo change")
        XCTAssertTrue(save.isEnabled)
        save.tap()

        openSanctionTerms(app)
        let rate = app.descendants(matching: .any)["home.loan.rate"].firstMatch
        XCTAssertTrue(HomeNavigation.reveal(rate, in: app))
        XCTAssertTrue(rate.label.contains("8.9% a year") && rate.label.contains("Sanctioned at 8.4%"), rate.label)
        let entry = app.descendants(matching: .any)["home.loan.rateHistory.\(today.iso)-rate"].firstMatch
        XCTAssertTrue(HomeNavigation.reveal(entry, in: app), "The change should be in the rate history")
        XCTAssertTrue(entry.label.contains("8.9%") && entry.label.contains("Fictional repo change"), entry.label)
        XCTAssertTrue(app.descendants(matching: .any)["home.loan.rateHistory.sanction"].firstMatch.label.contains("8.4%"))
        let interest = app.descendants(matching: .any)["home.loan.interest"].firstMatch
        XCTAssertTrue(HomeNavigation.reveal(interest, in: app))
        XCTAssertTrue(interest.label.contains("₹59,333") && interest.label.contains("at 8.9%"),
                      "This month's moratorium interest is 80 L x 8.9% / 1200 = 59,333: \(interest.label)")

        // A rise during the moratorium keeps the EMI, so the bank's table now runs past the tenure.
        let schedule = app.buttons["home.loan.schedule"]
        XCTAssertTrue(HomeNavigation.reveal(schedule, in: app))
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Repayment schedule"].waitForExistence(timeout: 10))
        let rateNote = app.descendants(matching: .any)["home.loan.schedule.rateNote"].firstMatch
        XCTAssertTrue(rateNote.waitForExistence(timeout: 10))
        XCTAssertTrue(rateNote.label.contains("The EMI stays ₹76,250") && rateNote.label.contains("later than the sanction's tenure")
                      && rateNote.label.contains("Keeping the original end date would need an EMI of about"), rateNote.label)
    }

    @MainActor func testAMistakenChangeIsDeletedAfterAConfirmation() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let today = Self.today

        // The glance card leads the page, so the rate is one tap from the top.
        let glanceRate = app.buttons["home.loan.glance.rate"]
        XCTAssertTrue(glanceRate.waitForExistence(timeout: 10) && glanceRate.isHittable, "The glance card should lead the page")
        XCTAssertTrue(glanceRate.label.contains("8.4% a year") && glanceRate.label.contains("As sanctioned"), glanceRate.label)
        glanceRate.tap()
        let value = app.textFields["home.loan.rate.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 10))
        value.tap()
        value.typeText("9.9")
        app.buttons["home.loan.rate.save"].tap()
        XCTAssertTrue(glanceRate.waitForExistence(timeout: 10))
        XCTAssertTrue(glanceRate.label.contains("9.9% a year") && glanceRate.label.contains("Since \(today.text)"), glanceRate.label)
        openSanctionTerms(app)
        let rate = app.descendants(matching: .any)["home.loan.rate"].firstMatch
        XCTAssertTrue(HomeNavigation.reveal(rate, in: app))
        XCTAssertTrue(rate.label.contains("9.9% a year"), rate.label)

        // The page's history cannot swipe (a card stack); its Edit opens the sheet, whose rows can.
        let edit = app.buttons["home.loan.rateHistory.edit"]
        XCTAssertTrue(HomeNavigation.reveal(edit, in: app), "The rate history should offer Edit")
        edit.tap()
        let row = app.descendants(matching: .any)["home.loan.rate.history.\(today.iso)-rate"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The sheet should list the change")
        if !row.isHittable { app.swipeUp() }
        row.swipeLeft()
        let delete = app.buttons["home.loan.rateHistory.delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Swiping should offer Delete")
        delete.tap()
        let confirm = app.buttons["home.loan.rateHistory.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete should ask first")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["8.4% a year"].waitForExistence(timeout: 5), "The sanction's rate is back in force")
        XCTAssertFalse(row.exists, "The change is gone from the sheet")
        app.buttons["Cancel"].firstMatch.tap()

        XCTAssertTrue(HomeNavigation.reveal(rate, in: app))
        XCTAssertTrue(rate.label.contains("8.4% a year") && !rate.label.contains("Sanctioned at"), rate.label)
        XCTAssertFalse(app.descendants(matching: .any)["home.loan.rateHistory"].exists, "No change left, so no history")
    }
}

/// Opt-in screenshots of the loan account card and the interest editor (see ScreenshotTourCase).
final class HomeLoanAccountTour: ScreenshotTourCase {
    @MainActor func testRecordLoanAccount() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        guard HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app) else { return }
        let account = app.descendants(matching: .any)["home.loan.account"]
        guard HomeNavigation.reveal(account, in: app) else { return }
        sleep(1)
        shot("account-01-card", app)
        app.swipeUp(); sleep(1)
        shot("account-02-rows", app)
        let unpaid = app.buttons["home.loan.interestEntry.interest-2"]
        if HomeNavigation.reveal(unpaid, in: app) {
            unpaid.tap()
            sleep(1)
            shot("account-03-editor", app)
        }
    }
}
