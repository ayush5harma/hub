import SwiftUI
import HubCore

/// Everything the Home pages read, derived once per render from the saved plan and today's date.
/// Unknowns stay nil so the pages can say "Not set" instead of a zero (AGENTS.md).
@MainActor struct HomeAreaModel {
    let plan: PlanData
    let status: HomeStatus?
    let summary: HomeStatusSummary?
    let today: String
    /// Each to-do's merge with its linked reminder, by task id. `plan.tasks` already carries the
    /// live dates and ticks, so every list below sorts and groups by what Reminders says.
    let linked: [String: LinkedTask]
    /// Whether the plan is invented example data, which the pages say.
    let isExample: Bool

    init(store: PlanStore, today: Date = Date()) {
        isExample = store.showsExample
        let merged = store.linkedTasks
        var plan = store.data
        plan.tasks = merged.map(\.task)
        self.plan = plan
        linked = Dictionary(merged.map { ($0.task.id, $0) }, uniquingKeysWith: { first, _ in first })
        status = store.data.homeStatus
        let day = HealthEngine.dateString(today)
        self.today = day
        summary = store.data.homeStatus.map { HomeStatusSummary(status: $0, payments: store.data.payments, today: day) }
    }

    // MARK: Headline

    var purchasePhase: HomePhase? { status?.phases.first { $0.id == "purchase" } ?? status?.phases.first }

    /// "Registered 3 Nov 2026": the day the first phase closed, or nil before it has.
    var registeredText: String? {
        guard let phase = purchasePhase, phase.status == .done, let date = phase.date else { return nil }
        return "Registered \(HubFormat.date(date))"
    }

    /// "Fictional villa 7 · Registered 3 Nov 2026", as VoiceOver reads the hero.
    var heroTitle: String {
        [plan.propertyName, registeredText].compactMap { $0 }.joined(separator: " · ")
    }

    var asOfStatus: String {
        guard let asOf = status?.asOf, !asOf.isEmpty else { return "Not dated" }
        return "As of \(HubFormat.shortDate(asOf))"
    }

    var currentPhaseIndex: Int? {
        guard let status, let current = summary?.currentPhase else { return nil }
        return status.phases.firstIndex { $0.id == current.id }
    }

    var nextPhase: HomePhase? {
        guard let status, let index = currentPhaseIndex, index + 1 < status.phases.count else { return nil }
        return status.phases[index + 1]
    }

    // MARK: Loan

    var nextDrawIndex: Int? {
        guard let loan = status?.loan, let next = summary?.nextDraw else { return nil }
        return loan.draws.firstIndex { $0.id == next.id }
    }

    // MARK: Construction

    var constructionPayments: [PaymentMilestone] {
        let ids = status?.construction?.paymentIDs ?? []
        return ids.compactMap { id in plan.payments.first { $0.id == id } }
    }

    var nextStageIndex: Int? {
        guard let construction = status?.construction, let next = summary?.nextStage else { return nil }
        return construction.stages.firstIndex { $0.id == next.id }
    }

    // MARK: To-dos

    /// Not retired; done ones included, so pages can collapse them.
    var activeTasks: [JourneyTask] { plan.tasks.filter { !$0.isRetired } }

    var openTasks: [JourneyTask] { plan.tasks.filter(\.isOpen) }

    var overdueTasks: [JourneyTask] {
        openTasks.filter { validDay($0.dueDate).map { $0 < today } ?? false }.sorted { $0.dueDate < $1.dueDate }
    }

    var datedOpenTasks: [JourneyTask] {
        openTasks.filter { validDay($0.dueDate).map { $0 >= today } ?? false }.sorted { $0.dueDate < $1.dueDate }
    }

    var undatedOpenTasks: [JourneyTask] { openTasks.filter { validDay($0.dueDate) == nil } }

    var doneTasks: [JourneyTask] { activeTasks.filter(\.complete) }

    /// The earliest open dated task, overdue first (Next house step).
    var nextTask: JourneyTask? { overdueTasks.first ?? datedOpenTasks.first }

    // MARK: Coming up and overdue

    struct DatedItem: Identifiable {
        enum Kind { case draw, stage, question, task }
        let id: String
        let kind: Kind
        let title: String
        let detail: String
        let date: String
    }

    /// Dated house items in the next `days` days: draws, the build target and questions from the
    /// engine, plus open dated to-dos; soonest first.
    func comingUp(within days: Int = 30) -> [DatedItem] {
        let engine = (summary?.upcoming(within: days) ?? []).map(item)
        let end = HealthEngine.date(today).flatMap { HealthEngine.calendar.date(byAdding: .day, value: days, to: $0) }
            .map(HealthEngine.dateString) ?? today
        let tasks = datedOpenTasks.filter { $0.dueDate <= end }.map(item)
        return (engine + tasks).sorted { $0.date < $1.date }
    }

    /// The house's past-due items, from the one list Today counts, so the two agree.
    var overdue: [OverdueItem] {
        // Cards are Finance's, so an empty set of them changes nothing here.
        TodoList.items(plan: plan, cards: CardsWorkspace(), areas: HubAreas.current, today: today)
            .filter { $0.area == .home && $0.isLate(on: today) }
    }

