import Foundation

/// One calendar month of the roadmap. Totals cover every counted event in the month; the end
/// balance moves only with events dated after the opening balance, and is nil when no opening
/// balance is known or the whole month precedes it.
public struct RoadmapMonth: Equatable, Identifiable, Sendable {
    /// "YYYY-MM".
    public let month: String
    public let events: [RoadmapEvent]
    public let inflow: Double
    public let outflow: Double
    public let endBalance: Double?
    /// Lowest running balance reached inside the month, event by event, and the date it is reached.
    /// For the month holding the opening balance the opening balance itself is a candidate.
    public let lowBalance: Double?
    public let lowDate: String?
    /// Inflows and outflows that carry no amount, so they are in no total.
    public let unknownAmountCount: Int
    public var id: String { month }
    public var net: Double { inflow - outflow }
}

public struct RoadmapTrough: Equatable, Sendable {
    public let month: String
    /// The date the lowest running balance is reached.
    public let date: String
    public let balance: Double
    /// Unknown-amount inflows and outflows in every month up to and including this one: the real
    /// low point may be lower (or higher) than the figure.
    public let unknownAmountCount: Int
    /// False when no reserve floor is set: an unknown floor is never reported as breached.
    public let isBelowFloor: Bool
}

public struct RoadmapReminder: Equatable, Sendable {
    public let eventID: String
    public let title: String
    public let date: String
    /// "HH:mm"; 09:00 when the event has no time.
    public let time: String
    /// The alarm and due instant, in the phone's zone.
    public let due: Date
}

public enum RoadmapEngine {
    public static let defaultReminderTime = "09:00"

    /// By date, then validated time (untimed first), then id so equal dates stay stable.
    public static func sorted(_ events: [RoadmapEvent]) -> [RoadmapEvent] {
        events.sorted { a, b in
            if a.date != b.date { return a.date < b.date }
            let ta = validTime(a.time) ?? "", tb = validTime(b.time) ?? ""
            if ta != tb { return ta < tb }
            return a.id < b.id
        }
    }

    /// Neutral and skipped events never move money.
    private static func movesMoney(_ e: RoadmapEvent) -> Bool {
        e.direction != .neutral && e.status != .skipped
    }

    private static func monthKey(_ date: String) -> String { String(date.prefix(7)) }

    /// Month totals count every moving event with an amount. The running balance starts at the
    /// opening balance and moves only with events dated AFTER its date: an event on that date is
    /// treated as already inside the balance. Within a day, events run in time then id order.
    public static func months(_ roadmap: FinanceRoadmap) -> [RoadmapMonth] {
        let grouped = Dictionary(grouping: sorted(roadmap.events), by: { monthKey($0.date) })
        var running = roadmap.openingBalance?.amount
        let openingDate = roadmap.openingBalance?.asOf
        var result: [RoadmapMonth] = []
        for key in grouped.keys.sorted() {
            let events = grouped[key] ?? []
            let reachesOpening = openingDate.map { key >= monthKey($0) } ?? false
            var low: (balance: Double, date: String)?
            // The opening balance is a candidate low in its own month.
            if reachesOpening, let openingDate, key == monthKey(openingDate), let running {
                low = (running, openingDate)
            }
            var inflow = 0.0, outflow = 0.0, unknown = 0
            for e in events where movesMoney(e) {
                guard let amount = e.amount else { unknown += 1; continue }
                if e.direction == .inflow { inflow += amount } else { outflow += amount }
                if let openingDate, e.date > openingDate, let before = running {
                    let after = before + (e.direction == .inflow ? amount : -amount)
                    running = after
                    if low == nil || after < low!.balance { low = (after, e.date) }
                }
            }
            result.append(RoadmapMonth(month: key, events: events, inflow: inflow, outflow: outflow,
                                       endBalance: reachesOpening ? running : nil,
                                       lowBalance: low?.balance, lowDate: low?.date,
                                       unknownAmountCount: unknown))
        }
        return result
    }

    /// Lowest projected RUNNING balance, not the lowest month end: a mid-month outflow before a
    /// late salary counts. Ties go to the earliest.
    public static func trough(_ roadmap: FinanceRoadmap) -> RoadmapTrough? {
        let all = months(roadmap)
        var best: (month: String, date: String, balance: Double)?
        for m in all {
            guard let balance = m.lowBalance, let date = m.lowDate else { continue }
            if best == nil || balance < best!.balance { best = (m.month, date, balance) }
        }
        guard let best else { return nil }
        let unknown = all.filter { $0.month <= best.month }.reduce(0) { $0 + $1.unknownAmountCount }
        return RoadmapTrough(month: best.month, date: best.date, balance: best.balance, unknownAmountCount: unknown,
                             isBelowFloor: roadmap.reserveFloor.map { best.balance < $0 } ?? false)
    }

