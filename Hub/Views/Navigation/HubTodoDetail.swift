import SwiftUI
import HubCore

/// The one page a to-do opens, from every list: what it is, why it matters, how to do it, and one
/// button named for the act. Nothing here is cut to a line.
struct HubTodoDetailPage: View {
    let item: OverdueItem
    var typed: HubTodoTyped?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HubTodoDetail(item: item, typed: typed, leave: { dismiss() })
            .navigationTitle("To do")
            .navigationBarTitleDisplayMode(.inline)
            // On iPad anything in the middle of the bar takes a second row; the item's own title
            // leads the page.
            .toolbar(removing: UIDevice.current.userInterfaceIdiom == .pad ? .title : nil)
    }
}

/// The days typed on to-do pages opened from the full list, by item id. The list holds them, so a
/// turned iPad does not put today back in place of the day someone set (28 Dec 2026).
@MainActor @Observable final class HubTodoTyped {
    var days: [String: String] = [:]
}

/// What that page holds, also set as the second column of the full list.
struct HubTodoDetail: View {
    let item: OverdueItem
    /// In the column there is no page to leave: after its act the item stays, shown as closed, and
    /// the act comes first so the button shows without scrolling.
    var inColumn = false
    /// False once the list no longer holds the item. A derived row has no record of its own to say
    /// it is finished.
    var listed = true
    var presenting: Binding<Bool> = .constant(false)
    var typed: HubTodoTyped?
    var leave: () -> Void = {}

    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @Environment(\.openURL) private var openURL
    /// The day the money was released or paid, for the acts that record one, as the page fills it in.
    @State private var filled = ""
    /// The column's link to another page. It hangs on the column, not on the button: the act on that
    /// page takes the item off the list and the button with it, which would take the page down too.
    @State private var pushing = false
    @State private var paying: HeldMoney?
    @State private var repairing: SnagItem?
    @State private var editing: RoadmapEvent?
    @State private var reminding = false
    @State private var problem: String?
    /// What a tick left as it was; the page stays until it is read.
    @State private var said: String?

    private var today: String { HealthEngine.dateString(Date()) }
    private var home: HomeStatus? { store.data.homeStatus }
    private var draw: HomeDraw? { home?.loan?.draws.first { $0.id == item.sourceID } }
    private var interest: HomeLoanInterestEntry? { home?.loan?.account?.interest.first { $0.id == item.sourceID } }
    private var event: RoadmapEvent? { store.financeWorkspace.roadmap?.events.first { $0.id == item.sourceID } }
    private var task: JourneyTask? { store.linkedTasks.map(\.task).first { $0.id == item.sourceID } }
    private var question: HomeQuestion? { home?.questions.first { $0.id == item.sourceID } }
    private var repair: SnagItem? { store.data.snags.first { $0.id == item.sourceID } }
    private var milestone: HealthMilestone? { store.healthWorkspace.milestones.first { $0.id == item.sourceID } }
    private var lead: JobLead? { store.financeWorkspace.jobSwitch?.leads.first { $0.id == item.sourceID } }
    private var held: HeldMoney? { store.financeWorkspace.heldMoney?.first { $0.id == item.sourceID } }
    private var day: String { typed?.days[item.id] ?? filled }
    private var daySet: Binding<String> {
        Binding(get: { day }, set: { filled = $0; typed?.days[item.id] = $0 })
    }
    /// An unlisted item that is still owed is drawn with its record's date and amount.
    private var drawn: OverdueItem { listed || !isOpen ? item : HubTodo.current(item, store: store, today: today) }

