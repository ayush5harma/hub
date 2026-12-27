import XCTest

/// The pages the iPad layout changed (owner, 29 Nov 2026: "hub does not look optimised for
/// ipad"), in portrait and landscape, on the fictional rich seed. Opt-in like every tour. The
/// landscape shots come from XCUIScreen: an app screenshot taken after a rotation comes out
/// clipped to the portrait frame. Also runs on the iPhone, where the pages must look as before.
final class HubIPadLayoutTour: ScreenshotTourCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    @MainActor func testRecordPortrait() throws {
        XCUIDevice.shared.orientation = .portrait
        record("p")
    }

    @MainActor func testRecordLandscape() throws {
        guard XCUIApplication.isPad else { throw XCTSkip("Landscape is recorded on the iPad only") }
        XCUIDevice.shared.orientation = .landscapeLeft
        record("l")
    }

    @MainActor private func record(_ prefix: String) {
        let app = launchApp(["-HubDemoRich", "-HubCardsEphemeral", "-HubCardsStubBridge"])
        settle(app.navigationBars["Today"], timeout: 30)
        sleep(1)
        shot("\(prefix)01-today", app)
        scrollDown(app)
        shot("\(prefix)02-today-scrolled", app)
        switchTab("Search", in: app)
        sleep(1)
        shot("\(prefix)08-search", app)

        for (index, area) in ["Home", "Finance", "Health"].enumerated() {
            app.openArea(area)
            sleep(1)
            shot("\(prefix)1\(index)-area-\(area.lowercased())", app)
            scrollDown(app)
            shot("\(prefix)1\(index)-area-\(area.lowercased())-scrolled", app)
        }

        let categories = ["status", "ownership", "loan-draws", "construction", "todos", "handover", "move-in", "history",
                          "roadmap", "home-loan", "cards", "holdings", "today", "checkpoints", "plan-apps"]
        for (index, category) in categories.enumerated() {
            openCategory(category, in: app)
            shot("\(prefix)2\(String(format: "%02d", index))-category-\(category)", app)
        }
    }

    /// The category's page through the link of a tool filed under it.
    @MainActor private func openCategory(_ id: String, in app: XCUIApplication) {
        let area = ["roadmap", "home-loan", "cards", "holdings"].contains(id) ? "finance"
            : ["today", "checkpoints", "plan-apps"].contains(id) ? "health" : "home"
        app.open(URL(string: "hub://\(area)")!)
        let row = app.buttons[Self.rows[id] ?? "\(area).category.\(id)"]
        guard app.reveal(row) else { return }
        row.tap()
        sleep(2)
    }

    private static let rows = ["roadmap": "roadmap.card", "home-loan": "finance.repayment", "cards": "cards.card",
                               "holdings": "finance.holdings", "today": "health.routines.toggle"]
}
