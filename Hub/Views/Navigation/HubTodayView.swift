import SwiftUI
import HubCore

/// Today: what is waiting, ticked where it can be, then how each area stands. One fixed layout.
struct HubTodayView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @AppStorage(HubAreas.defaultsKey) private var hiddenAreas = ""
    @AppStorage(HubSetupStep.dismissedKey) private var dismissedSteps = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var titleInColumn: Bool { HubIPad.isWide(sizeClass) }
    @State private var opened = OverdueSelection()
    @State private var done: HubDoneTick?
    @State private var releaseNotes: AppUpdateOffer?
    @State private var width: CGFloat = 0

    /// Few enough that the three areas below stay close; the rest are behind "See all". Beside the
    /// areas there is room for twice as many: five left half a wide iPad blank under a headline
    /// that counted more (design review, 28 Dec 2026).
    static func rows(twoColumns: Bool) -> Int { twoColumns ? 10 : 5 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let today = HealthEngine.dateString(context.date)
            let areas = HubAreas(stored: hiddenAreas)
            let items = HubTodo.items(store: store, cards: cards, today: today)
            // Only a person's own plan is asked for: the sample and the example are already filled.
            let steps = store.showsExample ? [] : HubSetupStep.pending(
                plan: store.data, hasCard: !cards.workspace.profiles.isEmpty, areas: areas,
                dismissed: Set(dismissedSteps.split(separator: ",").map(String.init)))
            ScrollView {
                // A wide iPad sets what is waiting beside how the areas stand; the order below is
                // the single column's, so compact widths read as before.
                HubPageColumns {
                    if titleInColumn { HubColumnTitle("Today") }
                } primary: {
                    if store.isSample { HubSampleRows() }
                    Text(TodoList.headline(items, today: today))
                        .font(HubType.pageHeadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, HubTheme.Space.inner)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("today.headline")
                        .hubTourAnchor(HubTourAnchorID.todayHeadline)
                    LinkedSyncNotices()
                    if let offer = AppUpdateModel.shared.banner {
                        AppUpdateBanner(offer: offer) { releaseNotes = offer }
                    }
                    todo(items, today: today,
                         limit: Self.rows(twoColumns: HubIPad.twoColumns(sizeClass, textSize, width: width)))
                    if !steps.isEmpty {
                        HubPageSection("Set up") { setUp(steps) }
                    }
                } secondary: {
                    HubPageSection("Your areas") { areaTiles(areas, today: today, now: context.date) }
                    LedgerSuggestionsSection()
                }
                .columnsOnPadOnly()
                .hubTodayWash()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityIdentifier("tab.today")
            .hubColumnTitle("Today", inColumn: titleInColumn)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { AskHubButton(section: .summary) }
            HubAvatarToolbar()
        }
        .overdueSelection($opened)
        .sheet(item: $releaseNotes) { AppUpdateNotesSheet(offer: $0) }
    }

    /// Up to `limit` rows, and "Show all" when the full list holds more: rows cut off here, or
    /// things dated past this week.
    @ViewBuilder private func todo(_ items: [OverdueItem], today: String, limit: Int) -> some View {
        let rows = Array(items.prefix(limit))
        let listed = Set(rows.map(\.id))
        let more = HubTodo.items(store: store, cards: cards, today: today, days: LedgerAgenda.days)
            .contains { !listed.contains($0.id) }
        if !rows.isEmpty || done != nil || more {
            HubPageSection("To do", showAll: more ? .value(HubRoute.todoList(nil)) : nil, identifier: "today.seeAll") {
                if !rows.isEmpty || done != nil {
                    HubRowGroup {
                        HubTodoRows(items: rows, today: today, identifierPrefix: "today.todo", showsArea: true,
                                    selection: $opened, done: $done)
                    }
                }
            }
        }
    }

    @ViewBuilder private func areaTiles(_ areas: HubAreas, today: String, now: Date) -> some View {
        if areas.shows(.home) {
            let next = HubTodo.items(store: store, cards: cards, today: today, days: 366)
                .first { $0.date >= today && $0.area == .home }
            tile(.home, HubTodayFacts.home(store.data.homeStatus, payments: store.data.payments, next: next, today: today),
                 unset: "Its stages, loan and papers")
        }
        if areas.shows(.money) {
            tile(.finance, HubTodayFacts.finance(store.financeWorkspace, today: today,
                                                 hasRecords: !store.data.holdings.isEmpty || !cards.workspace.profiles.isEmpty),
                 unset: "Your balance and money plan")
        }
        if areas.shows(.health) {
            tile(.health, HubTodayFacts.health(store.healthWorkspace, now: now), unset: "A sprint with a week plan")
        }
    }

    /// The area's figure and small chart; one row to set it up where nothing is entered, never an
    /// empty tile.
    @ViewBuilder private func tile(_ section: HubSection, _ tile: HubTodayTile?, unset: String) -> some View {
        let identifier = "today.area.\(section.rawValue)"
        let hint = "Opens the \(section.area.title) tab"
        let open = HubTap.action { HubRouter.shared.openArea(section) }
        if let tile {
            if case .none = tile.chart {
                HubMetricCard(section.area.title, area: section.area, metric: tile.metric, detail: tile.detail,
                              hint: hint, identifier: identifier, tap: open)
            } else {
                HubMetricCard(section.area.title, area: section.area, metric: tile.metric, detail: tile.detail,
                              hint: hint, identifier: identifier, tap: open) {
                    chart(tile.chart, area: section.area, today: HealthEngine.dateString(Date()))
                }
            }
        } else {
            HubRowGroup {
                HubListRow("Set up \(section.area.title)", subtitle: unset, symbol: section.area.filledSymbol,
                           area: section.area, hint: hint, identifier: identifier, tap: open)
            }
        }
    }

    @ViewBuilder private func chart(_ chart: HubTodayTile.Chart, area: HubTheme.Area, today: String) -> some View {
        switch chart {
        case .none: EmptyView()
        case .track(let steps, let completed, let current):
            HubMiniChart.track(steps: steps, completed: completed, current: current, area: area)
        case .trend(let points, let floor):
            HubMiniChart.trend(points, floor: floor, today: today, area: area, captions: false)
        case .progress(let fraction):
            HubMiniChart.progress(fraction, area: area)
        }
    }

    private func setUp(_ steps: [HubSetupStep]) -> some View {
        HubRowGroup {
            ForEach(steps) { step in
                // Beside the row at large text the title wrapped one word to a line (27 Dec 2026).
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    HubListRow(step.title, symbol: step.area.tint.filledSymbol, area: step.area.tint,
                               hint: "Opens the page that adds it", identifier: "today.setup.\(step.id)",
                               tap: .action { open(step) })
                    Button { dismissedSteps = dismissedSteps.isEmpty ? step.id : dismissedSteps + "," + step.id } label: {
                        Group {
                            if textSize.isAccessibilitySize { Text("Not now") } else { Image(systemName: "xmark") }
                        }
                            .foregroundStyle(HubTheme.secondaryText)
                            .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss: \(step.title)")
                    .accessibilityIdentifier("today.setup.dismiss.\(step.id)")
                    .padding(.trailing, textSize.isAccessibilitySize ? HubTheme.Space.margin : 4)
                }
            }
        }
    }

    private func open(_ step: HubSetupStep) {
        guard let category = HubCategory(rawValue: step.category) else { return }
        HubRouter.shared.go(.tab(HubTab(category.area), [.category(category)]))
    }
}

