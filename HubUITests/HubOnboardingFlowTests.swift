import XCTest

/// The tour on the fictional -HubDemoRich seed: every part walks step by step
/// (`onboarding.step.<id>`), the elements its steps ring exist and can be tapped, the welcome card
/// starts it, a skip does not come back on relaunch, and Settings and the area pages replay it.
/// The step lists are spelled out here on purpose: a step added or dropped must be seen here.
final class HubOnboardingFlowTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Each part's running steps, and the element each anchored step rings.
    private static let parts: [String: [String]] = [
        "basics": ["basics.tabs", "basics.todo", "basics.search", "basics.askHub", "basics.siri", "basics.settings"],
        "home": ["home.status", "home.todos", "home.documents", "home.moveIn", "home.again"],
        "finance": ["finance.overview", "finance.loan", "finance.interest", "finance.loanRate", "finance.cards", "finance.roadmap", "finance.again"],
        "health": ["health.sprint", "health.week", "health.checkpoints", "health.apps", "health.again"],
    ]
    private static let rings: [String: String] = [
        "basics.todo": "today.headline",
        "basics.search": "search.addPaper",
        "home.status": "home.hero",
        "home.again": "home.howThisWorks",
        "finance.overview": "finance.card.cash",
        "finance.again": "finance.howThisWorks",
        "health.sprint": "health.sprint",
        "health.week": "health.routines.toggle",
        "health.again": "health.howThisWorks",
    ]

    @MainActor private func launch(_ extra: [String], plan: String = "tour-" + UUID().uuidString.prefix(8)) -> XCUIApplication {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", plan] + extra
        app.launch()
        return app
    }

    @MainActor private func step(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["onboarding.step.\(id)"]
    }

    /// Saves a picture when the run asks for them (TEST_RUNNER_HUB_SHOTS names a folder on the Mac).
    @MainActor private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HUB_SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private func walk(_ part: String, in app: XCUIApplication) {
        let ids = Self.parts[part] ?? []
        for (index, id) in ids.enumerated() {
            XCTAssertTrue(step(id, in: app).waitForExistence(timeout: 15), "\(part): step \(id) did not show")
            XCTAssertEqual(app.staticTexts["onboarding.progress"].label.contains("\(index + 1) of \(ids.count)"), true,
                           "\(id): \(app.staticTexts["onboarding.progress"].label)")
            // The card must leave the page readable: on the owner's iPhone (29 Nov 2026) it grew to
            // the full screen and hid everything behind it.
            let card = app.descendants(matching: .any)["onboarding.callout"].firstMatch
            XCTAssertTrue(card.exists, "\(id): no callout")
            XCTAssertLessThan(card.frame.height, app.frame.height * 0.5, "\(id): the callout covers the page")
            // Cards at the top sat under the status bar (walk of 27 Dec 2026).
            XCTAssertGreaterThan(card.frame.minY, 44, "\(id): the callout is under the status bar")
            if let ring = Self.rings[id] {
                let element = app.descendants(matching: .any)[ring].firstMatch
                XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) rings \(ring), which is missing")
                // The page scrolls the element into view after its push settles.
                let deadline = Date().addingTimeInterval(6)
                while !element.isHittable && Date() < deadline { usleep(250_000) }
                XCTAssertTrue(element.isHittable, "\(id) rings \(ring), which cannot be tapped")
            }
            shot("tour-\(id)")
            app.buttons["onboarding.next"].tap()
        }
        XCTAssertTrue(app.buttons["onboarding.next"].waitForNonExistence(timeout: 10), "\(part) did not end after its last step")
    }

    @MainActor func testEveryPartWalksOnTheDemoSeed() {
        for part in ["home", "finance", "health", "basics"] {
            let app = launch(["-HubOnboardingPart", part])
            walk(part, in: app)
            app.terminate()
        }
    }

    @MainActor func testWelcomeCardStartsTheTourAndASkipDoesNotReturn() {
        let plan = "tour-" + UUID().uuidString.prefix(8)
        let app = launch(["-HubShowOnboarding"], plan: plan)
        let take = app.buttons["whatsNew.takeTour"]
        XCTAssertTrue(take.waitForExistence(timeout: 20), "the welcome card did not offer the tour")
        XCTAssertTrue(app.buttons["whatsNew.continue"].exists, "Not Now is missing")
        take.tap()
        XCTAssertTrue(step("basics.tabs", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["whatsNew.takeTour"].exists, "one sheet, never two")
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(step("basics.todo", in: app).waitForExistence(timeout: 10))
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(step("basics.search", in: app).waitForExistence(timeout: 10))
        app.buttons["onboarding.skip"].tap()
        XCTAssertTrue(app.buttons["onboarding.skip"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.hubTab("Search").isSelected, "skip leaves the page where it is")
        app.terminate()

        // A plain launch, without the test-only skip arguments: the welcome card was recorded as
        // seen when shown, so neither it nor the tour comes back.
        let relaunched = XCUIApplication()
        relaunched.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", plan]
        relaunched.launch()
        XCTAssertTrue(relaunched.hubTab("Today").waitForExistence(timeout: 20))
        sleep(3)
        XCTAssertFalse(relaunched.buttons["whatsNew.takeTour"].exists)
        XCTAssertFalse(relaunched.buttons["onboarding.next"].exists)

        // Replayed from Settings > Help.
        relaunched.buttons["hub.avatar"].tap()
        let tour = relaunched.buttons["settings.tour"]
        XCTAssertTrue(relaunched.reveal(tour))
        tour.tap()
        let health = relaunched.buttons["tour.part.health"]
        XCTAssertTrue(health.waitForExistence(timeout: 10))
        health.tap()
        XCTAssertTrue(step("health.sprint", in: relaunched).waitForExistence(timeout: 10))
        XCTAssertFalse(relaunched.navigationBars["Settings"].exists, "starting the tour closes Settings")
        relaunched.buttons["onboarding.skip"].tap()
    }

    @MainActor func testHowThisWorksStartsThatAreasPart() {
        let app = launch([])
        app.openArea("Finance")
        let row = app.buttons["finance.howThisWorks"]
        XCTAssertTrue(app.reveal(row), "Finance has no How this works row")
        row.tap()
        XCTAssertTrue(step("finance.overview", in: app).waitForExistence(timeout: 10))
        app.buttons["onboarding.back"].tap()
        XCTAssertTrue(step("finance.overview", in: app).exists, "Back on the first step stays put")
        app.buttons["onboarding.next"].tap()
        XCTAssertTrue(step("finance.loan", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Home loan"].waitForExistence(timeout: 10), "the step did not open its page")
        app.buttons["onboarding.skip"].tap()
        XCTAssertTrue(app.buttons["onboarding.skip"].waitForNonExistence(timeout: 10))
    }

    @MainActor func testGuideChapterOffersItsPart() {
        let app = launch([])
        app.openTab("Search")
        let guide = app.buttons["search.guide"]
        XCTAssertTrue(app.reveal(guide))
        guide.tap()
        let home = app.buttons["guide.chapter.home"]
        XCTAssertTrue(app.reveal(home))
        home.tap()
        let take = app.buttons["guide.tour.home"]
        XCTAssertTrue(take.waitForExistence(timeout: 10), "the Home chapter does not offer its tour")
        take.tap()
        XCTAssertTrue(step("home.status", in: app).waitForExistence(timeout: 10))
        app.buttons["onboarding.skip"].tap()
    }
}
