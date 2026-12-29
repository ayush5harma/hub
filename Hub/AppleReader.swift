import Foundation
@preconcurrency import EventKit
import HubCore

/// What one sync pass found.
struct AppleSnapshot: Sendable {
    /// nil for an app Hub may not read, or with no list or calendar at all.
    var reminders: [LinkedSync.Record]?
    var events: [LinkedSync.Record]?
    /// The identifiers of the lists and calendars that can be seen now.
    var places: Set<String> = []
}

typealias CalendarWindow = (from: Date, through: Date)

/// Reads Reminders and Calendar for a sync pass, on a store of its own and off the main thread, so that a plan
/// edit never waits on a calendar. Only values leave it; what is written is fetched again by HubScheduleService.
actor AppleReader {
    private let store = EKEventStore()

    /// `only`: a debug launch confined to the lists and calendar of one title. `window`: the days of calendar
    /// that can hold a block or series of the plan (`LinkedSync.eventWindow`); nil reads no events. `rules`: the
    /// plan's names, for the calendars left alone.
    func read(window: CalendarWindow?, only: String?, rules: HubCalendarRules) async -> AppleSnapshot {
        store.reset()
        var snapshot = AppleSnapshot()
        snapshot.places = places(only: only)
        // No list at all is iCloud switched off or not yet loaded, never everything deleted.
        let lists = writable(.reminder, only: only)
        if !lists.isEmpty {
            var records: [LinkedSync.Record]? = []
            for list in lists {
                guard let found = await self.records(in: list) else { records = nil; break }
                records? += found
            }
            snapshot.reminders = records
        }
        let destinations = writable(.event, only: only).filter { !rules.isLeftAlone($0.title) }
        if !destinations.isEmpty {
            guard let window else { snapshot.events = []; return snapshot }
            let now = Date()
            let items = store.events(matching: store.predicateForEvents(withStart: window.from, end: window.through,
                                                                        calendars: destinations))
            snapshot.events = items.sorted { $0.startDate < $1.startDate }.map { Self.record($0, now: now) }
        }
        return snapshot
    }

    /// The identifiers of the lists and calendars that can be seen now.
    func places(only: String?) -> Set<String> {
        Set((calendars(.reminder, only: only) + calendars(.event, only: only)).map(\.calendarIdentifier))
    }

    /// Which of the items not among those read exist all the same: moved to a list Hub does not read, given
    /// another link or dated outside the days read. With each, the identifier of the list or calendar it is in,
    /// so that losing that one later is not read as a removal.
    func present(_ keys: [LinkedKey], plan: PlanData, window: CalendarWindow?, only: String?) -> [LinkedKey: String] {
        var result: [LinkedKey: String] = [:]
        for key in keys {
            let lookup = LinkedSync.lookups(plan, key)
            let byIdentifier = lookup.identifiers.lazy.compactMap { identifier -> EKCalendarItem? in
                var found: [EKCalendarItem] = self.store.calendarItems(withExternalIdentifier: identifier)
                if let item = self.store.calendarItem(withIdentifier: identifier) { found.append(item) }
                if key.app == .calendar, let event = self.store.event(withIdentifier: identifier) { found.append(event) }
                return found.first { item in
                    (key.app == .reminders ? item is EKReminder : item is EKEvent)
                        && (only == nil || item.calendar?.title == only)
                        // False for one deleted since the store first handed it out.
                        && item.refresh()
                }
            }.first
            if let byIdentifier {
                result[key] = byIdentifier.calendar?.calendarIdentifier ?? ""
                continue
            }
            // A series has no identifier in the plan. Its coming days, in any calendar, say it is still there;
            // the past ones a removal leaves behind do not.
            let everywhere = calendars(.event, only: only)
            guard let link = lookup.url, let window, !everywhere.isEmpty else { continue }
            let now = Date()
            let coming = store.events(matching: store.predicateForEvents(withStart: now, end: max(window.through, now.addingTimeInterval(86_400)),
                                                                         calendars: everywhere))
                .first { $0.url?.absoluteString == link && $0.startDate >= now && !$0.isDetached }
            if let coming { result[key] = coming.calendar?.calendarIdentifier ?? "" }
        }
        return result
    }

    /// Every list or calendar of a kind that can be seen, when Hub may read it. Never asks for access.
    private func calendars(_ type: EKEntityType, only: String?) -> [EKCalendar] {
        guard EKEventStore.authorizationStatus(for: type) == .fullAccess else { return [] }
        return store.calendars(for: type).filter { only == nil || $0.title == only }
    }

    /// The ones whose items are read and written: `HubScheduleService.calendars` by the same rule.
    private func writable(_ type: EKEntityType, only: String?) -> [EKCalendar] {
        calendars(type, only: only).filter(\.allowsContentModifications)
    }

    private func records(in list: EKCalendar) async -> [LinkedSync.Record]? {
        let predicate = store.predicateForReminders(in: [list])
        return await withCheckedContinuation { continuation in
            // EventKit answers on its own queue; an isolated closure would trap there.
            let done: @Sendable ([EKReminder]?) -> Void = { continuation.resume(returning: $0?.map(Self.record)) }
            store.fetchReminders(matching: predicate, completion: done)
        }
    }

    /// The day and time an instant reads as in the item's own zone. An all-day event is a day on this device's
    /// calendar.
    static func planMoment(_ date: Date, allDay: Bool = false, zone: TimeZone? = nil) -> LinkedMoment {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = allDay ? .current : zone ?? HealthEngine.calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return LinkedMoment(day: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0),
                            time: allDay ? nil : String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
    }

    /// A due date read by field, as written: the time the person sees in the zone it was saved in.
    static func moment(_ parts: DateComponents?) -> LinkedMoment? {
        guard let parts, let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return LinkedMoment(day: String(format: "%04d-%02d-%02d", year, month, day),
                            time: parts.hour.map { String(format: "%02d:%02d", $0, parts.minute ?? 0) })
    }

    static func record(_ reminder: EKReminder) -> LinkedSync.Record {
        LinkedSync.Record(
            id: reminder.calendarItemIdentifier, externalID: reminder.calendarItemExternalIdentifier ?? "",
            url: reminder.url?.absoluteString ?? "", title: reminder.title ?? "",
            moment: moment(reminder.dueDateComponents), done: reminder.isCompleted,
            doneByHub: reminder.isCompleted && reminder.notes?.hasSuffix(HubScheduleService.completedByHub) == true,
            repeats: reminder.hasRecurrenceRules, zone: LinkedSync.zone(of: reminder.dueDateComponents)?.identifier,
            place: reminder.calendar?.calendarIdentifier ?? "", modified: reminder.lastModifiedDate)
    }

    static func record(_ event: EKEvent, now: Date) -> LinkedSync.Record {
        LinkedSync.Record(
            id: event.eventIdentifier ?? "", externalID: event.calendarItemExternalIdentifier ?? "",
            url: event.url?.absoluteString ?? "", title: event.title ?? "",
            moment: planMoment(event.startDate, allDay: event.isAllDay, zone: event.timeZone), repeats: event.hasRecurrenceRules,
            detached: event.isDetached, started: event.startDate < now, zone: event.isAllDay ? nil : event.timeZone?.identifier,
            place: event.calendar?.calendarIdentifier ?? "", modified: event.lastModifiedDate)
    }
}
