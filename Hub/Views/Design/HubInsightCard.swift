import SwiftUI

/// Something true today that is not a dated task ("₹20,500 more a month pays the loan off by Dec
/// 2035"): at most one to a page, below the to-dos. A dated task is a HubTodoRow instead.
struct HubInsightCard<Chart: View>: View {
    private let category: String
    private let sentence: String
    private let symbol: String
    private let area: HubTheme.Area
    private let actionTitle: String?
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap?
    private let onDismiss: (@MainActor () -> Void)?
    private let chart: Chart

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 64

    /// - Parameters:
    ///   - category: what it is about ("Home loan"), in the area's colour.
    ///   - sentence: one sentence with its number.
    ///   - actionTitle: the one bordered capsule; drawn only with `tap`.
    ///   - identifier: the card's; its button takes it with ".action".
    init(_ category: String, sentence: String, symbol: String, area: HubTheme.Area, actionTitle: String? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil,
         onDismiss: (@MainActor () -> Void)? = nil, @ViewBuilder chart: () -> Chart) {
        self.category = category
        self.sentence = sentence
        self.symbol = symbol
        self.area = area
        self.actionTitle = actionTitle
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
        self.onDismiss = onDismiss
        self.chart = chart()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(area.tint).accessibilityHidden(true)
                    Text(category).foregroundStyle(area.textTint)
                }
                .font(HubType.cardStatus.weight(.semibold))
                Text(sentence)
                    .font(HubType.highlight)
                    .foregroundStyle(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, onDismiss == nil ? 0 : HubTheme.Size.minimumTarget - HubTheme.Space.cardPadding)
            .accessibilityElement(children: .combine)
            if Chart.self != EmptyView.self {
                chart.frame(maxWidth: .infinity).frame(height: chartHeight)
            }
            if let actionTitle, let tap {
                tap.control { Text(actionTitle).font(HubType.sectionAction) }
                    .hubSecondary()
                    .hubHint(hint)
                    .hubIdentifier(identifier.map { $0 + ".action" })
            }
        }
        .hubCardSurface()
        .overlay(alignment: .topTrailing) {
            if let onDismiss {
                HubDismissButton(subject: category, onDismiss: onDismiss)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .hubContainerIdentifier(identifier)
    }
}

extension HubInsightCard where Chart == EmptyView {
    init(_ category: String, sentence: String, symbol: String, area: HubTheme.Area, actionTitle: String? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil,
         onDismiss: (@MainActor () -> Void)? = nil) {
        self.init(category, sentence: sentence, symbol: symbol, area: area, actionTitle: actionTitle, hint: hint,
                  identifier: identifier, tap: tap, onDismiss: onDismiss) { EmptyView() }
    }
}
