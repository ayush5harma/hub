import Foundation

public enum HealthValidationError: LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? {
        if case .invalid(let message) = self { return message }
        return nil
    }
}

public enum HealthEngine {
    public static var calendar: Calendar { HubCalendar.days }
    public static func date(_ string: String) -> Date? { HubCalendar.date(string) }
    public static func dateString(_ date: Date) -> String { HubCalendar.dateString(date) }
    public static func dayNumber(in workspace: HealthWorkspace, on date: Date) -> Int? {
        guard let start = self.date(workspace.startDate) else { return nil }
        return calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day.map { $0 + 1 }
    }
    public static func endDate(in workspace: HealthWorkspace) -> String? {
        guard workspace.durationDays > 0, let start = date(workspace.startDate),
              let end = calendar.date(byAdding: .day, value: workspace.durationDays - 1, to: start) else { return nil }
        return dateString(end)
    }
    public static func scheduledDate(for milestone: HealthMilestone, in workspace: HealthWorkspace) -> String? {
        if let fixed = milestone.fixedDate, !fixed.isEmpty { return date(fixed) == nil ? nil : fixed }
        if let moved = milestone.movedDate, !moved.isEmpty { return date(moved) == nil ? nil : moved }
        guard let offset = milestone.dayOffset, offset >= 0, let start = date(workspace.startDate),
              let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
        return dateString(day)
    }
    /// Open checkpoints that keep a day of their own when the sprint start moves.
    public static func movedByHand(_ workspace: HealthWorkspace) -> [HealthMilestone] {
        workspace.milestones.filter { !$0.completed && !($0.movedDate ?? "").isEmpty && ($0.fixedDate ?? "").isEmpty }
    }

    /// What a checkpoint links to in Apple's apps.
    public enum MilestoneLink: Sendable { case reminder, event }

    /// Re-dates the checkpoint linked to a reminder or event that was just moved, so the date Hub
    /// computes for it (and the next Reminders or Calendar sync writes back) is the new day, and the
    /// new time when one is given. One counted from the sprint start keeps counting from it when the
    /// new day is on or after the start; otherwise the day becomes its fixed date. nil when no
    /// checkpoint links to `id` or the day is not real.
    public static func movingMilestone(linkedTo id: String, _ link: MilestoneLink, to day: String, time: String?,
                                       in workspace: HealthWorkspace) -> (workspace: HealthWorkspace, title: String)? {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, let target = date(day) else { return nil }
        guard let index = workspace.milestones.firstIndex(where: { milestone in
            let linked = link == .reminder ? milestone.reminderID : milestone.calendarEventID
            return linked?.trimmingCharacters(in: .whitespacesAndNewlines) == id
        }) else { return nil }
        var result = workspace
        var milestone = result.milestones[index]
        if (milestone.fixedDate ?? "").isEmpty, milestone.dayOffset != nil, let start = date(workspace.startDate),
           let offset = calendar.dateComponents([.day], from: start, to: target).day, offset >= 0 {
            milestone.dayOffset = offset
        } else {
            milestone.fixedDate = day
        }
        if let time { milestone.time = time }
        milestone.movedDate = nil
        result.milestones[index] = milestone
        return (result, milestone.title)
    }

