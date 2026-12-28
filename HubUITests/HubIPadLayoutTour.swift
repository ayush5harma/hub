import XCTest

/// Every page the sample data reaches, on the fictional rich seed (the owner, 28 Dec 2026: "fix
/// layout on ipad of sections which look off" and "the ones not utilising screen real estate").
/// On the iPad each page is recorded in landscape ("l-") and portrait ("p-") from one visit, by
/// turning the device where it stands; the iPhone records portrait only, to prove it is unchanged.
/// The shots come from XCUIScreen: an app screenshot taken after a rotation comes out clipped to
/// the portrait frame. Opt-in like every tour, and it asserts nothing: a page it could not reach
/// is listed in missing.txt beside the pictures.
final class HubIPadLayoutTour: ScreenshotTourCase {
    private static let demo = ["-HubDemoRich", "-HubCardsStubBridge", "-HubCardsEphemeral"]

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    @MainActor func testWalkTodayAndSearch() {
        let app = start()
        visit(app, "hub://today", [], "today", scrolls: 2)
        visit(app, "hub://today", ["today.seeAll"], "today-todo-list", scrolls: 1)
        page(app, "today-todo-detail", scrolls: 1) {
            self.open(app, "hub://today") && self.tapFirst(of: self.rows(app, "today.todo."), app)
        }
        visit(app, "hub://search", [], "search", scrolls: 2)
        page(app, "search-results") {
            guard self.open(app, "hub://search"), app.searchFields.firstMatch.waitForExistence(timeout: 5) else { return false }
            app.searchFields.firstMatch.tap()
            app.searchFields.firstMatch.typeText("loan")
            sleep(1)
            return true
        }
    }

    /// The wide list beside its detail (28 Dec 2026): as it opens, with an item chosen, after turning
    /// the device with that item, and after its act. The app keeps running through the turns, which
    /// is the point. Home's ticked to-do and its Undo are recorded on the way.
    @MainActor func testWalkTodoSplit() throws {
        try XCTSkipUnless(XCUIApplication.isPad)
        let app = start()
        app.terminate()
        turn(to: .landscapeLeft)
        guard open(app, "hub://today"), tap("today.seeAll", app) else { return missing("split") }
        record("split-opened", app, prefix: "l", scrolls: 0)
        guard tap("todoList.roadmap:e-premium", app) else { return missing("split-chosen") }
        record("split-chosen", app, prefix: "l", scrolls: 0)
        turn(to: .portrait)
        record("split-chosen-turned", app, prefix: "p", scrolls: 0)
        if !app.buttons["todoList.roadmap:e-premium"].isHittable {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            sleep(1)
            record("split-back-upright", app, prefix: "p", scrolls: 0)
        }
        turn(to: .landscapeLeft)
        record("split-turned-back", app, prefix: "l", scrolls: 0)
        if tap("todo.detail.act", app) { record("split-after-act", app, prefix: "l", scrolls: 0) }
        if tap("todoList.task:demo-task-mutation", app) { record("split-task", app, prefix: "l", scrolls: 0) }
        if tap("todoList.roadmap:e-emi-nov", app), tap("todo.detail.skip", app) {
            record("split-skipped", app, prefix: "l", scrolls: 0)
        }
        guard open(app, "hub://home"), tap("home.category.todos", app),
              tap("home.todo.demo-task-mutation.toggle", app) else { return missing("home-todos-ticked") }
        record("home-todos-ticked", app, prefix: "l", scrolls: 0)
    }

    @MainActor func testWalkGuideAndSettings() {
        let app = start()
        visit(app, "hub://guide", [], "guide", scrolls: 1)
        visit(app, "hub://guide", ["guide.chapter.finance"], "guide-chapter", scrolls: 1)
        // Settings is a sheet, opened by the avatar: `hub://settings` left none up in this walk
        // (28 Dec 2026). No scrolls, since the swipe back to the top pulls a sheet down.
        visit(app, "hub://today", ["hub.avatar"], "settings")
        for (row, name) in [("settings.connections", "settings-connections"), ("settings.hubConnection", "settings-hub"),
                            ("settings.backup", "settings-backup"), ("settings.areas", "settings-areas"),
                            ("settings.whatsNew", "settings-whats-new")] {
            visit(app, "hub://today", ["hub.avatar", row], name)
        }
    }