    private func item(_ upcoming: HomeUpcomingItem) -> DatedItem {
        switch upcoming.kind {
        case .draw:
            let draw = status?.loan?.draws.first { $0.id == upcoming.sourceID }
            let amount = upcoming.amount.map(HubFormat.compactRupees) ?? HubMetricValue.notSet
            let state = draw?.status == .unconfirmed ? "Not confirmed" : "Planned"
            return DatedItem(id: upcoming.id, kind: .draw, title: "Loan draw of \(amount)", detail: state, date: upcoming.date)
        case .stage:
            return DatedItem(id: upcoming.id, kind: .stage, title: upcoming.title, detail: status?.construction?.builder ?? "",
                             date: upcoming.date)
        case .question:
            return DatedItem(id: upcoming.id, kind: .question, title: upcoming.title, detail: "Open question", date: upcoming.date)
        }
    }

    private func item(_ task: JourneyTask) -> DatedItem {
        DatedItem(id: "task:\(task.id)", kind: .task, title: task.title,
                  detail: task.required ? "To-do" : "Optional to-do", date: task.dueDate)
    }

    private func validDay(_ text: String) -> String? {
        HealthEngine.date(text) != nil ? text : nil
    }

}

/// The seven Home categories: id, title and symbol, so nav's registry and these
/// pages name them the same way.
enum HomeCategory: String, CaseIterable, Identifiable {
    case status, ownership, loanDraws = "loan-draws", construction, todos, handover, moveIn = "move-in"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: "House status"
        case .ownership: "Ownership & documents"
        case .loanDraws: "Loan & draws"
        case .construction: "Construction & payments"
        case .todos: "To-dos"
        case .handover: "Handover"
        case .moveIn: "Move-in shopping"
        }
    }

    var symbol: String {
        switch self {
        case .status: "house.fill"
        case .ownership: "doc.text.fill"
        case .loanDraws: "building.columns.fill"
        case .construction: "hammer.fill"
        case .todos: "checklist"
        case .handover: "key.fill"
        case .moveIn: "cart.fill"
        }
    }

    /// Outline in rows, filled in tiles and headers.
    var rowSymbol: String {
        switch self {
        case .status: "house"
        case .ownership: "doc.text"
        case .loanDraws: "building.columns"
        case .construction: "hammer"
        case .todos: "checklist"
        case .handover: "key"
        case .moveIn: "cart"
        }
    }

    /// The page's large title. A large title cannot wrap, and "Construction & payments" and
    /// "Ownership & documents" truncated on a 6.3-inch iPhone (tour, 16 Nov), so those pages use
    /// the first word; Browse rows keep the full name.
    var pageTitle: String {
        switch self {
        case .construction: "Construction"
        case .ownership: "Ownership"
        default: title
        }
    }

    var identifier: String { "home.category.\(rawValue)" }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .status: HomeStatusPage()
        case .ownership: HomeOwnershipPage()
        case .loanDraws: HomeLoanDrawsPage()
        case .construction: HomeConstructionPage()
        case .todos: HomeTodosPage()
        case .handover: HomeHandoverPage()
        case .moveIn: HomeMoveInPage()
        }
    }
}

// MARK: Formatting

@MainActor enum HomeText {
    static func date(_ ymd: String?) -> String {
        guard let ymd, !ymd.isEmpty else { return HubMetricValue.notSet }
        return HubFormat.date(ymd)
    }

    static func rupees(_ amount: Double?) -> String {
        amount.map(HubFormat.compactRupees) ?? HubMetricValue.notSet
    }

    static func drawStatus(_ status: HomeDrawStatus) -> String {
        switch status {
        case .drawn: "Drawn"
        case .planned: "Planned"
        case .unconfirmed: "Not confirmed"
        }
    }

    static func drawSymbol(_ status: HomeDrawStatus) -> String {
        switch status {
        case .drawn: "checkmark.circle.fill"
        case .planned: "circle.dashed"
        case .unconfirmed: "questionmark.circle.fill"
        }
    }

    static func stageStatus(_ status: ConstructionStageStatus) -> String {
        switch status {
        case .notStarted: "Not started"
        case .inProgress: "In progress"
        case .complete: "Complete"
        }
    }

    static func phaseSymbol(_ status: HomePhaseStatus) -> String {
        switch status {
        case .done: "checkmark.circle.fill"
        case .current: "circle.inset.filled"
        case .upcoming: "circle"
        }
    }

    /// Evidence status as a symbol beside its word; the word always carries the meaning.
    static func evidenceSymbol(_ status: EvidenceStatus) -> String {
        switch status {
        case .documentVerified: "checkmark.seal.fill"
        case .providerSnapshot: "building.columns"
        case .reported: "text.bubble"
        case .scenario: "questionmark.diamond"
        case .pending: "clock"
        }
    }

    /// The one short day style of Summary and Home: "3 Jan", with the year only where the day could
    /// be read as another year's.
    static func day(_ ymd: String, today: String) -> String {
        DayWording.needsYear(ymd, today: today) ? HubFormat.date(ymd) : HubFormat.shortDate(ymd)
    }

    /// "3 Jan · in 9 days", for something still open. A finished item takes `day` alone, or it would
    /// read as still ahead.
    static func due(_ ymd: String, today: String) -> String {
        [day(ymd, today: today), DayWording.relative(ymd, today: today)?.lowercased()].compactMap { $0 }.joined(separator: " · ")
    }
}
