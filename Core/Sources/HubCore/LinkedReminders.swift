import Foundation

/// What Hub read from the Apple Reminder a to-do links to (JourneyTask.reminderID), at the moment
/// it looked. The owner moves the reminder after each follow-up call, so these values are live:
/// Hub never copies them into the plan. Dates are YYYY-MM-DD like the rest of the plan.
public struct LinkedReminderSnapshot: Equatable, Sendable {
    /// EventKit's calendarItemIdentifier, which "Open in Reminders" needs.
    public var identifier: String
    public var title: String
    /// nil when the reminder has no due date.
    public var dueDate: String?
    public var completed: Bool
    public var completedOn: String?
    public var notes: String?
    public var repeats: Bool
    public init(identifier: String, title: String, dueDate: String? = nil, completed: Bool = false,
                completedOn: String? = nil, notes: String? = nil, repeats: Bool = false) {
        self.identifier = identifier; self.title = title; self.dueDate = dueDate; self.completed = completed
        self.completedOn = completedOn; self.notes = notes; self.repeats = repeats
    }
}

public enum LinkedReminderLookup: Equatable, Sendable {
    case found(LinkedReminderSnapshot)
    /// Hub can read Reminders and nothing has that identifier: deleted, or on another account.
    case missing
    /// Reminders access is denied or not yet asked for.
    case noAccess
}

/// Where linked reminders come from: EventKit in the app, a fake in tests.
public protocol LinkedReminderSource {
    func lookup(_ reminderID: String) -> LinkedReminderLookup
}

/// A source answered from a table read beforehand. The app fills one from EventKit on launch, on
/// becoming active and on EKEventStoreChanged, so a view render never touches EventKit.
public struct LinkedReminderTable: LinkedReminderSource, Equatable, Sendable {
    public var hasAccess: Bool
    public var reminders: [String: LinkedReminderSnapshot]
    public init(hasAccess: Bool = false, reminders: [String: LinkedReminderSnapshot] = [:]) {
        self.hasAccess = hasAccess; self.reminders = reminders
    }
    public func lookup(_ reminderID: String) -> LinkedReminderLookup {
        guard hasAccess else { return .noAccess }
        return reminders[reminderID].map(LinkedReminderLookup.found) ?? .missing
    }
}

/// Where a to-do's shown date and tick came from.
public enum LinkedTaskSource: Equatable, Sendable {
    /// No reminder is linked: the plan's own fields.
    case plan
    /// Read from the linked reminder just now.
    case reminder
    /// Linked, but the reminder is gone: the plan's own fields, with a note.
    case reminderMissing
    /// Linked, but Hub may not read Reminders: the plan's own fields, with a note.
    case noAccess
}

/// A to-do as the pages show it: `task` carries the live due date and completion when the
/// reminder was read, and the plan's own otherwise.
public struct LinkedTask: Sendable {
    public var task: JourneyTask
    public var source: LinkedTaskSource
    public var reminder: LinkedReminderSnapshot?
    /// The first lines of the reminder's notes, for the row and the detail.
    public var notesPreview: String?
    /// One short line saying why Hub's own date is shown, or that the reminder has no date.
    public var note: String?

    public var isLinked: Bool { source != .plan }
    public var isLive: Bool { source == .reminder }
}

public enum LinkedTasks {
    public static let previewLines = 2
    /// Said where a to-do was ticked in Hub and its repeating reminder was not.
    public static let repeatingNote = "The reminder repeats, so Hub left it as it is"
    /// Said once it no longer repeats and is still open there.
    public static let hubTickNote = "Ticked in Hub while the reminder repeated, and still open in Reminders. Tick it there, or untick it here."

    /// Live wins: a readable reminder's due date and completion replace the task's. A reminder
    /// without a due date keeps the task's own date (the owner cleared it, or never set one).
    /// Retired stays the plan's call: Reminders knows nothing of it.
    public static func merge(_ task: JourneyTask, source: (any LinkedReminderSource)?) -> LinkedTask {
        guard let id = task.reminderID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return LinkedTask(task: task, source: .plan)
        }
        switch source?.lookup(id) ?? .noAccess {
        case .noAccess:
            return LinkedTask(task: task, source: .noAccess, note: "Reminders access is off · showing Hub’s date")
        case .missing:
            return LinkedTask(task: task, source: .reminderMissing, note: "Linked reminder not found · showing Hub’s date")
        case .found(let reminder):
            var live = task
            // One that repeats is ticked in Hub alone, so Hub's own tick is the one shown, and it stays shown
            // when the repeat is turned off.
            let hubOnly = task.tickedInHub == true && task.complete && !reminder.completed
            live.complete = reminder.repeats || hubOnly ? task.complete : reminder.completed
            var note: String?
            if let due = reminder.dueDate, !due.isEmpty {
                live.dueDate = due
            } else {
                note = "The reminder has no date · showing Hub’s date"
            }
            if reminder.repeats && task.complete { note = repeatingNote }
            else if hubOnly { note = hubTickNote }
            return LinkedTask(task: live, source: .reminder, reminder: reminder,
                              notesPreview: preview(reminder.notes), note: note)
        }
    }

    public static func merge(_ tasks: [JourneyTask], source: (any LinkedReminderSource)?) -> [LinkedTask] {
        tasks.map { merge($0, source: source) }
    }

    /// The plan's tasks with live values in place, in the same order, for code that reads tasks.
    public static func effective(_ tasks: [JourneyTask], source: (any LinkedReminderSource)?) -> [JourneyTask] {
        merge(tasks, source: source).map(\.task)
    }

    /// The first `lines` non-empty lines of a reminder's notes, trimmed; nil when there are none.
    public static func preview(_ notes: String?, lines: Int = previewLines) -> String? {
        let kept = (notes ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(lines)
        return kept.isEmpty ? nil : kept.joined(separator: "\n")
    }
}