    @MainActor func testWalkHome() {
        let app = start()
        visit(app, "hub://home", [], "home", scrolls: 2)
        for (id, scrolls) in [("status", 1), ("ownership", 1), ("loan-draws", 2), ("construction", 2),
                              ("todos", 1), ("handover", 0), ("move-in", 2)] {
            visit(app, "hub://home", ["home.category.\(id)"], "home-\(id)", scrolls: scrolls)
        }
        visit(app, "hub://home", ["home.category.ownership", "home.purchaseRecord"], "home-purchase-record", scrolls: 3)
        visit(app, "hub://home", ["home.category.ownership", "home.purchaseRecord", "record.research"],
              "home-before-you-bought", scrolls: 1)
        visit(app, "hub://home", ["home.category.ownership", "home.bankPaperwork"], "home-bank-paperwork", scrolls: 1)
    }

    /// Split from testWalkHome: a launch that fails under load ends the method, and one long walk
    /// lost its last eight pages that way (28 Dec 2026).
    @MainActor func testWalkHomeDetails() {
        let app = start()
        visit(app, "hub://home", ["home.category.loan-draws", "home.loan.schedule"], "home-schedule", scrolls: 1)
        visit(app, "hub://home", ["home.category.move-in", "home.moveIn.walkthrough"], "home-walkthrough")
        page(app, "home-move-in-item", scrolls: 1) {
            self.open(app, "hub://home") && self.tap("home.category.move-in", app)
                && self.tapFirst(of: self.rows(app, "home.moveIn.item."), app)
        }
        page(app, "home-todo-detail") {
            self.open(app, "hub://home") && self.tap("home.category.todos", app)
                && self.tapFirst(of: self.rows(app, "home.todo."), app)
        }
        visit(app, "hub://home", ["home.category.move-in", "home.moveIn.addItem"], "sheet-add-item")
        visit(app, "hub://home", ["home.category.loan-draws", "home.draw.add"], "sheet-draw")
        visit(app, "hub://home", ["home.category.ownership", "home.documents.add"], "sheet-document")
    }

    @MainActor func testWalkFinance() {
        let app = start()
        visit(app, "hub://finance", [], "finance", scrolls: 2)
        visit(app, "hub://finance", ["roadmap.card"], "finance-roadmap", scrolls: 3)
        page(app, "finance-roadmap-month", scrolls: 1) {
            self.open(app, "hub://finance") && self.tap("roadmap.card", app)
                && self.tapFirst(of: self.rows(app, "roadmap.month."), app)
        }
        visit(app, "hub://finance", ["roadmap.card", "roadmap.options.allData"], "finance-roadmap-all", scrolls: 1)
        visit(app, "hub://finance", ["finance.repayment"], "finance-home-loan", scrolls: 3)
        visit(app, "hub://finance", ["cards.card"], "finance-cards", scrolls: 2)
        page(app, "finance-card-detail", scrolls: 2) {
            self.open(app, "hub://finance") && self.tap("cards.card", app)
                && self.tapFirst(of: self.rows(app, "cards.summary."), app)
        }
        visit(app, "hub://finance", ["cards.card", "cards.advisor"], "finance-which-card", scrolls: 1)
        visit(app, "hub://finance", ["cards.card", "cards.rules"], "finance-card-rules", scrolls: 1)
        visit(app, "hub://finance", ["cards.card", "cards.add"], "sheet-card-editor")
        visit(app, "hub://finance", ["finance.holdings"], "finance-investments", scrolls: 2)
        visit(app, "hub://finance", ["finance.card.tax"], "finance-tax", scrolls: 3)
        visit(app, "hub://finance", ["finance.card.held"], "finance-held", scrolls: 1)
        page(app, "finance-held-detail", scrolls: 2) {
            self.open(app, "hub://finance") && self.tap("finance.card.held", app)
                && self.tapFirst(of: self.rows(app, "held.list."), app)
        }
        visit(app, "hub://finance", ["finance.card.bankCash"], "sheet-bank-balance")
        visit(app, "hub://finance", ["finance.menu", "finance.menu.ai"], "sheet-update-ai")
        visit(app, "hub://finance", ["finance.menu", "askHub.open.finance"], "sheet-ask-hub")
        visit(app, "hub://finance", ["finance.menu", "finance.menu.addPaper"], "sheet-add-paper")
    }

