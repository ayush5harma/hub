import SwiftUI
import HubCore

// The to-dos as rows: Today's "To do", the full list, the Home page's overdue rows and search all
// show the same row, a circle to tick, and open the same page (HubTodoDetailPage).

@MainActor enum HubTodo {
    /// TodoList over the store, with the live dates and ticks of linked reminders.
    static func items(store: PlanStore, cards: CardsStore, today: String, days: Int = TodoList.soonDays) -> [OverdueItem] {
        var plan = store.data
        plan.tasks = store.linkedTasks.map(\.task)
        return TodoList.items(plan: plan, cards: cards.workspace, areas: HubAreas.current, today: today, days: days)
    }

    /// The page an item belongs to, which gives it its area and colour.
    static func category(_ kind: OverdueKind) -> HubCategory { HubCategory(rawValue: kind.category) ?? .todos }

    static func kindName(_ kind: OverdueKind) -> String {
        switch kind {
        case .draw: "Loan draw"
        case .loanInterest: "Home loan"
        case .question: "House question"
        case .constructionTarget: "Construction"
        case .task: "House to-do"
        case .repair: "Repair"
        case .roadmap: "Money plan"
        case .tax: "Tax"
        case .checkpoint: "Health checkpoint"
        case .cardDue: "Card bill"
        case .loanRate: "Home loan"
        case .held: "Held for others"
        case .jobStep: "Job switch"
        case .holdingsSort, .holdingsStale: "Investments"
        }
    }

    /// The date line. A passed card bill may already be paid: Hub records no payment, so it says so.
    static func due(_ item: OverdueItem, today: String) -> DueLine {
        DueLine(day: item.date.isEmpty ? nil : item.date, today: today,
                // For money held, it is the amount that is worked out, not the day.
                estimated: item.estimated && item.kind != .held, ifNotPaid: item.kind == .cardDue)
    }

    static func amount(_ item: OverdueItem) -> String? {
        item.amount.map { (item.kind == .held && item.estimated ? "About " : "") + HubFormat.fullRupees($0) }
    }

    /// A roadmap line as a to-do, for a search result that names one off the list.
    static func item(_ event: RoadmapEvent) -> OverdueItem {
        OverdueItem(kind: .roadmap, sourceID: event.id, title: event.title, date: event.date, amount: event.amount)
    }

    /// What the circle records straight from a list, with its way back; nil for what needs the
    /// item's page, where a day or a payment is asked for.
    static func tick(_ item: OverdueItem, store: PlanStore) -> (() throws -> HubDoneTick)? {
        let id = item.sourceID
        func done(_ undo: @escaping @MainActor () -> Void) -> HubDoneTick {
            HubDoneTick(title: item.title, area: category(item.kind).area, undo: undo)
        }
        switch item.kind {
        case .task:
            return {
                try store.setTaskComplete(id, true)
                return done { try? store.setTaskComplete(id, false) }
            }
        case .roadmap:
            guard let before = store.financeWorkspace.roadmap?.events.first(where: { $0.id == id })?.status else { return nil }
            return {
                store.setRoadmapStatus(id, .done)
                return done { store.setRoadmapStatus(id, before) }
            }
        case .question:
            return {
                store.setQuestionResolved(id, true)
                return done { store.setQuestionResolved(id, false) }
            }
        case .checkpoint:
            return {
                HealthActions.toggleCheckpoint(id, in: store)
                return done { HealthActions.toggleCheckpoint(id, in: store) }
            }
        case .jobStep:
            guard let lead = store.financeWorkspace.jobSwitch?.leads.first(where: { $0.id == id }) else { return nil }
            func set(_ day: String?) {
                store.updateJobLead(id: id, status: lead.status, note: lead.note, nextDate: day,
                                    today: HealthEngine.dateString(Date()))
            }
            return {
                set(nil)
                return done { set(lead.nextDate) }
            }
        case .draw, .loanInterest, .constructionTarget, .repair, .tax, .cardDue, .loanRate, .held, .holdingsSort, .holdingsStale:
            return nil
        }
    }
}

struct OverdueSelection {
    /// The to-do whose page is open.
    var todo: OverdueItem?
    /// A search result that opens a repair's editor, or a roadmap line's to-do page.
    var repair: SnagItem?
    var event: RoadmapEvent?
}

private struct OverdueSelectionSheets: ViewModifier {
    @Environment(PlanStore.self) private var store
    @Binding var selection: OverdueSelection

    private var opened: Binding<OverdueItem?> {
        Binding(get: { selection.todo ?? selection.event.map(HubTodo.item) },
                set: { if $0 == nil { selection.todo = nil; selection.event = nil } })
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $selection.repair) { repair in
                NavigationStack {
                    SnagEditor(initial: repair) { edited in
                        if let index = store.data.snags.firstIndex(where: { $0.id == edited.id }) {
                            store.data.snags[index] = edited
                        }
                        selection.repair = nil
                    }
                }
            }
            .navigationDestination(item: opened) { HubTodoDestination(item: $0) }
    }
}

/// What a to-do row opens: its page, except a card bill, which is read and recorded as paid where the card is.
private struct HubTodoDestination: View {
    let item: OverdueItem

