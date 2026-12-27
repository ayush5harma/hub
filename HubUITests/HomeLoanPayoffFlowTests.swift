import XCTest

/// Finance > Home loan on the fictional demo: the payoff month and goal at the top, adding and trying
/// part payments, and the ways to pay it off.
final class HomeLoanPayoffFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func openLoan(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += arguments
        app.launch()
        app.openArea("Finance")
        let row = app.buttons["finance.repayment"]
        XCTAssertTrue(app.reveal(row, attempts: 16))
        row.tap()
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor func testFirstScreenSaysWhenTheLoanEndsAndWhatToDo() {
        let app = openLoan(["-HubDemoRich"])
        let headline = element("loan.headline", in: app)
        XCTAssertTrue(headline.waitForExistence(timeout: 10))
        XCTAssertTrue(headline.label.contains("Debt-free on your plan by"), headline.label)
        XCTAssertTrue(headline.label.contains("sooner than the EMI alone"), headline.label)
        XCTAssertTrue(app.buttons["loan.goal"].isHittable)
        XCTAssertTrue(app.buttons["loan.goal"].label.hasPrefix("Goal "), app.buttons["loan.goal"].label)
        XCTAssertTrue(app.buttons["loan.add"].isHittable, "the next step is on the first screen")
        XCTAssertTrue(app.buttons["loan.update"].isHittable)
        app.buttons["loan.update"].tap()
        XCTAssertTrue(app.buttons["Upload loan statement"].waitForExistence(timeout: 5))
        app.buttons["Upload loan statement"].tap()
        XCTAssertTrue(app.buttons["home.loan.statement.import"].waitForExistence(timeout: 5))
    }

    @MainActor func testAPrepaymentIsTriedThenAddedAndShowsInThePlan() {
        let app = openLoan(["-HubDemoRich"])
        let emi = element("loan.way.emi", in: app)
        XCTAssertTrue(app.reveal(emi))
        XCTAssertTrue(emi.label.contains("than your plan"), emi.label)
        for identifier in ["loan.way.floor", "loan.way.target"] {
            let way = element(identifier, in: app)
            XCTAssertTrue(app.reveal(way), identifier)
            XCTAssertTrue(way.label.contains("Paid off"), way.label)
        }
        let tryRow = app.buttons["loan.try"]
        XCTAssertTrue(app.reveal(tryRow))
        app.bringClear(tryRow)
        tryRow.tap()
        let monthly = app.textFields["loan.try.monthly"]
        XCTAssertTrue(monthly.waitForExistence(timeout: 5))
        monthly.tap()
        monthly.typeText("15000")
        let result = element("loan.try.result", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("sooner than your plan"), result.label)
        XCTAssertTrue(element("loan.try.cash", in: app).label.contains("reserve floor"))
        let add = app.buttons["loan.try.add"]
        XCTAssertTrue(app.reveal(add))
        add.tap()
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10))
        let all = app.buttons["loan.prepayments.all"]
        XCTAssertTrue(app.reveal(all, attempts: 16))
    }

    @MainActor func testAddingAPrepaymentListsItAndItCanBeSkipped() {
        // The example plan has a loan and no prepayments yet.
        let app = openLoan([])
        let add = app.buttons["loan.add"]
        XCTAssertTrue(app.reveal(add))
        add.tap()
        let amount = app.textFields["loan.add.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("50000")
        app.buttons["loan.add.save"].tap()
        let todo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'loan.todo.loan-prepay' AND NOT identifier ENDSWITH '.done'")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 10))
        XCTAssertTrue(todo.label.contains("Prepay ₹50,000"), todo.label)
        app.bringClear(todo)
        todo.tap()
        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertFalse(todo.waitForExistence(timeout: 2), "a skipped prepayment leaves the plan")
    }

    /// The demo's roadmap has salary only to January and runs far under its floor, so the next
    /// prepayment is not suggested and the page says why.
    @MainActor func testAPrepaymentTheBalanceCannotTakeSaysWhy() {
        let app = openLoan(["-HubDemoRich"])
        let why = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'loan.todo.' AND identifier ENDSWITH '.why'")).firstMatch
        XCTAssertTrue(app.reveal(why))
        XCTAssertTrue(why.label.contains("Hold this one") && why.label.contains("floor"), why.label)
        XCTAssertTrue(app.reveal(app.buttons["loan.draws"], attempts: 16), "Loan & draws is reached from here")
    }

    /// A start with nothing: the sandbox keeps it off the simulator's own plan.
    @MainActor func testABlankPlanOffersTheLoanSetUp() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupSandbox", "noloan-" + String(UUID().uuidString.prefix(8)),
                                "-HubBackupWipe"]
        app.launch()
        let fresh = app.buttons["firstRun.fresh"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 40))
        fresh.tap()
        let proceed = app.buttons["firstRun.continue"]
        XCTAssertTrue(proceed.waitForExistence(timeout: 30))
        app.reveal(proceed)
        proceed.tap()
        XCTAssertTrue(app.buttons["hub.avatar"].firstMatch.waitForExistence(timeout: 40))
        app.openArea("Finance")
        let row = app.buttons["finance.repayment"]
        XCTAssertTrue(app.reveal(row, attempts: 16))
        row.tap()
        let setUp = app.buttons["loan.setup"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'arrives with your plan'")).firstMatch.exists)
        XCTAssertFalse(element("loan.headline", in: app).exists, "nothing is claimed without a loan")
        setUp.tap()
        XCTAssertTrue(app.navigationBars.buttons["Cancel"].waitForExistence(timeout: 10), "the loan form opens")
    }
}
