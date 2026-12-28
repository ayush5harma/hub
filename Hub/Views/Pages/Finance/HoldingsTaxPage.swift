import SwiftUI
import HubCore

/// Investments: what is owned and how soon each can become cash. The owner sorts each holding; one he has
/// not sorted stays "Not sorted yet". A value is what its source said on its date, not what a sale would pay.
struct HoldingsTaxPage: View {
    /// Also said by the Finance page where there are no holdings.
    static let howHoldingsArrive = "Add one under Investments."

    @Environment(PlanStore.self) private var store
    private let today: String
    @State private var editing: HoldingDraft?
    @State private var updating = false
    @State private var updatingWithAI = false
    @State private var refreshingFromIndmoney = false
    /// What Refresh from INDmoney read, waiting for its sheet to close before the update preview opens with it.
    @State private var fetchedDigest: String?
    @State private var reviewingFetched: FetchedFigures?

    init(today: String = HealthEngine.dateString(Date())) { self.today = today }

    var body: some View {
        let summary = HoldingsSummary(store.data.holdings, today: today)
        HubCategoryPage("Investments", area: .finance) {
            headline(summary)
                .padding(.top, HubTheme.Space.inner)
            todo(summary)
            ForEach(summary.sections) { group($0) }
        } secondary: {
            if !store.data.lots.isEmpty { sellingEstimate }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.holdings), paragraphs: [])
        }
        .accessibilityIdentifier("investments.page")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if HubConnectionState.shared.isConnected {
                        Button("Update with AI", systemImage: "sparkles") { updatingWithAI = true }
                            .accessibilityIdentifier("investments.menu.ai")
                    }
                    // Its figures are saved through Update with AI, so without a hub it could only be read.
                    if HubConnectionState.shared.isConnected {
                        Button("Refresh from INDmoney", systemImage: "arrow.triangle.2.circlepath") { refreshingFromIndmoney = true }
                            .accessibilityIdentifier("investments.menu.indmoney")
                    }
                    Button("Type values or import files", systemImage: "square.and.pencil") { updating = true }
                        .accessibilityIdentifier("investments.menu.values")
                } label: {
                    Text("Update")
                }
                .accessibilityIdentifier("investments.update")
            }
        }
        .sheet(item: $editing) { draft in
            NavigationStack { HoldingEditor(draft: draft, today: today) }
        }
        .sheet(isPresented: $updating) { HoldingUpdateSheet(today: today) }
        .sheet(isPresented: $updatingWithAI) { UpdateWithAISheet(page: .investments) }
        .sheet(isPresented: $refreshingFromIndmoney, onDismiss: {
            // One sheet at a time: the preview opens only after the INDmoney sheet has gone.
            if let digest = fetchedDigest { fetchedDigest = nil; reviewingFetched = FetchedFigures(digest: digest) }
        }) {
            IndmoneyRefreshSheet { fetchedDigest = $0 }
        }
        .sheet(item: $reviewingFetched) { UpdateWithAISheet(page: .investments, pasted: $0.digest) }
    }

    /// The total with what it means for cash, then how current it is.
    private func headline(_ summary: HoldingsSummary) -> some View {
        let asOf: String? = summary.total == nil ? nil : [
            summary.oldestAsOf.map { "As of \(HubFormat.date($0)), the oldest value" } ?? "No dates on these values",
            summary.undatedCount > 0 && summary.oldestAsOf != nil ? "\(summary.undatedCount) with no date" : nil,
            summary.oldCount > 0 ? "\(summary.oldCount) older than 45 days" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
        return HubHeroCard(summary.total == nil ? "No investments added yet" : "In investments",
                           value: .rupees(summary.total), freshness: asOf, verdict: Self.verdict(summary),
                           identifier: "investments.total")
    }

    static func verdict(_ summary: HoldingsSummary) -> String? {
        guard summary.total != nil else { return nil }
        if let anytime = summary.sections.first(where: { $0.group == .anytime }) {
            return "\(HubFormat.fullRupees(anytime.total)) of it can be sold any time."
        }
        return summary.unsortedCount > 0 ? "Nothing is marked as ready to sell yet." : "All of it is locked or long term."
    }

    /// What needs the owner: sorting first, then values that have aged.
    private func todo(_ summary: HoldingsSummary) -> some View {
        let unsorted = summary.sections.first { $0.group == .unsorted }?.holdings ?? []
        let behind = store.data.holdings.filter { $0.isStale(today: today) }.sorted { ($0.asOf, $0.name) < ($1.asOf, $1.name) }
        return HubPageSection("To do") {
            HubRowGroup {
                if summary.total == nil {
                    HubListRow("Add your first holding", subtitle: "Its units, price and date of buying", symbol: "plus.circle",
                               area: .finance, identifier: "investments.addFirst", tap: .action { editing = HoldingDraft(today: today) })
                }
                if let first = unsorted.first {
                    HubListRow("Sort \(HubFormat.count(unsorted.count, "holding"))", subtitle: "Say when \(first.name) can be sold",
                               symbol: "tray.and.arrow.down", area: .finance, identifier: "investments.todo.sort",
                               tap: .action { editing = HoldingDraft(first) })
                }
                if let oldest = behind.first {
                    let since = oldest.asOf.isEmpty ? "it has no date" : "last valued \(HubFormat.date(oldest.asOf))"
                    HubListRow("Update \(HubFormat.count(behind.count, "old value"))", subtitle: "\(oldest.name), \(since)",
                               symbol: "clock.arrow.circlepath", area: .finance, identifier: "investments.todo.old",
                               tap: .action { editing = HoldingDraft(oldest) })
                }
                if summary.total != nil, unsorted.isEmpty, behind.isEmpty {
                    FinanceInfoRow(title: "Nothing to do", subtitle: "Every holding is sorted and valued in the last 45 days")
                }
            }
        }
    }

    private func group(_ section: HoldingSection) -> some View {
        HubPageSection(section.group.title) {
            FinanceRowCard {
                FinanceInfoRow(title: "Subtotal", trailing: HubFormat.fullRupees(section.total))
                    .accessibilityIdentifier("investments.subtotal.\(section.id)")
                ForEach(section.holdings) { holding in
                    let detail = Self.detail(holding, today: today)
                    TaxFigureRow(title: holding.name, detail: detail.joined(separator: "\n"),
                                 trailing: HubFormat.fullRupees(holding.value),
                                 spoken: ([holding.name, HubFormat.fullRupees(holding.value)] + detail).joined(separator: ", "),
                                 identifier: "investments.holding.\(holding.id)") { editing = HoldingDraft(holding) }
                }
            }
        }
    }

    /// The lines under a holding's name: how current and from where, when it unlocks, what it is for.
    static func detail(_ holding: HoldingSnapshot, today: String) -> [String] {
        let date = holding.asOf.isEmpty ? "No date" : HubFormat.date(holding.asOf)
        let old = !holding.asOf.isEmpty && holding.isStale(today: today) ? "over 45 days old" : nil
        var lines = [[date, old, holding.origin].compactMap { $0 }.joined(separator: " · ")]
        if holding.access == .locked {
            if let day = holding.availableOn, !day.isEmpty {
                lines.append(day < today ? "Unlock date \(HubFormat.date(day)) has passed" : "Unlocks \(HubFormat.date(day))")
            } else {
                lines.append("Unlock date not known")
            }
        }
        if let use = holding.plannedUse, !use.isEmpty { lines.append(use) }
        return lines
    }

    /// Only where purchases are on record, since there is nothing to work from otherwise.
    private var sellingEstimate: some View {
        HubPageSection("If you sell") {
            HubRowGroup {
                HubListRow("Selling estimate", subtitle: "What a sale would leave after tax and charges", symbol: "percent",
                           area: .finance, identifier: "finance.taxEstimate",
                           tap: .push { FinanceToolPage(title: "Selling estimate") { Section("Purchases on record") { TaxCalculatorView() } } })
            }
        }
    }
}

