import SwiftUI
import HubCore

/// Rule status per product the owner holds; Refresh asks the hub to re-read each issuer's terms and
/// shows every proposal as a field-by-field diff that changes nothing until approved.
struct CardRulesView: View {
    @Environment(CardsStore.self) private var store
    @State private var refresh = CardRulesRefresh.shared
    @State private var error: String?
    private let tint = HubTheme.Area.finance.tint

    var body: some View {
        let ws = store.workspace
        let products = heldProducts(ws)
        let plan = CardRulesRefresh.termsInput(ws, catalog: store.catalog)
        let left = (products.count + 1) / 2
        HubColumnScreen {
            // Only a hub can read an issuer's terms again, so without one there is nothing here to press.
            if HubConnectionState.shared.isConnected || refresh.running || refresh.waitingJob != nil {
                HubCard(category: "Refresh", symbol: "arrow.clockwise", tint: tint) {
                    HubHeadline(text: refresh.running ? "Your hub is reading the issuers' terms" : "Check the rules against each issuer's published terms")
                    if refresh.running {
                        ProgressView(value: Double(refresh.progress?.done ?? 0), total: Double(max(1, refresh.progress?.total ?? 1)))
                            .tint(tint)
                        Button("Cancel", role: .cancel) { refresh.cancel() }
                    } else if refresh.waitingJob != nil {
                        // Not deleted behind the owner's back: a terms job reads each card in turn and may be close.
                        HStack {
                            Button("Keep waiting", systemImage: "hourglass") { refresh.keepWaiting(store: store) }
                                .hubPrimary()
                                .accessibilityIdentifier("cards.rules.keepWaiting")
                            Button("Stop the job", role: .destructive) { refresh.stopWaiting() }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("cards.rules.stopWaiting")
                        }
                    } else {
                        Button("Refresh rules", systemImage: "arrow.clockwise") { start() }
                            .hubPrimary()
                            .disabled(plan.input == nil)
                            .accessibilityIdentifier("cards.rules.refresh")
                    }
                    if !plan.skipped.isEmpty {
                        HubCaution(text: "No published source to check for: " + plan.skipped.map { name($0, ws) }.joined(separator: ", ") + ".")
                    }
                    if let message = refresh.error ?? error { HubCaution(text: message).accessibilityIdentifier("cards.rules.error") }
                    HubProvenance(parts: [ws.lastRulesRefresh.map { "Last refresh \(HubFormat.timestamp($0))" } ?? "Never refreshed on this \(HubDevice.phone)",
                                          "nothing changes until you approve"])
                }
            }
            let proposed = refresh.proposals.filter { $0.ruleSet != nil }
            if !proposed.isEmpty {
                HubLegacySectionHeader(title: "Proposed changes")
                ForEach(proposed, id: \.cardKey) { proposal in proposalCard(proposal, ws: ws) }
            }
            HubLegacySectionHeader(title: "Your cards' rules")
        } primary: {
            ForEach(products.prefix(left), id: \.self) { key in statusCard(key, ws: ws) }
        } secondary: {
            ForEach(products.dropFirst(left), id: \.self) { key in statusCard(key, ws: ws) }
        }
        .navigationTitle("Card rules")
        .accessibilityIdentifier("cards.rulesView")
    }

    private func heldProducts(_ ws: CardsWorkspace) -> [String] {
        var seen = Set<String>()
        return ws.profiles.filter { $0.active && !$0.isDebit }.map(\.productKey).filter { seen.insert($0).inserted }
    }

    private func name(_ productKey: String, _ ws: CardsWorkspace) -> String {
        ws.profiles.first { $0.productKey == productKey }?.nickname ?? productKey
    }

    private func start() {
        do { refresh.refresh(store: store, bridge: try HubBridgeSettings.makeClient()) } catch { self.error = error.localizedDescription }
    }

    // MARK: status

