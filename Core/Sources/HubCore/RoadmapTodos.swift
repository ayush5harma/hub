import Foundation

// The roadmap's actions as a to-do list. One place decides what counts as due, so the roadmap, the
// Finance page and any other screen show the same number.

public struct RoadmapTodoMonth: Equatable, Identifiable, Sendable {
    /// "YYYY-MM".
    public let month: String
    public let events: [RoadmapEvent]
    public var id: String { month }
}

public struct RoadmapTodoGroups: Equatable, Sendable {
    public let overdue: [RoadmapEvent]
    /// Today and the seven days after it, whichever month they fall in.
    public let thisWeek: [RoadmapEvent]
    /// The rest of today's calendar month.
    public let thisMonth: [RoadmapEvent]
    public let later: [RoadmapTodoMonth]
    /// Done or skipped, newest first.
    public let done: [RoadmapEvent]

    public var openCount: Int { overdue.count + thisWeek.count + thisMonth.count + later.reduce(0) { $0 + $1.events.count } }
}

public enum RoadmapTodos {
    public static let weekDays = 7

    /// Events with an action, in date order. Everything else on the roadmap is only a money line.
    public static func actions(_ roadmap: FinanceRoadmap) -> [RoadmapEvent] {
        RoadmapEngine.sorted(roadmap.events).filter { $0.action != nil }
    }

    public static func groups(_ roadmap: FinanceRoadmap, today: String) -> RoadmapTodoGroups {
        var overdue: [RoadmapEvent] = [], week: [RoadmapEvent] = [], month: [RoadmapEvent] = []
        var later: [RoadmapEvent] = [], done: [RoadmapEvent] = []
        for event in actions(roadmap) {
            if !event.status.isOpen { done.append(event) }
            else if event.date < today { overdue.append(event) }
            else if (DayWording.days(from: today, to: event.date) ?? .max) <= weekDays { week.append(event) }
            else if event.date.prefix(7) == today.prefix(7) { month.append(event) }
            else { later.append(event) }
        }
        let months = Dictionary(grouping: later) { String($0.date.prefix(7)) }
        return RoadmapTodoGroups(overdue: overdue, thisWeek: week, thisMonth: month,
                                 later: months.keys.sorted().map { RoadmapTodoMonth(month: $0, events: months[$0] ?? []) },
                                 done: done.reversed())
    }

    /// Open actions that are overdue or due within the next seven days.
    public static func dueSoonCount(_ roadmap: FinanceRoadmap, today: String) -> Int {
        let groups = groups(roadmap, today: today)
        return groups.overdue.count + groups.thisWeek.count
    }

    /// The next open actions dated after today.
    public static func upcoming(_ roadmap: FinanceRoadmap, today: String, limit: Int) -> [RoadmapEvent] {
        Array(actions(roadmap).filter { $0.status.isOpen && $0.date > today }.prefix(limit))
    }

    /// "2 days late", "today", "tomorrow", "in 3 days"; nil when either day cannot be read.
    public static func timing(_ day: String, today: String) -> String? {
        guard let days = DayWording.days(from: today, to: day) else { return nil }
        return switch days {
        case 0: "today"
        case 1: "tomorrow"
        case -1: "1 day late"
        case 2...: "in \(days) days"
        default: "\(-days) days late"
        }
    }
}
