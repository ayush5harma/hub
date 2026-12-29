import SwiftUI
import HubCore

/// How a roadmap item reads in a to-do row.
enum RoadmapTodoText {
    /// "Mon, 28 Dec · in 3 days"; a closed item says how it closed instead of how late it is.
    static func line(_ event: RoadmapEvent, today: String) -> String {
        let day = DayWording.needsYear(event.date, today: today) ? HubFormat.date(event.date) : HubFormat.weekdayDate(event.date)
        let state = switch event.status {
        case .done: "Done"
        case .skipped: "Skipped"
        case .planned, .toConfirm: RoadmapTodos.timing(event.date, today: today)
        }
        return [day, state].compactMap { $0 }.joined(separator: " · ")
    }

    /// Nil for an item that moves no money and names none; unknown money is said, never shown as zero.
    static func amount(_ event: RoadmapEvent) -> String? {
        guard let amount = event.amount else { return event.direction == .neutral ? nil : "Amount not set" }
        return (event.direction == .inflow ? "+" : "") + HubFormat.fullRupees(amount)
    }
}

extension PlanStore {
    /// Replaces the event with the same id, or adds it. Does nothing without a roadmap.
    func saveRoadmapEvent(_ event: RoadmapEvent) {
        var finance = financeWorkspace
        guard var roadmap = finance.roadmap else { return }
        if let index = roadmap.events.firstIndex(where: { $0.id == event.id }) { roadmap.events[index] = event } else { roadmap.events.append(event) }
        finance.roadmap = roadmap
        financeWorkspace = finance
    }

    /// One write for any change to the roadmap as a whole. Does nothing without one, or when nothing changes.
    func updateRoadmap(_ edit: (FinanceRoadmap) -> FinanceRoadmap) {
        var finance = financeWorkspace
        guard let roadmap = finance.roadmap else { return }
        let next = edit(roadmap)
        guard next != roadmap else { return }
        finance.roadmap = next
        financeWorkspace = finance
    }
}

/// What deleting a line says first, wherever it is asked.
enum RoadmapDeletion {
    static let title = "Delete this item?"

    static func message(_ event: RoadmapEvent, plan: PlanData, cards: CardsWorkspace) -> String {
        let also = RoadmapDeletionEffects.sentences(deleting: event.id, plan: plan, cards: cards,
                                                    today: HealthEngine.dateString(Date()))
        return (["\(event.title), \(HubFormat.date(event.date)), comes off the roadmap."]
            + (event.remind ? ["Its reminder is completed when you next apply alerts."] : []) + also)
            .joined(separator: " ")
    }
}

/// One roadmap item: why it matters, how to do it, and what can be done about it from here.
struct RoadmapActionPage: View {
    let eventID: String

    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var showAlerts = false