/// What Today says while the sample is up, with the way out of it and the tour.
private struct HubSampleRows: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards

    var body: some View {
        HubRowGroup {
            HubListRow("Start with my own", subtitle: "Sample data, not saved",
                       symbol: "arrow.uturn.backward.circle.fill", identifier: "today.sample.leave",
                       tap: .action { HubSample.leave(store: store, cards: cards) })
            HubListRow("Take the tour", subtitle: "A short look at each page", symbol: "play.circle.fill",
                       identifier: "today.sample.tour", tap: .action { HubTour.shared.start() })
        }
    }
}

/// One area's tile on Today: its figure, one line under it and a small chart.
struct HubTodayTile {
    enum Chart {
        case none
        case track(steps: Int, completed: Set<Int>, current: Int?)
        case trend([HubTrendPoint], floor: Double?)
        case progress(Double)
    }

    let metric: HubMetricBody
    var detail: String? = nil
    var chart: Chart = .none
}

/// How each area stands. Nil where nothing is entered. Unknown is said, never filled in.
@MainActor enum HubTodayFacts {
    static func home(_ status: HomeStatus?, payments: [PaymentMilestone], next: OverdueItem?, today: String) -> HubTodayTile? {
        guard let status else { return nil }
        let coming = next.map { "Next date: \($0.title), \(HomeText.day($0.date, today: today))." } ?? "No dates ahead."
        let phases = status.phases
        guard !phases.isEmpty else { return HubTodayTile(metric: .sentence(coming)) }
        let current = HomeStatusSummary(status: status, payments: payments, today: today).currentPhase
        let index = current.flatMap { phase in phases.firstIndex { $0.id == phase.id } }
        let done = Set(phases.indices.filter { phases[$0].status == .done })
        let stage = index.map { "Stage \($0 + 1) of \(phases.count). " } ?? "All \(phases.count) stages are done. "
        return HubTodayTile(metric: .sentence(current?.title ?? "All stages done"), detail: stage + coming,
                            chart: .track(steps: phases.count, completed: done, current: index))
    }

