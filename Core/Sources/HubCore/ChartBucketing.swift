import Foundation

/// The ranges a Hub detail chart offers. There is no "D": no Hub data is intra-day.
public enum ChartRange: String, CaseIterable, Codable, Sendable {
    case week = "W"
    case month = "M"
    case sixMonths = "6M"
    case year = "Y"
    case sprint = "Sprint"
    case sixYears = "6 yr"
    case fullTerm = "Full term"
    /// Everything recorded from today on (the cash chart, whose lowest point can be years out).
    case all = "All"

    /// The segment label.
    public var label: String { rawValue }

    /// What VoiceOver reads for the segment; "6M" and "6 yr" are not words.
    public var spokenLabel: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .sixMonths: "Six months"
        case .year: "Year"
        case .sprint: "Sprint"
        case .sixYears: "Six years"
        case .fullTerm: "Full term"
        case .all: "Everything"
        }
    }

    /// Bucket size when the chart does not ask for another: days up to a sprint, weeks for six
    /// months (as Health does), months for a year or six, years for a loan's full term.
    public var defaultUnit: ChartBucketUnit {
        switch self {
        case .week, .month, .sprint: .day
        case .sixMonths: .week
        case .year, .sixYears, .all: .month
        case .fullTerm: .year
        }
    }

    /// Calendar months covered by a range anchored on today; nil for the ranges whose bounds
    /// come from the data (a sprint's dates, a loan's term, all there is).
    var months: Int? {
        switch self {
        case .week, .sprint, .fullTerm, .all: nil
        case .month: 1
        case .sixMonths: 6
        case .year: 12
        case .sixYears: 72
        }
    }
}

public enum ChartBucketUnit: String, CaseIterable, Sendable {
    case day, week, month, year
}

/// History ends at the anchor (weight, spending); a plan starts there (cash roadmap, payoff).
public enum ChartDirection: Sendable {
    case past, future
}

public enum ChartAggregation: Sendable {
    /// Totals such as steps, routines done or spend per cycle.
    case sum
    /// Slow-moving measurements such as weight over a week.
    case average
    /// A running balance: the latest known value in the bucket (month-end cash, loan balance).
    case last
    case minimum
    case maximum
}

/// A dated value. A nil value is a known date with an unknown amount (an event whose amount is
/// not set): it is counted, never treated as zero.
public struct ChartPoint: Equatable, Sendable {
    public var date: Date
    public var value: Double?

    public init(date: Date, value: Double?) {
        self.date = date
        self.value = value.flatMap { $0.isFinite ? $0 : nil }
    }

    /// From a stored "yyyy-MM-dd" string; nil when the string is not a real calendar date.
    public init?(isoDate: String, value: Double?, calendar: Calendar = ChartBucketing.calendar) {
        guard let date = ChartBucketing.date(isoDate, calendar: calendar) else { return nil }
        self.init(date: date, value: value)
    }
}

/// The span a chart shows, as whole days in the bucketing calendar, and its bucket size.
public struct ChartWindow: Equatable, Sendable {
    /// Start of the first day.
    public let start: Date
    /// Start of the last day, which is included.
    public let end: Date
    public let unit: ChartBucketUnit

    public init?(start: Date, end: Date, unit: ChartBucketUnit, calendar: Calendar = ChartBucketing.calendar) {
        let first = calendar.startOfDay(for: start), last = calendar.startOfDay(for: end)
        guard first <= last else { return nil }
        self.start = first
        self.end = last
        self.unit = unit
    }

    /// The window for `range` around `anchor`, normally today.
    ///
    /// Week, month and six-month windows are day-precise (the last seven days, the month up to
    /// today). With month or year buckets the window snaps to whole calendar months or years, so
    /// no bar covers a fraction of a month. Sprint and Full term take their bounds from `span`
    /// and return nil without it.
    public static func make(_ range: ChartRange, anchor: Date, direction: ChartDirection = .past,
                            span: ClosedRange<Date>? = nil, unit: ChartBucketUnit? = nil,
                            calendar: Calendar = ChartBucketing.calendar) -> ChartWindow? {
        let unit = unit ?? range.defaultUnit
        let day = calendar.startOfDay(for: anchor)
        func add(_ component: Calendar.Component, _ value: Int, to date: Date) -> Date? {
            calendar.date(byAdding: component, value: value, to: date)
        }
        switch range {
        case .sprint, .fullTerm, .all:
            guard let span else { return nil }
            return ChartWindow(start: span.lowerBound, end: span.upperBound, unit: unit, calendar: calendar)
        case .week:
            guard let other = add(.day, direction == .past ? -6 : 6, to: day) else { return nil }
            return direction == .past ? ChartWindow(start: other, end: day, unit: unit, calendar: calendar)
                                      : ChartWindow(start: day, end: other, unit: unit, calendar: calendar)
        case .month, .sixMonths, .year, .sixYears:
            let months = range.months ?? 1
            if unit == .month || unit == .year {
                guard let first = calendar.dateInterval(of: .month, for: day)?.start else { return nil }
                let start = direction == .past ? add(.month, -(months - 1), to: first) : first
                guard let start, let next = add(.month, months, to: start), let last = add(.day, -1, to: next) else { return nil }
                return ChartWindow(start: start, end: last, unit: unit, calendar: calendar)
            }
            if direction == .past {
                guard let back = add(.month, -months, to: day), let start = add(.day, 1, to: back) else { return nil }
                return ChartWindow(start: start, end: day, unit: unit, calendar: calendar)
            }
            guard let ahead = add(.month, months, to: day), let end = add(.day, -1, to: ahead) else { return nil }
            return ChartWindow(start: day, end: end, unit: unit, calendar: calendar)
        }
    }
}

