import Foundation
@preconcurrency import EventKit
import HubCore

/// EventKit for HubAppleSync. Every writable list and calendar is read, on the device, to find the items Hub
/// made or the plan links to; only those are ever written. Nothing is created here except by "Add it again",
/// and nothing is removed.
extension HubScheduleService: AppleRecords {
    func read() async -> (reminders: [LinkedSync.Record]?, events: [LinkedSync.Record]?) {
        var reminders: [LinkedSync.Record]?
        var found: [String: EKCalendarItem] = [:]
        // No list at all is iCloud switched off or not yet loaded, never everything deleted.
        let reminderLists = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess ? calendars(.reminder) : []
        if !reminderLists.isEmpty {
            var items: [EKReminder] = []
            do {
                for list in reminderLists { items += try await reminderItems(in: list) }
                // The records are made only after the last wait, from the objects as the store has them now.
                reminders = items.map { reminder in
                    let record = syncRecord(reminder)
                    found["reminder/" + (record.externalID.isEmpty ? record.id : record.externalID)] = reminder
                    return record
                }
            } catch { reminders = nil }
        }
        var eventRecords: [LinkedSync.Record]?
        let lists = EKEventStore.authorizationStatus(for: .event) == .fullAccess ? calendars(.event) : []
        if !lists.isEmpty {
            let now = Date()
            // EventKit answers at most four years at a time.
            let from = HealthEngine.calendar.date(byAdding: .day, value: -365, to: now)!
            let through = HealthEngine.calendar.date(byAdding: .day, value: 1095, to: now)!
            let items = events.events(matching: events.predicateForEvents(withStart: from, end: through, calendars: lists))
            eventRecords = items.sorted { $0.startDate < $1.startDate }.map { event in
                let record = syncRecord(event, now: now)
                if !record.detached { found["calendar/" + (record.externalID.isEmpty ? record.id : record.externalID)] = event }
                return record
            }
        }
        syncItems = found
        return (reminders, eventRecords)
    }

    /// An item looked up by identifier wherever it is, so that one moved to a list Hub does not read, given
    /// another link or dated outside the range read is not taken for deleted.
    func stillThere(_ key: LinkedKey, plan: PlanData) -> Bool {
        var identifiers = [plan.linkedState(key.app, key.item)?.link]
        switch key.item.kind {
        case .checkpoint:
            let milestone = plan.healthWorkspace?.milestones.first { $0.id == key.item.id }
            identifiers.append(key.app == .reminders ? milestone?.reminderID : milestone?.calendarEventID)
        case .todo: identifiers.append(plan.tasks.first { $0.id == key.item.id }?.reminderID)
        case .routine, .roadmap: break
        }
        return identifiers.compactMap { $0 }.filter { !$0.isEmpty }.contains { identifier in
            var found: [EKCalendarItem] = events.calendarItems(withExternalIdentifier: identifier)
            if let item = events.calendarItem(withIdentifier: identifier) { found.append(item) }
            if key.app == .calendar, let event = events.event(withIdentifier: identifier) { found.append(event) }
            return found.contains { item in
                (key.app == .reminders ? item is EKReminder : item is EKEvent)
                    && (Self.onlyTitle == nil || item.calendar?.title == Self.onlyTitle)
                    // False for one deleted since the store first handed it out.
                    && item.refresh()
            }
        }
    }

    /// The day and time an instant reads as in the item's own zone, so that travelling changes nothing. An
    /// all-day event is a day on this device's calendar.
    func planMoment(_ date: Date, allDay: Bool = false, zone: TimeZone? = nil) -> LinkedMoment {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = allDay ? .current : zone ?? HealthEngine.calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return LinkedMoment(day: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0),
                            time: allDay ? nil : String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
    }

    /// A due date read by field, as written: the time the person sees, whatever zone it was saved in.
    func moment(_ parts: DateComponents?) -> LinkedMoment? {
        guard let parts, let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return LinkedMoment(day: String(format: "%04d-%02d-%02d", year, month, day),
                            time: parts.hour.map { String(format: "%02d:%02d", $0, parts.minute ?? 0) })
    }

