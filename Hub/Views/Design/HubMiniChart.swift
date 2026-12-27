import SwiftUI
import Charts

/// One dated reading of a trend; a nil value is unknown and leaves a gap.
struct HubTrendPoint: Hashable, Sendable {
    /// "yyyy-MM-dd".
    let date: String
    let value: Double?
}

/// What a trend chart draws: the readings from the first up to the lowest, which is the answer it
/// exists to show. One reading has no trend, and drawing one would invent data, so it needs two.
struct HubTrend: Hashable, Sendable {
    struct Reading: Hashable, Sendable {
        let day: String
        let date: Date
        let value: Double
        /// Consecutive known values share a run; a gap starts a new line segment.
        let run: Int
    }

    let readings: [Reading]
    let low: Reading
    let floor: Double?
    let firstCaption: String
    /// The low's date, always with its year.
    let lastCaption: String

    init?(_ points: [HubTrendPoint], floor: Double?, today: String) {
        var run = 0
        var known: [Reading] = []
        for point in points.sorted(by: { $0.date < $1.date }) {
            guard let value = point.value, value.isFinite, let date = HubFormat.parse(point.date) else { run += 1; continue }
            known.append(Reading(day: point.date, date: date, value: value, run: run))
        }
        guard let low = known.min(by: { $0.value < $1.value }), let end = known.firstIndex(of: low), end > 0 else { return nil }
        readings = Array(known[...end])
        self.low = low
        self.floor = floor.flatMap { $0.isFinite ? $0 : nil }
        firstCaption = readings[0].day == today ? "Today" : HubFormat.shortDate(readings[0].day, today: today)
        lastCaption = HubFormat.date(low.day)
    }

    /// Room for the floor as well as the readings.
    var domain: ClosedRange<Double> {
        let values = readings.map(\.value) + [floor].compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.12, 1)
        return (low - pad)...(high + pad)
    }
}

/// The small chart trailing a metric card: bars, dots or a line, history in grey and
/// the latest mark in the area's tint, no axes. A nil value is unknown and draws nothing (a gap,
/// never a zero bar). Hidden from VoiceOver: the card's own label carries the figure, and the
/// detail page's HubChart carries the series.
///
/// `track` is the eight-step purchase track: finished steps filled grey, the current one in tint
/// and taller, the rest outlined, so position reads by shape as well as colour.
struct HubMiniChart: View {
    enum Style: Sendable { case bars, dots, line }

    private enum Content {
        case series([Double?], Style)
        case track(steps: Int, completed: Set<Int>, current: Int?)
        case trend(HubTrend?, captions: Bool)
        case progress(Double)
    }

    private let content: Content
    private let area: HubTheme.Area

    init(_ values: [Double?], style: Style = .bars, area: HubTheme.Area) {
        content = .series(values, style)
        self.area = area
    }

    private init(track steps: Int, completed: Set<Int>, current: Int?, area: HubTheme.Area) {
        content = .track(steps: steps, completed: completed, current: current)
        self.area = area
    }

    static func track(steps: Int, completed: Set<Int>, current: Int?, area: HubTheme.Area) -> HubMiniChart {
        HubMiniChart(track: steps, completed: completed, current: current, area: area)
    }

    private init(content: Content, area: HubTheme.Area) {
        self.content = content
        self.area = area
    }

    /// A line to the lowest point ahead, a dashed floor, a dot on the low. `captions` adds "Today"
    /// and the low's date under it, for a full-width chart; a tile passes false. Draws nothing from
    /// fewer than two readings.
    static func trend(_ points: [HubTrendPoint], floor: Double? = nil, today: String, area: HubTheme.Area,
                      captions: Bool = true) -> HubMiniChart {
        HubMiniChart(content: .trend(HubTrend(points, floor: floor, today: today), captions: captions), area: area)
    }

    /// A measured fraction, such as day 27 of 100.
    static func progress(_ fraction: Double, area: HubTheme.Area) -> HubMiniChart {
        HubMiniChart(content: .progress(fraction), area: area)
    }

    /// History marks: a neutral grey that adapts to dark mode.
    static let history = Color(uiColor: .systemGray3)

