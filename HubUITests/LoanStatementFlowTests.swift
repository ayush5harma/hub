import XCTest

/// Uploading a loan account statement over the demo loan: the preview, the save, the page's figures, a second
/// upload and a file that is not a statement; and a first statement on a loan with no account. The workbook is the fictional fixture, written against the demo
/// seed's own dates, so the seed is held at its anchor day (HubDemoToday).
final class LoanStatementFlowTests: XCTestCase {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Core/Tests/HubCoreTests/Fixtures/ExampleLoanStatement.xlsx")

    override func setUpWithError() throws { try UISourceTree.require("the example loan statement") }

    @MainActor private func openLoan(uploading bytes: Data) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launchEnvironment["HubDemoToday"] = "2026-11-16"
        app.launchEnvironment["HubTestLoanStatementBase64"] = bytes.base64EncodedString()
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        return app
    }

    @MainActor private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func upload(_ app: XCUIApplication) {
        let row = app.buttons["home.loan.statement.import"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The upload row is missing")
        XCTAssertTrue(row.label.contains("keeps only the figures"), row.label)
        row.tap()
    }

    @MainActor func testUploadPreviewSaveAndUploadAgain() throws {
        let app = openLoan(uploading: try Data(contentsOf: Self.fixture))
        let account = element("home.loan.account", in: app)
        XCTAssertTrue(HomeNavigation.reveal(account, in: app))
        XCTAssertTrue(account.label.contains("₹40,28,536.99"), account.label)

        upload(app)
        let first = element("home.loan.statement.change.0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15), "No preview")
        XCTAssertTrue(first.label.contains("₹47,08,949.49"), first.label)
        let changes = (1...4).map { element("home.loan.statement.change.\($0)", in: app) }
        for (change, words) in zip(changes, ["as drawn on 10 Nov 2026", "Add November 2026 interest", "₹1,841.10 on 3 Oct 2026",
                                             "₹21,463.01 prepaid"]) {
            XCTAssertTrue(HomeNavigation.reveal(change, in: app), words)
            XCTAssertTrue(change.label.contains(words), change.label)
        }
        let recorded = element("home.loan.statement.recorded", in: app)
        XCTAssertTrue(HomeNavigation.reveal(recorded, in: app))
        XCTAssertTrue(recorded.label.contains("3"), recorded.label)
        let save = app.buttons["home.loan.statement.save"]
        XCTAssertEqual(save.label, "Save")
        save.tap()

        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(HomeNavigation.reveal(account, in: app))
        XCTAssertTrue(account.label.contains("₹47,08,949.49"), account.label)
        XCTAssertTrue(account.label.contains("₹47,00,000 released − ₹21,463.01 prepaid + ₹30,412.50 interest"), account.label)
        XCTAssertFalse(account.label.contains("come to"), "The parts should add up: \(account.label)")
        let prepaid = element("home.loan.account.prepaid", in: app)
        XCTAssertTrue(HomeNavigation.reveal(prepaid, in: app))
        XCTAssertTrue(prepaid.label.contains("₹21,463.01"), prepaid.label)
        let october = app.buttons["home.loan.interestEntry.interest-2"]
        XCTAssertTrue(HomeNavigation.reveal(october, in: app))
        XCTAssertTrue(october.label.contains("Paid on"), october.label)
        let draw = element("home.draw.draw-2", in: app)
        XCTAssertTrue(HomeNavigation.reveal(draw, in: app))
        XCTAssertTrue(draw.label.contains("Drawn"), draw.label)

        upload(app)
        let nothing = element("home.loan.statement.nothing", in: app)
        XCTAssertTrue(nothing.waitForExistence(timeout: 15))
        XCTAssertTrue(nothing.label.contains("Nothing new"), nothing.label)
        XCTAssertFalse(element("home.loan.statement.change.0", in: app).exists)
        XCTAssertFalse(app.buttons["home.loan.statement.save"].exists)
    }

    /// The example plan's loan has no account yet: the row is there all the same, and the first statement makes one.
    @MainActor func testTheFirstStatementCreatesTheLoanAccount() throws {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", UUID().uuidString, "-HubCardsStubBridge"]
        app.launchEnvironment["HubTestLoanStatementBase64"] = try Data(contentsOf: Self.fixture).base64EncodedString()
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        let account = element("home.loan.account", in: app)
        XCTAssertFalse(account.exists)

        upload(app)
        let first = element("home.loan.statement.change.0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15), "No preview")
        XCTAssertEqual(first.label, "Balance: ₹47,08,949.49 on 30 Nov 2026")
        app.buttons["home.loan.statement.save"].tap()

        XCTAssertTrue(HomeNavigation.reveal(account, in: app), "The account card should appear")
        XCTAssertTrue(account.label.contains("₹47,08,949.49"), account.label)
    }

    @MainActor func testAFileThatIsNotAStatementShowsTheErrorUnderTheRow() {
        let app = openLoan(uploading: Data("not a workbook".utf8))
        upload(app)
        let error = element("home.loan.statement.error", in: app)
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        XCTAssertTrue(error.label.contains("not an Excel workbook"), error.label)
        XCTAssertFalse(element("home.loan.statement.preview", in: app).exists)
    }
}
