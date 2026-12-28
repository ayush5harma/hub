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
}

/// One roadmap item: why it matters, how to do it, and what can be done about it from here.
struct RoadmapActionPage: View {
    let eventID: String

    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL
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
        .sheet(isPresented: $editing) {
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

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var date: String
    @State private var direction: RoadmapDirection
    @State private var amount: Double?
    @State private var isAction: Bool
    @State private var why: String
    @State private var steps: String
    @State private var link: String

    /// A new item starts as something to do, which is why it is being added from To do; one added for
    /// money coming in (`direction`) starts as a plain money line.
    init(event: RoadmapEvent?, direction: RoadmapDirection? = nil) {
        self.event = event
        _title = State(initialValue: event?.title ?? "")
        _date = State(initialValue: event?.date ?? HealthEngine.dateString(Date()))
        _direction = State(initialValue: event?.direction ?? direction ?? .neutral)
        _amount = State(initialValue: event?.amount)
        _isAction = State(initialValue: event.map { $0.action != nil } ?? (direction == nil))
        _why = State(initialValue: event?.action?.why ?? "")
        _steps = State(initialValue: event?.action?.steps.joined(separator: "\n") ?? "")
        _link = State(initialValue: event?.action?.link ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Title", text: $title, axis: .vertical, identifier: "roadmap.editor.title")
                    HubDateField("Date", iso: $date, identifier: "roadmap.editor.date", clearable: false)
                    Picker("Money", selection: $direction) {
                        Text("Out").tag(RoadmapDirection.outflow)
                        Text("In").tag(RoadmapDirection.inflow)
                        Text("None").tag(RoadmapDirection.neutral)
                    }
                    .accessibilityIdentifier("roadmap.editor.direction")
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "roadmap.editor.amount")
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
            }
            .navigationTitle(event == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmed(title).isEmpty)
                        .accessibilityIdentifier("roadmap.editor.save")
                }
            }
        }
    }

    private var linkIsUsable: Bool { trimmed(link).isEmpty || RoadmapAction(link: link).url != nil }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        var saved = event ?? RoadmapEvent(id: "own-" + UUID().uuidString.lowercased(), date: date, title: "", source: "Added by you")
        saved.title = trimmed(title)
        saved.date = date
        saved.direction = direction
        saved.amount = amount
        saved.action = isAction ? RoadmapAction(
            why: trimmed(why),
            steps: steps.split(whereSeparator: \.isNewline).map { trimmed(String($0)) }.filter { !$0.isEmpty },
            link: trimmed(link).isEmpty ? nil : trimmed(link)) : nil
        store.saveRoadmapEvent(saved)
        dismiss()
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
