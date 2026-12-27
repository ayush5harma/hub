import Foundation

/// The strict "YYYY-MM-DD" reader the finance records are validated with.
public enum RepaymentEngine {
    private static var utcCalendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 0)!
        return result
    }
    public static func parseDate(_ text: String) -> Date? {
        guard text.count == 10 else { return nil }
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), (1900...2200).contains(year), let month = Int(parts[1]), let day = Int(parts[2]),
              let date = utcCalendar.date(from: DateComponents(year: year, month: month, day: day)),
              formatDate(date) == text else { return nil }
        return date
    }
    private static func formatDate(_ date: Date) -> String {
        let c = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