/// Update: each holding, longest untouched first, a new one, and the broker files.
private struct HoldingUpdateSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let today: String
    @State private var editing: HoldingDraft?
    @State private var importing = false

    var body: some View {
        let holdings = store.data.holdings.sorted { ($0.asOf, $0.name) < ($1.asOf, $1.name) }
        NavigationStack {
            Form {
                Section {
                    ForEach(holdings) { holding in
                        Button { editing = HoldingDraft(holding) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(holding.name)
                                Text("\(HubFormat.fullRupees(holding.value)) · \(holding.asOf.isEmpty ? "no date" : HubFormat.date(holding.asOf))")
                                    .font(HubType.footnote)
                                    .foregroundStyle(HubTheme.secondaryText)
                            }
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("investments.update.\(holding.id)")
                    }
                    Button("Add a holding", systemImage: "plus") { editing = HoldingDraft(today: today) }
                        .accessibilityIdentifier("investments.add")
                } header: {
                    Text("Type a new value")
                }
                Section {
                    if store.financeWorkspace.taxYear != nil {
                        Button("Import broker files", systemImage: "square.and.arrow.down") { importing = true }
                            .accessibilityIdentifier("investments.import")
                    }
                } header: {
                    Text("Broker files")
                } footer: {
                    // The readers take gains and dividends from these files, never a holding's value.
                    Text(store.financeWorkspace.taxYear != nil
                         ? "These update gains and dividends on the Tax page, not the values here."
                         : "Broker files go to the Tax page. Start the tax year there first.")
                }
            }
            .navigationTitle("Update values")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("investments.update.done")
                }
            }
            .sheet(item: $editing) { draft in
                NavigationStack { HoldingEditor(draft: draft, today: today) }
            }
            .sheet(isPresented: $importing) {
                TaxImportDestination(year: store.financeWorkspace.taxYear?.year ?? "", today: today)
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }
}

