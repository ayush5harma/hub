import SwiftUI
import HubCore

/// One thing Search can find, with the area it belongs to and where a tap goes.
struct HubSearchEntry: Identifiable {
    enum Target: Equatable {
        case route(HubRoute)
        case settings([HubRoute])
        case area(HubSection)
        /// A dated row of the money plan, opened in place.
        case roadmapEvent(String)
        case repair(String)
        case card(String)
        case jobSearch
        case resume
        /// nil is the list of everything held for others.
        case held(String?)
    }

    let id: String
    let title: String
    /// Said after the area: "Finance · Cards & rewards".
    let detail: String
    /// nil for Settings and the guide's general topics, which belong to no area.
    let area: HubTheme.Area?
    let symbol: String
    var keywords: [String] = []
    let target: Target

    var subtitle: String { [area?.title, detail].compactMap { $0 }.joined(separator: " · ") }

    /// The guide and its topics.
    var isHelp: Bool { id == "guide" || id.hasPrefix("topic.") }
}

/// Every destination, to-do, money plan row, card, holding and guide topic, by plain words. Built
/// from the data each time, so what another screen adds or removes is found or gone at once.
@MainActor enum HubSearchIndex {
    static func entries(store: PlanStore, cards: CardsStore) -> [HubSearchEntry] {
        let today = HealthEngine.dateString(Date())
        var entries: [HubSearchEntry] = []

        for section in [HubSection.home, .finance, .health] {
            entries.append(HubSearchEntry(id: "area.\(section.rawValue)", title: section.area.title, detail: "Overview",
                                          area: section.area, symbol: section.area.filledSymbol, target: .area(section)))
        }
        for category in HubCategory.allCases {
            entries.append(HubSearchEntry(id: "page.\(category.rawValue)", title: category.title, detail: "Page",
                                          area: category.area, symbol: category.symbol, keywords: category.keywords,
                                          target: .route(.category(category))))
        }
        // Screens people ask for by name. A page's id is its category's raw value, so one that becomes
        // a category is listed by the loop above and skipped here.
        entries += [
            HubSearchEntry(id: "page.job-switch", title: "Job search", detail: "Page", area: .finance, symbol: "briefcase",
                           keywords: ["job", "offer", "salary", "switch", "interview"], target: .jobSearch),
            HubSearchEntry(id: "page.resume", title: "Résumé", detail: "Page", area: .finance, symbol: "doc.text",
                           keywords: ["resume", "cv", "latex", "pdf"], target: .resume),
            HubSearchEntry(id: "page.tax", title: "Tax this year", detail: "Page", area: .finance, symbol: "percent",
                           keywords: ["tax", "advance tax", "payslip", "return"], target: .route(.taxYear)),
            HubSearchEntry(id: "page.held", title: "Money held for others", detail: "Page", area: .finance,
                           symbol: "person.2", keywords: ["held", "friend", "loan", "interest"], target: .held(nil)),
        ].filter { HubCategory(rawValue: String($0.id.dropFirst("page.".count))) == nil }
        entries.append(HubSearchEntry(id: "settings.backup", title: "Backup & restore", detail: "Settings", area: nil,
                                      symbol: "externaldrive", keywords: ["backup", "restore", "export", "new phone"],
                                      target: .settings([])))

        // A tool that is its category's page, or shares a name with one of the above, is listed once.
        let named = Set(entries.map { $0.title.lowercased() })
        for tool in HubToolCatalog.items where !named.contains(tool.title.lowercased()) && !tool.isCategoryPage {
            let route = HubRoute.tool(tool.id)
            entries.append(HubSearchEntry(id: "tool.\(tool.id)", title: tool.title,
                                          detail: tool.category?.title ?? "Settings", area: tool.area, symbol: tool.symbol,
                                          keywords: tool.keywords + [tool.subtitle],
                                          target: tool.category == nil ? .settings([route]) : .route(route)))
        }

        func due(_ day: String, open: Bool) -> String? {
            guard HealthEngine.date(day) != nil else { return nil }
            return open ? "due \(HomeText.day(day, today: today))" : "done"
        }
        for task in store.linkedTasks.map(\.task) where task.retired != true {
            entries.append(HubSearchEntry(id: "task.\(task.id)", title: task.title,
                                          detail: ["To-do", due(task.dueDate, open: task.isOpen)].compactMap { $0 }.joined(separator: ", "),
                                          area: .home, symbol: HubCategory.todos.symbol, target: .route(.todo(task.id))))
        }
        for question in store.data.homeStatus?.questions ?? [] where !question.resolved {
            entries.append(HubSearchEntry(id: "question.\(question.id)", title: question.title, detail: "House question",
                                          area: .home, symbol: HubCategory.status.symbol, target: .route(.category(.status))))
        }
        for repair in store.data.snags where !repair.issue.isEmpty {
            entries.append(HubSearchEntry(id: "repair.\(repair.id)", title: repair.issue, detail: "Repair", area: .home,
                                          symbol: HubCategory.handover.symbol, keywords: ["repair", "snag"],
                                          target: .repair(repair.id)))
        }

        let finance = store.financeWorkspace
        for event in finance.roadmap.map({ RoadmapEngine.sorted($0.events) }) ?? [] {
            let day = HealthEngine.date(event.date) == nil ? nil : HomeText.day(event.date, today: today)
            entries.append(HubSearchEntry(id: "roadmap.\(event.id)", title: event.title,
                                          detail: ["Money plan", day].compactMap { $0 }.joined(separator: ", "),
                                          area: .finance, symbol: HubCategory.roadmap.symbol, target: .roadmapEvent(event.id)))
        }
        for card in cards.workspace.profiles where card.active {
            entries.append(HubSearchEntry(id: "card.\(card.id)", title: card.nickname, detail: "Card", area: .finance,
                                          symbol: HubCategory.cards.symbol,
                                          keywords: ["card", card.issuer, card.last4 ?? ""], target: .card(card.id)))
        }
        for money in finance.heldMoney ?? [] {
            entries.append(HubSearchEntry(id: "held.\(money.id)", title: "Held for \(money.person)", detail: "Held money",
                                          area: .finance, symbol: "person.2", keywords: [money.accountLabel],
                                          target: .held(money.id)))
        }
        for holding in store.data.holdings {
            entries.append(HubSearchEntry(id: "holding.\(holding.id)", title: holding.name, detail: "Holding",
                                          area: .finance, symbol: HubCategory.holdings.symbol,
                                          keywords: ["holding", "investment"], target: .route(.category(.holdings))))
        }

        entries.append(HubSearchEntry(id: "guide", title: HubGuide.title, detail: "Guide", area: nil,
                                      symbol: "questionmark.circle", keywords: HubGuide.keywords, target: .route(.guide)))
        for topic in HubGuide.topics {
            entries.append(HubSearchEntry(id: "topic.\(topic.id)", title: topic.title, detail: "Guide",
                                          area: topic.chapter.area, symbol: topic.symbol, keywords: topic.keywords,
                                          target: .route(.guideChapter(topic.chapter, topic: topic.id))))
        }
        let areas = HubAreas.current
        return entries.filter { entry in
            // A page's own area, and the tab it sits under.
            (hubArea(entry.target).map(areas.shows) ?? true)
                && (entry.area.map { areas.shows(HubSection($0).hubArea) } ?? true)
        }
    }