    var body: some View {
        let today = HealthEngine.dateString(Date())
        ScrollView {
            // A wide iPad puts what can be done with the item beside what it says.
            let event = store.financeWorkspace.roadmap?.events.first { $0.id == eventID }
            HubPageColumns {
                if let event {
                    summary(event, today: today)
                    if event.status.isOpen {
                        Button { store.setRoadmapStatus(event.id, .done) } label: {
                            Text("Mark done").frame(maxWidth: .infinity)
                        }
                        .hubPrimary()
                        .accessibilityIdentifier("roadmap.detail.done")
                    }
                    if let why = event.action?.why, !why.isEmpty { text("Why", why, identifier: "roadmap.detail.why") }
                    if let steps = event.action?.steps, !steps.isEmpty { stepList(steps) }
                    if let note = event.note, !note.isEmpty { text("Note", note, identifier: "roadmap.detail.note") }
                } else {
                    Text("This item is no longer on the roadmap.").font(.body).padding(.top, HubTheme.Space.section)
                }
            } secondary: {
                if let event { actions(event, today: today) }
            }
            .columnsOnPadOnly()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(store.financeWorkspace.roadmap?.events.first { $0.id == eventID }?.action == nil ? "Roadmap item" : "To do")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }.accessibilityIdentifier("roadmap.detail.edit")
            }
        }
        // Deleted from its editor: there is no page left to show.
        .sheet(isPresented: $editing, onDismiss: {
            if store.financeWorkspace.roadmap?.events.contains(where: { $0.id == eventID }) != true { dismiss() }
        }) {
            RoadmapEventEditor(event: store.financeWorkspace.roadmap?.events.first { $0.id == eventID })
        }
        .sheet(isPresented: $showAlerts) { RoadmapRemindersSheet() }
    }

    private func summary(_ event: RoadmapEvent, today: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(event.title).font(.title2.weight(.bold))
            Text(RoadmapTodoText.line(event, today: today))
                .font(HubType.supporting.weight(.semibold))
            if let amount = RoadmapTodoText.amount(event) {
                Text(amount).font(.title3.monospacedDigit().weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
            }
            if let source = event.source, !source.isEmpty {
                Text("From: \(source)").font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
        .padding(.top, HubTheme.Space.inner)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("roadmap.detail.summary")
    }

    private func text(_ title: String, _ body: String, identifier: String) -> some View {
        HubPageSection(title) {
            Text(body)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .hubCardSurface()
                .accessibilityIdentifier(identifier)
        }
    }

    private func stepList(_ steps: [String]) -> some View {
        HubPageSection("How to do it") {
            FinanceRowCard {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1).").font(.body.monospacedDigit().weight(.semibold))
                        Text(step).font(.body).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .padding(.vertical, 12)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("roadmap.detail.step.\(index)")
                }
            }
        }
    }

    private func actions(_ event: RoadmapEvent, today: String) -> some View {
        HubPageSection(HubSectionTitle.options) {
            HubRowGroup {
                if event.status.isOpen {
                    HubListRow("Skip", symbol: "minus.circle", area: .finance, identifier: "roadmap.detail.skip",
                               tap: .action { store.setRoadmapStatus(event.id, .skipped) })
                } else {
                    HubListRow("Back to planned", symbol: "arrow.uturn.backward", area: .finance,
                               identifier: "roadmap.detail.planned", tap: .action { store.setRoadmapStatus(event.id, .planned) })
                }
                if event.status.isOpen && event.date >= today {
                    HubListRow("Remind me", symbol: "bell", area: .finance, identifier: "roadmap.detail.remind", tap: .action {
                        // The preview sheet writes to Reminders; this only marks the item as asking for one.
                        var asked = event
                        asked.remind = true
                        store.saveRoadmapEvent(asked)
                        showAlerts = true
                    })
                }
                if let url = event.action?.url {
                    HubListRow("Open link", symbol: "arrow.up.right.square", area: .finance, identifier: "roadmap.detail.link",
                               tap: .action { if url.scheme?.lowercased() == "hub" { HubRouter.shared.open(url) } else { openURL(url) } })
                }
            }
        }
    }
}

/// Adds or changes a roadmap item, including whether it is something to do and how.
struct RoadmapEventEditor: View {
    let event: RoadmapEvent?

    private enum Scope: Hashable { case one, later }

    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: String
    @State private var time: String
    @State private var kind: RoadmapKind
    @State private var direction: RoadmapDirection
    @State private var amount: Double?
    @State private var note: String
    @State private var remind: Bool
    @State private var isAction: Bool
    @State private var why: String
    @State private var steps: String
    @State private var link: String
    @State private var repeats = false
    @State private var months: Int?
    @FocusState private var monthsFocused: Bool
    @State private var scope = Scope.one
    @State private var deleting = false

    /// A new item starts as something to do, which is why it is being added from To do; one added for
    /// money coming in (`direction`) starts as a plain money line.
    init(event: RoadmapEvent?, direction: RoadmapDirection? = nil) {
        self.event = event
        _title = State(initialValue: event?.title ?? "")
        _date = State(initialValue: event?.date ?? HealthEngine.dateString(Date()))
        _time = State(initialValue: event?.time ?? "")
        _kind = State(initialValue: event?.kind ?? .other)
        _direction = State(initialValue: event?.direction ?? direction ?? .neutral)
        _amount = State(initialValue: event?.amount)
        _note = State(initialValue: event?.note ?? "")
        _remind = State(initialValue: event?.remind ?? false)
        _isAction = State(initialValue: event.map { $0.action != nil } ?? (direction == nil))
        _why = State(initialValue: event?.action?.why ?? "")
        _steps = State(initialValue: event?.action?.steps.joined(separator: "\n") ?? "")
        _link = State(initialValue: event?.action?.link ?? "")
    }

