import SwiftUI
import HubCore

/// "Refresh from INDmoney": sign in, read the holdings once, remove the access, then hand the figures on.
/// Nothing is saved here; `onRows` receives the digest for the app's update preview when the owner asks.
struct IndmoneyRefreshSheet: View {
    private let onRows: (String) -> Void
    @State private var model = IndmoneyRefreshModel()
    @Environment(\.dismiss) private var dismiss

    init(onRows: @escaping (String) -> Void) {
        self.onRows = onRows
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                HubPageColumn {
                    switch model.state {
                    case .ready: intro
                    case .working: working
                    case .finished: result
                    }
                }
                .padding(.top, HubTheme.Space.inner)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Refresh from INDmoney")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.isWorking ? "Stop" : "Close", action: close)
                        .hubMinimumTarget(perform: close)
                        .disabled(model.isStopping)
                        .accessibilityIdentifier("indmoney.close")
                }
            }
        }
        // A swipe would hide whether the access was removed. Nothing is stopped on disappear: the system's
        // sign-in page covers this sheet, and a run that outlives it still removes its access.
        .interactiveDismissDisabled(model.isWorking)
        .tint(HubTheme.Area.finance.tint)
    }

    private func close() {
        if model.isWorking { model.stop() } else { dismiss() }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            Text("Sign in to INDmoney. Hub reads your holdings once, then removes its own access.")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hubCardSurface()
            primary("Continue", identifier: "indmoney.continue") { model.start() }
        }
    }

    private var working: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(model.progressLine)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("indmoney.progress")
    }

    @ViewBuilder private var result: some View {
        if let failure = model.failureLine {
            Text(failure)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
                .accessibilityIdentifier("indmoney.error")
        }
        if let line = model.accessLine {
            // Red is kept for what is overdue, so a leftover access is marked by its symbol.
            Label(line, systemImage: model.accessNeedsOwner ? "exclamationmark.triangle" : "lock")
                .font(model.accessNeedsOwner ? .headline : .body)
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
                .accessibilityIdentifier("indmoney.access")
        }
        if let digest = model.digest {
            primary("Use these figures", identifier: "indmoney.use") {
                onRows(digest)
                dismiss()
            }
        } else if model.failureLine != nil {
            primary("Try again", identifier: "indmoney.retry") { model.start() }
        }
        if let holdings = model.holdings {
            if model.totals.isEmpty {
                Text("INDmoney reported no holdings.")
                    .font(.body)
                    .hubCardSurface()
                    .accessibilityIdentifier("indmoney.empty")
            } else {
                HubPageSection("In INDmoney on \(HubFormat.date(model.readOn))") {
                    FinanceRowCard {
                        ForEach(model.totals) { held in
                            FinanceInfoRow(title: held.assetType.title, subtitle: Self.note(held),
                                           trailing: held.totalINR.map { HubFormat.fullRupees($0) } ?? "Not known")
                                .accessibilityIdentifier("indmoney.total.\(held.assetType.rawValue)")
                        }
                    }
                }
            }
            if !holdings.rows.isEmpty {
                HubPageSection("Holdings") {
                    FinanceRowCard {
                        ForEach(holdings.rows) { row in
                            FinanceInfoRow(title: row.name, subtitle: row.assetType.title,
                                           trailing: HubFormat.fullRupees(row.valueINR))
                                .accessibilityIdentifier("indmoney.row.\(row.id)")
                        }
                    }
                }
            }
        }
    }

    private static func note(_ held: IndmoneyClass) -> String? {
        if !held.readable { return "Could not be read" }
        if held.unreadRows == 0 { return nil }
        return "\(held.unreadRows) holding\(held.unreadRows == 1 ? "" : "s") could not be read"
    }

    private func primary(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(HubType.sectionAction)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .hubPrimary()
        .accessibilityIdentifier(identifier)
    }
}
