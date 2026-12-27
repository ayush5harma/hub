import XCTest

/// Opt-in screenshots of the bundled-document viewer and a linked to-do on the fictional demo
/// seed (see ScreenshotTourCase): Ownership with Bank paperwork, the PDF page, To-dos, the
/// linked to-do's detail and a to-do's website with its note to copy.
final class HomeDocumentsTour: ScreenshotTourCase {
    @MainActor func testRecordDocumentsAndLinkedToDo() throws {
        let app = HomeDocumentsFlowTests.launchWithDocument()
        guard HomeNavigation.openCategory("ownership", title: "Ownership", in: app) else { return }
        sleep(1)
        shot("documents-01-ownership", app)
        let bank = app.buttons["home.bankPaperwork"]
        if bank.waitForExistence(timeout: 10) {
            bank.tap()
            sleep(2)
            shot("documents-02-viewer", app)
        }
        guard HomeNavigation.openCategory("todos", title: "To-dos", in: app) else { return }
        sleep(1)
        shot("documents-03-todos", app)
        let row = app.buttons["home.todo.demo-task-bills"]
        if HomeNavigation.reveal(row, in: app) {
            row.tap()
            sleep(1)
            app.swipeUp(); sleep(1)
            shot("documents-04-linked-todo", app)
        }
    }

    /// Its own launch so HUB_CONTENT_SIZE applies and the accessibility sizes can be checked for clipping.
    @MainActor func testRecordToDoWebsite() throws {
        let app = launchApp(["-HubDemoRich", "-HubCardsStubBridge"])
        guard HomeNavigation.openCategory("todos", title: "To-dos", in: app) else { return }
        let website = app.buttons["home.todo.demo-task-mutation"]
        guard HomeNavigation.reveal(website, in: app) else { return }
        website.tap()
        if HomeNavigation.reveal(app.buttons["todo.link.copy"], in: app) {
            sleep(1)
            shot("documents-05-todo-website", app)
        }
    }
}