    var body: some View {
        if item.kind != .cardDue {
            HubTodoDetailPage(item: item)
        } else if item.sourceID.hasPrefix(TodoList.typedCardPrefix) {
            FinanceSnapshotView()
        } else {
            CardDetailView(cardId: item.sourceID)
        }
    }
}

extension View {
    func overdueSelection(_ selection: Binding<OverdueSelection>) -> some View {
        modifier(OverdueSelectionSheets(selection: selection))
    }
}

/// The last tick on a list, kept on screen with its way back.
struct HubDoneTick {
    let title: String
    let area: HubTheme.Area
    let undo: @MainActor () -> Void
}

/// To-do rows: a circle on the left, and the words open the item's page. Put them in a HubRowGroup.
struct HubTodoRows: View {
    @Environment(PlanStore.self) private var store
    let items: [OverdueItem]
    let today: String
    let identifierPrefix: String
    /// Where the areas are mixed, each row's date line leads with its area's symbol.
    var showsArea = false
    @Binding var selection: OverdueSelection
    @Binding var done: HubDoneTick?
    /// The row whose tick failed; the alert hangs on that row, which is there on the first tick too.
    @State private var failure: (id: String, message: String)?

    var body: some View {
        ForEach(items) { item in
            row(item)
                .alert("Could not tick it", isPresented: failed(item.id)) {} message: { Text(failure?.message ?? "") }
        }
        if let done {
            HubUndoRow(done.title, identifier: "\(identifierPrefix).undo") {
                done.undo()
                self.done = nil
            }
        }
    }

    private func failed(_ id: String) -> Binding<Bool> {
        Binding(get: { failure?.id == id }, set: { if !$0 { failure = nil } })
    }

    private func row(_ item: OverdueItem) -> some View {
        let tick = HubTodo.tick(item, store: store)
        return HubTodoRow(item.title, due: HubTodo.due(item, today: today), amount: HubTodo.amount(item),
                          area: HubTodo.category(item.kind).area, showsArea: showsArea,
                          leading: .tick(done: false) {
                              guard let tick else { return selection.todo = item }
                              do { done = try tick() } catch { failure = (item.id, error.localizedDescription) }
                          },
                          identifier: "\(identifierPrefix).\(item.id)",
                          tickLabel: tick == nil ? "Open to record: \(item.title)" : nil,
                          tap: .action { selection.todo = item })
    }
}

/// Behind Today's "Show all": everything overdue and what is dated in the next two months, by area.
struct HubTodoListView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    /// One area only; nil for all three.
    let section: HubSection?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var opened = OverdueSelection()
    @State private var done: HubDoneTick?
    /// Where the right column starts, in the areas' order, fixed when the page opens: recounted on
    /// every tick it moved a whole section across the page.
    @State private var boundary: Int?

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let items = HubTodo.items(store: store, cards: cards, today: today, days: LedgerAgenda.days)
        let areas = [HubSection.home, .finance, .health]
        let groups = areas
            .filter { section == nil || $0 == section }
            .map { section in (section, items.filter { HubTodo.category($0.kind).area == section.area }) }
            .filter { !$0.1.isEmpty || done?.area == $0.0.area }
        // A wide iPad sets the areas in two columns, in the same order.
        let left = HubPageColumnsLayout.leftCount(groups.map { $0.1.count + 1 })
        let counted = left < groups.count ? areas.firstIndex(of: groups[left].0) ?? areas.count : areas.count
        let split = boundary ?? counted
        let leads = { (group: HubSection) in (areas.firstIndex(of: group) ?? 0) < split }
        ScrollView {
            HubPageColumns {
                if titleInColumn { HubColumnTitle(title) }
            } primary: {
                if groups.isEmpty {
                    ContentUnavailableView("Nothing to do", systemImage: "checkmark.circle",
                                           description: Text("Nothing is overdue or dated in the next two months."))
                } else {
                    ForEach(groups.filter { leads($0.0) }, id: \.0) { group, items in rows(group, items, today: today) }
                }
            } secondary: {
                ForEach(groups.filter { !leads($0.0) }, id: \.0) { group, items in rows(group, items, today: today) }
            }
            .columnsOnPadOnly()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .hubColumnTitle(title, inColumn: titleInColumn)
        .onAppear { if boundary == nil, !groups.isEmpty { boundary = counted } }
        .overdueSelection($opened)
    }

    private var title: String { section.map { "\($0.area.title) to do" } ?? "To do" }
    private var titleInColumn: Bool { HubIPad.isWide(sizeClass) }

    private func rows(_ group: HubSection, _ items: [OverdueItem], today: String) -> some View {
        HubPageSection(group.area.title) {
            HubRowGroup {
                HubTodoRows(items: items, today: today, identifierPrefix: "todoList", selection: $opened,
                            done: done?.area == group.area ? $done : ticking)
            }
        }
    }

    /// Takes a section's tick without showing another section's undo row in it.
    private var ticking: Binding<HubDoneTick?> {
        Binding(get: { nil }, set: { done = $0 })
    }
}
