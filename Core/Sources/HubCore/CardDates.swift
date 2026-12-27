import Foundation

/// "YYYY-MM-DD" arithmetic on top of HealthEngine's calendar.
enum CardDates {
    static func parts(_ date: String) -> (y: Int, m: Int, d: Int)? {
        guard HealthEngine.date(date) != nil else { return nil }
        let p = date.split(separator: "-").compactMap { Int($0) }
        return (p[0], p[1], p[2])
    }

    static func make(_ y: Int, _ m: Int, _ d: Int) -> String {
        var year = y, month = m
        while month > 12 { month -= 12; year += 1 }
        while month < 1 { month += 12; year -= 1 }
        return String(format: "%04d-%02d-%02d", year, month, min(max(d, 1), daysIn(year, month)))
    }

    static func daysIn(_ y: Int, _ m: Int) -> Int {
        let comps = DateComponents(year: y, month: m, day: 1)
        guard let date = HealthEngine.calendar.date(from: comps),
              let range = HealthEngine.calendar.range(of: .day, in: .month, for: date) else { return 30 }
        return range.count
    }

    static func adding(days: Int, to date: String) -> String? {
        guard let d = HealthEngine.date(date), let r = HealthEngine.calendar.date(byAdding: .day, value: days, to: d) else { return nil }
        return HealthEngine.dateString(r)
    }

    static func days(from a: String, to b: String) -> Int? {
        guard let x = HealthEngine.date(a), let y = HealthEngine.date(b) else { return nil }
        return HealthEngine.calendar.dateComponents([.day], from: x, to: y).day
    }

    /// The first date on or after `date` whose day is `day` (clamped to short months).
    static func nextDay(_ day: Int, onOrAfter date: String) -> String? {
        guard let (y, m, d) = parts(date) else { return nil }
        let here = make(y, m, day)
        return parts(here).map { $0.d >= d } == true ? here : make(y, m + 1, day)
    }

    /// Month token "YYYY-MM".
    static func month(_ date: String) -> String { String(date.prefix(7)) }
}
