import SwiftUI
import HubCore

// Rows shared by the cards screens and the import review.

/// One transaction: description, date, category and kind, the amount, and a provisional mark for
/// rows entered by hand.
struct TransactionRow: View {
    let transaction: CardTransaction

    var body: some View {
        let t = transaction
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.description.isEmpty ? "No description" : t.description).font(.subheadline).lineLimit(2)
                Text([HubFormat.shortDate(t.date), CardText.category(t.category), t.paidVia.map { "via " + CardText.paidVia($0) },
                      CardText.words(t.kind.rawValue)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if t.isProvisional { HubPill(text: "Provisional", tone: .caution) }
                    if t.ownerEdited { HubPill(text: "Edited") }
                }
            }
            Spacer(minLength: 8)
            Text((t.direction == .credit ? "+" : "") + HubFormat.exactRupees(t.amountINR))
                .font(.subheadline.monospacedDigit()).foregroundStyle(t.direction == .credit ? .green : .primary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// How a bill or order was paid: "Route not stated" or "via Airtel Thanks". Its label is "Paid via"
/// (a form row's title, a context menu's submenu title); the import review hides it.
struct RoutePicker: View {
    @Binding var selection: CardPaidVia?

    var body: some View {
        Picker("Paid via", selection: $selection) {
            Text(CardText.route(nil)).tag(CardPaidVia?.none)
            ForEach(CardText.choosablePaidVia, id: \.self) { Text(CardText.route($0)).tag(Optional($0)) }
            // A route from a newer hub stays selectable as itself rather than showing as no selection.
            if selection == .unknown { Text(CardText.route(.unknown)).tag(Optional(CardPaidVia.unknown)) }
        }
    }
}

/// A milestone as a progress track: spend in the window against the next threshold.
struct MilestoneProgressRow: View {
    let progress: CardMilestoneProgress
    let tint: Color
    var onToggleChasing: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(CardText.rupeeSign(progress.label)).font(.subheadline.weight(.medium))
                if progress.chasing { HubPill(text: "Chasing", tone: .tint(tint)) }
                Spacer()
                if let onToggleChasing {
                    Button(progress.chasing ? "Stop chasing" : "Chase", action: onToggleChasing)
                        .font(.footnote).buttonStyle(.borderless)
                        .accessibilityIdentifier("cards.chase.\(progress.milestoneId)")
                }
            }
            if let spend = progress.eligibleSpendINR, let next = progress.nextThresholdINR, next > 0 {
                HubTrack(value: spend / next, tint: progress.maxed ? .green : tint)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // Combined into one element when read-only; with a Chase button the button stays reachable.
        .accessibilityElement(children: onToggleChasing == nil ? .combine : .contain)
    }

    private var detail: String {
        guard let spend = progress.eligibleSpendINR else { return "Window not known (\(CardText.period(progress.period)))" }
        var parts = ["\(HubFormat.fullRupees(spend)) of \(HubFormat.fullRupees(progress.nextThresholdINR ?? progress.thresholdINR))"]
        if progress.maxed { parts.append("reached") } else if let gap = progress.gapINR { parts.append("\(HubFormat.fullRupees(gap)) to go") }
        if let days = progress.daysLeft { parts.append(days == 0 ? "last day" : "\(HubFormat.count(days, "day")) left") }
        if progress.provisionalIncluded { parts.append("includes provisional rows") }
        return parts.joined(separator: " · ")
    }
}