    var body: some View {
        // The later lines of a monthly run, as the plan has this one now.
        let later = event.flatMap { event in store.financeWorkspace.roadmap?.laterInSeries(of: event) } ?? []
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Title", text: $title, axis: .vertical, identifier: "roadmap.editor.title")
                    HubDateField("Date", iso: $date, identifier: "roadmap.editor.date", clearable: false)
                    // A part payment has no Money choice; RoadmapSeries.savedDirection says what is saved.
                    if kind != .prepayment {
                        Picker("Money", selection: $direction) {
                            Text("Out").tag(RoadmapDirection.outflow)
                            Text("In").tag(RoadmapDirection.inflow)
                            Text("None").tag(RoadmapDirection.neutral)
                        }
                        .accessibilityIdentifier("roadmap.editor.direction")
                    }
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "roadmap.editor.amount")
                    Picker("Kind", selection: $kind) {
                        ForEach(RoadmapKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("roadmap.editor.kind")
                }
                if !later.isEmpty {
                    Section {
                        Picker("Change", selection: $scope) {
                            Text("Only this one").tag(Scope.one)
                            Text("This and later ones").tag(Scope.later)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("roadmap.editor.scope")
                    } header: {
                        Text("Change")
                    } footer: {
                        Text("\(HubFormat.count(later.count, "later item")) with this title, kind and amount, on the same day of the month. "
                             + "This and later ones changes their amount, title and day; the rest is this one only. "
                             + "Paid and skipped items stay as they are.")
                    }
                }
                if event == nil {
                    Section {
                        Toggle("Repeat monthly", isOn: $repeats)
                            .accessibilityIdentifier("roadmap.editor.repeats")
                            // The months row appears under the number pad (iPhone simulator, 2026-12-29): the
                            // switch seemed to do nothing and Save went grey. Focus brings the row above the keys.
                            // On the iPad simulator the switch closes the keyboard, and focus asked for while it
                            // was still closing (100 ms) left a caret with no keys that a tap did not bring back.
                            .onChange(of: repeats) { _, on in
                                guard on else { return }
                                Task {
                                    try? await Task.sleep(for: .milliseconds(700))
                                    monthsFocused = repeats
                                }
                            }
                        if repeats {
                            OptionalIntField(title: "For", value: $months, unit: "months", identifier: "roadmap.editor.months")
                                .focused($monthsFocused)
                        }
                    } footer: {
                        if repeats, let months, RoadmapSeries.monthsRange.contains(months) {
                            Text("Adds \(months) items, one a month, the last on "
                                 + "\(HubFormat.date(LoanPayoffEngine.addingMonths(date, months - 1))).")
                        }
                    }
                }
                Section {
                    RoadmapTimeField(time: $time, identifier: "roadmap.editor.time")
                    Toggle("Alert in Reminders", isOn: $remind)
                        .accessibilityIdentifier("roadmap.editor.remind")
                    HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "roadmap.editor.note")
                } footer: {
                    Text("A reminder is made when you preview and apply under Add alerts to Reminders. One already made stays in step unless you turn that off in Connections.")
                }
                Section {
                    Toggle("Something I need to do", isOn: $isAction)
                        .accessibilityIdentifier("roadmap.editor.isAction")
                }
                if isAction {
                    Section {
                        HubTextField(title: "Why it matters", text: $why, axis: .vertical, identifier: "roadmap.editor.why")
                        HubTextField(title: "Steps, one on each line", text: $steps, axis: .vertical, identifier: "roadmap.editor.steps")
                        HubTextField(title: "Link", text: $link, identifier: "roadmap.editor.link")
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } footer: {
                        Text(linkIsUsable ? "A web page starting https://, or a Hub screen such as hub://tax."
                                          : "This link will not open. Start it with https:// or hub://.")
                    }
                }
                if let problem {
                    Section { HubCaution(text: problem).accessibilityIdentifier("roadmap.editor.problem") }
                }
                if let event {
                    Section {
                        Button("Delete item", role: .destructive) { deleting = true }
                            .accessibilityIdentifier("roadmap.editor.delete")
                    }
                    .confirmationDialog(RoadmapDeletion.title, isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            store.updateRoadmap { $0.removingEvent(id: event.id) }
                            dismiss()
                        }
                        .accessibilityIdentifier("roadmap.editor.confirmDelete")
                    } message: {
                        // Only while asking: it works out the to-do list and the loan, too much for every keystroke.
                        if deleting { Text(RoadmapDeletion.message(event, plan: store.data, cards: cards.workspace)) }
                    }
                }
            }
            .navigationTitle(event == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmed(title).isEmpty || problem != nil)
                        .accessibilityIdentifier("roadmap.editor.save")
                }
            }
        }
    }

    private var linkIsUsable: Bool { trimmed(link).isEmpty || RoadmapAction(link: link).url != nil }

    /// Why Save is off, apart from an empty title, which the empty field already says.
    private var problem: String? {
        if let amount, !AmountLimit.holds(amount) { return "That amount is too large." }
        if repeats, !(months.map(RoadmapSeries.monthsRange.contains) ?? false) {
            return "Enter how many months, from 2 to \(RoadmapSeries.maximumMonths)."
        }
        return nil
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func newID() -> String { "own-" + UUID().uuidString.lowercased() }

    private func save() {
        var saved = event ?? RoadmapEvent(id: newID(), date: date, title: "", source: "Added by you")
        saved.title = trimmed(title)
        saved.date = date
        saved.time = time.isEmpty ? nil : time
        saved.kind = kind
        saved.direction = RoadmapSeries.savedDirection(kind: kind, chosen: direction, editing: event)
        saved.amount = amount
        // Untouched text is left exactly as a data update wrote it.
        if note != (event?.note ?? "") { saved.note = trimmed(note).isEmpty ? nil : trimmed(note) }
        saved.remind = remind
        saved.action = isAction ? RoadmapAction(
            why: trimmed(why),
            steps: steps.split(whereSeparator: \.isNewline).map { trimmed(String($0)) }.filter { !$0.isEmpty },
            link: trimmed(link).isEmpty ? nil : trimmed(link)) : nil
        if let event, let current = store.financeWorkspace.roadmap?.events.first(where: { $0.id == event.id }) {
            saved = LinkedSync.merged(saved, opened: event, current: current)
        }
        if event != nil, scope == .later {
            store.updateRoadmap { $0.savingThisAndLater(saved) }
        } else if event == nil, repeats, let months {
            store.addRoadmapEvents(RoadmapSeries.monthly(saved, months: months, newID: newID))
        } else {
            store.saveRoadmapEvent(saved)
        }
        dismiss()
    }
}