    public static func habits(in workspace: HealthWorkspace, on date: Date) -> [HealthHabit] {
        guard workspace.durationDays > 0, let day = dayNumber(in: workspace, on: date), (1...workspace.durationDays).contains(day) else { return [] }
        let weekday = calendar.component(.weekday, from: date)
        return workspace.habits.filter { $0.enabled && $0.appleCoverage == nil && ($0.weekdays.isEmpty || $0.weekdays.contains(weekday)) }
            .sorted { ($0.time, $0.title) < ($1.time, $1.title) }
    }
    public static func isCurrentCycle(_ log: HealthLog, in workspace: HealthWorkspace) -> Bool {
        if let cycleID = workspace.cycleID { return log.cycleID == cycleID }
        return log.cycleID == nil && log.cycleStartDate == workspace.startDate
    }
    public static func log(in workspace: HealthWorkspace, on date: Date) -> HealthLog? {
        workspace.logs.first { $0.date == dateString(date) && isCurrentCycle($0, in: workspace) }
    }
    public static func restart(_ workspace: HealthWorkspace, startDate: String) throws -> HealthWorkspace {
        guard date(startDate) != nil else { throw HealthValidationError.invalid("Choose a valid start date.") }
        try validate(workspace)
        guard startDate != workspace.startDate else { return workspace }
        var result = workspace
        if !workspace.startDate.isEmpty {
            let previousID = workspace.cycleID ?? UUID().uuidString
            result.archivedCycles.append(HealthCycleArchive(cycleID: previousID, startDate: workspace.startDate, durationDays: workspace.durationDays, milestones: workspace.milestones))
            // Assign unscoped old logs before moving the cycle anchor.
            for index in result.logs.indices where result.logs[index].cycleID == nil && (result.logs[index].cycleStartDate.isEmpty || result.logs[index].cycleStartDate == workspace.startDate) {
                result.logs[index].cycleID = previousID
                result.logs[index].cycleStartDate = workspace.startDate
            }
        }
        result.cycleID = UUID().uuidString
        result.startDate = startDate
        for index in result.milestones.indices {
            let item = result.milestones[index]
            if item.dayOffset != nil && (item.fixedDate?.isEmpty ?? true) {
                // A day chosen for the old sprint's round, done or gone by, is not the new one's.
                if item.completed || (item.movedDate.map { $0 < startDate } ?? false) { result.milestones[index].movedDate = nil }
                result.milestones[index].completed = false
                // External records must be reconciled explicitly by the connections workflow.
            }
        }
        try validate(result)
        return result
    }
    /// Corrects a Day 1 that was typed wrongly: the same cycle with another first day. Ticks, links and
    /// earlier cycles stay, and day-based dates follow on their own.
    public static func correctingStart(_ workspace: HealthWorkspace, startDate: String) throws -> HealthWorkspace {
        guard date(startDate) != nil else { throw HealthValidationError.invalid("Choose a valid start date.") }
        guard !workspace.startDate.isEmpty else { throw HealthValidationError.invalid("There is no start date to correct yet.") }
        try validate(workspace)
        guard startDate != workspace.startDate else { return workspace }
        var result = workspace
        // An unnamed cycle is known by its first day, in its reminders' links and its history.
        let cycle = workspace.cycleID ?? workspace.startDate
        result.cycleID = cycle
        result.startDate = startDate
        for index in result.logs.indices where isCurrentCycle(workspace.logs[index], in: workspace) {
            result.logs[index].cycleID = cycle
            result.logs[index].cycleStartDate = startDate
        }
        try validate(result)
        return result
    }
    public static func validate(_ workspace: HealthWorkspace) throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw HealthValidationError.invalid(message) }
        }
        func validDate(_ text: String) -> Bool { text.isEmpty || date(text) != nil }
        func validTime(_ text: String) -> Bool {
            if text.isEmpty { return true }
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let hour = Int(parts[0]), let minute = Int(parts[1]) else { return false }
            return (0...23).contains(hour) && (0...59).contains(minute)
        }
        func ids(_ values: [String]) -> Bool { values.allSatisfy { !$0.isEmpty } && Set(values).count == values.count }
        try require(validDate(workspace.startDate), "Health start date must be YYYY-MM-DD.")
        try require((1...3660).contains(workspace.durationDays), "Health cycle length must be between 1 and 3660 days.")
        try require(ids(workspace.habits.map(\.id)) && ids(workspace.milestones.map(\.id)) && ids(workspace.logs.map(\.id)) && ids(workspace.referenceSections.map(\.id)) && ids(workspace.archivedCycles.map(\.id)), "Health records need unique, nonempty IDs.")
        for habit in workspace.habits {
            try require(validTime(habit.time), "Routine time must be HH:mm.")
            try require(habit.weekdays.allSatisfy { (1...7).contains($0) }, "Routine weekdays must be Sunday 1 through Saturday 7.")
            try require(habit.durationMinutes.map { HealthHabit.durationRange.contains($0) } ?? true, "Routine length must be from 5 to 600 minutes.")
        }
        for milestone in workspace.milestones {
            try require(validDate(milestone.fixedDate ?? "") && validDate(milestone.movedDate ?? "") && validTime(milestone.time), "Milestone date or time is invalid.")
            try require(milestone.dayOffset.map { (0...36599).contains($0) } ?? true, "Milestone day offset must be nonnegative and within 100 years.")
        }
        for log in workspace.logs {
            try require(!log.date.isEmpty && validDate(log.date) && validDate(log.cycleStartDate), "Measurement date must be YYYY-MM-DD.")
            let positive = [log.weightKg, log.muscleKg, log.systolicBP, log.diastolicBP].compactMap { $0 }
            try require(positive.allSatisfy { $0.isFinite && $0 > 0 }, "Entered measurements must be finite and positive; leave unknown values blank.")
            try require(log.bodyFatPercent.map { $0.isFinite && (0...100).contains($0) } ?? true, "Body fat must be from 0 to 100 percent.")
            try require(log.sleepHours.map { $0.isFinite && (0...24).contains($0) } ?? true, "Sleep must be from 0 to 24 hours.")
            try require(log.steps.map { $0 >= 0 } ?? true, "Steps cannot be negative.")
        }
        for archive in workspace.archivedCycles {
            try require(!archive.startDate.isEmpty && validDate(archive.startDate) && (1...3660).contains(archive.durationDays), "Archived cycle date or duration is invalid.")
        }
    }
}

