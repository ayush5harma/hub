import EventKit
import Foundation
import Observation
import HubCore

/// Reads the Apple Reminders that to-dos link to (JourneyTask.reminderID) into a table the views
/// merge with LinkedTasks. It reuses HubScheduleService's EKEventStore and permission request, so
/// Hub keeps one store and one Reminders prompt. Refreshed on launch, when the app becomes active
/// (HubApp's scene phase) and on EKEventStoreChanged: the owner edits the reminder in
/// Reminders, never in Hub.
@MainActor @Observable
final class LinkedReminderStore {
    static let shared = LinkedReminderStore()

    private(set) var table = LinkedReminderTable()
    private(set) var authorization: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
    private(set) var lastError: String?
    @ObservationIgnored private var ids: [String] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private var events: EKEventStore { HubScheduleService.shared.events }

    var canAsk: Bool { authorization == .notDetermined }

    /// True when `task`'s date and tick come from its reminder right now.
    func isLive(_ task: JourneyTask) -> Bool { LinkedTasks.merge(task, source: table).isLive }

    /// Starts watching for changes and reads the reminders `tasks` link to now.
    func start(tasks: [JourneyTask]) {
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LinkedReminderStore.shared.refresh() }
            })
        }
        refresh(tasks: tasks)
    }

    /// Reads again; `tasks` replaces the list of linked ids when given.
    func refresh(tasks: [JourneyTask]? = nil) {
        if let tasks {
            ids = Array(Set(tasks.compactMap { $0.reminderID?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        }
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        guard authorization == .fullAccess else {
            setTable(LinkedReminderTable(hasAccess: false))
            return
        }
        var found: [String: LinkedReminderSnapshot] = [:]
        for id in ids {
            if let reminder = reminder(for: id) { found[id] = Self.snapshot(reminder) }
        }
        setTable(LinkedReminderTable(hasAccess: true, reminders: found))
    }

    /// Asks for Reminders access through the shared permission request, then reads again.
    func requestAccess() async {
        do {
            try await HubScheduleService.shared.permission(.reminder)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }

    /// Ticks or unticks the reminder itself, so a tick in Hub and in Reminders never disagree. False for one that
    /// repeats: a tick would roll it on to its next date, so nothing is written to it.
    func setCompleted(_ reminderID: String, _ completed: Bool) throws -> Bool {
        try HubScheduleService.shared.refuseIfUnsafe()
        guard let reminder = reminder(for: reminderID) else {
            throw HubScheduleError.message("The linked reminder could not be found.")
        }
        guard !reminder.hasRecurrenceRules else {
            refresh()
            return false
        }
        reminder.isCompleted = completed
        try events.save(reminder, commit: true)
        refresh()
        return true
    }

    /// The reminder's own page in the Reminders app; Reminders opens on its lists if the id is stale.
    static func openURL(for snapshot: LinkedReminderSnapshot?) -> URL? {
        guard let id = snapshot?.identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), !id.isEmpty else {
            return URL(string: "x-apple-reminderkit://")
        }
        return URL(string: "x-apple-reminderkit://REMCDReminder/\(id)")
    }

    /// External identifier first: the ids written into the plan come from
    /// calendarItemExternalIdentifier, which survives a sync to another device. The local
    /// calendarItemIdentifier is the second try (HubScheduleService stores that one).
    private func reminder(for id: String) -> EKReminder? {
        if let external = events.calendarItems(withExternalIdentifier: id).compactMap({ $0 as? EKReminder }).first {
            return external
        }
        return events.calendarItem(withIdentifier: id) as? EKReminder
    }

    private func setTable(_ next: LinkedReminderTable) {
        if next != table { table = next }
    }

    static func snapshot(_ reminder: EKReminder) -> LinkedReminderSnapshot {
        LinkedReminderSnapshot(identifier: reminder.calendarItemIdentifier, title: reminder.title ?? "",
                               dueDate: reminder.dueDateComponents.flatMap(day),
                               completed: reminder.isCompleted,
                               completedOn: reminder.completionDate.map(HealthEngine.dateString),
                               notes: reminder.notes, repeats: reminder.hasRecurrenceRules)
    }

    /// A due date as YYYY-MM-DD in the reminder's own calendar fields; a floating date has no time
    /// zone, so the fields are read as written rather than converted.
    private static func day(_ components: DateComponents) -> String? {
        if let year = components.year, let month = components.month, let day = components.day {
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        return Calendar.current.date(from: components).map(HealthEngine.dateString)
    }
}

extension PlanStore {
    /// The plan's to-dos with live reminder values merged in, for every page that shows them.
    var linkedTasks: [LinkedTask] { LinkedTasks.merge(data.tasks, source: LinkedReminderStore.shared.table) }

    /// Ticks a to-do. A to-do whose reminder Hub can read ticks the reminder too, since the live
    /// value wins on the next read; its own flag follows, so the fallback agrees. A repeating reminder is left as
    /// it is and only Hub's flag changes: the line returned says so.
    @discardableResult
    func setTaskComplete(_ taskID: String, _ complete: Bool) throws -> String? {
        guard let index = data.tasks.firstIndex(where: { $0.id == taskID }) else { return nil }
        let linked = LinkedTasks.merge(data.tasks[index], source: LinkedReminderStore.shared.table)
        var note: String?
        if linked.isLive, let id = data.tasks[index].reminderID,
           try !LinkedReminderStore.shared.setCompleted(id, complete), complete {
            note = LinkedTasks.repeatingNote
        }
        data.tasks[index].complete = complete
        data.tasks[index].tickedInHub = note == nil ? nil : true
        return note
    }
}