    var body: some View {
        ScrollView {
            if inColumn {
                VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
                    summary
                    actOrClosed
                    words
                    links
                }
                .padding(.leading, HubPageColumnsLayout.columnGap / 2)
                .padding(.trailing, HubTheme.Space.margin)
                .padding(.bottom, HubTheme.Space.section)
            } else {
                // A wide iPad puts the act and the links beside what the to-do says.
                HubPageColumns {
                    summary
                    words
                } secondary: {
                    actOrClosed
                    links
                }
                .columnsOnPadOnly()
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        // A sheet of this page is over the list too, which must not change under it.
        .onChange(of: paying != nil || editing != nil || reminding || repairing != nil) { _, up in
            presenting.wrappedValue = up
        }
        .onAppear {
            guard filled.isEmpty else { return }
            filled = item.kind == .draw && !item.date.isEmpty && item.date <= today ? item.date : today
        }
        .navigationDestination(isPresented: $pushing) { destination }
        .sheet(item: $paying) { HeldMoneyPaymentSheet(entry: $0, today: today) }
        // Deleted from its editor: the to-do is gone, so its page goes too.
        .sheet(item: $editing, onDismiss: { if item.kind == .roadmap && event == nil { leave() } }) {
            RoadmapEventEditor(event: $0)
        }
        .sheet(isPresented: $reminding) { RoadmapRemindersSheet() }
        .sheet(item: $repairing) { repair in
            NavigationStack {
                SnagEditor(initial: repair) { edited in
                    if let index = store.data.snags.firstIndex(where: { $0.id == edited.id }) {
                        store.data.snags[index] = edited
                    }
                    repairing = nil
                }
            }
        }
        .alert("Could not save it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
        .alert("Marked done in Hub", isPresented: Binding(get: { said != nil }, set: { if !$0 { said = nil } })) {
            Button("OK") { said = nil; leave() }
        } message: {
            Text(said ?? "")
        }
    }

    // MARK: what it is

    @ViewBuilder private var words: some View {
        // A deleted to-do or question has nothing left to say or do.
        if !deleted {
            ForEach(paragraphs, id: \.title) { paragraph in
                text(paragraph.title, paragraph.body)
            }
            if !steps.isEmpty { stepList }
        }
    }

    @ViewBuilder private var actOrClosed: some View {
        if isOpen { act } else { closed }
    }

    /// The date line; in the column a finished item is no longer late, and a skipped one has none.
    private var dueLine: DueLine? {
        if deleted { return nil }
        guard inColumn, !isOpen else { return HubTodo.due(drawn, today: today) }
        guard HubTodo.closedTitle(item, store: store) != "Skipped" else { return nil }
        return DueLine(day: item.date.isEmpty ? nil : item.date, today: today, done: true)
    }

    /// The record's own words: the row this page was opened from may be from before a rename.
    private var title: String {
        switch item.kind {
        case .task: task?.title ?? item.title
        case .question: question?.title ?? item.title
        default: item.title
        }
    }

    private var summary: some View {
        let area = HubTodo.category(item.kind).area
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title2.weight(.bold))
                .accessibilityIdentifier("todo.detail.title")
            if let due = dueLine {
                HubVerdictLine(text: due.text, tone: due.isLate ? .overdue : .normal)
            }
            if let amount = HubTodo.amount(drawn) {
                Text(amount)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            Label("\(area.title), \(HubTodo.kindName(item.kind))", systemImage: HubAreaStyle.of(area).filledSymbol)
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
            if let linkedItem { LinkedSyncLines(item: linkedItem) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
        .padding(.top, HubTheme.Space.inner)
    }

    /// The to-dos that can have a reminder or an event of their own.
    private var linkedItem: LinkedItem? {
        switch item.kind {
        case .task: LinkedItem(.todo, item.sourceID)
        case .checkpoint: LinkedItem(.checkpoint, item.sourceID)
        case .roadmap: LinkedItem(.roadmap, item.sourceID)
        default: nil
        }
    }

    private struct Paragraph { let title: String; let body: String }

    private var paragraphs: [Paragraph] {
        [Paragraph(title: "What", body: what), Paragraph(title: "Why", body: why)].filter { !$0.body.isEmpty }
    }

    private func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private var what: String {
        switch item.kind {
        case .draw:
            joined([draw.map { "The loan's release of \(HubFormat.fullRupees($0.amount)), planned for \(HubFormat.date($0.plannedDate))." },
                    draw?.note] + asked)
        case .loanInterest:
            joined([interest.map { "Interest the bank added on \(HubFormat.date($0.appliedOn))." }, interest?.note])
        case .question: joined([question?.detail])
        case .constructionTarget:
            joined([home?.construction.map { build in
                let done = build.stages.filter { $0.status == .complete }.count
                return build.stages.isEmpty ? "The day the build was to be finished."
                    : "The day the build was to be finished. \(done) of \(build.stages.count) stages are complete."
            }])
        case .task: joined([task?.detail, task?.notes])
        case .repair:
            joined([repair?.room, repair?.issue, repair.map { $0.agreedFix.isEmpty ? "" : "Agreed fix: \($0.agreedFix)" },
                    repair.map { $0.responsible.isEmpty ? "" : "Who does it: \($0.responsible)" }, repair?.notes])
        case .roadmap: joined([event?.note] + asked)
        case .tax: "The next advance tax instalment, worked from your figures on Tax this year."
        case .checkpoint: joined([milestone?.detail])
        case .cardDue: "The bill on your last statement for this card."
        case .loanRate: "The rate Hub works with has not been checked for a while."
        case .held:
            joined([held.map { "Money you keep for \($0.person), with the interest it has earned them up to today." },
                    held?.note])
        case .jobStep: joined([lead.map { "\($0.role) at \($0.company)." }, lead?.note])
        case .holdingsSort: "Some holdings do not say when they can be sold."
        case .holdingsStale: "Some values are more than 45 days old, or have no date."
        case .advisorCall, .coverDue, .termCoverDue, .coverLien:
            joined(store.insurance.todoWhat(item.kind, item.sourceID))
        }
    }

    /// The question folded into this to-do, in its own words.
    private var asked: [String?] {
        item.merged.filter { $0.kind == .question }.map { ref in home?.questions.first { $0.id == ref.sourceID }?.detail }
    }

    private var why: String {
        switch item.kind {
        case .draw: "The loan balance and interest Hub shows depend on what the bank has released."
        case .loanInterest: "It stays owing on the loan until it is marked paid."
        case .question: "It stays open on House status until someone answers it."
        case .constructionTarget: "The payments to the builder follow the stages."
        case .task: task?.required == false ? "An optional step of the house plan." : "A step the house plan needs."
        case .repair: "A repair is closed once you have checked it."
        case .roadmap: event?.action?.why ?? ""
        case .tax: "Tax paid after its date is charged interest."
        case .checkpoint:
            milestone?.requiresClinicalConfirmation == true ? "Confirm it with your clinician." : "A checkpoint of your sprint."
        case .cardDue: "A missed due date means interest and a late fee."
        case .loanRate: "The payoff and interest figures use this rate."
        case .held: "It is their money, and the interest on it is theirs until it is paid."
        case .jobStep: "You put this date on the lead."
        case .holdingsSort: "Hub cannot count them as money you can use."
        case .holdingsStale: "The totals use each value as of its date."
        case .advisorCall, .coverDue, .termCoverDue, .coverLien: store.insurance.todoWhy(item.kind, item.sourceID)
        }
    }

    private var steps: [String] {
        switch item.kind {
        case .roadmap: event?.action?.steps ?? []
        case .draw: ["Check the loan account for the release.", "Enter the day it was released, then confirm."]
        case .loanInterest: ["Pay it from your bank.", "Enter the day you paid, then confirm."]
        case .question: ["Ask whoever knows.", "Mark it answered here."]
        case .tax: ["Pay it on the income tax site.", "Record the challan under Tax."]
        case .cardDue: ["Pay it from your bank's app.", "Record the payment on the card."]
        case .coverLien: ["Ask the insurer how to assign the policy to the lender.", "Once the insurer confirms it, mark it done here."]
        default: []
        }
    }

    private func text(_ title: String, _ body: String) -> some View {
        HubPageSection(title) {
            Text(body)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .hubCardSurface()
                .accessibilityIdentifier("todo.detail.\(title.lowercased())")
        }
    }

    private var stepList: some View {
        HubPageSection("How") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1).").font(.body.monospacedDigit().weight(.semibold))
                        Text(step).font(.body).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("todo.detail.step.\(index)")
                }
            }
            .hubCardSurface()
        }
    }

    // MARK: the one act

    /// The record was deleted, from its own editor or page, while this one was still up. Without this
    /// it read as Done.
    private var deleted: Bool {
        switch item.kind {
        case .task: task == nil
        case .question: question == nil
        default: store.insurance.isDeleted(item.kind, item.sourceID)
        }
    }

    /// False once done here or elsewhere, so the button is not offered twice.
    private var isOpen: Bool {
        switch item.kind {
        case .draw: draw.map { $0.status != .drawn } ?? false
        case .loanInterest: home?.loan?.account?.unpaidInterest.contains { $0.id == item.sourceID } ?? false
        case .question: question?.resolved == false
        case .task: task?.isOpen ?? false
        case .repair: repair.map { $0.status != .accepted } ?? false
        case .roadmap: event?.status.isOpen ?? false
        case .checkpoint: milestone?.completed == false
        case .jobStep: lead?.nextDate != nil
        // Leaving the list is not the same as being settled: a date moved past the two months, or
        // cleared, takes an item off it too. So these read their records.
        case .held:
            held.map { !inColumn || HeldMoneyEngine.settlement($0, payOn: today).amountToPay >= 1 } ?? false
        case .constructionTarget:
            listed || (home?.construction.map { $0.stages.isEmpty || $0.stages.contains { $0.status != .complete } } ?? false)
        case .cardDue: listed || typedBillOwed
        case .tax, .loanRate, .holdingsSort, .holdingsStale: listed
        case .advisorCall, .coverDue, .termCoverDue, .coverLien:
            store.insurance.isOpen(item.kind, item.sourceID, today: today)
        }
    }

    /// A bill typed into the balances sheet, still owing after its day was moved or cleared.
    private var typedBillOwed: Bool {
        guard item.sourceID.hasPrefix(TodoList.typedCardPrefix),
              let card = store.financeWorkspace.cards.first(where: { TodoList.typedCardPrefix + $0.id == item.sourceID }),
              card.outstanding.map({ $0 > 0 }) ?? true else { return false }
        guard let day = card.dueDate, let settled = store.financeWorkspace.cardsSettledThrough else { return true }
        return day > settled
    }

    @ViewBuilder private var act: some View {
        VStack(spacing: HubTheme.Space.inner) {
            switch item.kind {
            case .draw:
                dayField("Released on")
                button("Yes, it was released") {
                    store.setDrawStatus(item.sourceID, .drawn, on: day)
                    answerMerged()
                }
            case .loanInterest:
                dayField("Paid on")
                button("I paid it") {
                    guard var entry = interest else { return }
                    entry.paidOn = day
                    store.saveInterestEntry(entry)
                    // The same payment written on the roadmap is made with it.
                    for ref in item.merged where ref.kind == .roadmap { store.setRoadmapStatus(ref.sourceID, .done) }
                }
            case .question:
                button("Mark answered") { store.setQuestionResolved(item.sourceID, true) }
            case .task:
                button("Mark done") {
                    do { said = try store.setTaskComplete(item.sourceID, true) } catch { problem = error.localizedDescription }
                }
            case .roadmap:
                // Settles no record the line covers: one still owed or unanswered is listed again, to be recorded.
                button(event?.direction == .outflow && event?.amount != nil ? "I paid it" : "Mark done") {
                    store.setRoadmapStatus(item.sourceID, .done)
                }
            case .checkpoint:
                button("Mark done") { HealthActions.toggleCheckpoint(item.sourceID, in: store) }
            case .jobStep:
                button("Mark done") {
                    guard let lead else { return }
                    store.updateJobLead(id: lead.id, status: lead.status, note: lead.note, nextDate: nil, today: today)
                }
            case .held:
                button("Record a payment", leaves: false) { paying = held }
            case .repair:
                if repair?.status == .repaired {
                    button("Accept the repair") {
                        guard var accepted = repair, let index = store.data.snags.firstIndex(where: { $0.id == accepted.id })
                        else { return }
                        accepted.status = .accepted
                        store.data.snags[index] = accepted
                    }
                } else {
                    button("Update the repair", leaves: false) { repairing = repair }
                }
            case .tax:
                push("Record the payment")
            case .cardDue:
                push("Record it as paid")
            case .constructionTarget:
                push("Update the stages")
            case .loanRate:
                push("Check the rate")
            case .holdingsSort:
                push("Sort the holdings")
            case .holdingsStale:
                push("Update the values")
            case .advisorCall:
                button("Mark done") {
                    do { try store.setAdvisorCallDone(true) } catch { problem = error.localizedDescription }
                }
            case .coverDue, .termCoverDue:
                push("Update the cover")
            case .coverLien:
                button("Mark the lien done") {
                    do { try store.setAssignment(cover: item.sourceID, .done) } catch { problem = error.localizedDescription }
                }
            }
        }
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }

    private var closed: some View {
        VStack(spacing: HubTheme.Space.inner) {
            // The iPhone keeps the word it has always used (28 Dec 2026).
            let title = deleted ? "Deleted"
                : UIDevice.current.userInterfaceIdiom == .pad ? HubTodo.closedTitle(item, store: store) : "Done"
            Label(title, systemImage: deleted ? "trash.fill" : title == "Skipped" ? "minus.circle.fill" : "checkmark.circle.fill")
                .font(.headline)
                // As tall as the button it replaces, so a second tap does not land on the way back.
                .frame(minHeight: inColumn ? 56 : nil)
                .accessibilityIdentifier("todo.detail.closed")
            if item.kind == .roadmap, event != nil {
                Button { store.setRoadmapStatus(item.sourceID, .planned) } label: { Text("Back to planned") }
                    .hubSecondary()
                    .accessibilityIdentifier("todo.detail.planned")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }

    private func answerMerged() {
        for ref in item.merged where ref.kind == .question { store.setQuestionResolved(ref.sourceID, true) }
    }

    private func dayField(_ title: String) -> some View {
        HubDateField(title, iso: daySet, identifier: "todo.detail.date", clearable: false)
            .hubCardSurface()
    }

    private func button(_ title: String, leaves: Bool = true, _ perform: @escaping () -> Void) -> some View {
        Button {
            perform()
            if leaves && problem == nil && said == nil { leave() }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .hubPrimary()
        .accessibilityIdentifier("todo.detail.act")
    }

    @ViewBuilder private func push(_ title: String) -> some View {
        let label = Text(title).frame(maxWidth: .infinity)
        if inColumn {
            Button { pushing = true } label: { label }
                .hubPrimary()
                .accessibilityIdentifier("todo.detail.act")
        } else {
            NavigationLink { destination } label: { label }
                .hubPrimary()
                .accessibilityIdentifier("todo.detail.act")
        }
    }

    /// The page an act that is recorded elsewhere opens.
    @ViewBuilder private var destination: some View {
        switch item.kind {
        case .tax: TaxYearPage(today: today)
        case .cardDue:
            // A bill typed into the balances sheet has no card page of its own.
            if item.sourceID.hasPrefix(TodoList.typedCardPrefix) {
                FinanceSnapshotView()
            } else {
                CardDetailView(cardId: item.sourceID)
            }
        case .constructionTarget: HubDestinations.category(.construction)
        case .loanRate: HubDestinations.category(.loanDraws)
        case .holdingsSort, .holdingsStale: HubDestinations.category(.holdings)
        case .coverDue: HubDestinations.category(.healthCover)
        case .termCoverDue: HubDestinations.category(.termCover)
        case .draw, .loanInterest, .question, .task, .repair, .roadmap, .checkpoint, .held, .jobStep, .advisorCall, .coverLien:
            EmptyView()
        }
    }

    // MARK: the rest

    /// The record's own page and its web link, below the act.
    @ViewBuilder private var links: some View {
        HubRowGroup {
            switch item.kind {
            case .task:
                if !deleted {
                    HubListRow("Edit to-do", symbol: "pencil", area: .home, hint: "Changes its title, details, notes and day, or deletes it",
                               identifier: "todo.detail.open", tap: .push { HomeTaskDetail(taskID: item.sourceID) })
                }
                if let link = task?.link, let url = URL(string: link.url) {
                    web(link.title.isEmpty ? "Open the page" : link.title, url)
                }
            case .roadmap:
                if let url = event?.action?.url { web("Open the link", url) }
                if var asked = event, asked.status.isOpen, asked.date >= today {
                    HubListRow("Remind me", symbol: "bell", identifier: "todo.detail.remind", tap: .action {
                        // The preview sheet writes to Reminders; this only marks the item as asking for one.
                        asked.remind = true
                        store.saveRoadmapEvent(asked)
                        reminding = true
                    })
                }
                if event?.status.isOpen == true {
                    HubListRow("Skip it", symbol: "minus.circle", identifier: "todo.detail.skip", tap: .action {
                        store.setRoadmapStatus(item.sourceID, .skipped)
                        leave()
                    })
                }
                HubListRow("Change it", symbol: "pencil", identifier: "todo.detail.change", tap: .action { editing = event })
                open(.roadmap)
            case .held:
                open(.heldMoney)
            case .jobStep:
                open(.jobSwitch)
            case .draw, .loanInterest:
                open(.loanDraws)
            case .repair, .question, .checkpoint:
                open(HubTodo.category(item.kind))
            case .advisorCall:
                open(.healthCover)
            case .coverLien:
                open(.termCover)
            case .constructionTarget, .tax, .cardDue, .loanRate, .holdingsSort, .holdingsStale, .coverDue, .termCoverDue:
                // The button above already opens the page.
                EmptyView()
            }
        }
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }

    private func open(_ category: HubCategory) -> some View {
        HubListRow("Open \(category.title)", symbol: category.symbol, area: category.area, identifier: "todo.detail.open",
                   tap: .push { HubDestinations.category(category) })
    }

    private func web(_ title: String, _ url: URL) -> some View {
        HubListRow(title, symbol: "safari", identifier: "todo.detail.link", tap: .action {
            if url.scheme?.lowercased() == "hub" { HubRouter.shared.open(url) } else { openURL(url) }
        })
    }
}
