import Foundation
import Testing
@testable import HubCore

private func zone(_ identifier: String) -> TimeZone { TimeZone(identifier: identifier)! }
private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@Suite("The calendar Hub counts days in")
struct HubCalendarTests {
    @Test("with nothing pinned it is the device's own zone")
    func defaultZone() {
        #expect(HubCalendar.timeZone.identifier == TimeZone.current.identifier)
        #expect(HealthEngine.calendar.timeZone.identifier == TimeZone.current.identifier)
        #expect(ChartBucketing.calendar.timeZone.identifier == TimeZone.current.identifier)
    }

    @Test("an instant falls on the day it is where the phone is",
          arguments: [("Asia/Kolkata", "2027-01-01"), ("America/New_York", "2026-12-31"), ("Pacific/Auckland", "2027-01-01")])
    func today(_ identifier: String, _ expected: String) {
        HubCalendar.$pinnedTimeZone.withValue(zone(identifier)) {
            #expect(HealthEngine.dateString(instant("2026-12-31T20:00:00Z")) == expected)
        }
    }

    @Test("a stored day keeps its meaning in any zone",
          arguments: ["Asia/Kolkata", "Pacific/Kiritimati", "Pacific/Pago_Pago", "America/Santiago", "Asia/Beirut", "UTC"])
    func storedDays(_ identifier: String) {
        HubCalendar.$pinnedTimeZone.withValue(zone(identifier)) {
            // Every day of two years, so the days whose midnight a clock change skips are among them.
            var day = HubCalendar.date("2026-01-01")!
            for _ in 0..<730 {
                let text = HubCalendar.dateString(day)
                #expect(HealthEngine.date(text).map(HealthEngine.dateString) == text)
                #expect(ChartBucketing.date(text).map(HealthEngine.dateString) == text)
                let next = HubCalendar.days.date(byAdding: .day, value: 1, to: HubCalendar.days.startOfDay(for: day))!
                #expect(HubCalendar.dateString(next) != text)
                day = next
            }
            #expect(HubCalendar.dateString(day) == "2028-01-01")
        }
    }

    @Test("a day count does not slip where the clocks change",
          arguments: ["America/New_York", "America/Santiago", "Asia/Beirut"])
    func dayCounts(_ identifier: String) {
        HubCalendar.$pinnedTimeZone.withValue(zone(identifier)) {
            var workspace = HealthWorkspace()
            workspace.startDate = "2026-01-01"
            for (day, number) in [("2026-03-09", 68), ("2026-04-05", 95), ("2026-09-07", 250), ("2026-12-31", 365)] {
                #expect(HealthEngine.dayNumber(in: workspace, on: HealthEngine.date(day)!) == number, "\(identifier) \(day)")
            }
        }
    }

    @Test("a day that is not one is refused")
    func notADay() {
        for text in ["2026-02-30", "2026-13-01", "26-01-01", "2026-1-1", "", "0000-01-01", "2026-01-01x"] {
            #expect(HubCalendar.date(text) == nil, "\(text)")
        }
    }

    @Test("a time of day is named for the zone it is in")
    func zoneName() {
        HubCalendar.$pinnedTimeZone.withValue(zone("Asia/Kolkata")) { #expect(HubCalendar.timeZoneName == "India time") }
        HubCalendar.$pinnedTimeZone.withValue(zone("America/New_York")) { #expect(HubCalendar.timeZoneName == "Eastern Time") }
    }
}