    private func syncRecord(_ reminder: EKReminder) -> LinkedSync.Record {
        LinkedSync.Record(
            id: reminder.calendarItemIdentifier, externalID: reminder.calendarItemExternalIdentifier ?? "",
            url: reminder.url?.absoluteString ?? "", title: reminder.title ?? "",
            moment: moment(reminder.dueDateComponents), done: reminder.isCompleted,
            doneByHub: reminder.isCompleted && reminder.notes?.hasSuffix(Self.completedByHub) == true,
            repeats: reminder.hasRecurrenceRules)
    }

    private func syncRecord(_ event: EKEvent, now: Date) -> LinkedSync.Record {
        LinkedSync.Record(
            id: event.eventIdentifier ?? "", externalID: event.calendarItemExternalIdentifier ?? "",
            url: event.url?.absoluteString ?? "", title: event.title ?? "",
            moment: planMoment(event.startDate, allDay: event.isAllDay, zone: event.timeZone), repeats: event.hasRecurrenceRules,
            detached: event.isDetached, started: event.startDate < now)
    }

    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write] {
        let targets = writes.compactMap { write -> (LinkedSync.Write, EKCalendarItem)? in
            guard let link = plan.linkedState(write.key.app, write.key.item)?.link,
                  let item = syncItems["\(write.key.app.rawValue)/\(link)"] else { return nil }
            return (write, item)
        }
        guard !targets.isEmpty, (try? saveBackup(kind: "sync", records: targets.map(\.1))) != nil else { return [] }
        var written: [LinkedSync.Write] = []
        for (write, item) in targets {
            do {
                if let reminder = item as? EKReminder {
                    apply(write, to: reminder, plan: plan)
                    try events.save(reminder, commit: false)
                } else if let event = item as? EKEvent, !event.hasRecurrenceRules, !event.isDetached {
                    apply(write, to: event)
                    try events.save(event, span: .thisEvent, commit: false)
                } else { continue }
                written.append(write)
            } catch {
                // Left changed in memory it would be read back as what Apple's app holds.
                item.reset()
            }
        }
        do { try events.commit() } catch { events.reset(); return [] }
        return written
    }

    /// Only what differs is written. Alerts move with the date and none is added or taken away.
    private func apply(_ write: LinkedSync.Write, to reminder: EKReminder, plan: PlanData) {
        if let done = write.done { reminder.isCompleted = done }
        if let title = write.title {
            let amount = write.key.item.kind == .roadmap
                ? plan.financeWorkspace?.roadmap?.events.first { $0.id == write.key.item.id }?.amount : nil
            reminder.title = amount.map { "\(title) · \(HubFormat.fullRupees($0))" } ?? title
        }
        guard let moment = write.moment, let ymd = Self.fields(moment.day) else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = reminder.dueDateComponents?.timeZone ?? HealthEngine.calendar.timeZone
        func instant(_ parts: DateComponents) -> Date? {
            calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day,
                                               hour: parts.hour, minute: parts.minute))
        }
        let old = reminder.dueDateComponents.flatMap(instant)
        var due = reminder.dueDateComponents ?? DateComponents()
        due.year = ymd.year; due.month = ymd.month; due.day = ymd.day
        due.weekday = nil; due.weekOfYear = nil; due.yearForWeekOfYear = nil
        // An all-day reminder stays all-day.
        if let time = Self.fields(time: moment.time), due.hour != nil || reminder.dueDateComponents == nil {
            due.hour = time.hour; due.minute = time.minute
            if reminder.dueDateComponents == nil { due.timeZone = calendar.timeZone }
        }
        reminder.dueDateComponents = due
        guard let old, let new = instant(due) else { return }
        let shift = calendar.dateComponents([.day, .hour, .minute], from: old, to: new)
        if var start = reminder.startDateComponents, let was = instant(start),
           let now = calendar.date(byAdding: shift, to: was) {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            start.year = parts.year; start.month = parts.month; start.day = parts.day
            if start.hour != nil { start.hour = parts.hour; start.minute = parts.minute }
            start.weekday = nil; start.weekOfYear = nil; start.yearForWeekOfYear = nil
            reminder.startDateComponents = start
        }
        reminder.alarms = reminder.alarms?.map { alarm in
            guard let at = alarm.absoluteDate, let later = calendar.date(byAdding: shift, to: at) else { return alarm }
            return EKAlarm(absoluteDate: later)
        }
    }

    /// A checkpoint block moved in place, in its own zone, keeping the length it had.
    private func apply(_ write: LinkedSync.Write, to event: EKEvent) {
        guard let moment = write.moment, let day = Self.fields(moment.day) else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = event.isAllDay ? .current : event.timeZone ?? HealthEngine.calendar.timeZone
        let time = event.isAllDay ? nil : Self.fields(time: moment.time)
        guard event.isAllDay || time != nil,
              let start = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                             hour: time?.hour, minute: time?.minute)) else { return }
        let length = event.endDate.timeIntervalSince(event.startDate)
        event.startDate = start
        event.endDate = start.addingTimeInterval(length)
    }

    private static func fields(_ day: String) -> (year: Int, month: Int, day: Int)? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? (parts[0], parts[1], parts[2]) : nil
    }

    private static func fields(time: String?) -> (hour: Int, minute: Int)? {
        let parts = (time ?? "").split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    /// "Add it again" for one removed item, on the person's tap. A routine's series is made by the calendar
    /// preview like any new one, so this only forgets the removed one for it. The plan forgets the old one only
    /// once the new one is saved.
    func addAgain(_ key: LinkedKey, store: PlanStore) async throws {
        try await permission(key.app == .reminders ? .reminder : .event)
        let forgotten = LinkedSync.forgetting(store.data, key)
        let workspace = store.healthWorkspace
        let moment = store.data.linkedMoment(key.item)
        let due = moment.flatMap { HealthCalendarPlanner.dueDate($0.day, time: $0.time ?? "09:00") }
        let milestone = workspace.milestones.first { $0.id == key.item.id }
        do {
            switch (key.item.kind, key.app) {
            case (.routine, _):
                store.data = forgotten
            case (_, .calendar):
                guard let milestone, let due else { return }
                guard let calendar = try preferred(.event, selectedID: store.connections.eventCalendarID) else {
                    throw HubScheduleError.message("No iCloud calendar named Calendar is available. Choose a calendar in Connections.")
                }
                let event = EKEvent(eventStore: events)
                event.calendar = calendar
                fill(event, for: milestone, due: due)
                try events.save(event, span: .thisEvent, commit: true)
                store.data = forgotten
                if let index = store.healthWorkspace.milestones.firstIndex(where: { $0.id == milestone.id }) {
                    store.healthWorkspace.milestones[index].calendarEventID = event.eventIdentifier
                }
            case (_, .reminders):
                let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID)
                    ?? destination(.reminder, resolvedID: nil)
                let reminder = EKReminder(eventStore: events)
                reminder.calendar = calendar
                if let due {
                    let schedule = try reminderSchedule(reminder, due: due, isNew: true)
                    reminder.dueDateComponents = schedule.due
                    reminder.startDateComponents = schedule.start
                    reminder.alarms = schedule.alarms
                }
                switch key.item.kind {
                case .checkpoint:
                    guard let milestone, due != nil else { return }
                    fill(reminder, for: milestone, workspace: workspace)
                case .roadmap:
                    guard due != nil, let event = store.financeWorkspace.roadmap?.events.first(where: { $0.id == key.item.id })
                    else { return }
                    fill(reminder, for: event)
                case .todo:
                    // A to-do may have no date of its own.
                    guard let task = store.data.tasks.first(where: { $0.id == key.item.id }) else { return }
                    reminder.title = task.title
                    reminder.isCompleted = task.complete
                case .routine: return
                }
                try events.save(reminder, commit: true)
                store.data = forgotten
                if key.item.kind == .checkpoint, let index = store.healthWorkspace.milestones.firstIndex(where: { $0.id == key.item.id }) {
                    store.healthWorkspace.milestones[index].reminderID = reminder.calendarItemIdentifier
                }
                if key.item.kind == .todo, let index = store.data.tasks.firstIndex(where: { $0.id == key.item.id }) {
                    store.data.tasks[index].reminderID = reminder.calendarItemExternalIdentifier ?? reminder.calendarItemIdentifier
                }
            }
        } catch { events.reset(); throw error }
    }
}
