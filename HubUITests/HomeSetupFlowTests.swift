import UIKit
import XCTest

/// Setting a home up from nothing, the way a new person would: the house, its loan and a draw, the
/// construction agreement and a stage, a document with a PDF, a to-do and a shopping list; then the
/// app is started again to see that all of it was saved. Every value is invented.
///
/// "-HubBlankHome" empties the home of a throwaway plan (DEBUG only). The PDF is drawn here and
/// handed over in the environment, because a test cannot drive the Files picker.
///
/// With HUB_SHOTS set to a folder (TEST_RUNNER_HUB_SHOTS to xcodebuild) each page is also saved
/// there as a PNG, to be looked at.
final class HomeSetupFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor func testFromABlankPlanToAHouse() {
        setUpAHome(textSize: nil, shot: "default")
    }

    @MainActor func testFromABlankPlanToAHouseAtTheLargestText() {
        setUpAHome(textSize: "UICTContentSizeCategoryAccessibilityXXXL", shot: "xxxl")
    }

    @MainActor private func setUpAHome(textSize: String?, shot: String) {
        let plan = "setup-" + UUID().uuidString.prefix(8)
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", plan]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launchEnvironment["HubTestPickedPDFBase64"] = HomeDocumentsFlowTests.fictionalPDF().base64EncodedString()
        let restart = app.launchArguments
        app.launchArguments += ["-HubBlankHome"]
        app.launch()

        // The house.
        app.openArea("Home")
        let setUp = app.buttons["home.setup"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 15), "A blank plan offers to set the home up")
        snap(app, "\(shot)-home-blank")
        tap(setUp, in: app)
        type("Sample House", into: "home.setup.name", in: app)
        snap(app, "\(shot)-home-form")
        tap(app.buttons["home.setup.next"], in: app)
        tap(app.buttons["Loan"].firstMatch, in: app)
        snap(app, "\(shot)-home-form-where")
        tap(app.buttons["home.setup.save"], in: app)
        let hero = app.buttons["home.hero"]
        XCTAssertTrue(hero.waitForExistence(timeout: 10), "The hero replaces the set-up card")
        XCTAssertTrue(hero.label.contains("Sample House"), hero.label)
        snap(app, "\(shot)-home-set-up")

        // The loan and a draw.
        XCTAssertTrue(HomeNavigation.openCategory("loan-draws", title: "Loan & draws", in: app))
        tap(app.buttons["loan.setup"], in: app)
        type("Sample Bank", into: "home.loan.form.lender", in: app)
        type("8000000", into: "home.loan.form.amount", in: app)
        tap(app.buttons["home.loan.form.sanctioned.set"], in: app)
        tap(app.buttons["home.loan.form.next"], in: app)
        type("8", into: "home.loan.form.rate", in: app)
        type("240", into: "home.loan.form.term", in: app)
        tap(app.buttons["home.loan.form.firstEMI.set"], in: app)
        tap(app.buttons["home.loan.form.next"], in: app)
        snap(app, "\(shot)-loan-summary")
        // A summary row is one element, "Lender, Sample Bank", or two texts, as the text size lays it out.
        let lender = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sample Bank'")).firstMatch
        XCTAssertTrue(lender.waitForExistence(timeout: 10), "The summary names the lender")
        tap(app.buttons["home.loan.form.save"], in: app)
        XCTAssertTrue(app.buttons["home.loan.glance.rate"].waitForExistence(timeout: 10))
        snap(app, "\(shot)-loan-page")
        tap(app.buttons["home.draw.add"], in: app)
        type("1500000", into: "home.drawEditor.amount", in: app)
        tap(app.buttons["home.drawEditor.planned.set"], in: app)
        snap(app, "\(shot)-draw-form")
        tap(app.buttons["home.drawEditor.save"], in: app)
        let draw = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.draw.draw-'")).firstMatch
        XCTAssertTrue(app.reveal(draw), "The draw is listed")

        // Construction and one stage.
        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        tap(app.buttons["construction.setup"], in: app)
        type("Sample Builders", into: "home.construction.form.builder", in: app)
        tap(app.buttons["home.construction.form.signedOn.set"], in: app)
        tap(app.buttons["home.construction.form.next"], in: app)
        type("3000000", into: "home.construction.form.amount", in: app)
        tap(app.buttons["home.construction.form.next"], in: app)
        snap(app, "\(shot)-construction-summary")
        tap(app.buttons["home.construction.form.save"], in: app)
        tap(app.buttons["home.stage.add"], in: app)
        type("Foundation", into: "home.stage.form.title", in: app)
        type("600000", into: "home.stage.form.amount", in: app)
        tap(app.buttons["home.stage.form.save"], in: app)
        let stage = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.construction.stage.'")).firstMatch
        XCTAssertTrue(app.reveal(stage), "The stage is listed")
        snap(app, "\(shot)-construction-page")

        // A document with its PDF.
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        XCTAssertFalse(app.buttons["home.purchaseRecord"].exists, "Nothing was recorded about a purchase")
        tap(app.buttons["home.documents.add"], in: app)
        tap(app.buttons["home.document.form.attach"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["home.document.form.file"].waitForExistence(timeout: 10))
        snap(app, "\(shot)-document-form")
        tap(app.buttons["home.document.form.save"], in: app)
        openTheDocument(in: app, shot: shot)
        snap(app, "\(shot)-documents-page")

        // A to-do.
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        tap(app.buttons["todos.add"], in: app)
        type("Collect the sale deed", into: "todos.add.form.title", in: app)
        snap(app, "\(shot)-todo-form")
        tap(app.buttons["todos.add.form.save"], in: app)
        XCTAssertTrue(app.reveal(todo(in: app)), "The to-do is listed")
        snap(app, "\(shot)-todos-page")

        // A shopping list.
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app))
        tap(app.buttons["movein.start"], in: app)
        tap(app.buttons["movein.start.form.month"], in: app)
        let month = app.buttons.matching(NSPredicate(format: "label MATCHES '.*20[0-9][0-9]$'")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 10), "Months to choose from")
        month.tap()
        tap(app.buttons["movein.start.form.save"], in: app)
        XCTAssertTrue(app.buttons["home.moveIn.addItem"].waitForExistence(timeout: 10), "The empty list takes items")
        snap(app, "\(shot)-shopping-page")

        // All of it is still there after a restart.
        app.terminate()
        app.launchArguments = restart
        app.launch()
        app.openArea("Home")
        XCTAssertTrue(app.buttons["home.hero"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["home.hero"].label.contains("Sample House"))
        snap(app, "\(shot)-home-after-restart")
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        openTheDocument(in: app, shot: nil)
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        XCTAssertTrue(app.reveal(todo(in: app)))
    }

    @MainActor private func todo(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Collect the sale deed'")).firstMatch
    }

    @MainActor private func openTheDocument(in app: XCUIApplication, shot: String?) {
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Picked sample' AND label CONTAINS 'In Hub'")).firstMatch
        XCTAssertTrue(app.reveal(row), "The document opens in Hub")
        app.bringClear(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Picked sample"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.documentViewer.share"].exists)
        if let shot { snap(app, "\(shot)-document-open") }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Ownership"].waitForExistence(timeout: 10))
    }

    /// Scrolls to it first: a Form builds a row only as it nears the screen.
    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(element), "Not reachable: \(element)", file: file, line: line)
        // A sheet's toolbar buttons are inside its own bar; dragging the page would only move the sheet.
        if !element.identifier.hasSuffix(".save") && !element.identifier.hasSuffix(".next") { clearOfBars(element, in: app) }
        element.tap()
    }

    @MainActor private func type(_ text: String, into identifier: String, in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields[identifier]
        _ = field.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(field), "No field \(identifier)", file: file, line: line)
        // A tap on a page still coasting from a swipe only stops it, so the focus is asked for.
        for _ in 0..<3 where (field.value(forKey: "hasKeyboardFocus") as? Bool) != true {
            Thread.sleep(forTimeInterval: 1)
            clearOfBars(field, in: app)
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        }
        field.typeText(text)
    }

    /// At the largest text a row can lie under a sheet's own bar or the keyboard, where it still counts
    /// as hittable and the tap lands on neither. `bringClear` looks at the page's bars only.
    @MainActor private func clearOfBars(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            let window = app.windows.firstMatch.frame
            let top = app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY).max() ?? window.minY
            let keyboard = app.keyboards.firstMatch, tabBar = app.tabBars.firstMatch
            // The keyboard's frame starts below its row of suggestions, which also swallows a tap.
            let bottom = min(keyboard.exists ? keyboard.frame.minY - 60 : window.maxY,
                             tabBar.exists ? tabBar.frame.minY : window.maxY)
            let middle = element.frame.midY
            if middle > top + 12 && middle < bottom - 12 { return }
            let limit = window.height * 0.25
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: max(-limit, min(limit, (top + bottom) / 2 - middle)))),
                        withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.3)
        }
    }

    @MainActor private func snap(_ app: XCUIApplication, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        // Let a sheet or a push finish moving before the picture is taken.
        Thread.sleep(forTimeInterval: 0.8)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