    /// The lowest running balance from today on: what stands today, then after each later item. A dip
    /// already behind the owner is left out, since it cannot be acted on. Nil without an opening balance.
    public static func lowestAhead(_ roadmap: FinanceRoadmap, today: String) -> RoadmapTrough? {
        guard let opening = roadmap.openingBalance else { return nil }
        let from = max(today, opening.asOf)
        var running = opening.amount
        var unknown = 0
        var low: (date: String, balance: Double, unknown: Int)?
        for e in sorted(roadmap.events) where movesMoney(e) && e.date > opening.asOf {
            if e.date > from && low == nil { low = (from, running, unknown) }
            guard let amount = e.amount else { unknown += 1; continue }
            running += e.direction == .inflow ? amount : -amount
            if e.date > from, running < low!.balance { low = (e.date, running, unknown) }
        }
        let found = low ?? (from, running, unknown)
        return RoadmapTrough(month: monthKey(found.date), date: found.date, balance: found.balance,
                             unknownAmountCount: found.unknown,
                             isBelowFloor: roadmap.reserveFloor.map { found.balance < $0 } ?? false)
    }

    /// First event dated today or later that is still open.
    public static func next(_ roadmap: FinanceRoadmap, today: String) -> RoadmapEvent? {
        sorted(roadmap.events).first { $0.date >= today && $0.status.isOpen }
    }

    /// Dated before today and still planned or to confirm.
    public static func overdue(_ roadmap: FinanceRoadmap, today: String) -> [RoadmapEvent] {
        sorted(roadmap.events).filter { $0.date < today && $0.status.isOpen }
    }

    /// Open events and assumptions that still need the owner's confirmation.
    public static func toConfirmCount(_ roadmap: FinanceRoadmap) -> Int {
        roadmap.events.filter { $0.status == .toConfirm }.count
            + roadmap.assumptions.filter { $0.status == .toConfirm }.count
    }

    /// Events that should hold a Reminders alarm: asked for, still open, not in the past.
    public static func reminders(_ roadmap: FinanceRoadmap, today: String) -> [RoadmapReminder] {
        sorted(roadmap.events).compactMap { e in
            guard e.remind, e.status.isOpen, e.date >= today else { return nil }
            let time = validTime(e.time) ?? defaultReminderTime
            guard let due = dueDate(date: e.date, time: time) else { return nil }
            return RoadmapReminder(eventID: e.id, title: e.title, date: e.date, time: time, due: due)
        }
    }

    public static func validTime(_ text: String?) -> String? {
        guard let text, let (h, m) = parts(text) else { return nil }
        return String(format: "%02d:%02d", h, m)
    }

    private static func parts(_ text: String) -> (Int, Int)? {
        let p = text.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, p[0].count == 2, p[1].count == 2, let h = Int(p[0]), let m = Int(p[1]), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    public static func dueDate(date: String, time: String) -> Date? {
        guard let day = HealthEngine.date(date), let (h, m) = parts(time) else { return nil }
        return HealthEngine.calendar.date(bySettingHour: h, minute: m, second: 0, of: day)
    }

    /// Ids become part of a reminder URL, so they must survive a round trip through a path component.
    public static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 80 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
            && !id.allSatisfy { $0 == "." }
    }

    /// Dates and amounts must be usable; ids unique. Lenient otherwise: a stricter rule would
    /// make a saved plan unreadable.
    public static func validate(_ roadmap: FinanceRoadmap) throws {
        guard Set(roadmap.events.map(\.id)).count == roadmap.events.count,
              Set(roadmap.assumptions.map(\.id)).count == roadmap.assumptions.count else {
            throw FinanceError.invalidInput("Duplicate roadmap record")
        }
        for e in roadmap.events {
            guard isSafeID(e.id) else { throw FinanceError.invalidInput("Roadmap event id") }
            guard HealthEngine.date(e.date) != nil,
                  e.time.map({ validTime($0) != nil }) ?? true,
                  e.amount.map({ $0.isFinite && $0 >= 0 && $0 <= 1e12 }) ?? true else {
                throw FinanceError.invalidInput("Roadmap event date, time or amount")
            }
        }
        if let b = roadmap.openingBalance {
            guard b.amount.isFinite, abs(b.amount) <= 1e12, HealthEngine.date(b.asOf) != nil else {
                throw FinanceError.invalidInput("Roadmap opening balance")
            }
        }
        if let floor = roadmap.reserveFloor, !(AmountLimit.holds(floor) && floor >= 0) {
            throw FinanceError.invalidInput("Roadmap reserve floor")
        }
    }
}