    /// The pages that are a List or a Form.
    @MainActor func testWalkFinanceForms() {
        let app = start()
        visit(app, "hub://finance", ["cards.card", "cards.import"], "finance-card-import")
        visit(app, "hub://offset", [], "tool-offset")
        visit(app, "hub://balances", [], "tool-balances")
        visit(app, "hub://evidence", [], "tool-evidence", scrolls: 1)
        visit(app, "hub://finance", ["finance.repayment", "loan.months"], "finance-loan-months")
        visit(app, "hub://finance", ["finance.holdings", "finance.taxEstimate"], "finance-selling-estimate")
        page(app, "home-furniture") {
            self.open(app, "hub://home") && self.tap("home.category.handover", app)
                && self.tapFirst(of: self.rows(app, "home.furniture."), app)
        }
        page(app, "home-todo-form") {
            self.open(app, "hub://home") && self.tap("home.category.todos", app)
                && self.tapFirst(of: self.rows(app, "home.todo."), app)
        }
    }

    @MainActor func testWalkJobSwitch() {
        let app = start(["-HubJobStub", "-HubResumeStub"], environment: ["HubTestJobLeads": "Two roles a friend sent me"])
        visit(app, "hub://finance", ["finance.jobSwitch.row"], "job-switch", scrolls: 3)
        for (row, name) in [("finance.jobSwitch.pay", "job-pay"), ("finance.jobSwitch.sheet", "job-shared-sheet"),
                            ("finance.jobSwitch.assistants", "job-assistants"), ("finance.jobSwitch.resume", "job-resume")] {
            visit(app, "hub://finance", ["finance.jobSwitch.row", row], name, scrolls: 1)
        }
    }

    @MainActor func testWalkHealth() {
        let app = start()
        visit(app, "hub://health", [], "health", scrolls: 2)
        visit(app, "hub://health", ["health.routines.toggle"], "health-today", scrolls: 2)
        visit(app, "hub://health", ["health.checkpoint"], "health-checkpoints", scrolls: 1)
        visit(app, "hub://health", ["health.planApps"], "health-plan-apps", scrolls: 1)
        visit(app, "hub://health", ["health.edit"], "health-edit", scrolls: 1)
        visit(app, "hub://references", [], "health-references", scrolls: 1)
    }

    @MainActor func testWalkFirstRunAndCards() {
        let run = "walk-" + UUID().uuidString.prefix(8)
        let app = start(["-HubFirstRun", "-HubShowRestoreOffer", "-HubBackupSandbox", run, "-HubBackupWipe"], demo: false)
        if app.buttons["firstRun.fresh"].waitForExistence(timeout: 40) {
            snap("first-run", app)
            app.buttons["firstRun.fresh"].tap()
            if app.buttons["firstRun.continue"].waitForExistence(timeout: 20) {
                snap("first-run-areas", app)
                if app.reveal(app.buttons["firstRun.continue"]) { app.buttons["firstRun.continue"].tap() }
                settle(app.navigationBars["Today"], timeout: 30)
                snap("blank-today", app, scrolls: 1)
                // By tab, not by link: a link relaunches this app, whose arguments wipe it again.
                for area in ["Home", "Finance", "Health"] {
                    app.openArea(area)
                    sleep(1)
                    snap("blank-\(area.lowercased())", app)
                }
                // Job switch before it is set up, which the sample plan never shows.
                app.openArea("Finance")
                if tap("finance.jobSwitch.row", app) {
                    snap("blank-job-switch", app)
                } else {
                    missing("blank-job-switch")
                }
            }
        } else {
            missing("first-run")
        }
        app.terminate()
        let news = start(["-HubShowWhatsNew"])
        settle(news.buttons["whatsNew.continue"], timeout: 60)
        snap("whats-new", news)
        news.terminate()
        let tour = start(["-HubShowOnboarding"])
        settle(tour.buttons["whatsNew.takeTour"], timeout: 60)
        snap("tour-welcome", tour)
        if tour.buttons["whatsNew.takeTour"].exists {
            tour.buttons["whatsNew.takeTour"].tap()
            sleep(3)
            snap("tour-step-1", tour)
        }
    }

