import SwiftUI
import HubCore

/// "From your assistants": rows they put in the sheet's Inbox, waiting for the owner. Shown only when there
/// is one, on Summary, on Home and on the job switch page.
struct LedgerSuggestionsSection: View {
    @Environment(PlanStore.self) private var store
    private static let shown = 5

    var body: some View {
        // A plan carried to another phone keeps the rows but not the connection that could answer them.
        let items = LedgerModel.shared.isConnected ? store.data.ledger?.suggestions ?? [] : []
        if !items.isEmpty {
            HubPageSection("From your assistants") {
                FinanceRowCard {
                    ForEach(items.prefix(Self.shown)) { LedgerSuggestionRow(item: $0) }
                    if items.count > Self.shown {
                        FinanceInfoRow(title: "\(items.count - Self.shown) more", subtitle: "They follow once these are answered")
                    }
                }
            }
        }
    }
}

/// Everything here was typed by an outside program, so it is all shown verbatim.
private struct LedgerSuggestionRow: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: LedgerInboxItem

    var body: some View {
        let facts = [item.kind.capitalized, item.date.map(HubFormat.date) ?? item.dateText, item.amount,
                     item.addedBy.map { "from \($0)" }].compactMap { $0 }
        let buttons = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title).font(.body)
                Text(verbatim: facts.joined(separator: " · "))
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                if let detail = item.detail {
                    Text(verbatim: detail)
                        .font(HubType.footnote)
                        .foregroundStyle(HubTheme.secondaryText)
                        .lineLimit(3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ledger.inbox.\(item.id)")
            buttons {
                Button("Accept") { answer { store.acceptSuggestion(item.id) } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Accept \(item.title)")
                    .accessibilityHint("Adds a to-do")
                    .accessibilityIdentifier("ledger.inbox.\(item.id).accept")
                Button("Decline") { answer { store.declineSuggestion(item.id) } }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Decline \(item.title)")
                    .accessibilityIdentifier("ledger.inbox.\(item.id).decline")
                if let url = item.url {
                    Link("Open link", destination: url)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .accessibilityHint(url.host() ?? "")
                        .accessibilityIdentifier("ledger.inbox.\(item.id).link")
                }
            }
            .controlSize(.large)
        }
        .padding(HubTheme.Space.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func answer(_ change: () -> Void) {
        change()
        LedgerModel.shared.scheduleSync()
    }
}

/// The shared sheet on the job switch page: connecting it, its state, and what may be written to it.
struct LedgerSection: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var address = ""
    @State private var disconnecting = false
    private let model = LedgerModel.shared

    var body: some View {
        HubPageSection("Google Sheet") {
            if model.isConnected {
                connected(store.data.ledger ?? LedgerState())
            } else {
                setUp
            }
        }
    }

    @ViewBuilder private var setUp: some View {
        FinanceRowCard {
            Text("A sheet of jobs and dates that any assistant can edit: deploy its script, choose Hub ledger > Allow a phone "
                 + "to connect in the sheet, then paste the address ending in /exec.")
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(HubTheme.Space.cardPadding)
            HubTextField(title: "Web app address", text: $address, axis: .vertical, identifier: "finance.jobSwitch.ledger.address")
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(HubTheme.Space.cardPadding)
        }
        .onAppear { if address.isEmpty { address = HubProfileSuggestion.current?.sheetAddress ?? "" } }
        if let note = model.leftInSheet {
            HubCaution(text: note)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .accessibilityIdentifier("finance.jobSwitch.ledger.leftBehind")
        }
        problem
        HubRowGroup {
            HubListRow(model.isBusy ? "Connecting" : "Connect", symbol: "link", area: .finance,
                       identifier: "finance.jobSwitch.ledger.connect", tap: .action { connect() })
        }
    }

    private func connect() {
        let text = address
        Task { await model.connect(to: text) }
    }

    @ViewBuilder private func connected(_ state: LedgerState) -> some View {
        HubRowGroup {
            if let url = state.sheetURL.flatMap(URL.init(string:)) {
                HubListRow("Open sheet", subtitle: state.sheetName ?? "Hub ledger", symbol: "tablecells", area: .finance,
                           identifier: "finance.jobSwitch.ledger.open", tap: .action { openURL(url) })
            }
            HubListRow("Sync now", subtitle: model.isBusy ? "Syncing" : lastSynced(state), symbol: "arrow.triangle.2.circlepath",
                       area: .finance, identifier: "finance.jobSwitch.ledger.sync", tap: .action { Task { await model.sync() } })
            if model.needsReconnect {
                HubListRow("Reconnect", subtitle: "In the sheet, reset the connection and allow a phone", symbol: "link", area: .finance,
                           identifier: "finance.jobSwitch.ledger.reconnect", tap: .action { Task { await model.reconnect() } })
            }
        }
        problem
        if !state.notices.isEmpty { notices(state.notices) }
        sharing(state)
        HubRowGroup {
            HubListRow("Disconnect", subtitle: "Forget the address and key on this \(HubDevice.phone)", symbol: "xmark.circle", area: .finance,
                       identifier: "finance.jobSwitch.ledger.disconnect", tap: .action { disconnecting = true })
        }
        .confirmationDialog("Disconnect the shared ledger?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task {
                    await model.disconnect()
                    // The copy a restore keeps for Undo would otherwise still hold the key.
                    try? HubBackupService.engine.forget(.ledger)
                }
            }
                .accessibilityIdentifier("finance.jobSwitch.ledger.confirmDisconnect")
        } message: {
            Text("Before connecting another \(HubDevice.isPad ? "device" : "phone"), choose Hub ledger > Reset connection and then Allow a phone to connect in the sheet. What is already written stays in the sheet, except the Snapshot tab, which Hub empties first.")
        }
    }

    @ViewBuilder private var problem: some View {
        if let text = model.problem {
            HubCaution(text: text)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .accessibilityIdentifier("finance.jobSwitch.ledger.problem")
        }
    }

    private func notices(_ notices: [LedgerRowNotice]) -> some View {
        FinanceRowCard {
            DisclosureGroup(notices.count == 1 ? "1 row problem in the sheet" : "\(notices.count) row problems in the sheet") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(notices.enumerated()), id: \.offset) { _, notice in
                        Text(verbatim: "\(notice.tab.rawValue) row \(notice.row): \(notice.reason)")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            }
            .padding(HubTheme.Space.cardPadding)
            .accessibilityIdentifier("finance.jobSwitch.ledger.notices")
        }
    }

    private func sharing(_ state: LedgerState) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            FinanceRowCard {
                Toggle("Share upcoming items with assistants", isOn: toggle(state.shareAgenda) { $0.setAgendaSharing($1) })
                    .padding(HubTheme.Space.cardPadding)
                    .accessibilityIdentifier("finance.jobSwitch.ledger.share")
                Toggle("Include amounts", isOn: toggle(state.includeAmounts) { $0.includeAmounts = $1 })
                    .disabled(!state.shareAgenda)
                    .padding(HubTheme.Space.cardPadding)
                    .accessibilityIdentifier("finance.jobSwitch.ledger.amounts")
            }
            footnote("Items are written to the Google Sheet as titled in Hub, and some titles contain amounts.")
            FinanceRowCard {
                Toggle("Share headline figures", isOn: toggle(state.shareSnapshot) { $0.setSnapshotSharing($1) })
                    .padding(HubTheme.Space.cardPadding)
                    .accessibilityIdentifier("finance.jobSwitch.ledger.snapshot")
            }
            footnote("Writes your balances and the lowest ahead, investments, tax, card bills, money held for others with their "
                     + "names, job search counts, house, move-in, mutation, loan and payoff month, and the sprint day, training "
                     + "and next checkpoint date to a Snapshot tab. They are sent again whenever Hub opens or comes to the "
                     + "front. Anyone, or any assistant, who can open the sheet can read them.")
            if let problem = model.snapshotProblem {
                HubCaution(text: "\(state.shareSnapshot ? "The figures were not written." : "The figures were not removed.") \(problem)")
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .accessibilityIdentifier("finance.jobSwitch.ledger.snapshot.problem")
            } else if state.shareSnapshot && model.scriptIsOld {
                HubCaution(text: LedgerSnapshot.olderScriptNotice)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .accessibilityIdentifier("finance.jobSwitch.ledger.snapshot.oldScript")
            } else if let written = model.snapshotWritten {
                footnote(written > 0 ? "\(written) figures in the Snapshot tab at the last sync." : "The Snapshot tab is empty.")
                    .accessibilityIdentifier("finance.jobSwitch.ledger.snapshot.state")
            }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
    }

    private func toggle(_ value: Bool, _ set: @escaping (inout LedgerState, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { value }, set: { on in
            store.startLedger()
            store.updateLedger { set(&$0, on) }
            model.scheduleSync()
        })
    }

    private func lastSynced(_ state: LedgerState) -> String {
        guard let text = state.lastSyncedAt, let date = ISO8601DateFormatter().date(from: text) else { return "Not synced yet" }
        return "Last synced \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}
