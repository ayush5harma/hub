import Foundation
@preconcurrency import EventKit
import HubCore

/// The Reminders and Calendar edits Ask Hub's actions and Hub's App Intents make on the iPhone
/// (both run on the phone, so a change never leaves it to be made). They reuse the
/// service's one EKEventStore, permission request and reminder schedule policy; only the lookups
/// and single-record edits below are new.
///
/// Calendar rule: new events go where the plan says (`HubCalendarRules.newEventCalendar`), never to a calendar
/// it leaves alone, and Hub never creates a calendar for them.
extension HubScheduleService {
    func newEventCalendar() async throws -> EKCalendar {
        try await permission(.event)
        // A debug launch confined to one calendar stays in it here too.
        let calendars = events.calendars(for: .event).filter { Self.onlyTitle == nil || $0.title == Self.onlyTitle }
        let picked = try rules.newEventCalendar(calendars.map(Self.candidate),
                                                savedID: PlanStore.shared.connections.eventCalendarID,
                                                defaultID: events.defaultCalendarForNewEvents?.calendarIdentifier)
        guard let calendar = calendars.first(where: { $0.calendarIdentifier == picked.id }) else { throw noEventCalendar }
        return calendar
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

    /// A new event. A whole-day event runs from `start`'s day to `end`'s day.
    @discardableResult
    func createPersonalEvent(title: String, start: Date, end: Date, allDay: Bool, notes: String?) async throws -> EKEvent {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HubScheduleError.message("An event needs a title.") }
        try Self.checkSpan(start: start, end: end, allDay: allDay)
        let calendar = try await newEventCalendar()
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

    /// Moves one occurrence; an event in a calendar left alone is refused.
    @discardableResult
    func moveEvent(_ id: String, start: Date, end: Date, allDay: Bool) async throws -> EKEvent {
        try Self.checkSpan(start: start, end: end, allDay: allDay)
        try await permission(.event)
        guard let event = assistantEvent(id) else { throw HubScheduleError.message("That calendar event could not be found; it may have been deleted.") }
        let title = event.calendar?.title ?? ""
        guard !rules.isLeftAlone(title) else {
            throw HubScheduleError.message("That event is in the \(title) calendar, which Hub never changes. Move it in Calendar.")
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

    /// The calendar each of `ids` is in, for Siri's list of events (HubVoiceCatalog), so one in a
    /// calendar left alone is never offered. Only with Calendar access already given: a list must not prompt.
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
