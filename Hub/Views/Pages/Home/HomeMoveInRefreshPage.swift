import SwiftUI
import UIKit
import HubCore

/// Refresh prices: with a hub connection, one `shopping-refresh` job and a review approved change
/// by change; without one, the prompt to copy into an assistant by hand.
struct HomeMoveInRefreshPage: View {
    @Environment(PlanStore.self) private var store
    @State private var refresh = MoveInRefreshModel.shared
    @State private var research = MoveInResearchModel.shared
    @State private var startError: String?
    @State private var copied = false

    var body: some View {
        let plan = store.data.moveIn
        ScrollView {
            HubPageColumn {
                if let plan {
                    statusCard(plan)
                        .padding(.top, HubTheme.Space.inner)
                    let omitted = MoveInRefresh.omittedCategories(for: plan)
                    if !omitted.isEmpty {
                        HomeCautionCard(title: "Some categories wait for the next refresh",
                                        message: "One refresh checks at most \(MoveInRefresh.maxCategories) categories. Left out: \(omitted.joined(separator: ", ")).")
                    }
                    if let review = refresh.review { reviewSections(review) }
                    promptSection(plan)
                } else {
                    HomeEmptyRow(text: "No move-in shopping list to refresh.")
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Refresh prices")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("home.moveIn.refreshPage")
    }

    // MARK: Status

    @ViewBuilder private func statusCard(_ plan: MoveInPlan) -> some View {
        let tint = HubTheme.Area.home.tint
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            if HubBridgeSettings.isConfigured {
                HubCardHeader(title: refresh.running ? "Your hub is checking prices" : "Ask your hub",
                              area: .home, symbol: "arrow.triangle.2.circlepath", showsChevron: false)
                Text("Your hub checks sellers' pages for each category still to buy. Nothing changes until you approve it.")
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if refresh.running {
                    ProgressView(value: Double(refresh.progress?.done ?? 0), total: Double(max(1, refresh.progress?.total ?? 1)))
                        .tint(tint)
                        .accessibilityLabel("Checking prices")
                    Button("Cancel", role: .cancel) { refresh.cancel() }
                        .accessibilityIdentifier("home.moveIn.refresh.cancel")
                } else if refresh.waitingJob != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack { waitingButtons }
                        VStack(alignment: .leading) { waitingButtons }
                    }
                } else {
                    Button {
                        start()
                    } label: {
                        Label("Refresh Prices", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .disabled(research.isResearching)
                    .accessibilityIdentifier("home.moveIn.refresh.start")
                    if research.isResearching {
                        // One shopping job at a time: a review made now could add options to the item
                        // whose research is about to land.
                        Text("Hub is researching an item you added. Refresh Prices is available once it finishes.")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("home.moveIn.refresh.waitForResearch")
                    }
                }
                if let message = refresh.error ?? startError {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(HubType.supporting)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.moveIn.refresh.error")
                }
            } else {
                HubCardHeader(title: "Hub not connected", area: .home, symbol: "antenna.radiowaves.left.and.right.slash",
                              showsChevron: false)
                Text("Refresh works once the hub is connected in Settings > Hub connection. Until then, copy the prompt below and ask an assistant yourself.")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.moveIn.notConfigured")
            }
        }
        .hubCardSurface()
    }

    @ViewBuilder private var waitingButtons: some View {
        Button("Keep Waiting", systemImage: "hourglass") { refresh.keepWaiting(store: store) }
            .buttonStyle(.borderedProminent)
            .tint(HubTheme.Area.home.tint)
            .accessibilityIdentifier("home.moveIn.refresh.keepWaiting")
        Button("Stop the Job", role: .destructive) { refresh.stopWaiting() }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("home.moveIn.refresh.stopWaiting")
    }

    private func start() {
        startError = nil
        guard !research.isResearching else { return }
        do { refresh.refresh(store: store, bridge: try HubBridgeSettings.makeClient()) } catch { startError = error.localizedDescription }
    }

    // MARK: Review

    @ViewBuilder private func reviewSections(_ review: MoveInRefreshReview) -> some View {
        HubPageSection("Proposed changes") {
            HubRowGroup {
                if review.changes.isEmpty { HomeEmptyRow(text: "The hub found nothing new for your list.") }
                ForEach(review.changes) { change in changeRow(change) }
            }
            Text("Checked \(HubFormat.date(review.checkedOn)). Only the changes you turn on are saved.")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { reviewButtons }
                VStack(alignment: .leading, spacing: 8) { reviewButtons }
            }
        }
        if !review.recommendations.isEmpty {
            HubPageSection("Hub's recommendations") {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    ForEach(review.recommendations) { recommendation in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recommendation.category).font(HubType.cardTitle)
                            Text(recommendation.text).font(.body)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                }
                .hubCardSurface()
                .accessibilityIdentifier("home.moveIn.recommendations")
            }
        }
        if !review.notes.isEmpty || !review.unmatchedCategories.isEmpty {
            HubPageSection("Hub's notes") {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    ForEach(review.notes, id: \.self) { Text($0).font(.body) }
                    if !review.unmatchedCategories.isEmpty {
                        Text("Not matched to an item still to buy: \(review.unmatchedCategories.joined(separator: ", ")).")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
            }
        }
    }

    @ViewBuilder private var reviewButtons: some View {
        Button {
            refresh.apply(store: store)
        } label: {
            Text(refresh.approved.isEmpty ? "Apply Approved" : "Apply \(HubFormat.count(refresh.approved.count, "Change"))")
                .frame(minHeight: HubTheme.Size.minimumTarget)
        }
        .buttonStyle(.borderedProminent)
        .tint(HubTheme.Area.home.tint)
        .disabled(refresh.approved.isEmpty)
        .accessibilityIdentifier("home.moveIn.refresh.apply")
        Button("Discard", role: .destructive) { refresh.discardReview() }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("home.moveIn.refresh.discard")
    }

    private func changeRow(_ change: MoveInChange) -> some View {
        let text = Self.describe(change)
        return Toggle(isOn: Binding(get: { refresh.approved.contains(change.id) }, set: { _ in refresh.toggle(change.id) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title).font(.body)
                Text(text.detail)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(HubTheme.Area.home.tint)
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 12)
        .frame(minHeight: HubTheme.Size.minimumTarget)
        .accessibilityHint("Turn on to approve this change")
        .accessibilityIdentifier("home.moveIn.change.\(change.id)")
    }

    static func describe(_ change: MoveInChange) -> (title: String, detail: String) {
        let place = "\(change.itemTitle) · \(change.category)"
        switch change.kind {
        case .price(_, let name, let old, let new, let verified):
            return ("New price for \(name)",
                    "\(old.map(HubFormat.fullRupees) ?? "Not set") to \(HubFormat.fullRupees(new)) · \(verified ? "verified" : "not verified") · \(place)")
        case .saleNote(_, let name, let old, let new):
            return ("Sale note for \(name)", (old.map { "Was: \($0). " } ?? "") + "Now: \(new) · \(place)")
        case .newOption(let option):
            let parts = [MoveInText.price(option.priceINR), option.seller, option.saleNote, option.verified ? "verified" : "not verified", place]
            return ("New option: \(option.name)", parts.compactMap { $0 }.joined(separator: " · "))
        }
    }

    // MARK: Prompt

    private func promptSection(_ plan: MoveInPlan) -> some View {
        let text = Self.promptText(plan)
        return HubPageSection("Prompt") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                Text(text)
                    .font(.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home.moveIn.prompt")
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Prompt", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                }
                .buttonStyle(.bordered)
                .tint(HubTheme.Area.home.tint)
                .accessibilityIdentifier("home.moveIn.copyPrompt")
            }
            .hubCardSurface()
        }
    }

    /// The plan's prompt with the same city, month and categories the hub job would carry.
    static func promptText(_ plan: MoveInPlan) -> String {
        let input = MoveInRefresh.input(for: plan)
        var lines = [input.prompt.isEmpty ? "Find current prices for each category below." : input.prompt, ""]
        if !input.city.isEmpty { lines.append("City: \(input.city)") }
        if !input.month.isEmpty { lines.append("Month: \(HubFormat.monthYear(input.month))") }
        lines.append("Currency: \(input.currency)")
        lines.append("")
        lines += input.categories.map { "- \($0.category): \($0.constraints)" }
        return lines.joined(separator: "\n")
    }
}