/// One bar or point of a chart: the days it covers and what is known about them.
public struct ChartBucket: Equatable, Sendable {
    /// First day covered, clamped to the window.
    public let start: Date
    /// Last day covered (inclusive), clamped to the window.
    public let end: Date
    /// The aggregate of the known values; nil when none is known. Never zero by default.
    public let value: Double?
    public let knownCount: Int
    /// Points dated in this bucket whose amount is unknown.
    public let unknownCount: Int

    /// Some values are known and some are not: a sum is a known minimum, a chart draws it hollow.
    public var isPartial: Bool { knownCount > 0 && unknownCount > 0 }
}

/// Header figures over a window's buckets, ignoring buckets with no known value.
public struct ChartSummary: Equatable, Sendable {
    public let average: Double?
    public let minimum: Double?
    public let maximum: Double?
    public let total: Double?
    /// The value of the last bucket that has one.
    public let latest: Double?
    public let knownBuckets: Int
}

/// Range bucketing for Hub charts: pure Foundation so the views only draw what this returns and
/// the rules (calendar, alignment, unknowns) are tested once.
public enum ChartBucketing {
    /// The one calendar stored Hub dates are read in.
    public static var calendar: Calendar { HubCalendar.days }

    /// "yyyy-MM-dd" to the start of that day; nil for anything that is not a real date.
    public static func date(_ iso: String, calendar: Calendar = calendar) -> Date? {
        let parts = iso.split(separator: "-")
        guard iso.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    /// The window's buckets in date order, with every point inside the window aggregated into its
    /// bucket. Points outside the window are ignored. A bucket with no known value has a nil value.
    public static func buckets(_ points: [ChartPoint], in window: ChartWindow, aggregation: ChartAggregation,
                               calendar: Calendar = calendar) -> [ChartBucket] {
        let spans = bucketSpans(window, calendar: calendar)
        guard !spans.isEmpty else { return [] }
        var grouped = Array(repeating: [ChartPoint](), count: spans.count)
        for point in points {
            let day = calendar.startOfDay(for: point.date)
            guard day >= window.start, day <= window.end,
                  let index = bucketIndex(of: day, in: window, calendar: calendar), spans.indices.contains(index) else { continue }
            grouped[index].append(point)
        }
        return zip(spans, grouped).map { span, members in
            let known = members.filter { $0.value != nil }.sorted { $0.date < $1.date }
            let values = known.compactMap(\.value)
            let value: Double?
            if values.isEmpty {
                value = nil
            } else {
                switch aggregation {
                case .sum: value = values.reduce(0, +)
                case .average: value = values.reduce(0, +) / Double(values.count)
                case .last: value = values.last
                case .minimum: value = values.min()
                case .maximum: value = values.max()
                }
            }
            return ChartBucket(start: span.start, end: span.end, value: value,
                               knownCount: values.count, unknownCount: members.count - values.count)
        }
    }

    public static func summary(_ buckets: [ChartBucket]) -> ChartSummary {
        let values = buckets.compactMap(\.value)
        return ChartSummary(
            average: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count),
            minimum: values.min(),
            maximum: values.max(),
            total: values.isEmpty ? nil : values.reduce(0, +),
            latest: values.last,
            knownBuckets: values.count)
    }

    /// The first and last day of each bucket: day and week buckets count from the window's start,
    /// month and year buckets follow the calendar and are clamped to the window at both ends.
    static func bucketSpans(_ window: ChartWindow, calendar: Calendar) -> [(start: Date, end: Date)] {
        var spans: [(start: Date, end: Date)] = []
        var cursor = window.start
        while cursor <= window.end {
            let next: Date?
            switch window.unit {
            case .day: next = calendar.date(byAdding: .day, value: 1, to: cursor)
            case .week: next = calendar.date(byAdding: .day, value: 7, to: cursor)
            case .month: next = calendar.dateInterval(of: .month, for: cursor)?.end
            case .year: next = calendar.dateInterval(of: .year, for: cursor)?.end
            }
            guard let next, next > cursor, let lastDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: next)) else { break }
            spans.append((cursor, min(lastDay, window.end)))
            cursor = calendar.startOfDay(for: next)
        }
        return spans
    }

    private static func bucketIndex(of day: Date, in window: ChartWindow, calendar: Calendar) -> Int? {
        switch window.unit {
        case .day: calendar.dateComponents([.day], from: window.start, to: day).day
        case .week: calendar.dateComponents([.day], from: window.start, to: day).day.map { $0 / 7 }
        case .month: monthIndex(day, calendar: calendar).map { $0 - (monthIndex(window.start, calendar: calendar) ?? 0) }
        case .year: yearOf(day, calendar: calendar).map { $0 - (yearOf(window.start, calendar: calendar) ?? 0) }
        }
    }

    private static func monthIndex(_ date: Date, calendar: Calendar) -> Int? {
        let parts = calendar.dateComponents([.year, .month], from: date)
        guard let year = parts.year, let month = parts.month else { return nil }
        return year * 12 + month - 1
    }

    private static func yearOf(_ date: Date, calendar: Calendar) -> Int? {
        calendar.dateComponents([.year], from: date).year
    }
}
