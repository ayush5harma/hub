import Foundation
@preconcurrency import EventKit
import HubCore

/// EventKit for HubAppleSync. Every writable list and calendar is read, on the device (AppleReader), to find the
/// items Hub made or the plan links to; only those are ever written. Nothing is created here except by "Add it again",
/// and nothing is removed.
extension HubScheduleService: AppleRecords {
    func read(_ window: CalendarWindow?) async -> AppleSnapshot {
        let snapshot = await reader.read(window: window, only: Self.onlyTitle)
        var found: [String: LinkedSync.Record] = [:]
        for (app, records) in [(LinkedApp.reminders, snapshot.reminders), (.calendar, snapshot.events)] {
            for record in records ?? [] where !record.detached {
                let key = "\(app.rawValue)/\(record.externalID.isEmpty ? record.id : record.externalID)"
                if found[key] == nil { found[key] = record }
            }
        }
        syncRecords = found
        return snapshot
    }

    func present(_ keys: [LinkedKey], plan: PlanData, window: CalendarWindow?) async -> [LinkedKey: String] {
        await reader.present(keys, plan: plan, window: window, only: Self.onlyTitle)
    }

    /// The item a read saw, fetched again, and only while it still reads the same: one changed since is left for
    /// the next pass to see.
    private func current(_ seen: LinkedSync.Record, _ app: LinkedApp) -> EKCalendarItem? {
        let item: EKCalendarItem? = app == .reminders ? events.calendarItem(withIdentifier: seen.id)
            : events.event(withIdentifier: seen.id)
        guard let item, item.refresh() else { return nil }
        let now: LinkedSync.Record
        if let reminder = item as? EKReminder { now = AppleReader.record(reminder) }
        else if let event = item as? EKEvent { now = AppleReader.record(event, now: Date()) }
        else { return nil }
        return (now.moment, now.done, now.title, now.repeats, now.zone)
            == (seen.moment, seen.done, seen.title, seen.repeats, seen.zone) ? item : nil
    }

    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write] {
        let targets = writes.compactMap { write -> (LinkedSync.Write, EKCalendarItem)? in
            guard let link = plan.linkedState(write.key.app, write.key.item)?.link,
                  let seen = syncRecords["\(write.key.app.rawValue)/\(link)"],
                  let item = current(seen, write.key.app) else { return nil }
            // Never one that repeats, whatever the rules said: a tick would roll it on.
            guard !item.hasRecurrenceRules, (item as? EKEvent)?.isDetached != true else { return nil }
            return (write, item)
        }
        guard !targets.isEmpty, (try? saveBackup(kind: "sync", records: targets.map(\.1))) != nil else { return [] }
        pruneSyncBackups()
        var written: [LinkedSync.Write] = []
        for (write, item) in targets {
            do {
                if let reminder = item as? EKReminder {
                    apply(write, to: reminder, plan: plan)
                    try events.save(reminder, commit: false)
                } else if let event = item as? EKEvent {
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

    /// Automatic writes save what they replace as Apply does, but there are many more of them, so only the
    /// newest are kept (`LinkedSync.keptSyncBackups`).
    private func pruneSyncBackups() {
        let folder = scheduleBackupFolder
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.map { url in
            (name: url.lastPathComponent,
             made: (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for name in LinkedSync.prunable(dated) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    /// Only what differs is written. An item keeps its time zone (the rules write a time only where it is this
    /// device's), and alerts move with a new date; none is added or taken away.
    private func apply(_ write: LinkedSync.Write, to reminder: EKReminder, plan: PlanData) {
        if let done = write.done { reminder.isCompleted = done }
        if let title = write.title {
            let amount = write.key.item.kind == .roadmap
                ? plan.financeWorkspace?.roadmap?.events.first { $0.id == write.key.item.id }?.amount : nil
            reminder.title = amount.map { "\(title) · \(HubFormat.fullRupees($0))" } ?? title
        }
        guard let moment = write.moment,
              let due = LinkedSync.dueComponents(moment, replacing: reminder.dueDateComponents) else { return }
        let old = reminder.dueDateComponents.flatMap(LinkedSync.instant)
        reminder.dueDateComponents = due
        guard let old, let new = LinkedSync.instant(due) else { return }
        let shift = new.timeIntervalSince(old)
        if let start = reminder.startDateComponents, let was = LinkedSync.instant(start) {
            reminder.startDateComponents = LinkedSync.dueComponents(
                AppleReader.planMoment(was.addingTimeInterval(shift), zone: LinkedSync.zone(of: start)), replacing: start)
        }
        reminder.alarms = reminder.alarms?.map { alarm in
            guard let at = alarm.absoluteDate else { return alarm }
            return EKAlarm(absoluteDate: at.addingTimeInterval(shift))
        }
    }

    /// A checkpoint block moved in place, keeping the length it had.
    private func apply(_ write: LinkedSync.Write, to event: EKEvent) {
        guard let moment = write.moment,
              let start = LinkedSync.eventStart(moment, allDay: event.isAllDay, zone: event.timeZone) else { return }
        let length = event.endDate.timeIntervalSince(event.startDate)
        event.startDate = start
        event.endDate = start.addingTimeInterval(length)
    }

    /// Where a new one would go; nil when the person has to choose first.
    func destinationName(_ app: LinkedApp, store: PlanStore) -> String? {
        let connections = store.connections
        return (try? preferred(app == .reminders ? .reminder : .event,
                               selectedID: app == .reminders ? connections.reminderListID : connections.eventCalendarID))?.title
    }

    /// "Add it again" for one removed item, on the person's tap. It looks again first: one that is back is
    /// linked again, and none is made while its list or calendar cannot be seen. A routine's series is made by
    /// the calendar preview like any new one, so this only forgets the removed one for it. The plan forgets the
    /// old one only once the new one is saved. `listIsGone`: the person says the list or calendar was deleted.
    func addAgain(_ key: LinkedKey, store: PlanStore, listIsGone: Bool = false) async throws {
        // One at a time for an item: a second tap before the first is saved would make two.
        guard addingAgain.insert(key).inserted else { return }
        defer { addingAgain.remove(key) }
        try await permission(key.app == .reminders ? .reminder : .event)
        await HubAppleSync.shared.run(store: store)
        let window = LinkedSync.eventWindow(store.data, today: Date())
        let places = await reader.places(only: Self.onlyTitle)
        let there = await present([key], plan: store.data, window: window)
        switch LinkedSync.addAgain(store.data, key, stillThere: there[key] != nil, places: places, listIsGone: listIsGone) {
        case .backAlready:
            store.data = LinkedSync.relinked(store.data, key, place: there[key])
            return
        case .cannotCheck:
            throw HubScheduleError.message("Cannot be checked right now: the list or calendar it was in is not available. Nothing was made.")
        case .make: break
        }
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
                // Never a new list here: the person has not seen one named.
                guard let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID) else {
                    throw HubScheduleError.message("Choose a reminder list in Connections first. Nothing was made.")
                }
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
