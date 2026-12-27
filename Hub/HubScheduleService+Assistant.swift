import Foundation
@preconcurrency import EventKit
import HubCore

/// The Reminders and Calendar edits Ask Hub's actions and Hub's App Intents make on the iPhone
/// (both run on the phone, so a change never leaves it to be made). They reuse the
/// service's one EKEventStore, permission request and reminder schedule policy; only the lookups
/// and single-record edits below are new.
///
/// Calendar rule (owner, 26 Nov 2026): events go to the iCloud calendar named "Calendar", never to
/// "Family", and Hub never creates a calendar for them.
extension HubScheduleService {
    nonisolated static let personalCalendarTitle = HealthCalendarPlanner.automaticCalendarTitle

    /// What the calendar choice needs to know about one writable calendar, so the rule is testable
    /// without EventKit.
    struct CalendarCandidate: Equatable {
        let title: String
        let sourceTitle: String
        let isCalDAV: Bool
        let writable: Bool
    }

    /// The index of the iCloud "Calendar", or a message saying why there is none. Hub picks no
    /// stand-in: another account's "Calendar" or a new calendar would put events where the owner
    /// does not look.
    nonisolated static func personalCalendarIndex(in candidates: [CalendarCandidate]) -> Result<Int, HubScheduleError> {
        let matches = candidates.indices.filter {
            let c = candidates[$0]
            return c.writable && c.isCalDAV && HealthCalendarPlanner.isAutomaticTitle(c.title)
                && c.sourceTitle.localizedCaseInsensitiveContains("icloud")
        }
        switch matches.count {
        case 1: return .success(matches[0])
        case 0: return .failure(.message("Hub adds events only to your iCloud calendar named “Calendar”, and it was not found. Check Settings > Apps > Calendar > Accounts."))
        default: return .failure(.message("Several iCloud calendars are named “Calendar”. Rename the extra one so Hub knows which to use."))
        }
    }

    func personalCalendar() async throws -> EKCalendar {
        try await permission(.event)
        let calendars = events.calendars(for: .event)
        let candidates = calendars.map {
            CalendarCandidate(title: $0.title, sourceTitle: $0.source?.title ?? "", isCalDAV: $0.source?.sourceType == .calDAV,
                              writable: $0.allowsContentModifications)
        }
        return calendars[try Self.personalCalendarIndex(in: candidates).get()]
    }

    // MARK: Reminders

    /// External identifier first (what the plan stores, stable across devices), then the local one,
    /// as LinkedReminderStore reads them.
    func assistantReminder(_ id: String) -> EKReminder? {
        if let external = events.calendarItems(withExternalIdentifier: id).compactMap({ $0 as? EKReminder }).first {
            return external
        }
        return events.calendarItem(withIdentifier: id) as? EKReminder
    }

    private func requireReminder(_ id: String) async throws -> EKReminder {
        try await permission(.reminder)
        guard let reminder = assistantReminder(id) else {
            throw HubScheduleError.message("That reminder could not be found in Reminders; it may have been deleted.")
        }
        return reminder
    }

    /// Moves a reminder's due (and start) to `due` under the service's schedule policy: relative
    /// alerts kept, a timed alert moved with it, repeating and location reminders refused.
    @discardableResult
    func rescheduleReminder(_ id: String, due: Date) async throws -> String {
        let reminder = try await requireReminder(id)
        let schedule = try reminderSchedule(reminder, due: due, isNew: false)
        reminder.dueDateComponents = schedule.due
        reminder.startDateComponents = schedule.start
        reminder.alarms = schedule.alarms
        try save(reminder)
        LinkedReminderStore.shared.refresh()
        return reminder.title ?? "Reminder"
    }

    @discardableResult
    func completeReminder(_ id: String) async throws -> String {
        let reminder = try await requireReminder(id)
        reminder.isCompleted = true
        try save(reminder)
        LinkedReminderStore.shared.refresh()
        return reminder.title ?? "Reminder"
    }

