import UIKit
import XCTest

/// Documents with a bundled copy open in Hub, with the "Bank paperwork" link on top; a to-do
/// linked to an Apple Reminder Hub cannot read keeps its own date and says so; a to-do with a web
/// page offers it with its note to copy (never tapped here: it would leave the app). The PDF is drawn
/// here, fictional, and handed to the DEBUG app in the launch environment: no file in
/// PersonalDocuments/ or the app bundle is involved.
final class HomeDocumentsFlowTests: XCTestCase {
    /// Must match the fictional demo seed's sanction letter (scripts/make_demo_rich_seed.py).
    static let documentName = "Demo sanction letter.pdf"

    /// A one-page fictional sanction letter, drawn with UIKit.
    static func fictionalPDF() -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let lines = ["Example Bank A", "Fictional sanction letter", "Reference DEMO-LOAN-77",
                         "This document is invented for a UI test."]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 48, y: 64 + index * 32),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: index == 1 ? 24 : 16)])
            }
        }
    }

    @MainActor static func launchWithDocument() -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launchEnvironment["HubTestDocumentName"] = documentName
        app.launchEnvironment["HubTestDocumentBase64"] = fictionalPDF().base64EncodedString()
        app.launch()
        return app
    }

    @MainActor func testABundledLoanPaperOpensInHubFromBankPaperwork() {
        let app = Self.launchWithDocument()
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        let bank = app.buttons["home.bankPaperwork"]
        XCTAssertTrue(bank.waitForExistence(timeout: 10), "Bank paperwork should lead the page when a loan paper is bundled")
        XCTAssertTrue(bank.label.contains("Sanction letter"), bank.label)
        bank.tap()
        XCTAssertTrue(app.navigationBars["Sanction letter and key facts"].waitForExistence(timeout: 10), "The PDF should open in Hub")
        XCTAssertTrue(app.buttons["home.documentViewer.share"].exists, "Share stays available")
        app.navigationBars.buttons.firstMatch.tap()

        let row = app.buttons["home.document.sanction"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("In Hub"), row.label)
        row.tap()
        XCTAssertTrue(app.navigationBars["Sanction letter and key facts"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        let deed = app.descendants(matching: .any)["home.document.deed"]
        XCTAssertTrue(HomeNavigation.reveal(deed, in: app))
        XCTAssertTrue(deed.label.contains("Not in Hub"), deed.label)
    }

    @MainActor func testWithoutTheFileThereIsNoBankPaperworkLink() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        let row = app.descendants(matching: .any)["home.document.sanction"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("Not in Hub"), "A named file the build does not have is not offered: \(row.label)")
        XCTAssertFalse(app.buttons["home.document.sanction"].exists)
        XCTAssertFalse(app.buttons["home.bankPaperwork"].exists)
    }

    @MainActor func testALinkedToDoHubCannotReadKeepsItsOwnDateWithANote() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-bills"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app))
        XCTAssertTrue(row.label.contains("showing Hub’s date"), row.label)
        row.tap()
        let open = app.buttons["journey.reminder.open"]
        XCTAssertTrue(HomeNavigation.reveal(open, in: app), "A linked to-do offers Open in Reminders")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "showing Hub’s date")).firstMatch.exists)
    }

    @MainActor func testAToDoWithAWebsiteOffersItAndCopiesItsNote() {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.demo-task-mutation"]
        XCTAssertTrue(HomeNavigation.reveal(row, in: app), "The demo to-do with a link is missing")
        row.tap()
        // Must match the fictional demo seed (scripts/make_demo_rich_seed.py).
        let link = app.buttons["todo.link"]
        XCTAssertTrue(HomeNavigation.reveal(link, in: app), "The to-do's website is missing")
        XCTAssertEqual(link.label, "Check the case status")
        let copy = app.buttons["todo.link.copy"]
        XCTAssertTrue(HomeNavigation.reveal(copy, in: app), "The note has no Copy")
        XCTAssertEqual(copy.label, "Copy Fictional case DEMO-0042/2026")
        copy.tap()
        let copied = NSPredicate(format: "label == %@", "Copied Fictional case DEMO-0042/2026")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: copied, object: copy)], timeout: 5), .completed,
                       "Copy did not confirm: \(copy.label)")
    }
}
