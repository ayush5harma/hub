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
        case .advisorCall: "Advisor call"
        case .coverDue: "Insurance"
        case .termCoverDue, .coverLien: "Term cover"
        }
    }

    /// The date line. A passed card bill may already be paid: Hub records no payment, so it says so.
    static func due(_ item: OverdueItem, today: String) -> DueLine {
        DueLine(day: item.date.isEmpty ? nil : item.date, today: today,
                // For money held, it is the amount that is worked out, not the day.
                estimated: item.estimated && item.kind != .held, ifNotPaid: item.kind == .cardDue)
    }

    /// What a finished item's page says of it. A skipped line was not done.
    static func closedTitle(_ item: OverdueItem, store: PlanStore) -> String {
        let skipped = item.kind == .roadmap
            && store.financeWorkspace.roadmap?.events.first { $0.id == item.sourceID }?.status == .skipped
        return skipped ? "Skipped" : "Done"
    }

    /// The item with its record's date and amount as they are now, for one still owed that the list
    /// no longer holds: the wide list's column must not keep a date that was since moved.
    static func current(_ item: OverdueItem, store: PlanStore, today: String) -> OverdueItem {
        let home = store.data.homeStatus
        let finance = store.financeWorkspace
        let id = item.sourceID
        var date = item.date
        var amount = item.amount
        var title = item.title
        switch item.kind {
        case .roadmap:
            if let event = finance.roadmap?.events.first(where: { $0.id == id }) {
                date = event.date
                amount = event.amount
            }
        case .held:
            if let entry = finance.heldMoney?.first(where: { $0.id == id }) {
                date = entry.returnBy ?? ""
                amount = HeldMoneyEngine.settlement(entry, payOn: today).amountToPay
            }
        case .jobStep: date = finance.jobSwitch?.leads.first { $0.id == id }?.nextDate ?? ""
        case .constructionTarget: date = home?.construction?.targetDate ?? ""
        case .task:
            let task = store.linkedTasks.first { $0.task.id == id }?.task
            date = task?.dueDate ?? ""
            title = task?.title ?? title
        case .repair: date = store.data.snags.first { $0.id == id }?.dueDate ?? ""
        case .question:
            let question = home?.questions.first { $0.id == id }
            date = question?.dueDate ?? ""
            title = question?.title ?? title
        case .advisorCall: date = store.insurance.advisorCall?.date ?? ""
        case .coverDue, .termCoverDue:
            if let cover = store.insurance.cover(id) {
                date = cover.dueDate
                amount = cover.yearlyPremium
            }
        case .draw, .loanInterest, .tax, .checkpoint, .cardDue, .loanRate, .holdingsSort, .holdingsStale, .coverLien: break
        }
        return OverdueItem(kind: item.kind, sourceID: id, title: title, date: date, amount: amount,
                           estimated: item.estimated, merged: item.merged)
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
        func done(_ note: String? = nil, _ undo: @escaping @MainActor () -> Void) -> HubDoneTick {
            HubDoneTick(title: note.map { "\(item.title). \($0)" } ?? item.title,
                        area: category(item.kind).area, item: item.id, undo: undo)
        }
        switch item.kind {
        case .task:
            return {
                let note = try store.setTaskComplete(id, true)
                return done(note) { _ = try? store.setTaskComplete(id, false) }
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
        case .advisorCall:
            return {
                try store.setAdvisorCallDone(true)
                return done { try? store.setAdvisorCallDone(false) }
            }
        case .coverLien:
            return {
                try store.setAssignment(cover: id, .done)
                return done { try? store.setAssignment(cover: id, .planned) }
            }
        case .draw, .loanInterest, .constructionTarget, .repair, .tax, .cardDue, .loanRate, .held, .holdingsSort, .holdingsStale,
             .coverDue, .termCoverDue:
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
    let typed: HubTodoTyped?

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
            .navigationDestination(item: opened) { HubTodoDestination(item: $0, typed: typed) }
    }
}

/// Which to-do the wide list's right column shows. The first row is picked once, as the page opens,
/// and nothing picks again: after "I paid it" the column keeps that item, closed. Moving on would
/// put the next item's button under a second tap (design review, 28 Dec 2026).
struct HubTodoChoice {
    private(set) var item: OverdueItem?
    /// Tapped in the two-column list, so a page that narrows pushes it.
    private var byHand = false

    mutating func open(first: OverdueItem?) {
        if item == nil { item = first }
    }

    mutating func pick(_ picked: OverdueItem, inSplit: Bool) {
        item = picked
        byHand = inSplit
    }

    /// What a page that narrows pushes: the item the person tapped or typed a day on, with its
    /// present figures, and only while the list still holds it. A finished one stays where it is.
    func pushedWhenNarrowed(from items: [OverdueItem], typedInto: Set<String> = []) -> OverdueItem? {
        guard let shown = shown(in: items), shown.listed, byHand || typedInto.contains(shown.item.id) else { return nil }
        return shown.item
    }

    /// The item with its figures as the list has them now; once the list no longer holds it, as it
    /// was. A card bill and the advance tax come back under the same id a month or a quarter later,
    /// and that is another bill: 20 days tells it from an estimated day that moved.
    func shown(in items: [OverdueItem]) -> (item: OverdueItem, listed: Bool)? {
        guard let item else { return nil }
        let recurs = item.kind == .cardDue || item.kind == .tax
        let present = items.first { other in
            guard other.id == item.id else { return false }
            guard recurs, other.date != item.date else { return true }
            return DayWording.days(from: item.date, to: other.date).map { abs($0) < 20 } ?? false
        }
        return (present ?? item, present != nil)
    }
}

/// What a to-do row opens: its page, except a card bill, which is read and recorded as paid where the card is.
private struct HubTodoDestination: View {
    let item: OverdueItem
    let typed: HubTodoTyped?

    var body: some View {
        if item.kind != .cardDue {
            HubTodoDetailPage(item: item, typed: typed)
        } else if item.sourceID.hasPrefix(TodoList.typedCardPrefix) {
            FinanceSnapshotView()
        } else {
            CardDetailView(cardId: item.sourceID)
        }
    }
}

extension View {
    func overdueSelection(_ selection: Binding<OverdueSelection>, typed: HubTodoTyped? = nil) -> some View {
        modifier(OverdueSelectionSheets(selection: selection, typed: typed))
    }
}

/// The last tick on a list, kept on screen with its way back.
struct HubDoneTick {
    let title: String
    let area: HubTheme.Area
    /// The to-do that was ticked, where a list can put it back by another way than this Undo.
    var item: String?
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
    /// The row the list's second column is showing.
    var selectedID: String? = nil
    /// What a row does instead of pushing its page.
    var onOpen: ((OverdueItem) -> Void)? = nil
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

    private func open(_ item: OverdueItem) {
        if let onOpen { onOpen(item) } else { selection.todo = item }
    }

    private func row(_ item: OverdueItem) -> some View {
        let tick = HubTodo.tick(item, store: store)
        return HubTodoRow(item.title, due: HubTodo.due(item, today: today), amount: HubTodo.amount(item),
                          area: HubTodo.category(item.kind).area, showsArea: showsArea,
                          leading: .tick(done: false) {
                              guard let tick else { return open(item) }
                              do { done = try tick() } catch { failure = (item.id, error.localizedDescription) }
                          },
                          identifier: "\(identifierPrefix).\(item.id)",
                          tickLabel: tick == nil ? "Open to record: \(item.title)" : nil,
                          selected: item.id == selectedID,
                          tap: .action { open(item) })
    }
}

/// Behind Today's "Show all": everything overdue and what is dated in the next two months, by area.
/// A page wide enough for two columns sets the list on the left and one item's page on the right
/// (design review, 28 Dec 2026); anything narrower is the list alone, and a row pushes its page.
struct HubTodoListView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    /// One area only; nil for all three.
    let section: HubSection?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var typed = HubTodoTyped()
    @State private var opened = OverdueSelection()
    @State private var done: HubDoneTick?
    @State private var choice = HubTodoChoice()
    @State private var width: CGFloat = 0
    /// The layout in use. It follows the width only while nothing covers the list: switching under
    /// a pushed page or a sheet would take that page down with it.
    @State private var wide = false
    @State private var away = false
    @State private var presenting = false

    private typealias AreaItems = (area: HubSection, items: [OverdueItem])

    private var fits: Bool { HubIPad.twoColumns(sizeClass, dynamicTypeSize, width: width) }

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let items = HubTodo.items(store: store, cards: cards, today: today, days: LedgerAgenda.days)
        let groups: [AreaItems] = [HubSection.home, .finance, .health]
            .filter { section == nil || $0 == section }
            .map { section in (section, items.filter { HubTodo.category($0.kind).area == section.area }) }
            .filter { !$0.items.isEmpty || done?.area == $0.area.area }
        let first = groups.lazy.flatMap(\.items).first
        let split = wide && choice.item != nil
        // The list keeps one scroll view in both layouts, and the chosen item's column is set beside
        // it. Swapping one scroll view for another while the page was being pushed left the app never
        // reporting its animations done after a turn (11-inch iPad, 28 Dec 2026).
        HStack(alignment: .top, spacing: 0) {
            list(groups, today: today, split: split)
            if split, let shown = choice.shown(in: items) {
                HubTodoDetail(item: shown.item, inColumn: true, listed: shown.listed, presenting: $presenting, typed: typed)
                    // Without it the day typed for one payment carried over to the next item.
                    .id(shown.item.id)
                    .accessibilityElement(children: .contain)
                    .accessibilitySortPriority(1)
                    .accessibilityIdentifier("todoList.detail")
            }
        }
        .frame(maxWidth: split ? HubPageColumnsLayout.maximumWidth + 2 * HubTheme.Space.margin : .infinity)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: fits) { follow() }
        .onChange(of: presenting) { follow() }
        .onChange(of: scenePhase) { follow() }
        // A row ticked here and put back another way ("Back to planned") has nothing left to undo.
        .onChange(of: items.map(\.id)) { before, now in
            if let id = done?.item, !before.contains(id), now.contains(id) { done = nil }
        }
        .onChange(of: first?.id) { choice.open(first: first) }
        .onChange(of: split) { was, now in
            if was && !now, let item = choice.pushedWhenNarrowed(from: items, typedInto: Set(typed.days.keys)) {
                opened.todo = item
            }
        }
        .onAppear {
            away = false
            follow()
            choice.open(first: first)
        }
        .onDisappear { away = true }
        .overdueSelection($opened, typed: typed)
    }

    /// Not while in the background, where iPadOS may lay the scene out the other way round to draw
    /// its snapshot.
    private func follow() {
        if !away && !presenting && scenePhase == .active { wide = fits }
    }

    private var title: String { section.map { "\($0.area.title) to do" } ?? "To do" }
    private var titleInColumn: Bool { HubIPad.isWide(sizeClass) }

    /// In two columns the list is the left one, and VoiceOver reads it before the item.
    private func list(_ groups: [AreaItems], today: String, split: Bool) -> some View {
        ScrollView {
            if split {
                VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
                    HubColumnTitle(title)
                    if groups.isEmpty { empty } else { areas(groups, today: today, split: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, HubTheme.Space.margin)
                .padding(.trailing, HubPageColumnsLayout.columnGap / 2)
                .padding(.bottom, HubTheme.Space.section)
            } else {
                HubPageColumns {
                    if titleInColumn { HubColumnTitle(title) }
                } primary: {
                    if groups.isEmpty {
                        empty
                    } else {
                        areas(groups, today: today, split: false)
                    }
                } secondary: {}
                .columnsOnPadOnly()
            }
        }
        .hubColumnTitle(title, inColumn: split || titleInColumn)
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(2)
        .accessibilityIdentifier("todoList.column")
    }

    private var empty: some View {
        ContentUnavailableView("Nothing to do", systemImage: "checkmark.circle",
                               description: Text("Nothing is overdue or dated in the next two months."))
    }

    private func areas(_ groups: [AreaItems], today: String, split: Bool) -> some View {
        // Only a row the column is really showing: next month's bill has the id of the one just paid.
        let selected = split ? choice.shown(in: groups.flatMap(\.items)).flatMap { $0.listed ? $0.item.id : nil } : nil
        return ForEach(groups, id: \.area) { group in
            HubPageSection(group.area.area.title) {
                HubRowGroup {
                    HubTodoRows(items: group.items, today: today, identifierPrefix: "todoList", selection: $opened,
                                done: done?.area == group.area.area ? $done : ticking,
                                selectedID: selected,
                                onOpen: { item in
                                    choice.pick(item, inSplit: split)
                                    if !split { opened.todo = item }
                                })
                }
            }
        }
    }

    /// Takes a section's tick without showing another section's undo row in it.
    private var ticking: Binding<HubDoneTick?> {
        Binding(get: { nil }, set: { done = $0 })
    }
}
