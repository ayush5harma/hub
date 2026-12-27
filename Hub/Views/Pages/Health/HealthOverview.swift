import SwiftUI
import HubCore

/// What the Health pages say for one moment in time: the sprint clock, the day's blocks from the
/// week plan and the checkpoints. Since 3.1 Hub keeps no measurements or check-offs: weight,
/// sleep, steps, food and medicines live in Apple's apps (owner, 26 Nov 2026).
@MainActor struct HealthOverview {
    enum Phase: Equatable { case unset, beforeStart(daysUntil: Int), active(day: Int), complete }

    /// Routines of one part of the day, drawn as one card of the day log.
    struct Slot: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let habits: [HealthHabit]
    }

    let workspace: HealthWorkspace
    let now: Date
    let today: String
    let phase: Phase
    let habits: [HealthHabit]
    let upcoming: [HealthMilestone]
    let overdue: [HealthMilestone]

    init(store: PlanStore, now: Date) {
        self.init(workspace: store.healthWorkspace, now: now)
    }

    init(workspace: HealthWorkspace, now: Date) {
        self.workspace = workspace
        self.now = now
        today = HealthEngine.dateString(now)
        if let day = HealthEngine.dayNumber(in: workspace, on: now), workspace.durationDays > 0 {
            if day < 1 { phase = .beforeStart(daysUntil: 1 - day) }
            else if day > workspace.durationDays { phase = .complete }
            else { phase = .active(day: day) }
        } else {
            phase = .unset
        }
        // Before Day 1 the list previews the first day so the routine is not a blank card.
        if case .beforeStart = phase, let start = HealthEngine.date(workspace.startDate) {
            habits = HealthEngine.habits(in: workspace, on: start)
        } else {
            habits = HealthEngine.habits(in: workspace, on: now)
        }
        let today = self.today
        let scheduled = workspace.milestones.compactMap { milestone -> (HealthMilestone, String)? in
            guard let date = HealthEngine.scheduledDate(for: milestone, in: workspace) else { return nil }
            return (milestone, date)
        }
        upcoming = scheduled.filter { !$0.0.completed && $0.1 >= today }
            .sorted { ($0.1, $0.0.time) < ($1.1, $1.0.time) }
            .map(\.0)
        overdue = scheduled.filter { !$0.0.completed && $0.1 < today }
            .sorted { ($0.1, $0.0.time) < ($1.1, $1.0.time) }
            .map(\.0)
    }

    var isActive: Bool { if case .active = phase { return true }; return false }
    var isBeforeStart: Bool { if case .beforeStart = phase { return true }; return false }

    /// The bar under the numeral: Day 27 of 100 reads as 27 percent, so numeral and bar agree.
    var sprintFraction: Double {
        switch phase {
        case .active(let day): workspace.durationDays > 0 ? min(Double(day) / Double(workspace.durationDays), 1) : 0
        case .complete: 1
        case .unset, .beforeStart: 0
        }
    }

    /// "16 Nov 2026 to 23 Feb 2027", from the stored start date and length; nil while no start is set.
    var sprintSpan: String? {
        guard !workspace.startDate.isEmpty, let end = HealthEngine.endDate(in: workspace) else { return nil }
        return "\(HubFormat.date(workspace.startDate)) to \(HubFormat.date(end))"
    }

    /// The routines grouped by part of the day, in time order. A routine without a time is "Anytime".
    var slots: [Slot] {
        func bucket(_ habit: HealthHabit) -> Int {
            guard let hour = habit.time.split(separator: ":").first.flatMap({ Int($0) }) else { return 3 }
            return hour < 12 ? 0 : hour < 17 ? 1 : 2
        }
        let names = [("Morning", "sunrise.fill"), ("Afternoon", "sun.max.fill"), ("Evening", "moon.fill"), ("Anytime", "clock.fill")]
        return names.enumerated().compactMap { index, name in
            let members = habits.filter { bucket($0) == index }
            return members.isEmpty ? nil : Slot(id: name.0, title: name.0, symbol: name.1, habits: members)
        }
    }

    /// "07:30" for now, the form routine times are stored in.
    var clockTime: String {
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: now)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The blocks still ahead today, as many whole slots as it takes to show `limit` of them (the
    /// area page's "up next"). A block counts as ahead until its start time; one with no time
    /// stays ahead all day. Before Day 1, or once the day's blocks have all started, every slot.
    func upNext(limit: Int) -> [Slot] {
        // Slot order, not `habits` order: the engine sorts by the time text, which puts a routine with
        // no time first, and "Anytime" should come last.
        guard isActive else { return slots }
        let now = clockTime
        let ahead = slots.flatMap(\.habits).filter { $0.time.isEmpty || $0.time >= now }
        guard !ahead.isEmpty else { return slots }
        let keep = Set(ahead.prefix(limit).map(\.id))
        return slots.filter { slot in slot.habits.contains { keep.contains($0.id) } }
    }
}

/// Dates and times as the Health pages word them.
enum HealthFormat {
    /// "Mon 16 Nov, 9:00 am" for a checkpoint; the time is left out when the plan gives none.
    static func checkpointWhen(_ milestone: HealthMilestone, in workspace: HealthWorkspace) -> String {
        let date = HealthEngine.scheduledDate(for: milestone, in: workspace).map(HubFormat.weekdayDate) ?? "Date not set"
        let time = HubFormat.time(milestone.time)
        return time.isEmpty ? date : "\(date), \(time)"
    }

    /// Whole days from `today` to a checkpoint date: "Today", "Tomorrow", "In 9 days", "3 days ago".
    static func relativeDay(_ ymd: String, from today: String) -> String? {
        guard let target = HealthEngine.date(ymd), let now = HealthEngine.date(today),
              let days = HealthEngine.calendar.dateComponents([.day], from: now, to: target).day else { return nil }
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...: return "In \(days) days"
        default: return "\(-days) days ago"
        }
    }
}
