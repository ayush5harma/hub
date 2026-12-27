import SwiftUI
import Charts
import Accessibility
import HubCore

/// How a chart writes its values: compact on the axis, exact when spoken or selected.
enum HubChartValueFormat: Sendable, Hashable {
    case rupees
    /// A measurement such as "84.2 kg" or a count such as "6,214 steps".
    case number(unit: String, fractionDigits: Int)

    var unitName: String {
        switch self {
        case .rupees: "Rupees"
        case .number(let unit, _): unit
        }
    }

    func axis(_ value: Double) -> String {
        switch self {
        case .rupees: HubFormat.compactRupees(value)
        case .number(_, let digits): value.formatted(.number.precision(.fractionLength(0...digits)).locale(Locale(identifier: "en_IN")))
        }
    }

    func spoken(_ value: Double) -> String {
        switch self {
        case .rupees: HubFormat.fullRupees(value)
        case .number(let unit, let digits):
            value.formatted(.number.precision(.fractionLength(0...digits)).locale(Locale(identifier: "en_IN"))) + " " + unit
        }
    }
}

/// One dated value of a series. A nil value is unknown and draws nothing; when a minimum is
/// known (a sum that includes an unknown amount, a balance after an unset payment) it draws a
/// hollow point at that minimum. Unknowns are never plotted as zero.
struct HubChartPoint: Identifiable, Hashable, Sendable {
    let date: Date
    let value: Double?
    var lowerBound: Double? = nil
    /// Planned rather than done (a payment not yet made): drawn lighter and spoken as planned.
    var planned = false
    var id: Date { date }

    /// Buckets from HubCore. A bucket with no points at all is left out, so a line joins the
    /// readings either side of a day without one (weight is logged every few days); a bucket with
    /// only unknown amounts stays as a gap; a partial bucket's known part becomes the lower bound.
    static func from(_ buckets: [ChartBucket]) -> [HubChartPoint] {
        buckets.compactMap { bucket in
            if bucket.knownCount == 0 && bucket.unknownCount == 0 { return nil }
            return bucket.isPartial ? HubChartPoint(date: bucket.start, value: nil, lowerBound: bucket.value)
                                    : HubChartPoint(date: bucket.start, value: bucket.value)
        }
    }
}

struct HubChartSeries: Identifiable, Hashable, Sendable {
    enum Mark: Sendable, Hashable { case bar, line, area }
    /// Series differ by stroke as well as colour, so they stay apart without colour vision.
    enum Stroke: Sendable, Hashable {
        case solid, dashed, dotted
        var dash: [CGFloat] {
            switch self {
            case .solid: []
            case .dashed: [7, 5]
            case .dotted: [1.5, 4.5]
            }
        }
    }
    enum Points: Sendable, Hashable { case none, latest, all }

    let id: String
    let name: String
    var mark: Mark
    var stroke: Stroke = .solid
    /// In the area's tint; otherwise grey, for context series such as "EMI only".
    var emphasized = true
    /// Steps instead of curves, for running balances that change on a date and hold.
    var stepped = false
    var points: Points = .none
    var values: [HubChartPoint]
}

/// A floor or goal: a dashed, labelled rule, horizontal at a value ("Reserve floor") or vertical
/// at a date ("Debt-free goal", a month the owner entered).
/// A rule's label holds words only; the chart adds the amount or the month.
struct HubChartRule: Identifiable, Hashable, Sendable {
    enum Position: Hashable, Sendable {
        case value(Double)
        case date(Date)
    }

    let label: String
    let position: Position
    var id: String { label }

    init(label: String, value: Double) {
        self.label = label
        position = .value(value)
    }

    init(label: String, date: Date) {
        self.label = label
        position = .date(date)
    }

    var value: Double? {
        if case .value(let value) = position { return value }
        return nil
    }
}

