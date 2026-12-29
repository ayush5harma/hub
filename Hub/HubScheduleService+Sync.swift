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
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            var items: [EKReminder] = []
            do {
                for list in calendars(.reminder) { items += try await reminderItems(in: list) }
                // The records are made only after the last wait, from the objects as the store has them now.
                reminders = items.map { reminder in
                    let record = syncRecord(reminder)
                    found["reminder/" + (record.externalID.isEmpty ? record.id : record.externalID)] = reminder
                    return record
                }
            } catch { reminders = nil }
        }
        var eventRecords: [LinkedSync.Record]?
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let now = Date(), lists = calendars(.event)
            // EventKit answers at most four years at a time.
            let from = HealthEngine.calendar.date(byAdding: .day, value: -365, to: now)!
            let through = HealthEngine.calendar.date(byAdding: .day, value: 1095, to: now)!
            let items = lists.isEmpty ? []
                : events.events(matching: events.predicateForEvents(withStart: from, end: through, calendars: lists))
            eventRecords = items.sorted { $0.startDate < $1.startDate }.map { event in
                let record = syncRecord(event, now: now)
                if !record.detached { found["calendar/" + (record.externalID.isEmpty ? record.id : record.externalID)] = event }
                return record
            }
        }
        syncItems = found
        return (reminders, eventRecords)
    }

    /// The plan's own day and time of an instant.
    private func planMoment(_ date: Date, allDay: Bool = false) -> LinkedMoment {
        // An all-day event is a day on this device's calendar, not an instant in the plan's zone.
        var calendar = allDay ? Calendar(identifier: .gregorian) : HealthEngine.calendar
        if allDay { calendar.timeZone = .current }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return LinkedMoment(day: String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0),
                            time: allDay ? nil : String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
    }

    /// A due date read by field: one without a time zone means what it says, one with another zone is that
    /// instant in the plan's.
    private func moment(_ parts: DateComponents?) -> LinkedMoment? {
        guard let parts, let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        let written = String(format: "%04d-%02d-%02d", year, month, day)
        guard let hour = parts.hour else { return LinkedMoment(day: written, time: nil) }
        let time = String(format: "%02d:%02d", hour, parts.minute ?? 0)
        guard let zone = parts.timeZone ?? parts.calendar?.timeZone, zone != HealthEngine.calendar.timeZone else {
            return LinkedMoment(day: written, time: time)
        }
        var source = Calendar(identifier: .gregorian)
        source.timeZone = zone
        return source.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: parts.minute ?? 0))
            .map { planMoment($0) }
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
            moment: planMoment(event.startDate, allDay: event.isAllDay), repeats: event.hasRecurrenceRules,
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
                    try apply(write, to: reminder, plan: plan)
                    try events.save(reminder, commit: false)
                } else if let event = item as? EKEvent, !event.hasRecurrenceRules, !event.isDetached {
                    apply(write, to: event)
                    try events.save(event, span: .thisEvent, commit: false)
                } else { continue }
                written.append(write)
            } catch { continue }
        }
        do { try events.commit() } catch { events.reset(); return [] }
        return written
    }

    private func apply(_ write: LinkedSync.Write, to reminder: EKReminder, plan: PlanData) throws {
        if let done = write.done { reminder.isCompleted = done }
        if let title = write.title {
            let amount = write.key.item.kind == .roadmap
                ? plan.financeWorkspace?.roadmap?.events.first { $0.id == write.key.item.id }?.amount : nil
            reminder.title = amount.map { "\(title) · \(HubFormat.fullRupees($0))" } ?? title
        }
        guard let moment = write.moment, let day = HealthEngine.date(moment.day) else { return }
        let date = HealthEngine.calendar.dateComponents([.year, .month, .day], from: day)
        if let time = moment.time, reminder.dueDateComponents?.hour != nil || reminder.dueDateComponents == nil,
           let due = HealthCalendarPlanner.dueDate(moment.day, time: time) {
            let schedule = try reminderSchedule(reminder, due: due, isNew: false)
            reminder.dueDateComponents = schedule.due
            reminder.startDateComponents = schedule.start
            reminder.alarms = schedule.alarms
            return
        }
        // Only the day changes: an all-day reminder stays all-day, a to-do keeps the time it had, and a
        // timed alert moves with the day.
        func moved(_ parts: DateComponents?) -> DateComponents? {
            guard var parts else { return nil }
            parts.year = date.year; parts.month = date.month; parts.day = date.day
            parts.weekday = nil; parts.yearForWeekOfYear = nil; parts.weekOfYear = nil
            return parts
        }
        let before = reminder.dueDateComponents.flatMap { parts in
            parts.year.flatMap { HealthEngine.calendar.date(from: DateComponents(year: $0, month: parts.month, day: parts.day)) }
        }
        let days = before.flatMap { HealthEngine.calendar.dateComponents([.day], from: $0, to: day).day } ?? 0
        reminder.dueDateComponents = moved(reminder.dueDateComponents) ?? date
        if reminder.startDateComponents != nil { reminder.startDateComponents = moved(reminder.startDateComponents) }
        reminder.alarms = reminder.alarms?.map { alarm in
            guard let at = alarm.absoluteDate,
                  let later = HealthEngine.calendar.date(byAdding: .day, value: days, to: at) else { return alarm }
            return EKAlarm(absoluteDate: later)
        }
    }

    /// A checkpoint block moved in place, keeping the length it had.
    private func apply(_ write: LinkedSync.Write, to event: EKEvent) {
        guard let moment = write.moment else { return }
        let length = event.endDate.timeIntervalSince(event.startDate)
        if event.isAllDay {
            var device = Calendar(identifier: .gregorian)
            device.timeZone = .current
            let parts = moment.day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let start = device.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return }
            event.startDate = start
            event.endDate = start.addingTimeInterval(length)
        } else if let time = moment.time, let start = HealthCalendarPlanner.dueDate(moment.day, time: time) {
            event.startDate = start
            event.endDate = start.addingTimeInterval(length)
        }
    }

    /// "Add it again" for one removed item, on the person's tap. A routine's series is made by the calendar
    /// preview like any new one, so this only forgets the removed one for it.
    func addAgain(_ key: LinkedKey, store: PlanStore) async throws {
        try await permission(key.app == .reminders ? .reminder : .event)
        store.data = LinkedSync.forgetting(store.data, key)
        let workspace = store.healthWorkspace
        guard key.item.kind != .routine, let moment = store.data.linkedMoment(key.item),
              let due = HealthCalendarPlanner.dueDate(moment.day, time: moment.time ?? "09:00") else { return }
        let milestone = workspace.milestones.first { $0.id == key.item.id }
        do {
            if key.app == .calendar {
                guard let milestone, let calendar = try preferred(.event, selectedID: store.connections.eventCalendarID) else {
                    throw HubScheduleError.message("No iCloud calendar named Calendar is available. Choose a calendar in Connections.")
                }
                let event = EKEvent(eventStore: events)
                event.calendar = calendar
                fill(event, for: milestone, due: due)
                try events.save(event, span: .thisEvent, commit: true)
                if let index = store.healthWorkspace.milestones.firstIndex(where: { $0.id == milestone.id }) {
                    store.healthWorkspace.milestones[index].calendarEventID = event.eventIdentifier
                }
            } else {
                let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID)
                    ?? destination(.reminder, resolvedID: nil)
                let reminder = EKReminder(eventStore: events)
                reminder.calendar = calendar
                let schedule = try reminderSchedule(reminder, due: due, isNew: true)
                reminder.dueDateComponents = schedule.due
                reminder.startDateComponents = schedule.start
                reminder.alarms = schedule.alarms
                switch key.item.kind {
                case .checkpoint:
                    guard let milestone else { return }
                    fill(reminder, for: milestone, workspace: workspace)
                case .roadmap:
                    guard let event = store.financeWorkspace.roadmap?.events.first(where: { $0.id == key.item.id }) else { return }
                    fill(reminder, for: event)
                case .todo:
                    guard let task = store.data.tasks.first(where: { $0.id == key.item.id }) else { return }
                    reminder.title = task.title
                    reminder.isCompleted = task.complete
                case .routine: return
                }
                try events.save(reminder, commit: true)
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
