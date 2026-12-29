import Foundation
import XCTest
import HubCore
@testable import Hub

/// The registry, the catalogue, the router, Today and Search. Synthetic values only.
@MainActor final class HubNavigationTests: XCTestCase {
    /// A date in another year than today's carries its year, so "today" is pinned to the fixtures' year
    /// or the expected wording would change on 1 January.
    override func invokeTest() {
        HubFormat.$todayOverride.withValue("2026-12-25") { super.invokeTest() }
    }

    func testCategoriesMatchTheAreaContract() {
        XCTAssertEqual(HubCategory.categories(in: .home).map(\.rawValue),
                       ["status", "ownership", "loan-draws", "construction", "todos", "handover", "move-in", "history", "term-cover"])
        XCTAssertEqual(HubCategory.categories(in: .finance).map(\.rawValue), ["roadmap", "home-loan", "cards", "holdings", "tax", "held", "job-switch"])
        XCTAssertEqual(HubCategory.categories(in: .health).map(\.rawValue), ["today", "checkpoints", "plan-apps", "health-cover"])
    }

    func testCatalogueHoldsUniqueToolsAndEveryOneIsAnIntentCase() {
        let ids = HubToolCatalog.items.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains("review"), "the weekly review left with the Body page in 3.1")
        XCTAssertEqual(Set(HubTool.allCases.map(\.rawValue)), Set(ids))
        XCTAssertEqual(HubToolCatalog.settingsItems.map(\.id).sorted(), ["connections", "hubConnection"])
    }

    func testEveryToolHostPushesTheToolInItsAreasTab() {
        XCTAssertEqual(HubToolCatalog.items.filter(\.isCategoryPage).count, HubToolItem.categoryPageIDs.count)
        for item in HubToolCatalog.items {
            let destination = HubRouter.destination(for: URL(string: "hub://\(item.id)")!)
            if let category = item.category, item.isCategoryPage {
                XCTAssertEqual(destination, .tab(HubTab(category.area), [.category(category)]), item.id)
            } else if let category = item.category {
                XCTAssertEqual(destination, .tab(HubTab(category.area), [.category(category), .tool(item.id)]), item.id)
            } else {
                XCTAssertEqual(destination, .settings([.tool(item.id)]), item.id)
            }
        }
    }

    /// The purchase tools left once the house was bought, and saved links still name them.
    func testRemovedToolsOpenThePageThatHasTheirFactsNow() {
        let record = ["meeting", "decisions", "token", "cases", "banks", "steps", "property", "valuation", "deal",
                      "journey", "snapshot", "money"]
        for id in record {
            XCTAssertNil(HubToolCatalog.item(id), id)
            XCTAssertNil(HubTool(rawValue: id), id)
            XCTAssertEqual(HubRouter.destination(for: URL(string: "hub://\(id)")!), .tab(.home, [.category(.history)]), id)
        }
        XCTAssertEqual(HubRouter.destination(for: URL(string: "hub://Tax")!), .tab(.finance, [.category(.tax)]))
        for id in HubToolCatalog.removedTools.keys where HubToolCatalog.item(id) == nil {
            XCTAssertNotNil(HubRouter.destination(for: URL(string: "hub://\(id)")!), id)
        }
        // A page that is its category and has no tool of its own is reached by the category's name
        // (the two cover pages could not be linked to at all in 3.10).
        XCTAssertEqual(HubRouter.destination(for: URL(string: "hub://health-cover")!), .tab(.health, [.category(.healthCover)]))
        XCTAssertEqual(HubRouter.destination(for: URL(string: "hub://term-cover")!), .tab(.home, [.category(.termCover)]))
        for category in HubCategory.allCases {
            XCTAssertNotNil(HubRouter.destination(for: URL(string: "hub://\(category.rawValue)")!), category.rawValue)
        }
        XCTAssertNil(HubToolCatalog.successor(of: "roadmap"), "a tool that still exists is never redirected")
        XCTAssertEqual(HubCategory.history.title, "Purchase record")
        for word in ["TDS", "stamp duty", "furniture", "price paid"] {
            XCTAssertTrue(HubCategory.history.matches(word), word)
        }
    }

    func testAreaAndTabHosts() {
        func route(_ link: String) -> HubRouter.Destination? { HubRouter.destination(for: URL(string: link)!) }
        XCTAssertEqual(route("hub://today"), .tab(.today, []))
        XCTAssertEqual(route("hub://home"), .tab(.home, []))
        XCTAssertEqual(route("hub://finance"), .tab(.finance, []))
        XCTAssertEqual(route("hub://health"), .tab(.health, []))
        XCTAssertEqual(route("hub://search"), .tab(.search, []))
        XCTAssertEqual(route("hub://settings"), .settings([]))
        XCTAssertEqual(route("hub://guide"), .tab(.search, [.guide]))
        XCTAssertEqual(route("hub://cardimport"), .tab(.finance, [.category(.cards), .tool("cardImport")]))
        XCTAssertNil(route("hub://nowhere"))
        XCTAssertNil(route("https://home"))
    }

    /// Widgets, saved shortcuts and Calendar reminders still hold links to screens that are gone.
    func testLinksSavedByEarlierVersionsStillLand() {
        func route(_ link: String) -> HubRouter.Destination? { HubRouter.destination(for: URL(string: link)!) }
        XCTAssertEqual(route("hub://summary"), .tab(.today, []))
        XCTAssertEqual(route("hub://browse"), .tab(.search, []))
        XCTAssertEqual(route("hub://tools"), .tab(.search, []))
        XCTAssertEqual(route("hub://insights"), .tab(.today, []))
        XCTAssertEqual(route("hub://insights/finance"), .tab(.finance, []))
        XCTAssertEqual(route("hub://insights/Health/"), .tab(.health, []))
        XCTAssertEqual(route("hub://insights/move-in"), .tab(.home, [.category(.moveIn)]))
        XCTAssertNil(route("hub://insights/nowhere"))
        XCTAssertEqual(route("hub://outlook"), .tab(.today, []))
        XCTAssertEqual(route("hub://outlook/overview"), .tab(.today, []))
        XCTAssertEqual(route("hub://outlook/debt-free"), .tab(.finance, [.category(.homeLoan)]))
        XCTAssertNil(route("hub://outlook/nowhere"))
        XCTAssertEqual(route("hub://section/home"), .tab(.home, []))
        XCTAssertEqual(route("hub://section/anything"), .tab(.today, []))
    }

    func testIntentsLandWhereTheLinksDo() {
        let router = HubRouter.shared
        router.openArea(.finance)
        XCTAssertEqual(router.tab, .finance)
        XCTAssertEqual(router.financePath, [])
        router.openTool(HubTool.connections.rawValue)
        XCTAssertTrue(router.showingSettings)
        XCTAssertEqual(router.settingsPath, [.tool("connections")])
        router.openTool(HubTool.milestones.rawValue)
        XCTAssertFalse(router.showingSettings)
        XCTAssertEqual(router.tab, .health)
        XCTAssertEqual(router.healthPath, [.category(.checkpoints)], "milestones are the Checkpoints page itself")
        router.openTool(HubTool.cardImport.rawValue)
        XCTAssertEqual(router.financePath, [.category(.cards), .tool("cardImport")])
        router.go(.tab(.today, []))
    }

    func testSettingsWaitsForTheAddPaperSheetToGo() {
        let router = HubRouter()
        router.addingPaper = true
        router.go(.settings([]))
        XCTAssertFalse(router.addingPaper)
        XCTAssertFalse(router.showingSettings, "Settings must not present while the other sheet dismisses")
        router.sheetDismissed()
        XCTAssertTrue(router.showingSettings)
        router.go(.tab(.today, []))
        router.sheetDismissed()
        XCTAssertFalse(router.showingSettings)
    }

    func testSearchUsesCatalogueKeywordsAndCategoryNames() {
        XCTAssertTrue(HubToolCatalog.item("repayment")!.matches("EMI"))
        XCTAssertTrue(HubToolCatalog.item("cardImport")!.matches("cards rewards statement"))
        XCTAssertTrue(HubCategory.loanDraws.matches("disbursement"))
        XCTAssertFalse(HubCategory.today.matches("rupees"))
    }

    func testEditStartsOnTheRecordedStatusAndOnlyMarkAsDrawnPreselectsDrawn() {
        let planned = HomeDraw(id: "d", plannedDate: "2027-03-01", amount: 1_00_000, status: .planned)
        XCTAssertEqual(HomeDrawEditor.initialStatus(for: planned, markingDrawn: false), .planned)
        XCTAssertEqual(HomeDrawEditor.initialStatus(for: planned, markingDrawn: true), .drawn)
    }

    func testSearchFindsLoanTaxAndJobAndSaysTheArea() throws {
        let (store, cards) = try stores()
        let entries = HubSearchIndex.entries(store: store, cards: cards)
        XCTAssertEqual(entries.map(\.id).count, Set(entries.map(\.id)).count, "ids name rows")
        func found(_ query: String) -> [HubSearchEntry] { HubSearchIndex.results(query, in: entries) }
        let loan = found("loan")
        XCTAssertTrue(loan.contains { $0.id == "page.home-loan" && $0.subtitle == "Finance · Page" }, "\(loan.map(\.id))")
        XCTAssertTrue(loan.contains { $0.id == "page.loan-draws" && $0.area == .home })
        XCTAssertTrue(found("tax").contains { $0.id == "page.tax" })
        XCTAssertEqual(found("job").first?.id, "page.job-switch")
        XCTAssertEqual(found("backup").first { $0.title == "Backup & restore" }?.target, .settings([]))
        let task = try XCTUnwrap(store.data.tasks.first { $0.retired != true })
        XCTAssertTrue(found(task.title).contains { $0.id == "task.\(task.id)" })
        let event = try XCTUnwrap(store.financeWorkspace.roadmap?.events.first, "the example has a money plan")
        XCTAssertTrue(found(event.title).contains { $0.target == .roadmapEvent(event.id) })
        XCTAssertTrue(found("").isEmpty)
        XCTAssertTrue(found("zzzz").isEmpty)
    }

    func testAreaTilesSayUnknownsAndTheLowestAgainstTheFloor() throws {
        let today = "2026-12-25"
        var finance = FinanceWorkspace()
        XCTAssertNil(HubTodayFacts.finance(finance, today: today), "nothing entered: a set-up row, not an empty tile")
        XCTAssertEqual(HubTodayFacts.finance(finance, today: today, hasRecords: true)?.detail, "Bank balance not added.")
        finance.bankCash = 5_00_000
        finance.asOf = "2026-12-20"
        finance.roadmap = FinanceRoadmap(reserveFloor: 3_00_000,
                                         events: [RoadmapEvent(id: "fee", date: "2027-01-10", title: "Sample fee",
                                                               direction: .outflow, amount: 4_00_000)])
        let tile = try XCTUnwrap(HubTodayFacts.finance(finance, today: today))
        XCTAssertEqual(tile.metric, .value(.rupees(5_00_000)))
        XCTAssertEqual(tile.detail, "In the bank, 20 Dec. Lowest: ₹1 L on 10 Jan 2027, below your ₹3 L floor.")
        XCTAssertNil(HubTodayFacts.home(nil, payments: [], next: nil, today: today))
        var health = HealthWorkspace()
        health.startDate = ""
        XCTAssertNil(HubTodayFacts.health(health, now: Date()))
    }

    private func stores() throws -> (PlanStore, CardsStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (PlanStore(directory: url), CardsStore(directory: url.appendingPathComponent("cards", isDirectory: true)))
    }
}