/// Adds or changes one holding.
private struct HoldingEditor: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var draft: HoldingDraft
    let today: String
    @State private var removing = false

    var body: some View {
        Form {
            Section {
                HubTextField(title: "Name", text: $draft.name, identifier: "investments.edit.name")
                OptionalAmountField(title: "Value", value: Binding(get: { draft.value }, set: { draft.setValue($0, today: today) }),
                                    identifier: "investments.edit.value")
                HubDateField("Value as of", iso: Binding(get: { draft.asOf }, set: { draft.setDate($0) }),
                             identifier: "investments.edit.asOf")
                OptionalAmountField(title: "Invested", value: $draft.invested, identifier: "investments.edit.invested")
            } footer: {
                Text("Invested is what you paid in. Leave it empty when you do not know it.")
            }
            Section {
                Picker("How sure", selection: Binding(get: { draft.status }, set: { draft.setStatus($0) })) {
                    ForEach(EvidenceStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("investments.edit.status")
                HubTextField(title: "Source", text: Binding(get: { draft.source }, set: { draft.setSource($0) }), axis: .vertical,
                             identifier: "investments.edit.source")
                HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "investments.edit.note")
            } header: {
                Text("Where the value comes from")
            } footer: {
                Text("Changing the value marks it as entered by you, unless you choose otherwise here.")
            }
            Section {
                Picker("Group", selection: $draft.access) {
                    Text(HoldingGroup.unsorted.title).tag(HoldingAccess?.none)
                    Text(HoldingGroup.anytime.title).tag(HoldingAccess?.some(.anytime))
                    Text(HoldingGroup.locked.title).tag(HoldingAccess?.some(.locked))
                }
                .accessibilityIdentifier("investments.edit.group")
                if draft.access == .locked {
                    HubDateField("Unlocks on", iso: $draft.availableOn, identifier: "investments.edit.availableOn")
                }
                HubTextField(title: "Planned use", text: $draft.plannedUse, axis: .vertical, identifier: "investments.edit.use")
            }
            if let problem = draft.problem {
                Section { HubCaution(text: problem).accessibilityIdentifier("investments.edit.problem") }
            }
            if !draft.isNew {
                Section {
                    Button("Remove holding", role: .destructive) { removing = true }
                        .accessibilityIdentifier("investments.edit.remove")
                }
                .confirmationDialog("Remove this holding?", isPresented: $removing, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        store.data.holdings.removeAll { $0.id == draft.holdingID }
                        dismiss()
                    }
                    .accessibilityIdentifier("investments.edit.confirmRemove")
                }
            }
        }
        .navigationTitle(draft.isNew ? "Add a holding" : "Change a holding")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .hubMinimumTarget { dismiss() }
                    .accessibilityIdentifier("investments.edit.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .hubMinimumTarget(perform: save)
                    .disabled(draft.problem != nil)
                    .accessibilityIdentifier("investments.edit.save")
            }
        }
    }

    private func save() {
        guard draft.problem == nil else { return }
        let next = draft.applied(to: store.data.holdings)
        store.data.holdings = next
        dismiss()
    }
}

/// Figures read from INDmoney, on their way to the update preview.
private struct FetchedFigures: Identifiable {
    let id = UUID()
    let digest: String
}
