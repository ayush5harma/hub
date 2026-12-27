import SwiftUI

/// How a verdict reads: plain, overdue (red is for this and nothing else), or wrong but not late
/// (orange). The last two carry a symbol, so colour is not the only signal.
enum HubVerdictTone: Sendable, Hashable {
    case normal, overdue, caution

    var symbol: String? {
        switch self {
        case .normal: nil
        case .overdue: "exclamationmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .normal: .primary
        case .overdue: HubTheme.overdueText
        case .caution: HubTheme.cautionText
        }
    }
}

/// One sentence in a tone.
struct HubVerdictLine: View {
    let text: String
    var tone: HubVerdictTone = .normal

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol = tone.symbol {
                Image(systemName: symbol).accessibilityHidden(true)
            }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(tone == .overdue ? .body.weight(.semibold) : .body)
        .foregroundStyle(tone.color)
    }
}

/// The one headline of a page, first on it: a noun, how fresh it is, one large figure, one sentence,
/// then an optional chart and up to three rows.
///
/// With no value it shows the noun and one button to add it, never a large "Not set". While
/// `isLoading` it says so and offers nothing, because "not set" is not yet known to be true.
struct HubHeroCard<Chart: View, Rows: View>: View {
    private let noun: String
    private let value: HubMetricValue
    private let freshness: String?
    private let verdict: String?
    private let tone: HubVerdictTone
    private let isLoading: Bool
    private let addTitle: String?
    private let add: HubTap?
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap?
    private let chart: Chart
    private let rows: Rows

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 72
    private var chartKeepsOwnHeight = false
    private var addIdentifier: String?

    /// - Parameters:
    ///   - value: the figure; `value: nil` inside it means unknown.
    ///   - addTitle: the button shown when the value is unknown ("Add your bank balance").
    ///   - identifier: the headline block's; the add button takes it with ".add".
    ///   - tap: what the headline block opens, when it opens anything.
    ///   - rows: HubListRow or HubValueRow; only the first three are drawn.
    init(_ noun: String, value: HubMetricValue, freshness: String? = nil, verdict: String? = nil,
         tone: HubVerdictTone = .normal, isLoading: Bool = false, addTitle: String? = nil, add: HubTap? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil,
         @ViewBuilder chart: () -> Chart, @ViewBuilder rows: () -> Rows) {
        self.noun = noun
        self.value = value
        self.freshness = freshness
        self.verdict = verdict
        self.tone = tone
        self.isLoading = isLoading
        self.addTitle = addTitle
        self.add = add
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
        self.chart = chart()
        self.rows = rows()
    }

    /// For a chart that is not a plot, such as a step track: it takes the height it asks for.
    func chartAtOwnHeight() -> Self {
        var card = self
        card.chartKeepsOwnHeight = true
        return card
    }

    /// The add button's identifier, where it takes over one that already exists.
    func addButtonIdentifier(_ identifier: String) -> Self {
        var card = self
        card.addIdentifier = identifier
        return card
    }

    private var unset: Bool { !value.isKnown && !isLoading }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline
            if unset, let addTitle, let add {
                add.control { Text(addTitle).frame(maxWidth: .infinity) }
                    .hubPrimary()
                    .hubIdentifier(addIdentifier ?? identifier.map { $0 + ".add" })
                    .padding([.horizontal, .bottom], HubTheme.Space.cardPadding)
            }
            if Chart.self != EmptyView.self, value.isKnown, !isLoading {
                chart
                    .frame(maxWidth: .infinity)
                    .frame(height: chartKeepsOwnHeight ? nil : chartHeight)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .padding(.bottom, HubTheme.Space.cardPadding)
            }
            if Rows.self != EmptyView.self {
                // No hairline over rows that turned out to be none.
                Group(subviews: rows) { drawn in
                    if !drawn.isEmpty {
                        Divider()
                        HubDividedRows(limit: 3) { drawn }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
        .clipShape(HubTheme.cardShape)
    }

    @ViewBuilder private var headline: some View {
        if let tap {
            tap.control { words }
                .buttonStyle(HubCardPressStyle())
                .accessibilityLabel(Text(spoken))
                .hubHint(hint)
                .hubIdentifier(identifier)
        } else {
            words
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(spoken))
                .hubIdentifier(identifier)
        }
    }

    private var spoken: String {
        let figure: String? = isLoading ? "Loading" : (value.isKnown ? value.spokenValue : "Not set")
        return [noun, figure, verdict, freshness].compactMap { $0 }.joined(separator: ", ")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            HubHeaderLayout(hasAccessory: tap != nil) {
                Text(noun)
                    .font(unset ? Font.title3.weight(.semibold) : HubType.supporting.weight(.semibold))
                    .foregroundStyle(unset ? Color.primary : HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let freshness, !freshness.isEmpty {
                    Text(freshness)
                        .font(HubType.cardStatus)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Color.clear.frame(width: 0, height: 0)
                }
                if tap != nil {
                    Image(systemName: "chevron.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading").font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
                .frame(minHeight: HubTheme.Size.minimumTarget)
            } else if value.isKnown {
                HubMetricValueView(value: HubMetricValue(value: value.value, unit: value.unit), reduceMotion: reduceMotion)
            }
            if let verdict, !verdict.isEmpty {
                HubVerdictLine(text: verdict, tone: tone)
            }
        }
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .padding(HubTheme.Space.cardPadding)
        .contentShape(Rectangle())
    }
}

extension HubHeroCard where Chart == EmptyView {
    init(_ noun: String, value: HubMetricValue, freshness: String? = nil, verdict: String? = nil,
         tone: HubVerdictTone = .normal, isLoading: Bool = false, addTitle: String? = nil, add: HubTap? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil, @ViewBuilder rows: () -> Rows) {
        self.init(noun, value: value, freshness: freshness, verdict: verdict, tone: tone, isLoading: isLoading,
                  addTitle: addTitle, add: add, hint: hint, identifier: identifier, tap: tap,
                  chart: { EmptyView() }, rows: rows)
    }
}

extension HubHeroCard where Rows == EmptyView {
    init(_ noun: String, value: HubMetricValue, freshness: String? = nil, verdict: String? = nil,
         tone: HubVerdictTone = .normal, isLoading: Bool = false, addTitle: String? = nil, add: HubTap? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil, @ViewBuilder chart: () -> Chart) {
        self.init(noun, value: value, freshness: freshness, verdict: verdict, tone: tone, isLoading: isLoading,
                  addTitle: addTitle, add: add, hint: hint, identifier: identifier, tap: tap,
                  chart: chart, rows: { EmptyView() })
    }
}

extension HubHeroCard where Chart == EmptyView, Rows == EmptyView {
    init(_ noun: String, value: HubMetricValue, freshness: String? = nil, verdict: String? = nil,
         tone: HubVerdictTone = .normal, isLoading: Bool = false, addTitle: String? = nil, add: HubTap? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap? = nil) {
        self.init(noun, value: value, freshness: freshness, verdict: verdict, tone: tone, isLoading: isLoading,
                  addTitle: addTitle, add: add, hint: hint, identifier: identifier, tap: tap,
                  chart: { EmptyView() }, rows: { EmptyView() })
    }
}