/// A restart that can still be taken back, held in memory only.
public struct HealthRestartUndo: Equatable, Sendable {
    public let before: HealthWorkspace
    public let after: HealthWorkspace
    public init(before: HealthWorkspace, after: HealthWorkspace) { self.before = before; self.after = after }

    /// While the cycle the restart started is still the current one. A first start has nothing before it.
    public func applies(to current: HealthWorkspace) -> Bool {
        !before.startDate.isEmpty && current.cycleID == after.cycleID && after.cycleID != before.cycleID
    }

    /// The old cycle again, with its ticks. Blocks, checkpoints and ticks changed since the restart stay.
    public func undone(_ current: HealthWorkspace) throws -> HealthWorkspace {
        guard applies(to: current) else { throw HealthValidationError.invalid("The sprint has changed since, so there is nothing to undo.") }
        var result = current
        result.startDate = before.startDate
        result.cycleID = before.cycleID
        let added = Set(after.archivedCycles.map(\.id)).subtracting(before.archivedCycles.map(\.id))
        result.archivedCycles.removeAll { added.contains($0.id) }
        for old in before.logs {
            guard let index = result.logs.firstIndex(where: { $0.id == old.id }) else { continue }
            result.logs[index].cycleID = old.cycleID
            result.logs[index].cycleStartDate = old.cycleStartDate
        }
        for old in before.milestones where old.dayOffset != nil && (old.fixedDate?.isEmpty ?? true) {
            guard let index = result.milestones.firstIndex(where: { $0.id == old.id }) else { continue }
            if old.completed { result.milestones[index].completed = true }
            // Applying after the restart can link a new reminder: beside one finished in Apple's app, ticked
            // here or not, or for a recorded checkpoint that never had one and was unticked by the restart.
            // Going back to what was linked, for the second also when that was nothing, leaves the new one
            // to be offered for removal rather than moved and completed (29 Dec 2026). An unticked checkpoint
            // that had none keeps the new one: Apply would make it anyway.
            if old.completed || !(old.reminderID ?? "").isEmpty { result.milestones[index].reminderID = old.reminderID }
            // A calendar block's link has no cycle, so Hub knows its own only by this saved id: a new one
            // stays linked, to be moved back or removed, and the old one is a past block or the same one.
            if (result.milestones[index].calendarEventID ?? "").isEmpty { result.milestones[index].calendarEventID = old.calendarEventID }
        }
        // The archive dropped above held the only copy of the old ticks, so what was removed since comes back.
        // Without links: Apply may have deleted its reminder or block, and a kept one is found by its Hub link.
        for (position, old) in before.milestones.enumerated() where !result.milestones.contains(where: { $0.id == old.id }) {
            var restored = old
            restored.reminderID = nil
            restored.calendarEventID = nil
            result.milestones.insert(restored, at: min(position, result.milestones.count))
            result.removedCheckpointIDs?.removeAll { $0 == old.id }
        }
        if let cycle = after.cycleID { result.retiredCycleIDs = (result.retiredCycleIDs ?? []) + [cycle] }
        try HealthEngine.validate(result)
        return result
    }
}

extension HealthWorkspace {
    /// Checkpoints this plan knows it once had and no longer has.
    public var droppedCheckpointIDs: Set<String> {
        Set(removedCheckpointIDs ?? []).union(archivedCycles.flatMap { $0.milestones.map(\.id) }).subtracting(milestones.map(\.id))
    }
    /// The names a finished or undone cycle may carry in a reminder's link. Never the current one, so
    /// a cycle of another device that this plan does not know is not in it either.
    public var endedCycleKeys: Set<String> {
        Set(archivedCycles.flatMap { [$0.cycleID, $0.startDate].compactMap { $0 } })
            .union(retiredCycleIDs ?? []).subtracting([cycleID ?? startDate])
    }
}

extension HealthCycleArchive {
    /// The last day this cycle was planned to reach.
    public var endDate: String? {
        HealthEngine.endDate(in: HealthWorkspace(startDate: startDate, durationDays: durationDays))
    }
}
