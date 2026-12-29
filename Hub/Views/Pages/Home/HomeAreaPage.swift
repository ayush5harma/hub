import SwiftUI
import HubCore

/// The Home area: where the house stands (one hero), what to do, the two figures that move (loan drawn and
/// construction paid), what is dated in the next 30 days, the seven pages and About.
struct HomeAreaPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @State private var opened = OverdueSelection()
    @State private var settingUp = false
    /// The last tick, kept on the list with its way back. It is held here, not by the rows, so that
    /// ticking the last one does not take the Undo away with them.
    @State private var done: HubDoneTick?

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: where the house stands and what to do on the left, what is coming and where to
        // go on the right.
        HubCategoryPage(HubTheme.Area.home.title, area: .home) {
            if let status = model.status, !status.phases.isEmpty {
                HomeHero(model: model, status: status)
                    .hubTourAnchor(HubTourAnchorID.homeHero)
                    .padding(.top, HubTheme.Space.inner)
            } else {
                HubHeroCard("Your home", value: HubMetricValue(value: nil),
                            verdict: "Say what you are buying and where you are with it.",
                            addTitle: "Set up", add: .action { settingUp = true })
                    .addButtonIdentifier("home.setup")
                    .padding(.top, HubTheme.Space.inner)
            }
            toDo(model)
            LedgerSuggestionsSection()
            // A loan or a paper added before the steps still has its card.
            if let status = model.status { progress(model, status: status) }
            TermCoverSection()
        } secondary: {
            if model.status != nil {
                comingUp(model)
            }
            categories(model)
            HubAboutSection(howTo: HubPageHelp.lines(for: HubTheme.Area.home), paragraphs: about(model), sources: sources(model))
            HubTourReplayRow(area: .home)
        }
        .accessibilityIdentifier("home.area")
        .overdueSelection($opened)
        .sheet(isPresented: $settingUp) { HomeSetupForm() }
        #if DEBUG
        .task { store.blankHomeForTesting() }
        #endif
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AskHubButton(section: .home) } }
    }

    // MARK: To do

    /// Everything past its day, then the next dated house step. One list: the step is not a card of its
    /// own, and "Coming up" below leaves it out.
    @ViewBuilder private func toDo(_ model: HomeAreaModel) -> some View {
        let late = model.overdue
        let next = model.datedOpenTasks.first.map { OverdueItem(kind: .task, sourceID: $0.id, title: $0.title, date: $0.dueDate) }
        if !late.isEmpty || next != nil || done != nil {
            let shown = Set(late.map(\.id) + [next?.id].compactMap { $0 })
            // "Show all" only when the full list holds something this one does not.
            let more = HubTodo.items(store: store, cards: cards, today: model.today, days: LedgerAgenda.days)
                .contains { HubTodo.category($0.kind).area == .home && !shown.contains($0.id) }
            HubPageSection("To do", showAll: more ? .value(HubRoute.todoList(.home)) : nil, identifier: "home.todo.showAll") {
                HubRowGroup {
                    // These rows also draw the Undo, so they stay when nothing is late.
                    HubTodoRows(items: late, today: model.today, identifierPrefix: "home.overdue", selection: $opened, done: $done)
                    if let next {
                        HubTodoRows(items: [next], today: model.today, identifierPrefix: "home.comingUp", selection: $opened,
                                    done: ticking)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.alert")
            }
        }
    }

    /// Takes the next step's tick without drawing a second Undo under it.
    private var ticking: Binding<HubDoneTick?> {
        Binding(get: { nil }, set: { done = $0 })
    }

    private static func page(for kind: HomeAreaModel.DatedItem.Kind) -> HubCategory {
        switch kind {
        case .draw: .loanDraws
        case .stage: .construction
        case .question: .status
        case .task: .todos
        }
    }

    // MARK: Progress

    /// The two figures that move, for the steps this home has: a flat ready to move into has no
    /// construction to pay for.
    @ViewBuilder private func progress(_ model: HomeAreaModel, status: HomeStatus) -> some View {
        let steps = Set(status.phases.map(\.id))
        let showsLoan = status.loan != nil || steps.isEmpty || steps.contains("loan")
        let showsConstruction = status.construction != nil || steps.isEmpty || steps.contains("construction")
        if showsLoan || showsConstruction {
            HubPageSection("Loan and construction") {
                if showsLoan { loanCard(model, status: status) }
                if showsConstruction { constructionCard(model, status: status) }
            }
        }
    }

    @ViewBuilder private func loanCard(_ model: HomeAreaModel, status: HomeStatus) -> some View {
        if let loan = status.loan {
            let next = model.summary?.nextDraw
            let detail = ["drawn of \(HubFormat.compactRupees(loan.sanctionedAmount))",
                          next.map { "next \(HomeText.rupees($0.amount)) on \(HomeText.day($0.plannedDate, today: model.today))" }]
                .compactMap { $0 }.joined(separator: ", ")
            let completed = Set(loan.draws.indices.filter { loan.draws[$0].status == .drawn })
            HubMetricCard("Loan drawn", area: .home, symbol: "building.columns.fill", status: model.asOfStatus,
                          metric: .value(.rupees(model.summary?.drawnTotal)), detail: detail, hint: "Opens Loan & draws",
                          identifier: "home.card.loanDrawn", tap: .category(.loanDraws)) {
                // A track of one step is a solid blob that reads as finished.
                if loan.draws.count > 1 {
                    HubMiniChart.track(steps: loan.draws.count, completed: completed, current: model.nextDrawIndex, area: .home)
                }
            }
        } else {
            HubMetricCard("Loan drawn", area: .home, symbol: "building.columns.fill", status: model.asOfStatus,
                          metric: .notSet("Add your home loan to see it here."), hint: "Opens Loan & draws",
                          identifier: "home.card.loanDrawn", tap: .category(.loanDraws))
        }
    }

    @ViewBuilder private func constructionCard(_ model: HomeAreaModel, status: HomeStatus) -> some View {
        if let construction = status.construction {
            let stage = model.summary?.nextStage
            let detail = [construction.statedContract.map { "paid of \(HubFormat.compactRupees($0))" } ?? "paid",
                          stage.map { "next: \($0.title)" + ($0.statedAmount.map { " " + HubFormat.compactRupees($0) } ?? "") }]
                .compactMap { $0 }.joined(separator: ", ")
            let completed = Set(construction.stages.indices.filter { construction.stages[$0].status == .complete })
            let statusText = model.nextStageIndex.map { "Stage \($0 + 1) of \(construction.stages.count)" } ?? model.asOfStatus
            HubMetricCard("Construction paid", area: .home, symbol: "hammer.fill", status: statusText,
                          metric: .value(.rupees(model.summary?.constructionPaid)), detail: detail,
                          hint: "Opens Construction & payments", identifier: "home.card.constructionPaid",
                          tap: .category(.construction)) {
                if construction.stages.count > 1 {
                    HubMiniChart.track(steps: construction.stages.count, completed: completed, current: model.nextStageIndex, area: .home)
                }
            }
        } else {
            HubMetricCard("Construction paid", area: .home, symbol: "hammer.fill", status: model.asOfStatus,
                          metric: .notSet("Add the construction agreement to see it here."), hint: "Opens Construction & payments",
                          identifier: "home.card.constructionPaid", tap: .category(.construction))
        }
    }

    // MARK: Coming up

    @ViewBuilder private func comingUp(_ model: HomeAreaModel) -> some View {
        let next = model.datedOpenTasks.first.map { "task:\($0.id)" }
        let items = model.comingUp(within: 30).filter { $0.id != next }
        HubPageSection(HubSectionTitle.comingUp) {
            HubRowGroup {
                if items.isEmpty {
                    HomeEmptyRow(text: "Nothing dated in the next 30 days.")
                }
                ForEach(items.prefix(6)) { item in
                    HubListRow(item.title, subtitle: [HomeText.due(item.date, today: model.today), item.detail].filter { !$0.isEmpty }.joined(separator: " · "),
                               symbol: symbol(item.kind), area: .home,
                               identifier: "home.comingUp.\(item.id)", tap: .category(Self.page(for: item.kind)))
                }
            }
        }
    }

    private func symbol(_ kind: HomeAreaModel.DatedItem.Kind) -> String {
        switch kind {
        case .draw: "building.columns"
        case .stage: "hammer"
        case .question: "questionmark.circle"
        case .task: "checklist"
        }
    }

    // MARK: Categories

    private func categories(_ model: HomeAreaModel) -> some View {
        HubPageSection("All of Home") {
            HubRowGroup {
                ForEach(HomeCategory.allCases) { category in
                    HubListRow(category.title, subtitle: subtitle(category, model: model), symbol: category.rowSymbol, area: .home,
                               value: figure(category, model: model), hint: "Opens \(category.title)", identifier: category.identifier,
                               tap: category.hubCategory.map { HubTap.category($0) } ?? .push { category.destination })
                }
            }
        }
    }

    /// The figure worth scanning for, where a page has one; nil leaves the row to its words.
    private func figure(_ category: HomeCategory, model: HomeAreaModel) -> String? {
        switch category {
        case .loanDraws:
            guard model.status?.loan?.draws.isEmpty == false else { return nil }
            return model.summary?.drawnTotal.map(HubFormat.compactRupees)
        case .construction:
            guard let stages = model.status?.construction?.stages, !stages.isEmpty else { return nil }
            return "\(stages.filter { $0.status == .complete }.count) of \(stages.count)"
        case .moveIn:
            guard let moveIn = model.plan.moveIn, !moveIn.items.isEmpty else { return nil }
            return "\(moveIn.count(.bought)) of \(moveIn.itemsToBuy.count)"
        case .status, .ownership, .todos, .handover:
            return nil
        }
    }

    private func subtitle(_ category: HomeCategory, model: HomeAreaModel) -> String? {
        let status = model.status
        switch category {
        case .status:
            guard let phase = model.summary?.currentPhase else { return status?.phases.isEmpty ?? true ? "Not set up" : "All phases done" }
            let open = model.summary?.openQuestions.count ?? 0
            return "\(phase.title) · \(HubFormat.count(open, "open question"))"
        case .ownership:
            guard let status else { return "Not set up" }
            return HubFormat.count(status.documents.count, "document")
        case .loanDraws:
            guard let loan = status?.loan else { return "Not set up" }
            if loan.draws.isEmpty { return "No draws yet" }
            let drawn = loan.draws.filter { $0.status == .drawn }.count
            return "\(drawn) of \(HubFormat.count(loan.draws.count, "draw")) drawn"
        case .construction:
            guard let construction = status?.construction else { return "Not set up" }
            return construction.stages.isEmpty ? "No stages yet" : "Stages complete"
        case .todos:
            let overdue = model.overdueTasks.count
            return "\(model.openTasks.count) open" + (overdue > 0 ? " · \(overdue) overdue" : "")
        case .handover:
            let snags = model.plan.snags.filter { $0.status != .accepted }.count
            return [status?.construction?.targetDate.map { "Target \(HomeText.day($0, today: model.today))" }, HubFormat.count(snags, "open repair")]
                .compactMap { $0 }.joined(separator: " · ")
        case .moveIn:
            guard let moveIn = model.plan.moveIn else { return "Not set up" }
            return moveIn.items.isEmpty ? "Nothing on the list yet" : "Items bought"
        }
    }

    // MARK: About

    private func about(_ model: HomeAreaModel) -> [String] {
        var paragraphs = ["Figures come from your plan's records, not from the bank or the builder. A draw counts as drawn only once you mark it; a draw nobody confirmed is not added. Construction paid sums the payments linked to the construction agreement."]
        if model.isExample { paragraphs.append("This is a demonstration plan with fictional values. Import your own plan to see your house here.") }
        return paragraphs
    }

    private func sources(_ model: HomeAreaModel) -> [String] {
        var sources = ["House status as of \(HomeText.date(model.status?.asOf))"]
        sources.append(model.isExample ? "Demonstration plan" : "Private plan on this device")
        return sources
    }
}

/// The status hero: which step of the house is under way and how many there are, what it means for the
/// move-in day, and the track. One button to House status.
struct HomeHero: View {
    let model: HomeAreaModel
    let status: HomeStatus

    var body: some View {
        let current = model.summary?.currentPhase
        let count = status.phases.count
        let position = model.currentPhaseIndex.map { $0 + 1 } ?? count
        let step = current?.title ?? "All phases done"
        HubHeroCard([step, model.plan.propertyName].filter { !$0.isEmpty }.joined(separator: " · "),
                    value: HubMetricValue(value: "\(position) of \(count)", spoken: HomePhaseTrack.spoken(status.phases)),
                    freshness: model.asOfStatus, verdict: verdict, tone: isPastTarget ? .caution : .normal,
                    hint: "Opens House status", identifier: "home.hero", tap: .category(.status)) {
            HomePhaseTrack(phases: status.phases)
        } rows: {
            let lines = [model.registeredText, status.headline].compactMap { $0 }.filter { !$0.isEmpty }
            if let first = lines.first {
                HubValueRow(title: first, subtitle: lines.count > 1 ? lines[1] : nil)
            }
        }
        .chartAtOwnHeight()
    }

    private var daysToTarget: Int? {
        model.summary?.currentPhase == nil ? nil : model.summary?.daysToTarget
    }

    private var isPastTarget: Bool { (daysToTarget ?? 0) < 0 }

    /// "412 days to possession. Handover next."
    private var verdict: String? {
        let days = daysToTarget.map { days in
            let count = "\(abs(days).formatted()) \(abs(days) == 1 ? "day" : "days")"
            return days >= 0 ? "\(count) to possession" : "\(count) past the possession target"
        }
        let parts = [days, model.nextPhase.map { "\($0.title) next" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ". ") + "."
    }
}