    private func statusCard(_ key: String, ws: CardsWorkspace) -> some View {
        let rules = ws.ruleSet(for: key, catalog: store.catalog)
        let override = ws.ruleOverrides.first { $0.productKey == key }
        let failed = refresh.proposals.first { $0.cardKey == key && $0.status == .failed }
        return HubCard(category: name(key, ws), tint: tint, trailing: rules.map { CardText.status($0.status) } ?? "No rules") {
            if let rules {
                Text(rules.product).font(.subheadline.weight(.medium))
                Text([rules.effectiveFrom.map { "Effective \(HubFormat.date($0))" } ?? "Effective date not known",
                      rules.verifiedOn.map { "checked \(HubFormat.date($0))" } ?? "never checked"].joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(rules.sources, id: \.url) { source in
                    if let url = URL(string: source.url), url.scheme == "https" {
                        Link(source.title ?? url.host() ?? source.url, destination: url).font(.caption)
                            .modifier(LeadingWhenWrapped())
                    }
                }
            }
            ForEach(Array(ws.quarantinedOverrides.filter { $0.productKey == key }.enumerated()), id: \.offset) { _, setAside in
                // Approving a newer version also clears it; Dismiss is for the owner who keeps the bundled rules.
                HStack(alignment: .top) {
                    HubCaution(text: setAsideWarning(setAside)).accessibilityIdentifier("cards.rules.setAside.\(key)")
                    Spacer()
                    Button("Dismiss") { attempt { try store.update { $0.droppingQuarantined(setAside) } } }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("cards.rules.dismissSetAside.\(key)")
                }
            }
            if let failed {
                HubCaution(text: "Couldn't verify, last checked \(rules?.verifiedOn.map(HubFormat.date) ?? "never")" +
                           (failed.checkedOn.map { " (tried \(HubFormat.date($0)))" } ?? "") + ".")
            }
            if let override {
                HStack {
                    Text((override.approvedOn.isEmpty ? "Your approved version (approval date not known)"
                          : "Your approved version since \(HubFormat.date(override.approvedOn))") +
                         (override.history.isEmpty ? "; undo returns to the bundled rules." : "; \(HubFormat.count(override.history.count, "earlier version")) kept."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Undo") { attempt { try refresh.undo(key, store: store) } }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("cards.rules.undo.\(key)")
                }
            } else {
                Text("Bundled rules").font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("cards.rules.bundled.\(key)")
            }
        }
    }

    private func setAsideWarning(_ setAside: CardRuleOverride) -> String {
        let version = setAside.approvedOn.isEmpty ? "(date not known)" : "approved \(HubFormat.date(setAside.approvedOn))"
        let problem = CardsValidation.ruleSetProblems(setAside.current).first ?? "it no longer validates"
        return "Your version \(version) failed a check and was set aside: \(problem)."
    }

    // MARK: proposals

    @ViewBuilder private func proposalCard(_ proposal: TermsCardResult, ws: CardsWorkspace) -> some View {
        if let proposed = proposal.ruleSet {
            let current = ws.ruleSet(for: proposal.cardKey, catalog: store.catalog)
            let changes = CardRuleDiff.changes(from: current, to: proposed)
            let problems = refresh.problems(proposal)
            HubCard(category: name(proposal.cardKey, ws), symbol: "doc.badge.gearshape", tint: tint,
                    trailing: changes.isEmpty ? "No changes" : HubFormat.count(changes.count, "change")) {
                Text(proposal.status == .verified ? "Verified against the sources below" : "Not fully verified: check the sources")
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("cards.rules.proposal.\(proposal.cardKey)")
                ForEach(changes) { change in changeRow(change) }
                ForEach(proposal.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                ForEach(proposal.sources, id: \.url) { source in
                    HStack(spacing: 6) {
                        Image(systemName: source.ok ? "checkmark.circle" : "xmark.circle").foregroundStyle(source.ok ? .green : .orange)
                        if let url = URL(string: source.url), url.scheme == "https" {
                            Link(source.title ?? url.host() ?? source.url, destination: url)
                                .modifier(LeadingWhenWrapped())
                        } else {
                            Text(source.url)
                        }
                    }
                    .font(.caption)
                }
                ForEach(problems, id: \.self) { HubCaution(text: $0) }
                HStack {
                    Button("Approve", systemImage: "checkmark") { attempt { try refresh.approve(proposal, store: store) } }
                        .hubPrimary()
                        .disabled(!problems.isEmpty)
                        .accessibilityIdentifier("cards.rules.approve.\(proposal.cardKey)")
                    Button("Reject", role: .destructive) { refresh.reject(proposal) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("cards.rules.reject.\(proposal.cardKey)")
                }
                HubProvenance(parts: ["Proposed by your hub", proposal.checkedOn.map { "read \(HubFormat.date($0))" } ?? ""])
            }
        }
    }

    private func changeRow(_ change: CardRuleChange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(change.label).font(.caption.weight(.semibold))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(change.old ?? "not stated").strikethrough(change.old != nil).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                Text(change.new ?? "removed").foregroundStyle(change.new == nil ? .orange : .primary)
            }
            .font(.caption)
            if let source = change.sourceUrl, let url = URL(string: source), url.scheme == "https" {
                Link("Source", destination: url).font(.caption2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cards.rules.change")
    }

    private func attempt(_ action: () throws -> Void) {
        do { error = nil; try action() } catch { self.error = error.localizedDescription }
    }
}

/// A link's label is a button's, so a wrapped one is centred; on iPad's two columns that read as
/// stray lines (28 Dec 2026). The iPhone is drawn as it was.
private struct LeadingWhenWrapped: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.multilineTextAlignment(.leading)
        } else {
            content
        }
    }
}