/// The one chart style of the redesign: trailing Y axis, solid horizontal and dotted
/// vertical grid, rounded bars, dashed labelled rules, drag to select (written to `selection` so
/// the page header can show the selected value), a legend by stroke when there are several
/// series, and an Audio Graph descriptor plus per-mark labels for VoiceOver.
struct HubChart: View {
    let series: [HubChartSeries]
    var rules: [HubChartRule] = []
    let area: HubTheme.Area
    /// The bucket size, which sets bar widths and axis label formats.
    let unit: ChartBucketUnit
    let format: HubChartValueFormat
    /// The whole window, so empty days stay visible as gaps rather than collapsing.
    var domain: ClosedRange<Date>? = nil
    /// Spoken first by Audio Graphs: what the chart is about.
    let title: String
    /// One sentence on what it shows ("Lowest ₹1.04 L on 20 Dec, below the floor").
    let summary: String
    @Binding var selection: Date?
    /// Where "now" is drawn when the chart crosses it, so what happened and what is planned do not
    /// look alike. Nil draws no rule.
    var today: Date? = Date()
    /// Writes the lowest value of the emphasised series beside its point (the cash chart).
    var labelsLowest = false

    @ScaledMetric(relativeTo: .body) private var height = HubTheme.Size.detailChartHeight
    @State private var rawSelection: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let historyColor = Color(uiColor: .systemGray2)

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            // The plot's own words stop growing here: past it the axis labels ran into each other
            // (iOS 27.0 simulator, 27 Dec 2026). The legend and the card around it keep growing.
            chart
                .frame(height: height)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            if series.count > 1 {
                HubChartLegend(series: series, area: area)
            }
        }
    }

    private var chart: some View {
        // Worked out once: it sorts every date, and each mark asks.
        let now = crossedToday
        return Chart {
            ForEach(Self.drawOrder(series)) { item in
                ForEach(segments(item), id: \.self) { segment in
                    ForEach(segment.points) { point in
                        marks(for: item, point: point, segment: segment.index, until: now)
                    }
                }
                ForEach(item.values.filter { $0.value == nil && $0.lowerBound != nil }) { point in
                    PointMark(x: .value("Date", point.date, unit: unit.component, calendar: ChartBucketing.calendar),
                              y: .value(item.name, point.lowerBound ?? 0))
                        .symbol {
                            Circle()
                                .strokeBorder(color(item), lineWidth: 2)
                                .background(Circle().fill(Color(uiColor: .secondarySystemGroupedBackground)))
                                .frame(width: 10, height: 10)
                        }
                        .accessibilityLabel(dateText(point.date))
                        .accessibilityValue("Not known; at least \(format.spoken(point.lowerBound ?? 0))")
                }
            }
            ForEach(rules) { rule in
                switch rule.position {
                case .value(let value):
                    RuleMark(y: .value(rule.label, value))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text(Self.ruleText(rule.label, format.axis(value)))
                                .font(HubType.axis)
                                .foregroundStyle(HubTheme.secondaryText)
                        }
                        .accessibilityLabel(rule.label)
                        .accessibilityValue(format.spoken(value))
                case .date(let date):
                    RuleMark(x: .value(rule.label, date, unit: .day, calendar: ChartBucketing.calendar))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(Color.secondary)
                        // Beside the rule at the top of the plot: above it, the label ran into
                        // the card header (gallery audit, 16 Nov).
                        .annotation(position: .trailing, alignment: .top, spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            Text(Self.ruleText(rule.label, HubChartDescriptor.monthYear(date)))
                                .font(HubType.axis)
                                .foregroundStyle(HubTheme.secondaryText)
                        }
                        .accessibilityLabel(rule.label)
                        .accessibilityValue(HubChartDescriptor.monthYear(date))
                }
            }
            if let now {
                RuleMark(x: .value("Today", now, unit: .day, calendar: ChartBucketing.calendar))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary)
                    // Beside the rule inside the plot: above it, a label ran into the card header.
                    .annotation(position: .trailing, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text("Today").font(HubType.axis).foregroundStyle(HubTheme.secondaryText)
                    }
                    .accessibilityHidden(true)
            }
            if labelsLowest, let low = lowest {
                PointMark(x: .value("Date", low.date, unit: unit.component, calendar: ChartBucketing.calendar),
                          y: .value("Lowest", low.value))
                    .symbolSize(50)
                    .foregroundStyle(area.tint)
                    .annotation(position: .bottom, spacing: 2,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(format.axis(low.value))
                            .font(HubType.axis.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .accessibilityHidden(true)
            }
            if let selection {
                RuleMark(x: .value("Selected", selection, unit: unit.component, calendar: ChartBucketing.calendar))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: xDomain ?? defaultDomain)
        // Bars stand on zero; a line of slow-moving values (weight, balances near a floor) fits its data.
        .modifier(HubChartYDomain(domain: negativeDomain, includesZero: hasBars))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text(format.axis(number)) }
                }
                .font(HubType.axis)
            }
        }
        .chartXAxis {
            if let ticks = yearTicks {
                AxisMarks(values: ticks.dates) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    if hasBars {
                        AxisValueLabel(centered: true) { axisLabel(value, ticks: ticks) }
                            .font(HubType.axis)
                    } else {
                        AxisValueLabel(anchor: .top) { axisLabel(value, ticks: ticks) }
                            .font(HubType.axis)
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: labelCount)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    // A month or year label sits centred on its gridline; to its right, "Goal Dec 2035"
                    // appeared after "2034".
                    if !hasBars && (unit == .month || unit == .year) {
                        AxisValueLabel(anchor: .top) { axisLabel(value) }
                            .font(HubType.axis)
                    } else {
                        AxisValueLabel(centered: hasBars) { axisLabel(value) }
                            .font(HubType.axis)
                    }
                }
            }
        }
        // The loan lines began left of the axis.
        .chartPlotStyle { $0.clipped() }
        .chartLegend(.hidden)
        .chartXSelection(value: $rawSelection)
        .onChange(of: rawSelection) { _, new in selection = new.flatMap(nearestDate) }
        .environment(\.calendar, ChartBucketing.calendar)
        .environment(\.timeZone, ChartBucketing.calendar.timeZone)
        .accessibilityChartDescriptor(HubChartDescriptor(series: series, rules: rules, format: format, unit: unit,
                                                         title: title, summary: summary))
        .accessibilityIdentifier("hub.chart")
    }

    @ChartContentBuilder
    private func marks(for item: HubChartSeries, point: Plotted, segment: Int, until now: Date?) -> some ChartContent {
        let x = PlottableValue.value("Date", point.date, unit: unit.component, calendar: ChartBucketing.calendar)
        let y = PlottableValue.value(item.name, point.value)
        let dimmed = selection != nil && !sameBucket(point.date, selection)
        switch item.mark {
        case .bar:
            BarMark(x: x, y: y)
                .cornerRadius(4)
                .position(by: .value("Series", item.name))
                .foregroundStyle(color(item).opacity(point.planned || dimmed ? 0.35 : 1))
                .accessibilityLabel(dateText(point.date))
                .accessibilityValue(spoken(item, point))
        case .line, .area:
            // The fill is for what has happened: it stops at today.
            if item.mark == .area, now.map({ point.date <= $0 }) ?? true {
                AreaMark(x: x, y: y, series: .value("Series", "\(item.id)-\(segment)"))
                    .interpolationMethod(item.stepped ? .stepEnd : .monotone)
                    .foregroundStyle(LinearGradient(colors: [color(item).opacity(0.28), color(item).opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
            }
            LineMark(x: x, y: y, series: .value("Series", "\(item.id)-\(segment)"))
                .interpolationMethod(item.stepped ? .stepEnd : .monotone)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: item.stroke.dash))
                .foregroundStyle(color(item))
                .accessibilityLabel(dateText(point.date))
                .accessibilityValue(spoken(item, point))
            if showsPoint(item, point) {
                PointMark(x: x, y: y)
                    .symbolSize(point.isLatest || sameBucket(point.date, selection) ? 70 : 30)
                    .foregroundStyle(point.isLatest || !item.emphasized ? color(item) : Self.historyColor)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Data shaping

    /// A known point ready to plot.
    fileprivate struct Plotted: Identifiable, Hashable {
        let date: Date
        let value: Double
        let planned: Bool
        let isLatest: Bool
        var id: Date { date }
    }

    /// Runs of consecutive known values; a gap (unknown) ends a run so a line never bridges it.
    fileprivate struct Segment: Hashable {
        let index: Int
        let points: [Plotted]
    }

    private func segments(_ item: HubChartSeries) -> [Segment] {
        let latest = item.values.last { $0.value != nil }?.date
        var result: [Segment] = []
        var current: [Plotted] = []
        for point in item.values.sorted(by: { $0.date < $1.date }) {
            if let value = point.value {
                current.append(Plotted(date: point.date, value: value, planned: point.planned, isLatest: point.date == latest))
            } else if !current.isEmpty {
                result.append(Segment(index: result.count, points: current))
                current = []
            }
        }
        if !current.isEmpty { result.append(Segment(index: result.count, points: current)) }
        return result
    }

    private var hasBars: Bool { series.contains { $0.mark == .bar } }

    private var allDates: [Date] {
        series.flatMap { $0.values.filter { $0.value != nil || $0.lowerBound != nil }.map(\.date) }.sorted()
    }

    private var xDomain: ClosedRange<Date>? {
        guard let domain else { return nil }
        // Bars are centred on their bucket, so the domain runs to the end of the last bucket.
        let end = ChartBucketing.calendar.date(byAdding: unit.component, value: 1, to: domain.upperBound) ?? domain.upperBound
        return domain.lowerBound...end
    }

    private var defaultDomain: ClosedRange<Date> {
        let dates = allDates
        let first = dates.first ?? Date(), last = dates.last ?? first
        let end = ChartBucketing.calendar.date(byAdding: unit.component, value: 1, to: last) ?? last
        return first...max(end, first.addingTimeInterval(1))
    }

    private func nearestDate(to date: Date) -> Date? {
        allDates.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
    }

    private func sameBucket(_ date: Date, _ other: Date?) -> Bool {
        guard let other else { return false }
        return ChartBucketing.calendar.isDate(date, equalTo: other, toGranularity: unit.component)
    }

    private func showsPoint(_ item: HubChartSeries, _ point: Plotted) -> Bool {
        switch item.points {
        case .none: sameBucket(point.date, selection)
        case .latest: point.isLatest || sameBucket(point.date, selection)
        case .all: true
        }
    }

    private func color(_ item: HubChartSeries) -> Color {
        item.emphasized ? area.tint : Self.historyColor
    }

    private func spoken(_ item: HubChartSeries, _ point: Plotted) -> String {
        let value = format.spoken(point.value)
        let named = series.count > 1 ? "\(item.name), \(value)" : value
        return point.planned ? "\(named), planned" : named
    }

    private func dateText(_ date: Date) -> String { HubChartDescriptor.label(date, unit: unit) }

    @ViewBuilder private func axisLabel(_ value: AxisValue, ticks: Ticks? = nil) -> some View {
        if let date = value.as(Date.self) {
            Text(Self.axisText(date, unit: ticks?.unit ?? unit, span: domain ?? dataSpan, today: today ?? Date(),
                               previous: ticks?.dates.last { $0 < date }))
                // Capped: at the largest text size "2027" and "2028" ran into one another (27 Dec 2026).
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private var labelCount: Int { dynamicTypeSize.isAccessibilitySize ? 3 : 6 }

    private var yearTicks: Ticks? {
        (domain ?? dataSpan).flatMap { Self.ticks(span: $0, unit: unit, today: today ?? Date(), count: labelCount) }
    }

    /// With a value under zero the axis is set from the data, with room: left to itself the lowest
    /// point sat on the plot's edge, where it is clipped.
    private var negativeDomain: ClosedRange<Double>? {
        guard !hasBars else { return nil }
        let values = series.flatMap { $0.values.compactMap { $0.value ?? $0.lowerBound } }
        let all = values + rules.compactMap(\.value)
        guard let low = values.min(), low < 0, let high = all.max() else { return nil }
        let room = (max(high, 0) - low) * 0.12
        return (low - room)...(max(high, 0) + room)
    }

    private var dataSpan: ClosedRange<Date>? {
        guard let first = allDates.first, let last = allDates.last else { return nil }
        return first...last
    }

    private var crossedToday: Date? {
        guard let today, Self.crosses(today, dates: allDates) else { return nil }
        return today
    }

    private var lowest: (date: Date, value: Double)? {
        series.filter(\.emphasized)
            .flatMap { item in item.values.compactMap { point in point.value.map { (date: point.date, value: $0) } } }
            .min { $0.value < $1.value }
    }

    // MARK: - Rules of the chart, apart from drawing so the tests can hold them

    /// The emphasised series last, so a grey schedule never covers it.
    static func drawOrder(_ series: [HubChartSeries]) -> [HubChartSeries] {
        series.filter { !$0.emphasized } + series.filter(\.emphasized)
    }

    /// "Floor ₹3 L", once: a caller that passed the amount in the label had it written twice.
    static func ruleText(_ label: String, _ amount: String) -> String {
        label.hasSuffix(amount) ? label : "\(label) \(amount)"
    }

    /// True when there are points before today's day and after it.
    static func crosses(_ today: Date, dates: [Date]) -> Bool {
        let calendar = ChartBucketing.calendar
        let start = calendar.startOfDay(for: today)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return dates.contains { $0 < start } && dates.contains { $0 >= end }
    }

    /// The labelled days of an axis, and what each label names.
    struct Ticks: Equatable {
        let dates: [Date]
        let unit: ChartBucketUnit
    }

    /// The ticks of an axis on which a year has to be written, chosen here so that each label knows the one
    /// before it and writes the year only where it changes. Nil for a window inside this year, which the
    /// system labels well, and for a chart of years.
    static func ticks(span: ClosedRange<Date>, unit: ChartBucketUnit, today: Date, count: Int) -> Ticks? {
        let calendar = ChartBucketing.calendar
        let thisYear = calendar.component(.year, from: today)
        let first = calendar.startOfDay(for: span.lowerBound), last = span.upperBound
        guard unit != .year, count > 0,
              [first, last].contains(where: { calendar.component(.year, from: $0) != thisYear }),
              let days = calendar.dateComponents([.day], from: first, to: last).day, days > 0 else { return nil }
        if unit != .month, days <= 62 {
            let step = days <= 7 ? 1 : max(1, Int((Double(days) / Double(count) / 7).rounded(.up))) * 7
            let dates = stride(from: 0, through: days, by: step).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
            return Ticks(dates: dates, unit: unit)
        }
        // Month starts, every so many months, counted from January so a year's first label is its January.
        func month(_ date: Date) -> Int {
            calendar.component(.year, from: date) * 12 + calendar.component(.month, from: date) - 1
        }
        let from = month(first) + (calendar.component(.day, from: first) == 1 ? 0 : 1), to = month(last)
        guard from <= to else { return nil }
        let every = [1, 2, 3, 6, 12, 24, 60].first { (to - from) / $0 < count } ?? 120
        let dates = (from...to).filter { $0 % every == 0 }
            .compactMap { calendar.date(from: DateComponents(year: $0 / 12, month: $0 % 12 + 1, day: 1)) }
        return Ticks(dates: dates, unit: every >= 12 ? .year : .month)
    }

    /// An x-axis label. A month, day or week of another year than today's carries its year on a second
    /// line; after `previous`, the label before it, only a change of year does.
    static func axisText(_ date: Date, unit: ChartBucketUnit, span: ClosedRange<Date>?, today: Date,
                         previous: Date? = nil) -> String {
        let calendar = ChartBucketing.calendar
        let base = Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: calendar, timeZone: calendar.timeZone)
        let thisYear = calendar.component(.year, from: today)
        let year = calendar.component(.year, from: date)
        let showsYear = previous.map { calendar.component(.year, from: $0) != year } ?? (year != thisYear)
        func dated(_ text: String) -> String { showsYear ? text + "\n" + date.formatted(base.year()) : text }
        switch unit {
        case .month:
            return dated(date.formatted(base.month(.abbreviated)))
        case .year:
            return date.formatted(base.year())
        case .day, .week:
            let days = span.map { calendar.dateComponents([.day], from: $0.lowerBound, to: $0.upperBound).day ?? 0 } ?? 0
            // Weekday names say which day within one week; beyond it they repeat.
            if unit == .day, days <= 7 { return date.formatted(base.weekday(.abbreviated)) }
            return dated(date.formatted(base.day().month(.abbreviated)))
        }
    }
}

extension ChartBucketUnit {
    var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

/// The value axis: fitted by the system, or set when a value goes under zero.
private struct HubChartYDomain: ViewModifier {
    let domain: ClosedRange<Double>?
    let includesZero: Bool

    func body(content: Content) -> some View {
        if let domain {
            content.chartYScale(domain: domain)
        } else {
            content.chartYScale(domain: .automatic(includesZero: includesZero))
        }
    }
}

/// Stroke samples beside series names: the key reads by line style, not only by colour.
struct HubChartLegend: View {
    let series: [HubChartSeries]
    let area: HubTheme.Area
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Items wrap to the next line whole; a name never breaks beside its sample, as "After a
        // job switch" did in the first gallery run.
        HubFlowLayout(spacing: 16, lineSpacing: 6) { items }
    }

    private var items: some View {
        ForEach(series) { item in
            HStack(spacing: 6) {
                sample(item)
                    .frame(width: 22, height: 10)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func sample(_ item: HubChartSeries) -> some View {
        let color = item.emphasized ? area.tint : Color(uiColor: .systemGray2)
        if item.mark == .bar {
            RoundedRectangle(cornerRadius: 2).fill(color)
        } else {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 1, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: item.stroke.dash))
            }
        }
    }
}

/// The Audio Graph for a Hub chart: dates as categories, values in the chart's own unit.
struct HubChartDescriptor: AXChartDescriptorRepresentable {
    let series: [HubChartSeries]
    let rules: [HubChartRule]
    let format: HubChartValueFormat
    let unit: ChartBucketUnit
    let title: String
    let summary: String

    static func monthYear(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: ChartBucketing.calendar,
                                        timeZone: ChartBucketing.calendar.timeZone).month(.abbreviated).year())
    }

    static func label(_ date: Date, unit: ChartBucketUnit) -> String {
        let base = Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: ChartBucketing.calendar,
                                    timeZone: ChartBucketing.calendar.timeZone)
        switch unit {
        case .day: return date.formatted(base.weekday(.wide).day().month(.wide).year())
        case .week: return "Week of " + date.formatted(base.day().month(.wide).year())
        case .month: return date.formatted(base.month(.wide).year())
        case .year: return date.formatted(base.year())
        }
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let known = series.flatMap { item in item.values.compactMap { point in point.value.map { (point.date, $0) } } }
        let dates = Array(Set(known.map(\.0))).sorted()
        let labels = dates.map { Self.label($0, unit: unit) }
        let values = known.map(\.1) + rules.compactMap(\.value)
        let low = min(values.min() ?? 0, 0), high = max(values.max() ?? 1, low + 1)
        let format = self.format
        let xAxis = AXCategoricalDataAxisDescriptor(title: "Date", categoryOrder: labels)
        let yAxis = AXNumericDataAxisDescriptor(title: format.unitName, range: low...high, gridlinePositions: rules.compactMap(\.value)) {
            format.spoken($0)
        }
        let described = series.map { item in
            AXDataSeriesDescriptor(name: item.name, isContinuous: item.mark != .bar, dataPoints: item.values.compactMap { point in
                point.value.map { AXDataPoint(x: Self.label(point.date, unit: unit), y: $0,
                                              label: point.planned ? "planned" : nil) }
            })
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis,
                                 additionalAxes: [], series: described)
    }
}

/// Lays children left to right and starts a new line when the next one does not fit whole.
struct HubFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? (frames.map(\.maxX).max() ?? 0)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