    private static func hubArea(_ target: HubSearchEntry.Target) -> HubArea? {
        switch target {
        case .route(.category(let category)): HubArea.of(category: category.rawValue)
        case .route(.tool(let id)): HubToolCatalog.item(id)?.category.flatMap { HubArea.of(category: $0.rawValue) }
        case .route(.taxYear): .tax
        case .route(.todo): .home
        case .roadmapEvent: .money
        case .repair: .home
        case .card: .cards
        case .jobSearch: .jobSwitch
        case .resume: .jobSwitch
        case .held: .heldMoney
        case .area(let section): section.hubArea
        case .route, .settings: nil
        }
    }

    /// Every word of the query in the title or keywords; matches on the title come first.
    static func results(_ query: String, in entries: [HubSearchEntry]) -> [HubSearchEntry] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let found = entries.filter { HubSearch.matches(query, in: [$0.title, $0.detail, $0.area?.title ?? ""] + $0.keywords) }
        let titled = found.filter { HubSearch.matches(query, in: [$0.title]) }
        let ids = Set(titled.map(\.id))
        return titled + found.filter { !ids.contains($0.id) }
    }
}

/// The Search tab. With the field empty it offers the two things that are not looked up by name, then
/// the pages by area.
struct HubSearchView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @State private var opened = OverdueSelection()

    @State private var query = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var onWidePad: Bool { HubIPad.isWide(sizeClass) }

    var body: some View {
        ScrollView {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                // A grid of pages, so it takes the whole width: three or four tiles across, under
                // the system's title and search field.
                HubWidePageColumn {
                    starts
                        .padding(.top, HubTheme.Space.inner)
                    pages
                }
            } else {
                results
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Search")
        // Drawn under the title and always there: the default placement drew no field at all in the
        // search tab (iOS 27.0, 25 Dec 2026).
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Pages, to-dos, cards")
        .overdueSelection($opened)
    }

    /// The pages by area, as a map for someone who does not yet know what there is to type. It goes
    /// once typing starts.
    @ViewBuilder private var pages: some View {
        let areas = HubAreas.current
        ForEach([HubSection.home, .finance, .health], id: \.self) { section in
            let shown = HubCategory.categories(in: section.area).filter { category in
                HubArea.of(category: category.rawValue).map(areas.shows) ?? true
            }
            if areas.shows(section.hubArea), !shown.isEmpty {
                HubPageSection(section.area.title) {
                    HubGrid {
                        ForEach(shown) { category in
                            HubCategoryTile(category.title, symbol: category.symbol, area: category.area,
                                            identifier: "search.page.\(category.rawValue)", tap: .value(HubRoute.category(category)))
                        }
                    }
                }
            }
        }
    }

    /// The two things that are not looked up by name: one card in a column, side by side on an iPad,
    /// where one card across the wide page put each chevron a screen from its title.
    @ViewBuilder private var starts: some View {
        let addPaper = HubListRow("Add a paper", subtitle: "A statement, a payslip or a tax paper",
                                  symbol: "doc.badge.plus", area: .finance, identifier: "search.addPaper",
                                  tap: .action { HubRouter.shared.addingPaper = true })
            .hubTourAnchor(HubTourAnchorID.searchAddPaper)
        let guide = HubListRow(HubGuide.title, subtitle: "Short help for every page", symbol: "questionmark.circle",
                               identifier: "search.guide", tap: .value(HubRoute.guide))
        if onWidePad {
            HubColumnsLayout(columns: 1, spacing: HubTheme.Space.cardGap, maximumColumns: 2) {
                HubRowGroup { addPaper }
                HubRowGroup { guide }
            }
        } else {
            HubRowGroup {
                addPaper
                guide
            }
        }
    }

    /// Pages and records, then help topics under their own heading (mixed in, they read as pages);
    /// beside each other on a wide iPad.
    private var results: some View {
        let found = HubSearchIndex.results(query, in: HubSearchIndex.entries(store: store, cards: cards))
        let help = found.filter(\.isHelp)
        let rest = found.filter { !$0.isHelp }
        return HubPageColumns {
            if found.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if !rest.isEmpty {
                rows(rest).padding(.top, HubTheme.Space.inner)
            }
        } secondary: {
            if !help.isEmpty {
                HubPageSection("Help") { rows(help) }
            }
        }
        .columnsOnPadOnly()
    }

    private func rows(_ entries: [HubSearchEntry]) -> some View {
        HubRowGroup {
            ForEach(entries) { entry in
                HubListRow(entry.title, subtitle: entry.subtitle, symbol: entry.symbol, area: entry.area,
                           identifier: "search.result.\(entry.id)", tap: tap(entry.target))
            }
        }
    }

    private func tap(_ target: HubSearchEntry.Target) -> HubTap {
        let today = HealthEngine.dateString(Date())
        switch target {
        case .route(let route): return .value(route)
        case .settings(let path): return .action { HubRouter.shared.go(.settings(path)) }
        case .area(let section): return .action { HubRouter.shared.openArea(section) }
        case .roadmapEvent(let id):
            return .action { opened.event = store.financeWorkspace.roadmap?.events.first { $0.id == id } }
        case .repair(let id): return .action { opened.repair = store.data.snags.first { $0.id == id } }
        case .card(let id): return .push { CardDetailView(cardId: id) }
        case .jobSearch: return .push { JobSwitchPage(today: today) }
        case .resume: return .push { ResumePage() }
        case .held(let id):
            if let id { return .push { HeldMoneyPage(id: id, today: today) } }
            return .push { HeldMoneyListPage(today: today) }
        }
    }
}
