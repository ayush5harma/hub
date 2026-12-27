import XCTest

/// Held money on the demo seed (scripts/make_demo_rich_seed.py): a fictional ₹2,00,000 held from 75 days
/// before the seed's day, slabs of 3% up to ₹1,00,000 and 3.5% above, tax at 31.2%, and a statement of four
/// balances with no interest credits that ends 4 days back. Worked by hand from rules 2, 3, 5 and 8: her
/// share of each day's interest is interest x 2,00,000 / balance, over 25 days at ₹3,50,000, 20 at
/// ₹4,20,000, 18 at ₹3,10,000 and 12 at ₹3,80,000 (the last 3 carried past the statement), which is
/// ₹1,381.18 before tax and ₹950.25 after: ₹2,00,950 today. Every further day at ₹3,80,000 adds ₹12.70
/// after tax. The seed is rebased to the launch day, so these hold on any day the test runs.
final class HeldMoneyFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The last rupee figure in an element's label, as a whole number: rows read "title, subtitle, ₹2,00,950"
    /// and the grouping is the Indian one, so the digits are taken rather than the format matched. A regex
    /// search with .backwards returned the first figure, not the last, on "Already paid" (Dec 2026).
    @MainActor private func rupees(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Int {
        let label = element.label
        guard let last = label.components(separatedBy: "₹").dropFirst().last,
              let value = Int(last.prefix { $0.isNumber || $0 == "," }.filter(\.isNumber)) else {
            XCTFail("No rupee figure in \"\(label)\"", file: file, line: line)
            return 0
        }
        return value
    }

    @MainActor func testPayDateTheSplitAndAPayment() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        app.openArea("Finance")

        let card = app.descendants(matching: .any)["finance.card.held"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "Finance should show the held money card")
        XCTAssertTrue(app.reveal(card))
        XCTAssertEqual(rupees(card), 200_950, card.label)
        card.tap()

        let toPay = app.descendants(matching: .any)["held.toPay"].firstMatch
        XCTAssertTrue(toPay.waitForExistence(timeout: 10), "The held money page did not open")
        // The statement upload is reachable without scrolling, straight under the amount (owner, 25 Dec 2026).
        let upload = app.buttons["held.import"]
        XCTAssertTrue(upload.exists && upload.isHittable, "The upload should be on the first screen")
        XCTAssertTrue(upload.label.contains("Upload statement") && upload.label.contains("Read up to"), upload.label)
        XCTAssertTrue(toPay.label.contains("Example Relative") && toPay.label.contains("0042"), toPay.label)
        XCTAssertEqual(rupees(toPay), 200_950)

        // The split adds up to the amount to pay, each row rounded on its own.
        let element = { (id: String) in app.descendants(matching: .any)[id].firstMatch }
        XCTAssertTrue(app.reveal(element("held.split.toPay")))
        let principal = rupees(element("held.split.principal")), interest = rupees(element("held.split.interest"))
        let tax = rupees(element("held.split.tax")), total = rupees(element("held.split.toPay"))
        XCTAssertEqual(principal, 200_000)
        XCTAssertEqual(interest, 1_381)
        XCTAssertEqual(tax, 431)
        XCTAssertEqual(total, 200_950)
        XCTAssertFalse(element("held.split.paid").exists, "Nothing has been paid yet")
        let estimated = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "3 days after the statement ends")).firstMatch
        XCTAssertTrue(app.reveal(estimated), "The days past the statement should be flagged as estimated")

        // A day later adds one more day of her share.
        let later = app.buttons["held.payOn.later"]
        XCTAssertTrue(app.reveal(later))
        // At least 44 points each way: a minimum height on their row grew the layout, not the buttons (review, Dec 2026).
        for button in [later, app.buttons["held.payOn.earlier"]] {
            // A hair under, since a frame on a fractional origin reads 43.99999999999997.
            XCTAssertTrue(button.frame.height >= 43.99 && button.frame.width >= 43.99, "\(button.identifier) is \(button.frame.size)")
        }
        later.tap()
        XCTAssertTrue(app.reveal(toPay))
        XCTAssertEqual(rupees(toPay), 200_963, "one more day at ₹12.70 after tax")

        // A ₹50,000 payment today settles her interest first, then the amount held, and her money earns
        // on ₹1,50,000 from today: 200,000 + 959.99 - 50,000.
        let record = app.buttons["held.payment.open"]
        XCTAssertTrue(app.reveal(record))
        record.tap()
        let amount = app.textFields["held.payment.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        let save = app.buttons["held.payment.save"]
        XCTAssertFalse(save.isEnabled, "No amount yet, so nothing to save")
        amount.tap()
        amount.typeText("50000")
        XCTAssertTrue(save.isEnabled)
        save.tap()

        let paid = element("held.split.paid")
        XCTAssertTrue(paid.waitForExistence(timeout: 10), "The payment should show in the split")
        XCTAssertTrue(app.reveal(paid))
        XCTAssertEqual(rupees(paid), 50_000, paid.label)
        XCTAssertTrue(app.reveal(toPay))
        XCTAssertEqual(rupees(toPay), 150_960)
    }
}
