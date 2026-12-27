import Foundation

// The widget compiles this file too (scripts/generate_project.py), so it uses Foundation alone.

/// The calendar Hub counts days in: Gregorian, in the phone's own time zone. A stored "yyyy-MM-dd" names that
/// calendar day wherever the phone is; only what counts as "today", and the instant a day begins, follow the zone.
public enum HubCalendar {
    /// Set by a test that needs a fixed day boundary. The app never sets it.
    @TaskLocal public static var pinnedTimeZone: TimeZone?

    public static var timeZone: TimeZone { pinnedTimeZone ?? .autoupdatingCurrent }

    public static var days: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// "yyyy-MM-dd" to the start of that day; nil for anything that is not a real date.
    public static func date(_ ymd: String) -> Date? {
        let parts = ymd.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), year > 0, let month = Int(parts[1]), let day = Int(parts[2]),
              let result = days.date(from: DateComponents(year: year, month: month, day: day)),
              dateString(result) == ymd else { return nil }
        return result
    }

    public static func dateString(_ date: Date) -> String {
        let parts = days.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    /// How a time of day is qualified in words.
    public static var timeZoneName: String {
        let zone = timeZone
        if ["Asia/Kolkata", "Asia/Calcutta"].contains(zone.identifier) { return "India time" }
        return zone.localizedName(for: .generic, locale: Locale(identifier: "en_US")) ?? zone.identifier
    }
}
