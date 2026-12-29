import XCTest

/// "Update from files" over the demo tax year, with two fictional files handed over in the launch
/// environment because a test cannot drive the Files picker: the bank statement of
/// scripts/make_tax_import_fixture.py and a payslip drawn here. See TaxYearFlowTests for the demo's figures.
final class TaxImportFlowTests: XCTestCase {
    private static let statement = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Core/Tests/HubCoreTests/Fixtures/ExampleTaxBankStatement.xlsx")

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UISourceTree.require("the example bank statement")
    }

    private static func payslip(password: String? = nil) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        if let password {
            format.documentInfo = [kCGPDFContextUserPassword as String: password,
                                   kCGPDFContextOwnerPassword as String: password + "-owner"]
        }
        let lines = [
            "EXAMPLE SOFTWARE PRIVATE LIMITED", "Payslip for the month of Nov 2026", "Name: Example Person",
            "Earnings Master Amount", "BASIC 100000 100,000.00", "HOUSE RENT ALLOWANCE 50000 50,000.00",
            "SPECIAL ALLOWANCE 30000 30,000.00", "PF 1,800.00", "PROF TAX 200.00", "INCOME TAX 17,334.00",
            "Total Earnings 180,000.00 180,000.00 Total Deductions 19,334.00", "Net Pay for the Month 160666"
        ]
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842), format: format).pdfData { context in
            context.beginPage()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(index) * 20),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            }
        }
    }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor private func assertShows(_ element: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\"\(element.label)\" lacks \(text)", file: file, line: line)
    }

    /// Scrolls the sheet's form down until the element can be tapped. Never up from the top, which would pull
    /// the sheet away.
    @MainActor private func scroll(_ app: XCUIApplication, to element: XCUIElement, file: StaticString = #filePath,
                                   line: UInt = #line) {
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "Not reachable: \(element)", file: file, line: line)
    }

    @MainActor private func openTaxPage(files: [(name: String, data: Data)]) throws -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        let entries = files.map { ["name": $0.name, "base64": $0.data.base64EncodedString()] }
        app.launchEnvironment["HubTestTaxImportFiles"] =
            String(decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
        app.launch()
        app.openArea("Finance")
        let card = element(app, "finance.card.tax")
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(app.reveal(card))
        app.bringClear(card)
        card.tap()
        XCTAssertTrue(element(app, "tax.left").waitForExistence(timeout: 10), "The tax page did not open")
        return app
    }

    @MainActor private func pickFiles(_ app: XCUIApplication) {
        let upload = app.buttons["tax.import"]
        XCTAssertTrue(upload.waitForExistence(timeout: 10))
        upload.tap()
        let pick = app.buttons["tax.import.pick"]
        XCTAssertTrue(pick.waitForExistence(timeout: 10))
        pick.tap()
    }

    @MainActor func testPreviewAnswerApplyAndImportAgain() throws {
        let app = try openTaxPage(files: [("Example statement.xlsx", try Data(contentsOf: Self.statement)),
                                          ("Example payslip.pdf", Self.payslip())])
        assertShows(element(app, "tax.left"), "40,648 rupees")
        pickFiles(app)

        // Both files, the payslip first: the order they are applied in.
        let first = element(app, "tax.import.card.0")
        XCTAssertTrue(first.waitForExistence(timeout: 20), "No preview")
        assertShows(first, "Payslip for Nov 2026")
        let apply = app.buttons["tax.import.apply"]
        XCTAssertTrue(apply.isEnabled)
        let statement = element(app, "tax.import.card.1")
        scroll(app, to: statement)
        assertShows(statement, "SBI statement")

        let question = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tax.import.question.")).firstMatch
        scroll(app, to: question)
        assertShows(question, "What was this payment of ₹15,000 on 14 Sep 2026 for?")
        assertShows(question, "Not answered")
        let caption = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tax.import.answer.")).firstMatch
        assertShows(caption, "Not counted until you say what it was")
        question.tap()
        let advance = app.buttons["Advance tax for this year"]
        XCTAssertTrue(advance.waitForExistence(timeout: 10))
        advance.tap()
        assertShows(question, "Advance tax for this year")
        scroll(app, to: caption)
        assertShows(caption, "Counted as advance tax")

        let balance = app.switches["tax.import.balance.1"]
        scroll(app, to: balance)
        assertShows(balance, "Update this account's balance to ₹88,000 as of 25 Dec 2026")
        XCTAssertEqual(balance.value as? String, "1")
        let bankCash = app.switches["tax.import.bankCash"]
        scroll(app, to: bankCash)
        XCTAssertEqual(bankCash.value as? String, "0", "Off until switched on")

        let after = element(app, "tax.import.after")
        scroll(app, to: after)
        assertShows(element(app, "tax.import.before"), "40,648 rupees")
        // "Left to pay after Apply, 26,…  rupees"
        let amount = try XCTUnwrap(after.label.components(separatedBy: ", ").dropFirst().joined(separator: ", ")
            .nilIfEmpty, after.label)
        XCTAssertFalse(amount.contains("40,648"), amount)
        apply.tap()

        let left = element(app, "tax.left")
        XCTAssertTrue(apply.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.reveal(left))
        assertShows(left, amount)
        XCTAssertTrue(app.reveal(app.buttons["tax.advance.offer"]), "The reminder update should be offered")

        // The same files again change nothing.
        pickFiles(app)
        let nothing = element(app, "tax.import.nothing")
        XCTAssertTrue(nothing.waitForExistence(timeout: 20))
        assertShows(nothing, "Nothing new")
        XCTAssertFalse(apply.isEnabled)
        assertShows(element(app, "tax.import.unchanged.0"), "1 figure unchanged")
        let second = element(app, "tax.import.unchanged.1")
        scroll(app, to: second)
        assertShows(second, "unchanged")
        second.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "tax.import.row.1.")).firstMatch
        scroll(app, to: row)
        assertShows(row, "No change")
        app.buttons["tax.import.close"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 10))
    }

    @MainActor func testAProtectedFileWithAWrongPasswordIsNotOpenedAndNothingChanges() throws {
        let app = try openTaxPage(files: [("Example locked.pdf", Self.payslip(password: "Fictional-1"))])
        pickFiles(app)
        let field = app.secureTextFields["tax.import.password.0"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        assertShows(element(app, "tax.import.hint.0"), "your PAN in small letters")
        for attempt in 1...3 {
            XCTAssertTrue(field.waitForExistence(timeout: 10), "Attempt \(attempt)")
            field.tap()
            field.typeText("Fictional-2\n")
            if attempt < 3 {
                assertShows(element(app, "tax.import.wrong.0"), "\(3 - attempt) \(attempt == 2 ? "try" : "tries") left")
            }
        }
        let refused = element(app, "tax.import.refused.0")
        XCTAssertTrue(refused.waitForExistence(timeout: 10))
        assertShows(refused, "Not opened")
        assertShows(refused, "Nothing from this file will be used")
        assertShows(element(app, "tax.import.none"), "Nothing was changed")
        XCTAssertFalse(app.buttons["tax.import.apply"].exists)
        app.buttons["tax.import.close"].tap()
        assertShows(element(app, "tax.left"), "40,648 rupees")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