    var body: some View {
        switch content {
        case .series(let values, let style): series(values, style)
        case .track(let steps, let completed, let current): track(steps, completed, current)
        case .trend(let trend, let captions):
            if let trend { line(trend, captions: captions) } else { Color.clear.accessibilityHidden(true) }
        case .progress(let fraction):
            HubTrack(value: fraction, tint: area.tint)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func line(_ trend: HubTrend, captions: Bool) -> some View {
        VStack(spacing: 2) {
            Chart {
                if let floor = trend.floor {
                    RuleMark(y: .value("Floor", floor))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(HubTheme.secondaryText)
                }
                ForEach(trend.readings, id: \.self) { reading in
                    LineMark(x: .value("Date", reading.date), y: .value("Value", reading.value), series: .value("Run", reading.run))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(area.tint)
                }
                PointMark(x: .value("Date", trend.low.date), y: .value("Value", trend.low.value))
                    .symbolSize(50)
                    .foregroundStyle(area.tint)
            }
            .chartYScale(domain: trend.domain)
            // Room for the dot on the last day, which sat half outside the plot.
            .chartXScale(range: .plotDimension(padding: 5))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            if captions {
                HStack {
                    Text(trend.firstCaption)
                    Spacer(minLength: 8)
                    Text(trend.lastCaption)
                }
                .font(HubType.axis)
                .foregroundStyle(HubTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Mark: Identifiable {
        let id: Int
        let value: Double
        let latest: Bool
        /// Consecutive known values share a run; a gap starts a new line segment.
        let run: Int
    }

    private func marks(_ values: [Double?]) -> [Mark] {
        let lastKnown = values.lastIndex { $0 != nil }
        var run = 0
        var result: [Mark] = []
        for (index, value) in values.enumerated() {
            guard let value, value.isFinite else { run += 1; continue }
            result.append(Mark(id: index, value: value, latest: index == lastKnown, run: run))
        }
        return result
    }

    private func series(_ values: [Double?], _ style: Style) -> some View {
        let marks = marks(values)
        let known = marks.map(\.value)
        let low = known.min() ?? 0, high = known.max() ?? 1
        // Bars stand on zero (or on the lowest negative); lines and dots use a padded band so a
        // slow-moving series such as weight still shows its shape.
        let domain: ClosedRange<Double> = style == .bars
            ? min(0, low)...max(high, min(0, low) + 1)
            : (low - max((high - low) * 0.15, 0.5))...(high + max((high - low) * 0.15, 0.5))
        return Chart(marks) { mark in
            switch style {
            case .bars:
                // A category per slot: on a numeric x axis a ratio width has no band and the bars
                // drew zero wide (seen in the first gallery run).
                BarMark(x: .value("Index", String(mark.id)), y: .value("Value", mark.value), width: .ratio(0.6))
                    .foregroundStyle(mark.latest ? area.tint : Self.history)
                    .cornerRadius(3)
            case .dots:
                PointMark(x: .value("Index", mark.id), y: .value("Value", mark.value))
                    .symbolSize(mark.latest ? 60 : 30)
                    .foregroundStyle(mark.latest ? area.tint : Self.history)
            case .line:
                LineMark(x: .value("Index", mark.id), y: .value("Value", mark.value), series: .value("Run", mark.run))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(Self.history)
                if mark.latest {
                    PointMark(x: .value("Index", mark.id), y: .value("Value", mark.value))
                        .symbolSize(50)
                        .foregroundStyle(area.tint)
                }
            }
        }
        .modifier(MiniChartXDomain(style: style, count: values.count))
        .chartYScale(domain: domain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }

    private func track(_ steps: Int, _ completed: Set<Int>, _ current: Int?) -> some View {
        GeometryReader { geometry in
            let count = max(steps, 1)
            let spacing: CGFloat = 3
            let width = max((geometry.size.width - spacing * CGFloat(count - 1)) / CGFloat(count), 2)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0..<count, id: \.self) { index in
                    let isCurrent = index == current
                    let isDone = completed.contains(index) && !isCurrent
                    let height = geometry.size.height * (isCurrent ? 1 : 0.7)
                    Group {
                        if isCurrent {
                            Capsule().fill(area.tint)
                        } else if isDone {
                            Capsule().fill(Self.history)
                        } else {
                            Capsule().strokeBorder(Self.history, lineWidth: 1.5)
                        }
                    }
                    .frame(width: width, height: height)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// Every slot keeps its place, known or not, so an unknown shows as a gap rather than closing up.
private struct MiniChartXDomain: ViewModifier {
    let style: HubMiniChart.Style
    let count: Int

    func body(content: Content) -> some View {
        if style == .bars {
            content.chartXScale(domain: (0..<max(count, 1)).map(String.init))
        } else {
            content.chartXScale(domain: -0.5...(Double(max(count, 1)) - 0.5))
        }
    }
}
