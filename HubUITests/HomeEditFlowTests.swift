import UIKit
import XCTest

/// Changing and deleting on the Home pages, on the invented example plan: each test does it the way a
/// person would, restarts the app and reads what was saved. One picture is drawn here for the document,
/// because a test cannot drive the photo picker.
///
/// With HUB_SHOTS set to a folder (TEST_RUNNER_HUB_SHOTS to xcodebuild) each changed form is also saved
/// there as a PNG, to be looked at.
final class HomeEditFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func launch(_ name: String, image: Data? = nil) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", "\(name)-" + UUID().uuidString.prefix(8)]
        if let image { app.launchEnvironment["HubTestPickedImageBase64"] = image.base64EncodedString() }
        app.launch()
        return app
    }

    @MainActor private func restart(_ app: XCUIApplication, at id: String, title: String) {
        app.terminate()
        app.launch()
        XCTAssertTrue(HomeNavigation.openCategory(id, title: title, in: app))
    }

    /// A to-do the plan came with: its title, details and day are changed, then it is deleted.
    @MainActor func testAToDoIsChangedAndDeleted() {
        let app = launch("edit-todo")
        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        let row = app.buttons["home.todo.example-task"]
        tap(row, in: app)

        let title = field("home.todo.title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        replace(title, with: "Visit the office", in: app)
        replace(field("journey.taskDetail", in: app), with: "Take the papers", in: app)
        let clear = app.buttons["journey.taskDue.clear"]
        if clear.waitForExistence(timeout: 2) {
            tap(clear, in: app)
        } else {
            tap(app.buttons["journey.taskDue.set"], in: app)
            tap(app.buttons["journey.taskDue.clear"], in: app)
        }
        XCTAssertTrue(app.buttons["journey.taskDue.set"].waitForExistence(timeout: 5), "The day is Not set")
        snap(app, "todo-editor")

        restart(app, at: "todos", title: "To-dos")
        XCTAssertTrue(app.reveal(row))
        XCTAssertTrue(row.label.contains("Visit the office"), row.label)
        tap(row, in: app)
        XCTAssertTrue(field("journey.taskDetail", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(field("journey.taskDetail", in: app).value as? String, "Take the papers")

        tap(app.buttons["journey.taskDelete"], in: app)
        confirm("journey.taskDelete.confirm", in: app)
        XCTAssertTrue(app.navigationBars["To-dos"].waitForExistence(timeout: 10), "Back on the list")
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        restart(app, at: "todos", title: "To-dos")
        XCTAssertFalse(row.exists, "Deleted for good")
    }

    /// The payment the plan came with is deleted, then one is added with the agreement removed.
    @MainActor func testAPaymentIsDeletedAndAddedWithoutAnAgreement() {
        let app = launch("edit-payment")
        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        let paid = app.buttons["home.payment.example-payment-foundation"]
        tap(paid, in: app)
        tap(app.buttons["payment.delete"], in: app)
        confirm("payment.delete.confirm", in: app)
        XCTAssertTrue(paid.waitForNonExistence(timeout: 10))

        tap(app.buttons["home.construction.edit"], in: app)
        tap(app.buttons["home.construction.form.remove"], in: app)
        confirm("home.construction.form.remove.confirm", in: app)
        XCTAssertTrue(app.buttons["construction.setup"].waitForExistence(timeout: 10), "No agreement now")
        tap(app.buttons["home.payment.add"], in: app)
        type("Token", into: "payment.title", in: app)
        type("25000", into: "field.Gross amount", in: app)
        snap(app, "payment-form")
        app.buttons["payment.save"].tap()

        restart(app, at: "construction", title: "Construction")
        let token = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.payment.' AND label CONTAINS 'Token'")).firstMatch
        XCTAssertTrue(app.reveal(token), "The payment is kept without an agreement")
        XCTAssertFalse(paid.exists, "The deleted one stays deleted")
    }

    /// With an agreement a payment says whether it counts against it, and the answer can be changed.
    @MainActor func testAPaymentIsMovedOutOfAndIntoTheAgreement() {
        let app = launch("edit-counted")
        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        let outside = app.staticTexts["Outside the agreement"]
        let paid = app.buttons["home.payment.example-payment-foundation"]
        tap(paid, in: app)
        let counted = app.switches["payment.counted"]
        XCTAssertTrue(app.reveal(counted))
        XCTAssertEqual(counted.value as? String, "1", "It is part of what was paid")
        toggle(counted)
        XCTAssertEqual(counted.value as? String, "0")
        snap(app, "payment-counted-form")
        app.buttons["payment.save"].tap()
        XCTAssertTrue(app.reveal(outside), "Listed apart from the agreement's payments")

        restart(app, at: "construction", title: "Construction")
        XCTAssertTrue(app.reveal(outside))
        tap(paid, in: app)
        XCTAssertTrue(app.reveal(counted))
        XCTAssertEqual(counted.value as? String, "0")
        toggle(counted)
        app.buttons["payment.save"].tap()
        XCTAssertTrue(app.reveal(paid))
        XCTAssertTrue(outside.waitForNonExistence(timeout: 10))

        // An edit is checked before anything is written.
        let before = paid.label
        tap(paid, in: app)
        replace(app.textFields["field.Gross amount"], with: "0", in: app)
        app.buttons["payment.save"].tap()
        let refused = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'more than zero'")).firstMatch
        XCTAssertTrue(app.reveal(refused), "The form says why")
        restart(app, at: "construction", title: "Construction")
        XCTAssertTrue(app.reveal(paid))
        XCTAssertEqual(paid.label, before, "Nothing was written")
    }

    /// The row and its switch are both reported as switches; a tap in the row's middle changes nothing.
    @MainActor private func toggle(_ element: XCUIElement) {
        let knob = element.switches.firstMatch
        if knob.exists { knob.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
    }

    /// The builder's latest progress and the headline, neither of which had a field.
    @MainActor func testProgressAndHeadlineAreWritten() {
        let app = launch("edit-progress")
        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        tap(app.buttons["home.construction.edit"], in: app)
        tap(app.buttons["home.construction.form.next"], in: app)
        replace(field("home.construction.form.progress", in: app), with: "Roof slab cast", in: app)
        snap(app, "construction-form")
        app.buttons["home.construction.form.next"].tap()
        app.buttons["home.construction.form.save"].tap()
        let progress = app.descendants(matching: .any)["home.construction.progress"]
        XCTAssertTrue(app.reveal(progress))
        XCTAssertTrue(progress.label.contains("Roof slab cast"), progress.label)

        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        tap(app.buttons["home.steps.edit"], in: app)
        replace(field("home.steps.headline", in: app), with: "Waiting on the roof", in: app)
        snap(app, "steps-form")
        app.buttons["home.steps.save"].tap()

        restart(app, at: "status", title: "House status")
        let source = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Waiting on the roof'")).firstMatch
        XCTAssertTrue(app.reveal(source), "The headline is under About")
    }

    /// A step's day is removed as well as set.
    @MainActor func testAStepsDayIsCleared() {
        let app = launch("edit-phase")
        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        let phase = app.descendants(matching: .any)["home.phase.purchase"]
        XCTAssertTrue(app.reveal(phase))
        let before = phase.label
        tap(app.buttons["home.steps.edit"], in: app)
        tap(app.buttons["home.steps.date.purchase.clear"], in: app)
        app.buttons["home.steps.save"].tap()
        XCTAssertTrue(app.reveal(phase))
        XCTAssertNotEqual(phase.label, before)
        XCTAssertEqual(phase.label.filter(\.isNumber), "", "No day is left: \(phase.label)")
    }

    @MainActor func testAQuestionIsAddedChangedAndDeleted() {
        let app = launch("edit-question")
        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        tap(app.buttons["home.questions.add"], in: app)
        type("Who pays the lift fee?", into: "home.question.form.title", in: app, view: true)
        snap(app, "question-form")
        app.buttons["home.question.form.save"].tap()
        let added = question("lift fee", in: app)
        XCTAssertTrue(app.reveal(added), "The question is listed")

        app.bringClear(added)
        added.tap()
        replace(field("home.question.form.title", in: app), with: "Who pays the water fee?", in: app)
        app.buttons["home.question.form.save"].tap()

        restart(app, at: "status", title: "House status")
        let changed = question("water fee", in: app)
        XCTAssertTrue(app.reveal(changed))
        XCTAssertFalse(added.exists, "The old words are gone")
        app.bringClear(changed)
        changed.tap()
        tap(app.buttons["home.question.form.delete"], in: app)
        confirm("home.question.form.delete.confirm", in: app)
        XCTAssertTrue(changed.waitForNonExistence(timeout: 10))
    }

    @MainActor func testAPictureIsKeptAsADocument() {
        let app = launch("edit-photo", image: Self.picture())
        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        tap(app.buttons["home.documents.add"], in: app)
        type("Receipt photo", into: "home.document.form.title", in: app)
        tap(app.buttons["home.document.form.photo"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["home.document.form.file"].waitForExistence(timeout: 10))
        snap(app, "document-form")
        app.buttons["home.document.form.save"].tap()

        restart(app, at: "ownership", title: "Ownership")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Receipt photo' AND label CONTAINS 'In Hub'")).firstMatch
        XCTAssertTrue(app.reveal(row), "The picture opens in Hub")
        app.bringClear(row)
        row.tap()
        XCTAssertTrue(app.navigationBars["Receipt photo"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.documentViewer.share"].exists, "It is shown as a PDF is")
        snap(app, "document-open")
    }

    /// A typed price, note and option, then the month and city of the list.
    @MainActor func testAMoveInItemTakesATypedPriceAndOption() {
        let app = launch("edit-movein")
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app))
        tap(app.buttons["home.moveIn.item.mi-sofa"], in: app)
        tap(app.buttons["home.moveIn.item.actions"], in: app)
        app.buttons["home.moveIn.item.edit"].tap()
        type("41000", into: "home.moveIn.add.price", in: app)
        replace(field("home.moveIn.add.note", in: app), with: "Ask about delivery", in: app)
        snap(app, "item-form")
        app.buttons["home.moveIn.add.save"].tap()

        tap(app.buttons["home.moveIn.option.add"], in: app)
        type("Corner shop sofa", into: "home.moveIn.option.form.name", in: app)
        type("39000", into: "home.moveIn.option.form.price", in: app)
        type("Corner shop", into: "home.moveIn.option.form.seller", in: app)
        snap(app, "option-form")
        app.buttons["home.moveIn.option.form.save"].tap()
        let option = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Corner shop sofa'")).firstMatch
        XCTAssertTrue(app.reveal(option))

        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["home.moveIn.editList"], in: app)
        replace(field("movein.start.form.city", in: app), with: "Newtown", in: app)
        snap(app, "month-city-form")
        app.buttons["movein.start.form.save"].tap()

        restart(app, at: "move-in", title: "Move-in shopping")
        let list = app.buttons["home.moveIn.editList"]
        XCTAssertTrue(app.reveal(list))
        XCTAssertTrue(list.label.contains("Newtown"), list.label)
        let row = app.buttons["home.moveIn.item.mi-sofa"]
        XCTAssertTrue(app.reveal(row))
        XCTAssertTrue(row.label.contains("Price ₹41,000"), row.label)
        app.bringClear(row)
        row.tap()
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ask about delivery'")).firstMatch
        XCTAssertTrue(app.reveal(note))
        XCTAssertTrue(app.reveal(option))
        let edit = app.buttons.matching(NSPredicate(format: "label == 'Edit Corner shop sofa'")).firstMatch
        tap(edit, in: app)
        tap(app.buttons["home.moveIn.option.form.delete"], in: app)
        confirm("home.moveIn.option.form.delete.confirm", in: app)
        XCTAssertTrue(edit.waitForNonExistence(timeout: 10))
    }

    /// First run, no profile and nothing recorded: every new form opens, saves and is still there
    /// after a restart.
    @MainActor func testEveryNewFormWorksOnAnEmptyPlan() {
        let plan = "edit-empty-" + UUID().uuidString.prefix(8)
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubPlanEphemeral", plan, "-HubFirstRun"]
        app.launchEnvironment["HubTestPickedImageBase64"] = Self.picture().base64EncodedString()
        app.launch()
        app.openArea("Home")

        // A question, before there is any house; then the to-do it is listed beside.
        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        tap(app.buttons["home.questions.add"], in: app)
        type("Who pays the lift fee?", into: "home.question.form.title", in: app, view: true)
        app.buttons["home.question.form.save"].tap()
        let asked = question("lift fee", in: app)
        XCTAssertTrue(app.reveal(asked))
        XCTAssertTrue(app.buttons["home.setup"].exists, "The house can still be set up")

        XCTAssertTrue(HomeNavigation.openCategory("todos", title: "To-dos", in: app))
        tap(app.buttons["todos.add"], in: app)
        type("Pay the electricity bill", into: "todos.add.form.title", in: app)
        app.buttons["todos.add.form.save"].tap()
        let todo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.todo.' AND NOT identifier ENDSWITH '.toggle' AND label CONTAINS 'electricity bill'")).firstMatch
        tap(todo, in: app)
        replace(field("journey.taskDetail", in: app), with: "At the office", in: app)
        XCTAssertTrue(app.reveal(app.buttons["journey.taskDelete"]))

        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        tap(app.buttons["home.payment.add"], in: app)
        type("Token", into: "payment.title", in: app)
        type("25000", into: "field.Gross amount", in: app)
        XCTAssertFalse(app.switches["payment.counted"].exists, "There is no agreement to count against")
        app.buttons["payment.save"].tap()
        XCTAssertTrue(app.reveal(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Token'")).firstMatch))

        XCTAssertTrue(HomeNavigation.openCategory("ownership", title: "Ownership", in: app))
        tap(app.buttons["home.documents.add"], in: app)
        type("Receipt photo", into: "home.document.form.title", in: app)
        tap(app.buttons["home.document.form.photo"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["home.document.form.file"].waitForExistence(timeout: 10))
        app.buttons["home.document.form.save"].tap()

        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app))
        tap(app.buttons["movein.start"], in: app)
        tap(app.buttons["movein.start.form.month"], in: app)
        let month = app.buttons.matching(NSPredicate(format: "label MATCHES '.*20[0-9][0-9]$'")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 10))
        month.tap()
        app.buttons["movein.start.form.save"].tap()
        tap(app.buttons["home.moveIn.addItem"], in: app)
        type("Desk lamp", into: "home.moveIn.add.name", in: app)
        type("850", into: "home.moveIn.add.price", in: app)
        app.buttons["home.moveIn.add.save"].tap()
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.moveIn.item.' AND label CONTAINS 'Desk lamp'")).firstMatch
        tap(item, in: app)
        tap(app.buttons["home.moveIn.option.add"], in: app)
        type("Corner shop lamp", into: "home.moveIn.option.form.name", in: app)
        app.buttons["home.moveIn.option.form.save"].tap()
        let option = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Corner shop lamp'")).firstMatch
        XCTAssertTrue(app.reveal(option))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["home.moveIn.editList"], in: app)
        replace(field("movein.start.form.city", in: app), with: "Newtown", in: app)
        app.buttons["movein.start.form.save"].tap()

        // The agreement, with its progress, and the headline once there are steps.
        XCTAssertTrue(HomeNavigation.openCategory("construction", title: "Construction", in: app))
        tap(app.buttons["construction.setup"], in: app)
        type("Sample Builders", into: "home.construction.form.builder", in: app)
        tap(app.buttons["home.construction.form.signedOn.set"], in: app)
        tap(app.buttons["home.construction.form.next"], in: app)
        replace(field("home.construction.form.progress", in: app), with: "Plinth poured", in: app)
        app.buttons["home.construction.form.next"].tap()
        app.buttons["home.construction.form.save"].tap()
        XCTAssertTrue(app.reveal(app.descendants(matching: .any)["home.construction.progress"]))

        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        tap(app.buttons["home.setup"], in: app)
        type("Sample House", into: "home.setup.name", in: app)
        app.buttons["home.setup.next"].tap()
        app.buttons["home.setup.save"].tap()
        tap(app.buttons["home.steps.edit"], in: app)
        replace(field("home.steps.headline", in: app), with: "Waiting on the roof", in: app)
        app.buttons["home.steps.save"].tap()
        XCTAssertTrue(app.reveal(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Waiting on the roof'")).firstMatch))

        app.terminate()
        app.launch()
        app.openArea("Home")
        XCTAssertTrue(HomeNavigation.openCategory("status", title: "House status", in: app))
        XCTAssertTrue(app.reveal(asked))
        XCTAssertTrue(HomeNavigation.openCategory("move-in", title: "Move-in shopping", in: app))
        XCTAssertTrue(app.reveal(app.buttons["home.moveIn.editList"]))
        XCTAssertTrue(app.buttons["home.moveIn.editList"].label.contains("Newtown"))
    }

    private static func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            ("Fictional receipt" as NSString).draw(at: CGPoint(x: 40, y: 60),
                                                  withAttributes: [.font: UIFont.systemFont(ofSize: 36)])
        }
    }

    /// A one-line field is a text field and a wrapping one may be a text view.
    @MainActor private func field(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND (elementType == %d OR elementType == %d)",
                                                             identifier, XCUIElement.ElementType.textField.rawValue,
                                                             XCUIElement.ElementType.textView.rawValue)).firstMatch
    }

    /// iOS 27 shows a confirmation's row and its button as two nested buttons with one identifier, and a
    /// swipe to reach it would dismiss the dialog.
    @MainActor private func confirm(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Delete asks first: \(identifier)", file: file, line: line)
        button.tap()
    }

    /// The words of a question's row, not its circle, whose label also carries the title.
    @MainActor private func question(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.text' AND label CONTAINS %@", words)).firstMatch
    }

    /// Scrolls to it first: a Form builds a row only as it nears the screen.
    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        _ = element.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(element), "Not reachable: \(element)", file: file, line: line)
        app.bringClear(element)
        element.tap()
    }

    @MainActor private func type(_ text: String, into identifier: String, in app: XCUIApplication, view: Bool = false,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let target = view ? field(identifier, in: app) : app.textFields[identifier]
        _ = target.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(target), "No field \(identifier)", file: file, line: line)
        focus(target, in: app)
        target.typeText(text)
    }

    /// Clears what a field holds, then types: the tap lands at the end of the text, so deleting works back.
    @MainActor private func replace(_ target: XCUIElement, with text: String, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        _ = target.waitForExistence(timeout: 5)
        XCTAssertTrue(app.reveal(target), "No field \(target)", file: file, line: line)
        app.bringClear(target)
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        let held = target.value as? String ?? ""
        if !held.isEmpty, held != "Not set" {
            target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: held.count))
        }
        target.typeText(text)
    }

    /// A tap on a page still coasting from a swipe only stops it, so the focus is asked for.
    @MainActor private func focus(_ target: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 where (target.value(forKey: "hasKeyboardFocus") as? Bool) != true {
            target.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        }
    }

    @MainActor private func snap(_ app: XCUIApplication, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