/// A time of day that may be left out, stored as "HH:mm". Only the picker writes, so a time that cannot be
/// read stays as written until one is picked.
private struct RoadmapTimeField: View {
    @Binding var time: String
    let identifier: String

    var body: some View {
        Toggle("At a set time", isOn: Binding(get: { !time.isEmpty },
                                              set: { time = $0 ? RoadmapEngine.defaultReminderTime : "" }))
            .accessibilityIdentifier(identifier + ".on")
        if !time.isEmpty {
            DatePicker("Time", selection: Binding(get: { Self.date(time) }, set: { time = Self.text($0) }),
                       displayedComponents: .hourAndMinute)
                .environment(\.calendar, HealthEngine.calendar)
                .environment(\.timeZone, HealthEngine.calendar.timeZone)
                .accessibilityIdentifier(identifier)
        }
    }

    private static func date(_ text: String) -> Date {
        let parts = (RoadmapEngine.validTime(text) ?? RoadmapEngine.defaultReminderTime).split(separator: ":").compactMap { Int($0) }
        let components = DateComponents(year: 2000, month: 1, day: 1, hour: parts.first ?? 0, minute: parts.last ?? 0)
        return HealthEngine.calendar.date(from: components) ?? Date()
    }

    private static func text(_ date: Date) -> String {
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// The balance the cash flow starts from. Items dated on or before its day count as already inside it.
struct RoadmapBalanceSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var date: String
    private let saved: RoadmapBalance?

    /// The saved amount keeps its own day; a new amount is dated today.
    init(balance: RoadmapBalance?) {
        saved = balance
        _amount = State(initialValue: balance?.amount)
        _date = State(initialValue: balance?.asOf ?? HealthEngine.dateString(Date()))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "In the bank", value: $amount, identifier: "roadmap.balance.amount")
                    HubDateField("On", iso: $date, identifier: "roadmap.balance.date", clearable: false)
                } footer: {
                    Text("The cash flow starts here. Items on or before this day count as already in it.")
                }
            }
            .onChange(of: amount) { _, typed in
                date = typed == saved?.amount ? saved?.asOf ?? date : HealthEngine.dateString(Date())
            }
            .navigationTitle("Starting balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var finance = store.financeWorkspace
                        if let amount {
                            finance.roadmap?.openingBalance = RoadmapBalance(amount: amount, asOf: date, source: "You entered")
                            store.financeWorkspace = finance
                        }
                        dismiss()
                    }
                    .disabled(amount == nil)
                    .accessibilityIdentifier("roadmap.balance.save")
                }
            }
        }
    }
}
