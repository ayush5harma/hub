import SwiftUI

/// One figure on a card: an optional caption ("Lowest", "Next due"), the value and its unit, and
/// the exact form VoiceOver reads. A nil value is unknown and shows "Not set": an unknown is
/// never displayed or spoken as zero.
struct HubMetricValue: Hashable, Sendable {
    static let notSet = "Not set"

    var caption: String?
    var value: String?
    var unit: String?
    /// The exact form for VoiceOver, such as full rupees; defaults to value and unit.
    var spoken: String?

    init(caption: String? = nil, value: String?, unit: String? = nil, spoken: String? = nil) {
        self.caption = caption
        self.value = value
        self.unit = unit
        self.spoken = spoken
    }

    var isKnown: Bool { value != nil }

    var spokenValue: String {
        guard let value else { return Self.notSet }
        return spoken ?? [value, unit].compactMap { $0 }.joined(separator: " ")
    }

    /// An amount in rupees: "₹1.04" with unit "L" on screen, the exact rupees spoken.
    static func rupees(_ amount: Double?, caption: String? = nil) -> HubMetricValue {
        guard let amount, amount.isFinite else { return HubMetricValue(caption: caption, value: nil) }
        let compact = HubFormat.compactRupees(amount)
        let spoken = HubFormat.fullRupees(amount)
        for unit in ["Cr", "L"] where compact.hasSuffix(" " + unit) {
            return HubMetricValue(caption: caption, value: String(compact.dropLast(unit.count + 1)), unit: unit, spoken: spoken)
        }
        return HubMetricValue(caption: caption, value: compact, spoken: spoken)
    }
}

/// What a metric card shows under its header.
enum HubMetricBody: Hashable, Sendable {
    /// One caption, value and unit.
    case value(HubMetricValue)
    /// Up to three labelled values, split by rules ("Paid · Planned · Left").
    case values([HubMetricValue])
    /// A sentence instead of a number ("Discuss the agreement draft").
    case sentence(String)
    /// Nothing entered yet, with an optional sentence on what would fill it.
    case notSet(String?)
    /// Still being read, so nothing is said about whether it is set.
    case loading

    var spoken: String {
        switch self {
        case .value(let value): Self.spoken(value)
        case .values(let values): values.map(Self.spoken).joined(separator: ", ")
        case .sentence(let text): text
        case .notSet(let reason): [HubMetricValue.notSet, reason].compactMap { $0 }.joined(separator: ", ")
        case .loading: "Loading"
        }
    }

    private static func spoken(_ value: HubMetricValue) -> String {
        [value.caption, value.spokenValue].compactMap { $0 }.joined(separator: " ")
    }
}

/// The summary tile (trimmed by the refresh): a header with the area symbol, the title in
/// the area's text tint, a status that carries provenance ("As of 1 Nov", "Scenario", "Estimated")
/// and a chevron; then one figure at the tile size, one supporting line (`detail`), and an optional
/// mini chart trailing. The one large figure of a page belongs to HubHeroCard. The whole card is one button whose
/// VoiceOver label reads title, caption, full value and status.
///
/// At accessibility text sizes the status drops under the title, the chart under the value and
/// multiple values stack, so nothing truncates.
struct HubMetricCard<Chart: View>: View {
    private let title: String
    private let area: HubTheme.Area
    /// The category's hue for the symbol and title, when the card stands for one (a pin); the
    /// mini chart keeps the area tint.
    private let hue: HubTheme.Hue?
    private let symbol: String
    private let status: String?
    private let metric: HubMetricBody
    private let detail: String?
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap
    private let chart: Chart

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var chartWidth = HubTheme.Size.miniChartWidth
    @ScaledMetric(relativeTo: .body) private var chartHeight = HubTheme.Size.miniChartHeight

    init(_ title: String, area: HubTheme.Area, hue: HubTheme.Hue? = nil, symbol: String? = nil, status: String? = nil,
         metric: HubMetricBody, detail: String? = nil, hint: String? = nil, identifier: String? = nil, tap: HubTap,
         @ViewBuilder chart: () -> Chart) {
        self.title = title
        self.area = area
        self.hue = hue
        self.symbol = symbol ?? area.filledSymbol
        self.status = status
        self.metric = metric
        self.detail = detail
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
        self.chart = chart()
    }

