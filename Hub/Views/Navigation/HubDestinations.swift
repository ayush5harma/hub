import SwiftUI
import HubCore

/// What every category and area opens: the one place a new page is plugged in, one line each.
/// Areas open the overviews so `hub://home|finance|health`, the intents and the
/// widget land on the same screen as its tab; each overview's body is its area page.
@MainActor enum HubDestinations {
    /// Each category page in its own colour: the wash, card glyphs and titles take
    /// the category's hue from the environment, so no page file carries colour code.
    static func category(_ category: HubCategory) -> some View {
        page(category).hubCategoryStyle(category)
    }

    @ViewBuilder private static func page(_ category: HubCategory) -> some View {
        switch category {
        case .status: HomeStatusPage()
        case .ownership: HomeOwnershipPage()
        case .loanDraws: HomeLoanDrawsPage()
        case .construction: HomeConstructionPage()
        case .todos: HomeTodosPage()
        case .handover: HomeHandoverPage()
        case .moveIn: HomeMoveInPage()
        case .history: PurchaseRecordPage()
        case .termCover: TermCoverPage()
        case .roadmap: MoneyRoadmapPage()
        case .homeLoan: HomeLoanPage()
        case .cards: CardsRewardsPage()
        case .holdings: HoldingsTaxPage()
        case .tax: TaxYearPage()
        case .heldMoney: HeldMoneyListPage(today: HealthEngine.dateString(Date()))
        case .jobSwitch: JobSwitchPage()
        case .today: HealthTodayPage()
        case .checkpoints: HealthCheckpointsPage()
        case .planApps: HealthPlanAppsPage()
        case .healthCover: HealthCoverPage()
        }
    }

    @ViewBuilder static func area(_ section: HubSection) -> some View {
        switch section {
        case .home: HomeHubView()
        case .finance: FinanceHubView()
        case .health: HealthHubView()
        }
    }
}

/// Resolves a HubRoute pushed on any Hub stack.
struct HubRouteView: View {
    let route: HubRoute

    var body: some View {
        switch route {
        case .area(let section): HubDestinations.area(section)
        case .category(let category): HubDestinations.category(category)
        case .tool(let id): HubToolDestination(id: id)
        case .todo(let id): HomeTaskDetail(taskID: id)
        case .todoList(let section): HubTodoListView(section: section)
        case .taxYear: TaxYearPage()
        case .guide: HubGuideView()
        case .guideChapter(let chapter, let topic): HubGuideChapterView(chapter: chapter, topic: topic)
        case .whatsNew: HubWhatsNewPage()
        }
    }
}

extension HubRoute {
    /// The name of the page a route opens, for a row that says "Open …".
    @MainActor var pageTitle: String {
        switch self {
        case .area(let section): section.area.title
        case .category(let category): category.title
        case .tool(let id): HubToolCatalog.item(id)?.title ?? "page"
        case .todo: "to-do"
        case .todoList(let section): section.map { "\($0.area.title) to do" } ?? "To do"
        case .taxYear: "Tax this year"
        case .guide: HubGuide.title
        case .guideChapter(let chapter, _): chapter.title
        case .whatsNew: "What's new"
        }
    }
}

extension View {
    /// Every Hub NavigationStack resolves routes the same way.
    func hubRouteDestinations() -> some View {
        navigationDestination(for: HubRoute.self) { HubRouteView(route: $0) }
    }
}

struct HubToolDestination: View {
    let id: String

    var body: some View {
        if let item = HubToolCatalog.item(id) {
            item.destination()
        } else if let category = HubToolCatalog.successor(of: id) {
            HubDestinations.category(category)
        } else {
            ContentUnavailableView("Not in Hub", systemImage: "questionmark.square.dashed",
                                   description: Text("This link names a screen Hub does not have."))
        }
    }
}