    /// The one place Today takes the lowest balance from.
    static func lowest(_ roadmap: FinanceRoadmap, today: String) -> RoadmapTrough? { RoadmapEngine.lowestAhead(roadmap, today: today) }

    static func finance(_ finance: FinanceWorkspace, today: String, hasRecords: Bool = false) -> HubTodayTile? {
        let roadmap = finance.roadmap
        guard finance.bankCash != nil || roadmap != nil || hasRecords else { return nil }
        var parts: [String] = []
        if finance.bankCash == nil {
            parts.append("Bank balance not added.")
        } else {
            let dated = HubFormat.parse(finance.asOf) == nil ? "date not set" : HomeText.day(finance.asOf, today: today)
            parts.append("In the bank, \(dated).")
        }
        var chart = HubTodayTile.Chart.none
        if let roadmap, let low = lowest(roadmap, today: today) {
            // A low already behind us is not something still coming.
            let lead = low.date < today ? "Lowest in your plan" : "Lowest"
            var line = "\(lead): \(HubFormat.compactRupees(low.balance)) on \(HomeText.day(low.date, today: today))"
            if let floor = roadmap.reserveFloor {
                line += ", \(low.isBelowFloor ? "below" : "above") your \(HubFormat.compactRupees(floor)) floor"
            }
            parts.append(line + ".")
            if low.unknownAmountCount > 0 { parts.append("Some amounts are not known.") }
            if let opening = roadmap.openingBalance {
                let steps = RoadmapCashModel(roadmap: roadmap, today: today).steps
                let now = steps.last { $0.iso <= today && $0.balance != nil }?.balance ?? opening.amount
                let ahead = steps.filter { $0.iso > today }.map { HubTrendPoint(date: $0.iso, value: $0.balance) }
                chart = .trend([HubTrendPoint(date: today, value: now)] + ahead, floor: roadmap.reserveFloor)
            }
        }
        return HubTodayTile(metric: .value(.rupees(finance.bankCash)), detail: parts.joined(separator: " "), chart: chart)
    }

    static func health(_ workspace: HealthWorkspace, now: Date) -> HubTodayTile? {
        let overview = HealthOverview(workspace: workspace, now: now)
        switch overview.phase {
        case .unset: return nil
        case .beforeStart(let days):
            return HubTodayTile(metric: .value(HubMetricValue(value: "Day 1")),
                                detail: days == 1 ? "Is tomorrow." : "Is in \(days) days.")
        case .complete:
            return HubTodayTile(metric: .sentence("All \(workspace.durationDays) days are done."))
        case .active(let day):
            let clock = overview.clockTime
            let next = overview.habits.filter { !$0.time.isEmpty && $0.time >= clock }.min { $0.time < $1.time }
            let coming = next.map { "Next: \($0.title) at \(HubFormat.time($0.time))." } ?? "Nothing more timed today."
            return HubTodayTile(metric: .value(HubMetricValue(value: "Day \(day)")),
                                detail: "Of \(workspace.durationDays). \(coming)",
                                chart: .progress(Double(day) / Double(max(workspace.durationDays, 1))))
        }
    }
}