    var body: some View {
        tap.control {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: title, area: area, hue: hue, symbol: symbol, status: status)
                figure
            }
            .hubCardSurface()
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(Text(spokenLabel))
        .hubHint(hint)
        .hubIdentifier(identifier)
    }

    private var spokenLabel: String {
        [title, metric.spoken, detail, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var stacked: Bool { dynamicTypeSize.isAccessibilitySize }

    private var figure: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: HubTheme.Space.inner))
                             : AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                metricView
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            if Chart.self != EmptyView.self {
                chart
                    .frame(width: chartWidth, height: chartHeight)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var metricView: some View {
        switch metric {
        case .value(let value):
            HubMetricValueView(value: value, prominent: false, reduceMotion: reduceMotion, unsetFont: HubType.compactValue)
        case .values(let values):
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: HubTheme.Space.inner))
                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                ForEach(Array(values.prefix(3).enumerated()), id: \.offset) { index, value in
                    if index > 0 { Divider().frame(maxHeight: stacked ? nil : 44) }
                    HubMetricValueView(value: value, prominent: false, reduceMotion: reduceMotion)
                }
            }
        case .sentence(let text):
            Text(text)
                .font(HubType.highlight)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        case .notSet(let reason):
            VStack(alignment: .leading, spacing: 2) {
                Text(HubMetricValue.notSet)
                    .font(HubType.compactValue)
                    .foregroundStyle(.primary)
                if let reason {
                    Text(reason)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Reading").font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
            }
        }
    }
}

extension HubMetricCard where Chart == EmptyView {
    init(_ title: String, area: HubTheme.Area, hue: HubTheme.Hue? = nil, symbol: String? = nil, status: String? = nil,
         metric: HubMetricBody, detail: String? = nil, hint: String? = nil, identifier: String? = nil, tap: HubTap) {
        self.init(title, area: area, hue: hue, symbol: symbol, status: status, metric: metric, detail: detail,
                  hint: hint, identifier: identifier, tap: tap) { EmptyView() }
    }
}

/// The header row every card shares: symbol and title in the area hue, then status and chevron.
/// On a category page of the same area, or given a hue, they take the category's hue instead
/// (the title in its text shade). Title and status share a line only when both fit whole;
/// otherwise the status wraps beneath and the chevron stays on the title's line.
struct HubCardHeader: View {
    let title: String
    let area: HubTheme.Area
    var hue: HubTheme.Hue? = nil
    let symbol: String
    var status: String? = nil
    var showsChevron = true

    @Environment(\.hubCategory) private var pageCategory

    var body: some View {
        let hue = area.hue(given: hue, page: pageCategory)
        HubHeaderLayout(hasAccessory: true, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(area.glyph(hue))
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(area.text(hue))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(HubType.cardTitle)
            if let status, !status.isEmpty {
                Text(status)
                    .font(HubType.cardStatus)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            } else {
                Color.clear.frame(width: 0, height: 0)
            }
        }
    }
}

/// Caption, value and unit, or "Not set" for an unknown.
struct HubMetricValueView: View {
    let value: HubMetricValue
    var prominent = true
    var reduceMotion = false
    /// "Not set" where the view stands for a whole figure rather than one column of three.
    var unsetFont: Font? = nil

    /// Lakh and crore are part of the number: "6.5 L" against "6.5 Cr" is a factor of a hundred, so
    /// they are not greyed like a unit such as "days" or "kg".
    static func isScale(_ unit: String) -> Bool { unit == "L" || unit == "Cr" }

    private var unitText: Text {
        guard let unit = value.unit else { return Text(verbatim: "") }
        let scale = Self.isScale(unit)
        return Text(" " + unit)
            .font(scale || prominent ? HubType.unit : HubType.compactUnit)
            .foregroundStyle(scale ? Color.primary : HubTheme.secondaryText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let caption = value.caption {
                Text(caption)
                    .font(HubType.valueCaption)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let number = value.value {
                // One line, shrunk to fit: at large text an amount broke inside its digits and the last
                // one read as a figure of its own. One Text so the unit shrinks with its number.
                Text("\(Text(number).font(prominent ? HubType.value : HubType.compactValue))\(unitText)")
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(HubMetricValue.notSet)
                    .font(unsetFont ?? (prominent ? HubType.compactValue : HubType.compactUnit))
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
    }
}