    /// Adds `note` as a new dated line under the reminder's notes; nothing already there changes.
    @discardableResult
    func appendReminderNote(_ id: String, note: String, today: String) async throws -> String {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw HubScheduleError.message("There is no note to add.") }
        let reminder = try await requireReminder(id)
        reminder.notes = Self.appending(text, to: reminder.notes, on: today)
        try save(reminder)
        LinkedReminderStore.shared.refresh()
        return reminder.title ?? "Reminder"
    }

    /// A new reminder in Hub's chosen list (the same list AddHubReminderIntent uses), else Reminders'
    /// default list; unlike that intent it keeps the notes Ask Hub proposed. It never creates a list.
    func createAssistantReminder(title: String, due: Date?, notes: String?) async throws -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HubScheduleError.message("A reminder needs a title.") }
        try await permission(.reminder)
        guard let list = try preferred(.reminder, selectedID: PlanStore.shared.connections.reminderListID)
                ?? events.defaultCalendarForNewReminders() else {
            throw HubScheduleError.message("No Reminders list is available. Choose one in Hub's Connections.")
        }
        let reminder = EKReminder(eventStore: events)
        reminder.calendar = list
        reminder.title = title
        reminder.notes = notes.map { "\($0)\n\nAdded by Ask Hub." } ?? "Added by Ask Hub."
        if let due {
            let schedule = try reminderSchedule(reminder, due: due, isNew: true)
            reminder.dueDateComponents = schedule.due
            reminder.alarms = schedule.alarms
        }
        try save(reminder)
        let when = due.map { " for \(HubAssistantMoment.displayDay(HealthEngine.dateString($0)))" } ?? ""
        return "Added ‘\(title)’ to \(list.title)\(when)."
    }

    nonisolated static func appending(_ note: String, to existing: String?, on day: String) -> String {
        let line = "\(day): \(note)"
        guard let existing = existing?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty else { return line }
        return existing + "\n" + line
    }

    // MARK: Calendar

    /// A new event in the iCloud "Calendar". A whole-day event runs from `start`'s day to `end`'s day.
    @discardableResult
    func createPersonalEvent(title: String, start: Date, end: Date, allDay: Bool, notes: String?) async throws -> EKEvent {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HubScheduleError.message("An event needs a title.") }
        try Self.checkSpan(start: start, end: end, allDay: allDay)
        let calendar = try await personalCalendar()
        let event = EKEvent(eventStore: events)
        event.calendar = calendar
        event.title = title
        event.notes = notes
        event.timeZone = HealthEngine.calendar.timeZone
        event.isAllDay = allDay
        event.startDate = start
        event.endDate = end
        do { try events.save(event, span: .thisEvent, commit: true) } catch { events.reset(); throw error }
        return event
    }

    /// Moves one occurrence; an event in "Family" is refused, as Hub never writes there.
    @discardableResult
    func moveEvent(_ id: String, start: Date, end: Date, allDay: Bool) async throws -> EKEvent {
        try Self.checkSpan(start: start, end: end, allDay: allDay)
        try await permission(.event)
        guard let event = assistantEvent(id) else { throw HubScheduleError.message("That calendar event could not be found; it may have been deleted.") }
        guard !HealthCalendarPlanner.isExcluded(event.calendar?.title ?? "") else {
            throw HubScheduleError.message("That event is in the Family calendar, which Hub never changes. Move it in Calendar.")
        }
        guard event.calendar?.allowsContentModifications == true else {
            throw HubScheduleError.message("That event's calendar is read only.")
        }
        event.isAllDay = allDay
        event.startDate = start
        event.endDate = end
        do { try events.save(event, span: .thisEvent, commit: true) } catch { events.reset(); throw error }
        return event
    }

    /// External identifier first, then the local one, as for reminders.
    func assistantEvent(_ id: String) -> EKEvent? {
        events.calendarItems(withExternalIdentifier: id).compactMap({ $0 as? EKEvent }).first ?? events.event(withIdentifier: id)
    }

    /// The calendar each of `ids` is in, for Siri's list of events (HubVoiceCatalog), so one in
    /// Family is never offered. Only with Calendar access already given: a list must not prompt.
    func linkedEventCalendarTitles(_ ids: [String]) -> [String: String] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [:] }
        var titles: [String: String] = [:]
        for id in ids {
            if let title = assistantEvent(id)?.calendar?.title { titles[id] = title }
        }
        return titles
    }

    static func checkSpan(start: Date, end: Date, allDay: Bool) throws {
        guard allDay ? end >= start : end > start else {
            throw HubScheduleError.message("The event must end after it starts.")
        }
    }

    private func save(_ reminder: EKReminder) throws {
        do { try events.save(reminder, commit: true) } catch { events.reset(); throw error }
    }
}