    // MARK: - Steps

    @MainActor private func start(_ arguments: [String] = [], environment: [String: String] = [:], demo: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.hub()
        app.launchArguments += (demo ? Self.demo : []) + ["-HubPlanEphemeral", "walk-" + UUID().uuidString.prefix(8)] + arguments
        // The what's-new and tour cards are asked for by name, so the usual skips must not be there.
        if arguments.contains("-HubShowWhatsNew") || arguments.contains("-HubShowOnboarding") {
            app.launchArguments.removeAll { $0 == "-HubSkipWhatsNew" || $0 == "-HubSkipOnboarding" }
        }
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        return app
    }

    /// The tab's root by link, then through the rows named. A row that cannot be reached is noted
    /// and the rest of the walk goes on.
    @MainActor private func visit(_ app: XCUIApplication, _ link: String, _ rows: [String], _ name: String, scrolls: Int = 0) {
        page(app, name, scrolls: scrolls) {
            guard self.open(app, link) else { return false }
            return rows.allSatisfy { self.tap($0, app) }
        }
    }

    /// One page in each orientation, reached afresh for each with the app stopped while the device
    /// turns: turning a running app cost XCTest a 60 s wait for every later step on a loaded Mac
    /// (28 Dec 2026).
    @MainActor private func page(_ app: XCUIApplication, _ name: String, scrolls: Int = 0, _ reach: () -> Bool) {
        for (orientation, prefix) in Self.orientations {
            app.terminate()
            turn(to: orientation)
            guard reach() else { missing("\(prefix)-\(name)"); continue }
            record(name, app, prefix: prefix, scrolls: scrolls)
        }
    }

    @MainActor private static var orientations: [(UIDeviceOrientation, String)] {
        XCUIApplication.isPad ? [(.portrait, "p"), (.landscapeLeft, "l")] : [(.portrait, "p")]
    }

    @MainActor private func open(_ app: XCUIApplication, _ link: String) -> Bool {
        app.open(URL(string: link)!)
        sleep(1)
        return true
    }

    /// The rows that open something: a to-do's tick shares its row's identifier.
    @MainActor private func rows(_ app: XCUIApplication, _ prefix: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND NOT (identifier ENDSWITH '.tick' OR identifier ENDSWITH '.toggle')",
            prefix))
    }

    @MainActor private func tap(_ identifier: String, _ app: XCUIApplication) -> Bool {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        _ = element.waitForExistence(timeout: 3)
        guard app.reveal(element, attempts: 8) else { return false }
        element.tap()
        sleep(1)
        return true
    }

    @MainActor private func tapFirst(of query: XCUIElementQuery, _ app: XCUIApplication) -> Bool {
        let element = query.firstMatch
        _ = element.waitForExistence(timeout: 3)
        guard app.reveal(element, attempts: 8) else { return false }
        element.tap()
        sleep(1)
        return true
    }

    /// The page as it stands and after each scroll, in both orientations on the iPad.
    @MainActor private func snap(_ name: String, _ app: XCUIApplication, scrolls: Int = 0) {
        // Rows are tapped wherever the page was scrolled to find them; a new page opens at its top.
        turn(to: .portrait)
        record(name, app, prefix: "p", scrolls: scrolls)
        guard XCUIApplication.isPad else { return }
        for _ in 0..<scrolls { app.swipeDown(velocity: .fast) }
        turn(to: .landscapeLeft)
        record(name, app, prefix: "l", scrolls: scrolls)
        for _ in 0..<scrolls { app.swipeDown(velocity: .fast) }
        turn(to: .portrait)
    }

    @MainActor private func record(_ name: String, _ app: XCUIApplication, prefix: String, scrolls: Int) {
        shot("\(prefix)-\(name)", app)
        for page in 0..<scrolls {
            scrollDown(app)
            shot("\(prefix)-\(name)-\(page + 2)", app)
        }
    }

    @MainActor private func turn(to orientation: UIDeviceOrientation) {
        guard XCUIApplication.isPad, XCUIDevice.shared.orientation != orientation else { return }
        XCUIDevice.shared.orientation = orientation
        sleep(2)
    }

    private func missing(_ what: String) {
        guard let directory else { return }
        let file = directory.appendingPathComponent("missing.txt")
        let earlier = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (earlier + what + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
