import SwiftUI
import HubCore

/// Which card for each kind of spend right now: the best two with the advisor's reason, and the
/// cards it could not rank because a point value, rate or fee is not known.
struct CardAdvisorView: View {
    @Environment(CardsStore.self) private var store
    private let tint = HubTheme.Area.finance.tint

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let advice = CardAdvisor.adviseAll(workspace: store.workspace, catalog: store.catalog, today: today)
        let left = (advice.count + 1) / 2
        HubColumnScreen {
            HubCard(category: "Right now", symbol: "questionmark.circle", tint: tint) {
                HubHeadline(text: "The card that earns most on ₹100 today, after caps already used this cycle")
                // Partner-wallet and Amazon Pay balance credits count: Axis's Zomato/Blinkit value back
                // stacks on top of base 1%, and leaving it out would understate the card.
                HubProvenance("Your rules and rows as of \(HubFormat.date(today))", "wallet and Amazon Pay credits count",
                              "chased milestones count pro rata", "fees subtracted")
            }
        } primary: {
            ForEach(advice.prefix(left)) { item in adviceCard(item) }
        } secondary: {
            ForEach(advice.dropFirst(left)) { item in adviceCard(item) }
        }
        .navigationTitle("Which card")
        .accessibilityIdentifier("cards.advisorView")
    }

    private func adviceCard(_ advice: CardAdvice) -> some View {
        HubCard(category: CardText.spendType(advice.spendType), tint: tint) {
            if advice.best.isEmpty {
                Text(advice.unranked.isEmpty ? "No card can take this spend." : "No card can be ranked for this spend.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(advice.best.enumerated()), id: \.element.id) { index, option in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(index == 0 ? "1" : "2").font(.caption.weight(.bold)).foregroundStyle(index == 0 ? tint : .secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.nickname + (option.route.map { " via " + CardText.paidVia($0) } ?? "")).font(.subheadline.weight(.medium))
                        Text(CardText.rupeeSign(option.reason)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Text(option.valuePer100INR.map { HubFormat.fullRupees($0) } ?? "Not known")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(index == 0 ? .primary : .secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cards.advice.\(advice.spendType.rawValue).\(index)")
            }
            if !advice.unranked.isEmpty {
                HubCaution(text: "Not ranked: " + advice.unranked.map { "\($0.nickname) (\(CardText.rupeeSign($0.reason)))" }.joined(separator: "; "))
            }
        }
    }
}
