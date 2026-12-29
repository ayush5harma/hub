import Foundation
import Observation
@preconcurrency import EventKit
import HubCore

struct HubScheduleDestination: Identifiable {
    let id: String
    let title: String
    /// The list's or calendar's own name, without the account.
    let name: String
}
struct HubSchedulePreviewRow: Identifiable, Equatable {
    let id: String
    let title: String
    let action: String
    let detail: String
    let revision: String
}
struct HubSchedulePreview: Identifiable {
    let id = UUID()
    let kind: String
    let destination: String
    let rows: [HubSchedulePreviewRow]
    let createdAt: Date
    var writableCount: Int { rows.filter { ["Create", "Update", "Replace future", "Remove future", "Remove", "Complete"].contains($0.action) }.count }
    /// Whether a sync asked for without the preview on screen (Siri) must stop: a match in doubt, or a
    /// removal, which is applied only where its title can be read first. A Check row changes nothing.
    var needsReview: Bool { rows.contains { ["Conflict", "Remove", "Remove future"].contains($0.action) } }
}

enum HubScheduleError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// All EventKit objects stay on the main actor. Fetch callbacks send only identifiers.
@MainActor @Observable
final class HubScheduleService {
    static let shared = HubScheduleService()
    // Internal rather than private: the card reminders (CardReminders.swift) reuse these helpers
    // from their own file, so the same permission, list choice, schedule and backup rules apply.
    let events = EKEventStore()
    var clinicalItemsConfirmed = false
    var reminderDestinations: [HubScheduleDestination] = []
    /// Every writable calendar that was read, those left alone included.
    var writableCalendarsRead: [HubScheduleDestination] = []
    var calendarDestinations: [HubScheduleDestination] {
        writableCalendarsRead.filter { !rules.isLeftAlone($0.name) }
    }
    /// The plan's names for calendars and lists (HubConnections).
    var rules: HubCalendarRules { PlanStore.shared.connections.calendarRules }
    private var preparedReminders: ReminderPlan?
    private var preparedCalendar: CalendarPlan?
    private var preparedRoadmap: RoadmapPlan?
    var preparedCards: CardRemindersPlan?
    /// What the last sync read found, by app and link, so that it can write to the same items.
    @ObservationIgnored var syncRecords: [String: LinkedSync.Record] = [:]
    @ObservationIgnored let reader = AppleReader()
    /// Items "Add it again" is making now.
    @ObservationIgnored var addingAgain: Set<LinkedKey> = []
    /// Debug builds only: `-HubScheduleOnly <title>` confines every list and calendar Hub sees to the ones of
    /// that title, so a test on a device cannot reach any other (EventKitLiveFlowTests).
    static let onlyTitle: String? = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-HubScheduleOnly"), index + 1 < arguments.count { return arguments[index + 1] }
        #endif
        return nil
    }()

    private struct ReminderOperation {
        let milestoneID: String
        let existing: EKReminder?
        let due: Date
        let row: HubSchedulePreviewRow
    }
    struct ReminderSchedule {
        let due: DateComponents
        let start: DateComponents?
        let alarms: [EKAlarm]?
    }
    private struct ReminderPlan {
        let preview: HubSchedulePreview
        let workspace: HealthWorkspace
        let selectedID: String
        /// Nil records the explicit preview intent to create a new Hub Health destination.
        let resolvedID: String?
        let clinicalConfirmed: Bool
        let operations: [ReminderOperation]
        /// Open reminders of removed checkpoints or earlier start dates.
        let removals: [EKReminder]
        /// To-dos' values an Undo held back.
        let waiting: [LinkedSync.Write]
    }
    private struct RoadmapOperation {
        let reminder: RoadmapReminder
        let existing: EKReminder?
    }
    private struct RoadmapPlan {
        let preview: HubSchedulePreview
        let roadmap: FinanceRoadmap
        let selectedID: String
        /// Nil records the explicit preview intent to create a new Hub list.
        let resolvedID: String?
        let operations: [RoadmapOperation]
        /// Hub-owned, still open reminders whose roadmap event is now done or skipped.
        let completions: [EKReminder]
    }
    private struct CalendarPlan {
        let preview: HubSchedulePreview
        let workspace: HealthWorkspace
        let selectedID: String
        /// Nil records the explicit preview intent to create a new Hub Health destination.
        let resolvedID: String?
        let clinicalConfirmed: Bool
        let additions: [HealthCalendarPlanner.RoutineAddition]
        /// Series to end from now on: how many, and what to delete for them, in order.
        let removedSeries: Int
        let removals: [(item: EKEvent, span: HealthCalendarPlanner.RemovalSpan)]
        let milestones: [(HealthMilestone, EKEvent?, Date)]
        /// Future checkpoint blocks of removed checkpoints.
        let leftovers: [EKEvent]
    }

    func loadReminderDestinations(store: PlanStore) async throws {
        try await permission(.reminder)
        let writable = calendars(.reminder)
        reminderDestinations = writable.map(Self.destinationRow)
        // Only a list found by name is saved; one that follows the default list stays Automatic.
        if store.connections.reminderListID.isEmpty, store.connections.calendarRules.reminderListByName,
           let selected = try preferred(.reminder, selectedID: "") {
            store.connections.reminderListID = selected.calendarIdentifier
        }
    }
    func loadCalendarDestinations(store: PlanStore) async throws {
        try await permission(.event)
        writableCalendarsRead = writableCalendars(.event).map(Self.destinationRow)
        // Only a calendar found by the plan's name is saved; with none, Automatic stays empty, and follows
        // the default calendar where the plan has no name.
        if store.connections.eventCalendarID.isEmpty, !store.connections.calendarRules.eventCalendarName.isEmpty,
           let selected = try preferred(.event, selectedID: "") {
            store.connections.eventCalendarID = selected.calendarIdentifier
        }
    }
    /// Why nothing may be written to Reminders or Calendar just now, or nil. The sample must leave nothing
    /// behind, and what stands in for a plan that cannot be read does not hold the person's calendar choices.
    static func refusal(for store: PlanStore) -> String? {
        if store.isSample { return "This is sample data. Start with your own plan to add reminders or calendar events." }
        if store.recovery != nil {
            return "Your saved plan could not be read, so nothing is changed in Reminders or Calendar. Open Hub to sort it out first."
        }
        return nil
    }
    func refuseIfUnsafe() throws {
        if let why = Self.refusal(for: .shared) { throw HubScheduleError.message(why) }
    }
    func permission(_ type: EKEntityType) async throws {
        // Every reminder and calendar flow that asks starts here; the others call `refuseIfUnsafe` themselves.
        try refuseIfUnsafe()
        let allowed: Bool = try await withCheckedThrowingContinuation { continuation in
            let completion: @Sendable (Bool, (any Error)?) -> Void = { allowed, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: allowed) }
            }
            if type == .reminder { events.requestFullAccessToReminders(completion: completion) }
            else { events.requestFullAccessToEvents(completion: completion) }
        }
        guard allowed else { throw HubScheduleError.message("Access was not granted. You can change Hub’s Reminders or Calendar access in \(HubDevice.name) Settings.") }
    }
    /// Writable lists or calendars, by title. A calendar the plan leaves alone is never one of them.
    func calendars(_ type: EKEntityType) -> [EKCalendar] {
        let writable = writableCalendars(type)
        guard type == .event else { return writable }
        let allowed = Set(rules.destinations(writable.map(Self.candidate)).map(\.id))
        return writable.filter { allowed.contains($0.calendarIdentifier) }
    }
    private func writableCalendars(_ type: EKEntityType) -> [EKCalendar] {
        events.calendars(for: type).filter(\.allowsContentModifications).sorted { $0.title < $1.title }
            .filter { Self.onlyTitle == nil || $0.title == Self.onlyTitle }
    }
    private static func destinationRow(_ calendar: EKCalendar) -> HubScheduleDestination {
        HubScheduleDestination(id: calendar.calendarIdentifier, title: "\(calendar.title) · \(calendar.source.title)",
                               name: calendar.title)
    }
    /// The title of the calendar a new event would go to now, for Ask Hub's card. Never prompts.
    func newEventCalendarTitle(_ connections: HubConnections) -> String? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let calendars = events.calendars(for: .event).filter { Self.onlyTitle == nil || $0.title == Self.onlyTitle }
        return try? connections.calendarRules.newEventCalendar(
            calendars.map(Self.candidate), savedID: connections.eventCalendarID,
            defaultID: events.defaultCalendarForNewEvents?.calendarIdentifier).title
    }
    /// The calendars' names for Connections, where access is already given. Not over the sample, whose
    /// screens are shown to others.
    func readCalendarsIfAllowed() {
        guard Self.refusal(for: .shared) == nil, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        writableCalendarsRead = writableCalendars(.event).map(Self.destinationRow)
    }
    static func candidate(_ calendar: EKCalendar) -> HubCalendarRules.Candidate {
        HubCalendarRules.Candidate(
            id: calendar.calendarIdentifier, title: calendar.title,
            isICloud: calendar.source?.sourceType == .calDAV && calendar.source?.title.localizedCaseInsensitiveContains("icloud") == true,
            writable: calendar.allowsContentModifications)
    }
    /// Why there is no calendar to put an event in.
    var noEventCalendar: HubScheduleError {
        let name = rules.eventCalendarName
        return .message(name.isEmpty ? "No calendar is available for new events. Choose a calendar in Connections."
                        : "No iCloud calendar named \(name) is available. Choose a calendar in Connections.")
    }
    func preferred(_ type: EKEntityType, selectedID: String) throws -> EKCalendar? {
        let available = calendars(type)
        if let only = Self.onlyTitle {
            guard available.count == 1 else { throw HubScheduleError.message("There is not exactly one list or calendar named \(only).") }
            return available[0]
        }
        if type == .event {
            let choice = try rules.destination(events.calendars(for: .event).map(Self.candidate), savedID: selectedID,
                                               defaultID: events.defaultCalendarForNewEvents?.calendarIdentifier)
            return choice.flatMap { picked in available.first { $0.calendarIdentifier == picked.id } }
        }
        let picked = try rules.reminderList(available.map { HubCalendarRules.List(id: $0.calendarIdentifier, title: $0.title) },
                                            savedID: selectedID,
                                            defaultID: events.defaultCalendarForNewReminders()?.calendarIdentifier)
        return picked.flatMap { id in available.first { $0.calendarIdentifier == id } }
    }
    private func createDestination(_ type: EKEntityType, resolveExisting: Bool = true) throws -> EKCalendar {
        if resolveExisting, let existing = try preferred(type, selectedID: "") { return existing }
        // Hub Health is retired as a calendar (owner, 26 Nov 2026); only a reminder list is ever made.
        guard type == .reminder else { throw noEventCalendar }
        let calendar = EKCalendar(for: type, eventStore: events)
        calendar.title = HubCalendarRules.ownListTitle
        let defaultSource = type == .reminder ? events.defaultCalendarForNewReminders()?.source : events.defaultCalendarForNewEvents?.source
        guard let source = defaultSource ?? events.sources.first(where: { $0.sourceType == .local || $0.sourceType == .calDAV }) else {
            throw HubScheduleError.message("No writable account is available. Create a list or calendar in Apple’s app and try again.")
        }
        calendar.source = source
        try events.saveCalendar(calendar, commit: false)
        return calendar
    }
    func reminderItems(in calendar: EKCalendar?) async throws -> [EKReminder] {
        guard let calendar else { return [] }
        let predicate = events.predicateForReminders(in: [calendar])
        let ids: [String]? = await withCheckedContinuation { continuation in
            events.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: reminders?.map(\.calendarItemIdentifier))
            }
        }
        guard let ids else { throw HubScheduleError.message("Reminders could not be read. No changes were made.") }
        return ids.compactMap { events.calendarItem(withIdentifier: $0) as? EKReminder }
    }
    private func marker(_ kind: String, _ id: String, cycle: String? = nil) -> URL {
        HealthCalendarPlanner.marker(kind, id, cycle: cycle)
    }
    private func isRelative(_ milestone: HealthMilestone) -> Bool {
        milestone.dayOffset != nil && (milestone.fixedDate?.isEmpty ?? true)
    }
    private func reminderMarker(_ milestone: HealthMilestone, workspace: HealthWorkspace) -> URL {
        marker("milestone", milestone.id, cycle: isRelative(milestone) ? (workspace.cycleID ?? workspace.startDate) : nil)
    }
    private func ownsMilestoneURL(_ url: URL?, milestone: HealthMilestone) -> Bool {
        guard let url else { return true } // An explicitly linked legacy reminder may predate Hub markers.
        let base = marker("milestone", milestone.id).absoluteString
        return url.absoluteString == base || url.absoluteString.hasPrefix(base + "/")
    }
    private func completedBeforeCurrentCycle(_ reminder: EKReminder, milestone: HealthMilestone, workspace: HealthWorkspace) -> Bool {
        isRelative(milestone) && reminder.isCompleted && reminder.url != reminderMarker(milestone, workspace: workspace)
            && ownsMilestoneURL(reminder.url, milestone: milestone)
    }
    func destination(_ type: EKEntityType, resolvedID: String?) throws -> EKCalendar {
        if let resolvedID {
            guard let calendar = try preferred(type, selectedID: resolvedID) else {
                throw HubScheduleError.message("The previewed destination is no longer available. Preview again.")
            }
            return calendar
        }
        // An automatic destination is never resolved for a second time during a write.
        return try createDestination(type, resolveExisting: false)
    }
    private func dueDate(_ date: String, time: String) -> Date? {
        HealthCalendarPlanner.dueDate(date, time: time)
    }
    /// Checkpoints use one explicit schedule policy, including recovery from a partially rebased record.
    /// No previous due date is needed: stale starts and absolute alerts are repaired on every apply.
    func reminderSchedule(_ reminder: EKReminder, due: Date, isNew: Bool) throws -> ReminderSchedule {
        var components = HealthEngine.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due)
        components.calendar = HealthEngine.calendar
        components.timeZone = HealthEngine.calendar.timeZone
        guard isNew || !reminder.hasRecurrenceRules else {
            throw HubScheduleError.message("This linked reminder repeats. Review its recurrence in Reminders; Hub will not reset it.")
        }
        let existing = isNew ? [] : (reminder.alarms ?? [])
        guard !existing.contains(where: { $0.structuredLocation != nil || $0.proximity != .none }) else {
            throw HubScheduleError.message("This reminder has a location alert. Its alerts, start and due dates are retained for review in Reminders.")
        }
        // Preserve relative offsets and all their alarm metadata. The preview explicitly replaces absolute time alerts.
        var alarms = try existing.filter { $0.absoluteDate == nil }.map { alarm -> EKAlarm in
            guard let copy = alarm.copy() as? EKAlarm else {
                throw HubScheduleError.message("An alert could not be copied safely. The reminder was retained.")
            }
            return copy
        }
        // An existing zero-offset alert already supplies the due-time notification; avoid adding a duplicate.
        if !alarms.contains(where: { $0.relativeOffset == 0 }) {
            if let previous = existing.first(where: { $0.absoluteDate != nil }) {
                guard let dueAlarm = previous.copy() as? EKAlarm else {
                    throw HubScheduleError.message("A timed alert could not be copied safely. The reminder was retained.")
                }
                dueAlarm.absoluteDate = due
                alarms.append(dueAlarm)
            } else {
                alarms.append(EKAlarm(absoluteDate: due))
            }
        }
        return ReminderSchedule(due: components, start: components, alarms: alarms)
    }
    func row(_ id: String, _ title: String, _ action: String, _ detail: String, revision: String = "") -> HubSchedulePreviewRow {
        HubSchedulePreviewRow(id: id, title: title, action: action, detail: detail, revision: revision)
    }
    func stamp(_ item: EKCalendarItem) -> String {
        // Include the schedule itself: some providers do not reliably advance lastModifiedDate.
        guard let bytes = try? JSONSerialization.data(withJSONObject: recordSnapshot(item), options: [.sortedKeys]) else {
            return UUID().uuidString // Unreadable metadata makes a preview stale rather than permitting a write.
        }
        return bytes.base64EncodedString()
    }

    /// With keeping in step off, what differs is said on the row Preview would show anyway.
    private func noted(_ rows: [HubSchedulePreviewRow], _ plan: PlanData, key: (String) -> LinkedKey?) -> [HubSchedulePreviewRow] {
        rows.map { row in
            guard let key = key(row.id), let note = LinkedSync.note(plan, key) else { return row }
            return HubSchedulePreviewRow(id: row.id, title: row.title, action: row.action,
                                         detail: "\(row.detail) \(note)", revision: row.revision)
        }
    }

    func previewHealthReminders(store: PlanStore) async throws -> HubSchedulePreview {
        try await permission(.reminder)
        // What was changed in Reminders is taken in first, so the preview never offers to write it back.
        await HubAppleSync.shared.run(store: store)
        try HealthEngine.validate(store.healthWorkspace)
        let workspace = store.healthWorkspace
        let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID)
        let reminders = try await reminderItems(in: calendar)
        var rows: [HubSchedulePreviewRow] = []
        var operations: [ReminderOperation] = []
        var unchanged: [(milestoneID: String, reminderID: String)] = []
        for milestone in workspace.milestones {
            let key = LinkedKey(.reminders, .checkpoint, milestone.id)
            if let found = LinkedSync.override(store.data, key) {
                rows.append(row(milestone.id, milestone.title, found.action, found.detail))
                if let id = milestone.reminderID { unchanged.append((milestone.id, id)) }
                continue
            }
            if milestone.requiresClinicalConfirmation && !clinicalItemsConfirmed {
                rows.append(row(milestone.id, milestone.title, "Skip", "Confirm current clinician instructions before including this item.")); continue
            }
            guard let day = HealthEngine.scheduledDate(for: milestone, in: workspace), let due = dueDate(day, time: milestone.time) else {
                rows.append(row(milestone.id, milestone.title, "Skip", "A valid date has not been set.")); continue
            }
            let url = reminderMarker(milestone, workspace: workspace)
            let marked = reminders.filter { $0.url == url }
            let legacyMarked = reminders.filter { $0.url == marker("milestone", milestone.id) }
            let identifierMatches = milestone.reminderID.map { id in
                reminders.filter { $0.calendarItemIdentifier == id || $0.calendarItemExternalIdentifier == id }
            } ?? []
            if identifierMatches.count > 1 {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The stored identifier matches several reminders. Resolve the ambiguity in Reminders.")); continue
            }
            let matchedID = identifierMatches.first
            // A completed reminder from a prior cycle may coexist with the current cycle's marker.
            let completedPriorCycle = matchedID.map {
                completedBeforeCurrentCycle($0, milestone: milestone, workspace: workspace)
            } ?? false
            if let matchedID, let markedItem = marked.first, matchedID.calendarItemIdentifier != markedItem.calendarItemIdentifier, !completedPriorCycle {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The saved identifier and Hub marker identify different reminders. Both were retained.")); continue
            }
            // A stored source identifier can resolve outside the selected list, but cannot be moved silently.
            let elsewhere = milestone.reminderID.flatMap { events.calendarItem(withIdentifier: $0) as? EKReminder }
            if let elsewhere, elsewhere.calendar.calendarIdentifier != calendar?.calendarIdentifier {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The linked reminder is in another list. Select that list to reconcile it.")); continue
            }
            if marked.count > 1 {
                rows.append(row(milestone.id, milestone.title, "Conflict", "Multiple owned reminders match this milestone. Resolve the duplicates in Reminders.")); continue
            }
            if matchedID == nil && marked.isEmpty && legacyMarked.count > 1 {
                rows.append(row(milestone.id, milestone.title, "Conflict", "Several legacy Hub reminders match this milestone.")); continue
            }
            let linked = marked.first ?? matchedID ?? legacyMarked.first
            if let linked = milestone.reminderID, !linked.isEmpty, marked.isEmpty && matchedID == nil && legacyMarked.isEmpty {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The legacy reminder identifier was not found in this list. Skipped to avoid a duplicate.")); continue
            }
            if let linked, !ownsMilestoneURL(linked.url, milestone: milestone) {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The linked reminder has another URL. Review its ownership before replacing it.")); continue
            }
            if let linked, linked.hasRecurrenceRules {
                rows.append(row(milestone.id, milestone.title, "Conflict", "The linked reminder repeats. Its recurrence, alerts and dates are retained for review in Reminders.", revision: stamp(linked))); continue
            }
            let retainedPrior = linked.flatMap { item -> EKReminder? in
                !milestone.completed && completedBeforeCurrentCycle(item, milestone: milestone, workspace: workspace) ? item : nil
            }
            let existing = retainedPrior == nil ? linked : nil
            if let existing, existing.isCompleted {
                rows.append(row(milestone.id, milestone.title, "Keep completed", "Historical completion is retained.", revision: stamp(existing))); continue
            }
            if existing == nil && milestone.completed {
                rows.append(row(milestone.id, milestone.title, "Skip", "Already complete in Hub; no new reminder is needed.")); continue
            }
            var change: (action: String, note: String) = ("Create", "")
            if let existing {
                do {
                    let schedule = try reminderSchedule(existing, due: due, isNew: false)
                    let saved = [existing.calendarItemIdentifier, existing.calendarItemExternalIdentifier]
                    let found = written(existing), wanted = written(milestone, url: url, schedule: schedule)
                    change = HealthCalendarPlanner.change(found: found, wanted: wanted, linked: saved.contains(milestone.reminderID))
                    // A date moved in Reminders leaves the start and the alert where they were: they are the person's.
                    if change.action == "Update", LinkedSync.cameFromOutside(store.data, key),
                       (found.title, found.notes, found.url, found.completed) == (wanted.title, wanted.notes, wanted.url, wanted.completed) {
                        change = ("Keep", "")
                    }
                } catch {
                    rows.append(row(milestone.id, milestone.title, "Conflict", error.localizedDescription, revision: stamp(existing))); continue
                }
                if change.action == "Keep" {
                    unchanged.append((milestone.id, existing.calendarItemIdentifier))
                    rows.append(row(milestone.id, milestone.title, "Keep", "\(day) \(milestone.time.isEmpty ? "09:00" : milestone.time) \(HubCalendar.timeZoneName) · Already up to date.", revision: stamp(existing))); continue
                }
            }
            let alertDetail = existing == nil ? " · Start and due set to this time, with an alert at due time." : " · Start and due reset to this time. Existing absolute time alerts are replaced by a due-time alert; other relative alert offsets are retained."
            let detail = "\(day) \(milestone.time.isEmpty ? "09:00" : milestone.time) \(HubCalendar.timeZoneName)" + (retainedPrior == nil ? "" : " · Previous completed reminder retained; this cycle gets a new reminder.") + alertDetail + change.note
            let revision = [existing, retainedPrior, completedPriorCycle ? matchedID : nil].compactMap { $0 }.map(stamp).sorted().joined(separator: ";")
            let previewRow = row(milestone.id, milestone.title, change.action, detail, revision: revision)
            rows.append(previewRow)
            operations.append(ReminderOperation(milestoneID: milestone.id, existing: existing, due: due, row: previewRow))
        }
        // To-dos have a row only when something is wrong or waiting: Hub does not make their reminders.
        var waiting: [LinkedSync.Write] = []
        for task in store.data.tasks where !task.isRetired {
            let key = LinkedKey(.reminders, .todo, task.id)
            if let found = LinkedSync.override(store.data, key) {
                rows.append(row("todo-\(task.id)", task.title, found.action, found.detail))
            } else if let write = LinkedSync.waiting(store.data, key) {
                waiting.append(write)
                rows.append(row("todo-\(task.id)", task.title, "Update",
                                write.moment.map { "\(LinkedSync.words($0)) in Hub. The reminder takes it." }
                                    ?? (write.done != nil ? "Open in Hub. The reminder is opened again." : "The reminder takes Hub’s title.")))
            } else if let note = LinkedSync.note(store.data, key) {
                // Hub writes no to-do row of its own, so this one holds nothing up.
                rows.append(row("todo-\(task.id)", task.title, "Check", note))
            }
        }
        // In a fixed order, so the check before writing compares the same list.
        let linked = Set(workspace.milestones.compactMap(\.reminderID))
        let kept = Set(operations.compactMap { $0.existing?.calendarItemIdentifier } + unchanged.map(\.reminderID))
        // Which old reminders go, and which are only pointed out, is HealthRecordRules.swift.
        let settled = HealthCalendarPlanner.settled(writing: operations.map(\.milestoneID) + unchanged.map(\.milestoneID),
                                                    keptCompleted: rows.filter { $0.action == "Keep completed" }.map(\.id), in: workspace)
        let findings = HealthCalendarPlanner.reminderFindings(reminders.map(record), listID: calendar?.calendarIdentifier ?? "",
                                                              linked: linked, kept: kept, settled: settled, in: workspace)
        var removals: [EKReminder] = []
        for finding in findings {
            guard let reminder = reminders.first(where: { $0.calendarItemIdentifier == finding.recordID }) else { continue }
            let removes = finding.action == "Remove"
            if removes { removals.append(reminder) }
            rows.append(row("\(removes ? "remove" : "check")-\(finding.recordID)", reminder.title ?? "Checkpoint",
                            finding.action, finding.detail, revision: stamp(reminder)))
        }
        rows = noted(rows, store.data) { $0.hasPrefix("todo-") ? nil : LinkedKey(.reminders, .checkpoint, $0) }
        let preview = HubSchedulePreview(kind: "Reminders", destination: calendar?.title ?? "New Hub Health list", rows: rows, createdAt: Date())
        preparedReminders = ReminderPlan(preview: preview, workspace: workspace, selectedID: store.connections.reminderListID, resolvedID: calendar?.calendarIdentifier, clinicalConfirmed: clinicalItemsConfirmed, operations: operations, removals: removals, waiting: waiting)
        return preview
    }

    func syncHealthReminders(store: PlanStore, expectedPreviewID: UUID) async throws -> String {
        guard var plan = preparedReminders, plan.preview.id == expectedPreviewID else { throw HubScheduleError.message("The approved reminder preview is no longer current. Preview again before applying.") }
        guard plan.workspace == store.healthWorkspace, plan.selectedID == store.connections.reminderListID, plan.clinicalConfirmed == clinicalItemsConfirmed,
              Date().timeIntervalSince(plan.preview.createdAt) < 600 else { throw HubScheduleError.message("The plan changed or this preview expired. Preview again.") }
        let refreshed = try await previewHealthReminders(store: store)
        guard let refreshedPlan = preparedReminders, refreshed.rows == plan.preview.rows,
              refreshedPlan.resolvedID == plan.resolvedID, refreshedPlan.selectedID == plan.selectedID,
              refreshedPlan.workspace == plan.workspace, refreshedPlan.clinicalConfirmed == plan.clinicalConfirmed else {
            throw HubScheduleError.message("Reminders or the destination changed since the preview. Review a fresh preview before applying.")
        }
        plan = refreshedPlan
        let backup = try saveBackup(kind: "reminders", records: plan.operations.compactMap(\.existing) + plan.removals)
        var next = store.healthWorkspace
        var saved: [(String, EKReminder)] = []
        var created = 0
        do {
            let calendar = try destination(.reminder, resolvedID: plan.resolvedID)
            for operation in plan.operations {
                guard let milestone = next.milestones.first(where: { $0.id == operation.milestoneID }) else { continue }
                let reminder = operation.existing ?? EKReminder(eventStore: events)
                if operation.existing == nil { reminder.calendar = calendar; created += 1 }
                fill(reminder, for: milestone, workspace: plan.workspace)
                let schedule = try reminderSchedule(reminder, due: operation.due, isNew: operation.existing == nil)
                reminder.dueDateComponents = schedule.due
                reminder.startDateComponents = schedule.start
                reminder.alarms = schedule.alarms
                try events.save(reminder, commit: false)
                saved.append((milestone.id, reminder))
            }
            let dropped = plan.removals.compactMap { LinkedSync.key(removed: $0.url, in: .reminders) }
            for reminder in plan.removals { try events.remove(reminder, commit: false) }
            try events.commit()
            for key in dropped { store.data.hubConnections?.sync?.items?[key.raw] = nil }
            for (id, reminder) in saved {
                if let index = next.milestones.firstIndex(where: { $0.id == id }) { next.milestones[index].reminderID = reminder.calendarItemIdentifier }
            }
            store.healthWorkspace = next
            store.connections.reminderListID = calendar.calendarIdentifier
            store.connections.lastReminderSync = ISO8601DateFormatter().string(from: Date())
        } catch { events.reset(); preparedReminders = nil; throw error }
        preparedReminders = nil
        let todos = write(plan.waiting, plan: store.data)
        store.data = LinkedSync.wrote(store.data, todos, today: HealthEngine.dateString(Date()))
        await HubAppleSync.shared.run(store: store)
        let skipped = plan.preview.rows.count - saved.count - plan.removals.count - todos.count
        let removed = plan.removals.isEmpty ? "" : ", \(plan.removals.count) removed"
        let ticked = todos.isEmpty ? "" : ", \(todos.count) to-do reminders updated"
        let message = "Saved \(saved.count) reminders (\(created) created, \(saved.count - created) updated)\(removed)\(ticked); \(skipped) retained, skipped or conflicted. Backup: \(backup.lastPathComponent)."
        store.connections.syncNote = message
        return message
    }

    func fill(_ reminder: EKReminder, for milestone: HealthMilestone, workspace: HealthWorkspace) {
        reminder.title = milestone.title
        reminder.url = reminderMarker(milestone, workspace: workspace)
        reminder.notes = reminderNotes(milestone)
        reminder.isCompleted = milestone.completed
    }
    func fill(_ event: EKEvent, for milestone: HealthMilestone, due: Date) {
        event.title = HealthCalendarPlanner.checkpointBlockPrefix + milestone.title
        event.url = marker("milestone", milestone.id)
        event.notes = blockNotes(milestone)
        event.timeZone = HealthEngine.calendar.timeZone
        event.isAllDay = false
        event.startDate = due; event.endDate = due.addingTimeInterval(TimeInterval(HealthCalendarPlanner.milestoneMinutes * 60))
        // Assigned, not appended: an updated block ends with exactly the planned alert.
        event.alarms = HealthCalendarPlanner.milestoneAlarmOffsets.map { EKAlarm(relativeOffset: $0) }
    }

    // What Hub writes into a checkpoint's reminder and block, and what one holds now, for the preview to
    // compare (HealthRecordRules.swift decides).
    private func reminderNotes(_ milestone: HealthMilestone) -> String {
        "Hub Health planning checkpoint. Not a confirmed appointment.\n" + milestone.detail
    }
    private func blockNotes(_ milestone: HealthMilestone) -> String {
        "Hub Health planning block. Not a booked appointment.\n" + milestone.detail
    }
    private func written(_ alarms: [EKAlarm]?) -> [String] {
        (alarms ?? []).map { HealthCalendarPlanner.alarm(offset: $0.relativeOffset, at: $0.absoluteDate) }
    }
    private func written(_ milestone: HealthMilestone, url: URL, schedule: ReminderSchedule) -> HealthCalendarPlanner.Written {
        .init(title: milestone.title, notes: reminderNotes(milestone), url: url.absoluteString,
              begins: HealthCalendarPlanner.moment(schedule.start), ends: HealthCalendarPlanner.moment(schedule.due),
              alarms: written(schedule.alarms), completed: milestone.completed)
    }
    private func written(_ reminder: EKReminder) -> HealthCalendarPlanner.Written {
        .init(title: reminder.title ?? "", notes: reminder.notes ?? "", url: reminder.url?.absoluteString ?? "",
              begins: HealthCalendarPlanner.moment(reminder.startDateComponents), ends: HealthCalendarPlanner.moment(reminder.dueDateComponents),
              alarms: written(reminder.alarms), completed: reminder.isCompleted)
    }
    private func written(_ milestone: HealthMilestone, due: Date) -> HealthCalendarPlanner.Written {
        .init(title: HealthCalendarPlanner.checkpointBlockPrefix + milestone.title, notes: blockNotes(milestone),
              url: marker("milestone", milestone.id).absoluteString, begins: HealthCalendarPlanner.moment(due),
              ends: HealthCalendarPlanner.moment(due.addingTimeInterval(TimeInterval(HealthCalendarPlanner.milestoneMinutes * 60))),
              alarms: HealthCalendarPlanner.milestoneAlarmOffsets.map { HealthCalendarPlanner.alarm(offset: $0, at: nil) },
              zone: HealthEngine.calendar.timeZone.identifier)
    }
    private func written(_ event: EKEvent) -> HealthCalendarPlanner.Written {
        .init(title: event.title ?? "", notes: event.notes ?? "", url: event.url?.absoluteString ?? "",
              begins: HealthCalendarPlanner.moment(event.startDate), ends: HealthCalendarPlanner.moment(event.endDate),
              alarms: written(event.alarms), zone: event.timeZone?.identifier ?? "", allDay: event.isAllDay)
    }

    private func record(_ reminder: EKReminder) -> HealthCalendarPlanner.Record {
        let due = reminder.dueDateComponents
        let day = due.flatMap { parts -> String? in
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        return .init(id: reminder.calendarItemIdentifier,
                     linkIDs: [reminder.calendarItemIdentifier, reminder.calendarItemExternalIdentifier ?? ""],
                     title: reminder.title ?? "", url: reminder.url, day: day,
                     listID: reminder.calendar?.calendarIdentifier ?? "", completed: reminder.isCompleted,
                     repeats: reminder.hasRecurrenceRules)
    }
    private func record(_ event: EKEvent) -> HealthCalendarPlanner.Record {
        .init(id: event.calendarItemIdentifier, linkIDs: [event.eventIdentifier ?? ""], title: event.title ?? "", url: event.url,
              day: HealthCalendarPlanner.day(of: event.startDate, zone: event.timeZone), start: event.startDate,
              listID: event.calendar?.calendarIdentifier ?? "", repeats: event.hasRecurrenceRules,
              detached: event.isDetached, seriesID: seriesKey(event))
    }
    private func seriesKey(_ event: EKEvent) -> String {
        HealthCalendarPlanner.seriesKey(external: event.calendarItemExternalIdentifier, item: event.calendarItemIdentifier,
                                        detached: event.isDetached)
    }
    private func span(_ span: HealthCalendarPlanner.RemovalSpan) -> EKSpan {
        span == .thisOccurrence ? .thisEvent : .futureEvents
    }

    private func futureEvents(in calendar: EKCalendar?, now: Date, through end: Date) -> [EKEvent] {
        allEvents(in: calendar, from: now, through: end).filter { $0.startDate >= now }
    }
    private func allEvents(in calendar: EKCalendar?, from start: Date, through end: Date) -> [EKEvent] {
        guard let calendar else { return [] }
        return events.events(matching: events.predicateForEvents(withStart: start, end: end, calendars: [calendar]))
            .sorted { $0.startDate < $1.startDate }
    }
    private func occurrence(_ event: EKEvent) -> HealthCalendarPlanner.Occurrence {
        .init(seriesID: seriesKey(event), marker: event.url?.absoluteString ?? "", notes: event.notes, title: event.title,
              start: event.startDate, weekdays: Self.repeatingWeekdays(event), detached: event.isDetached,
              id: event.eventIdentifier ?? "")
    }
    func previewHealthCalendar(store: PlanStore) async throws -> HubSchedulePreview {
        try await permission(.event)
        await HubAppleSync.shared.run(store: store)
        let workspace = store.healthWorkspace
        try HealthEngine.validate(workspace)
        guard HealthEngine.date(workspace.startDate) != nil, let endString = HealthEngine.endDate(in: workspace), let lastDay = HealthEngine.date(endString),
              let end = HealthEngine.calendar.date(byAdding: .day, value: 1, to: lastDay) else {
            throw HubScheduleError.message("Choose a sprint start date before previewing Calendar.")
        }
        let now = Date()
        guard let calendar = try preferred(.event, selectedID: store.connections.eventCalendarID) else {
            throw noEventCalendar
        }
        // Include prior cycle tails, while bounding the read to this one selected calendar.
        let horizon = max(end, HealthEngine.calendar.date(byAdding: .day, value: 366, to: now)!)
        // A year back as well: a past occurrence says whose a series is, and one moved into the past
        // must be stepped around when the series ends.
        let recent = allEvents(in: calendar, from: HealthEngine.calendar.date(byAdding: .day, value: -366, to: now)!, through: horizon)
        let existing = recent.filter { $0.startDate >= now }
        // Routine decisions are pure (HealthCalendarPlanner); EventKit objects are only mapped in and out.
        // A changed occurrence has an identifier of its own, so series are told apart by `seriesKey`.
        let ending = Dictionary(grouping: recent, by: seriesKey).mapValues { series in
            let facts = series.map(occurrence)
            return HealthCalendarPlanner.seriesRemoval(series, detached: \.isDetached,
                                                       kept: { HealthCalendarPlanner.keptOccurrenceReason(occurrence($0), in: facts, now: now) != nil },
                                                       start: \.startDate, original: { $0.occurrenceDate ?? $0.startDate }, now: now)
        }
        // Every event is passed in: Hub's own by their marker, and the owner's repeating series so
        // the planner can adopt one that is already the same block instead of adding a copy.
        let occurrences = recent.map(occurrence)
        let replacing = store.connections.sync?.isAutomatic ?? true ? LinkedSync.routinesToReplace(store.data) : []
        let routinePlan = HealthCalendarPlanner.routines(workspace: workspace, occurrences: occurrences, now: now,
                                                         replacing: replacing) { id in
            ending[id].map { $0.map { stamp($0.item) }.joined(separator: ";") } ?? UUID().uuidString
        }
        var rows = routinePlan.rows
        var additions = routinePlan.additions
        var removedSeries = routinePlan.removals
        for habit in workspace.habits {
            guard let found = LinkedSync.override(store.data, LinkedKey(.calendar, .routine, habit.id)) else { continue }
            let id = "routine-\(habit.id)", marker = HubLink.health("routine", habit.id, cycle: workspace.cycleID ?? workspace.startDate)
            rows.removeAll { $0.id == id }
            rows.append(row(id, habit.title, found.action, found.detail))
            additions.removeAll { $0.habit.id == habit.id }
            removedSeries.removeAll { ending[$0]?.contains { $0.item.url == marker } ?? false }
        }
        let removals = removedSeries.flatMap { ending[$0] ?? [] }
        var milestoneOperations: [(HealthMilestone, EKEvent?, Date)] = []
        var repeatingCheckpoints: Set<String> = []
        for milestone in workspace.milestones {
            if milestone.completed { rows.append(row("event-\(milestone.id)", milestone.title, "Skip", "Completed checkpoint.")); continue }
            if let found = LinkedSync.override(store.data, LinkedKey(.calendar, .checkpoint, milestone.id)) {
                repeatingCheckpoints.insert(milestone.id)
                rows.append(row("event-\(milestone.id)", milestone.title, found.action, found.detail)); continue
            }
            if milestone.requiresClinicalConfirmation && !clinicalItemsConfirmed {
                rows.append(row("event-\(milestone.id)", milestone.title, "Skip", "Current clinical instructions need confirmation.")); continue
            }
            guard let day = HealthEngine.scheduledDate(for: milestone, in: workspace), let due = dueDate(day, time: milestone.time), due >= now else {
                rows.append(row("event-\(milestone.id)", milestone.title, "Skip", "No future checkpoint date.")); continue
            }
            let url = marker("milestone", milestone.id)
            let marked = existing.filter { $0.url == url }
            let linkedItems = milestone.calendarEventID.map { id -> [EKEvent] in
                if let direct = events.event(withIdentifier: id) { return [direct] }
                return events.calendarItems(withExternalIdentifier: id).compactMap { $0 as? EKEvent }
            } ?? []
            let decision = HealthCalendarPlanner.blockMatch(savedID: milestone.calendarEventID, linked: linkedItems.map(record),
                                                            marked: marked.map(record), calendarID: calendar.calendarIdentifier,
                                                            url: url, now: now)
            let match: EKEvent?, passed: Bool
            switch decision {
            case .conflict(let why):
                rows.append(row("event-\(milestone.id)", milestone.title, "Conflict", why)); continue
            case .theirs(let why):
                repeatingCheckpoints.insert(milestone.id)
                rows.append(row("event-\(milestone.id)", milestone.title, "Check", why)); continue
            case .write(let existing, let keepsPast):
                // A kept past block can share its identifier with the future one that was judged.
                match = (keepsPast ? marked : linkedItems + marked).first { $0.calendarItemIdentifier == existing }
                passed = keepsPast
            }
            var change = HealthCalendarPlanner.change(found: match.map(written), wanted: written(milestone, due: due),
                                                      linked: match != nil && match?.eventIdentifier == milestone.calendarEventID)
            if let match, change.action == "Update", LinkedSync.cameFromOutside(store.data, LinkedKey(.calendar, .checkpoint, milestone.id)),
               (match.title, match.url) == (HealthCalendarPlanner.checkpointBlockPrefix + milestone.title, url) {
                change = ("Keep", "")
            }
            let detail = HealthCalendarPlanner.milestoneDetail(day: day) + (passed ? " The past block is kept." : "")
                + (change.action == "Keep" ? " Already up to date." : "")
            rows.append(row("event-\(milestone.id)", milestone.title, change.action, detail, revision: match.map(stamp) ?? ""))
            if change.action != "Keep" { milestoneOperations.append((milestone, match, due)) }
        }
        let linkedEvents = Set(workspace.milestones.compactMap(\.calendarEventID))
        var leftovers: [EKEvent] = []
        let judged = HealthCalendarPlanner.judgedBlocks(existing, record: { record($0) }, calendarID: calendar.calendarIdentifier,
                                                        linked: linkedEvents, now: now, in: workspace, rowed: repeatingCheckpoints)
        for (event, finding) in judged {
            let id = finding.recordID
            guard !rows.contains(where: { $0.id == "event-remove-\(id)" || $0.id == "event-check-\(id)" }) else { continue }
            let removes = finding.action == "Remove future"
            if removes { leftovers.append(event) }
            rows.append(row("event-\(removes ? "remove" : "check")-\(id)", event.title ?? "Checkpoint", finding.action,
                            finding.detail, revision: stamp(event)))
        }
        rows.sort { $0.id < $1.id }
        rows = noted(rows, store.data) { id in
            if id.hasPrefix("event-") { return LinkedKey(.calendar, .checkpoint, String(id.dropFirst("event-".count))) }
            return id.hasPrefix("routine-") ? LinkedKey(.calendar, .routine, String(id.dropFirst("routine-".count))) : nil
        }
        let preview = HubSchedulePreview(kind: "Calendar", destination: calendar.title, rows: rows, createdAt: now)
        preparedCalendar = CalendarPlan(preview: preview, workspace: workspace, selectedID: store.connections.eventCalendarID, resolvedID: calendar.calendarIdentifier, clinicalConfirmed: clinicalItemsConfirmed, additions: additions, removedSeries: removedSeries.count, removals: removals, milestones: milestoneOperations, leftovers: leftovers)
        return preview
    }

    /// The days a repeating event falls on, for adoption: [] for daily, the listed days for weekly
    /// (the start's own day when none are listed), nil for anything else.
    private static func repeatingWeekdays(_ event: EKEvent) -> [Int]? {
        guard let rule = event.recurrenceRules?.first, event.recurrenceRules?.count == 1, rule.interval == 1 else { return nil }
        switch rule.frequency {
        case .daily: return []
        case .weekly:
            if let days = rule.daysOfTheWeek, !days.isEmpty { return days.map(\.dayOfTheWeek.rawValue) }
            return [HealthEngine.calendar.component(.weekday, from: event.startDate)]
        default: return nil
        }
    }

    func syncHealthCalendar(store: PlanStore, expectedPreviewID: UUID) async throws -> String {
        guard var plan = preparedCalendar, plan.preview.id == expectedPreviewID, plan.workspace == store.healthWorkspace,
              plan.selectedID == store.connections.eventCalendarID, plan.clinicalConfirmed == clinicalItemsConfirmed,
              Date().timeIntervalSince(plan.preview.createdAt) < 600 else {
            throw HubScheduleError.message("Preview the current calendar changes before applying them.")
        }
        let refreshed = try await previewHealthCalendar(store: store)
        guard let refreshedPlan = preparedCalendar, refreshed.rows == plan.preview.rows,
              refreshedPlan.resolvedID == plan.resolvedID, refreshedPlan.selectedID == plan.selectedID,
              refreshedPlan.workspace == plan.workspace, refreshedPlan.clinicalConfirmed == plan.clinicalConfirmed else {
            throw HubScheduleError.message("Calendar or the destination changed since the preview. Review a fresh preview before applying.")
        }
        plan = refreshedPlan
        let backup = try saveBackup(kind: "calendar", records: plan.removals.map(\.item) + plan.leftovers + plan.milestones.compactMap { $0.1 })
        var next = store.healthWorkspace
        var savedMilestones: [(String, EKEvent)] = []
        let dropped = (plan.removals.map(\.item) + plan.leftovers).compactMap { LinkedSync.key(removed: $0.url, in: .calendar) }
        do {
            let calendar = try destination(.event, resolvedID: plan.resolvedID)
            for old in plan.removals { try events.remove(old.item, span: span(old.span), commit: false) }
            let gone = Set(plan.leftovers.compactMap(\.eventIdentifier))
            for old in plan.leftovers { try events.remove(old, span: span(HealthCalendarPlanner.blockRemovalSpan), commit: false) }
            next = HealthCalendarPlanner.clearingBlockLinks(next, removed: gone)
            for operation in plan.additions {
                let event = EKEvent(eventStore: events)
                event.calendar = calendar
                event.title = operation.title
                event.url = operation.marker
                event.notes = operation.signature
                event.timeZone = HealthEngine.calendar.timeZone
                event.startDate = operation.start; event.endDate = operation.start.addingTimeInterval(TimeInterval(operation.minutes * 60))
                event.alarms = HealthCalendarPlanner.routineAlarmOffsets.map { EKAlarm(relativeOffset: $0) }
                let weekdays = (operation.habit.weekdays.isEmpty ? Array(1...7) : operation.habit.weekdays).compactMap { value -> EKRecurrenceDayOfWeek? in
                    guard let day = EKWeekday(rawValue: value) else { return nil }
                    return EKRecurrenceDayOfWeek(day)
                }
                event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: weekdays, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: EKRecurrenceEnd(end: operation.end))]
                try events.save(event, span: .thisEvent, commit: false)
            }
            for (milestone, existing, due) in plan.milestones {
                let event = existing ?? EKEvent(eventStore: events)
                if existing == nil { event.calendar = calendar }
                fill(event, for: milestone, due: due)
                try events.save(event, span: .thisEvent, commit: false)
                savedMilestones.append((milestone.id, event))
            }
            try events.commit()
            for (id, event) in savedMilestones {
                if let index = next.milestones.firstIndex(where: { $0.id == id }) { next.milestones[index].calendarEventID = event.eventIdentifier }
            }
            store.healthWorkspace = next
            store.connections.eventCalendarID = calendar.calendarIdentifier
            store.connections.lastCalendarSync = ISO8601DateFormatter().string(from: Date())
        } catch { events.reset(); preparedCalendar = nil; throw error }
        preparedCalendar = nil
        for key in dropped { store.data.hubConnections?.sync?.items?[key.raw] = nil }
        await HubAppleSync.shared.run(store: store)
        let count = plan.additions.count + plan.removedSeries + plan.leftovers.count + savedMilestones.count
        let old = plan.leftovers.isEmpty ? "" : ", \(plan.leftovers.count) old checkpoint blocks removed"
        let message = "Saved \(count) calendar operations: \(plan.additions.count) routine series, \(plan.removedSeries) future series removed, \(savedMilestones.count) checkpoint blocks\(old). Backup: \(backup.lastPathComponent)."
        store.connections.syncNote = message
        return message
    }

    func addReminder(title: String, due: Date?, section: String) async throws -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HubScheduleError.message("A reminder needs a title.") }
        try await permission(.reminder)
        let store = PlanStore.shared
        let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID) ?? createDestination(.reminder)
        let reminder = EKReminder(eventStore: events)
        reminder.calendar = calendar; reminder.title = title
        reminder.notes = "Added to Hub · \(section) by your shortcut."
        reminder.url = URL(string: "hub://section/\(section.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "today")")
        if let due {
            let schedule = try reminderSchedule(reminder, due: due, isNew: true)
            reminder.dueDateComponents = schedule.due
            reminder.alarms = schedule.alarms
        }
        do { try events.save(reminder, commit: false); try events.commit() }
        catch { events.reset(); throw error }
        store.connections.reminderListID = calendar.calendarIdentifier
        return "Added ‘\(title)’ to \(calendar.title)."
    }

    private func recordSnapshot(_ item: EKCalendarItem) -> [String: Any] {
        var result: [String: Any] = ["id": item.calendarItemIdentifier, "calendarID": item.calendar?.calendarIdentifier ?? "",
            "lastModified": item.lastModifiedDate.map { $0.timeIntervalSince1970 as Any } ?? NSNull(),
            "title": item.title ?? "", "notes": item.notes ?? "", "url": item.url?.absoluteString ?? ""]
        if let reminder = item as? EKReminder {
            result["completed"] = reminder.isCompleted
            result["due"] = reminder.dueDateComponents?.description ?? ""
            result["start"] = reminder.startDateComponents?.description ?? ""
        }
        result["alarms"] = item.alarms?.map { alarm -> [String: Any] in
            var record: [String: Any] = ["relativeOffset": alarm.relativeOffset,
                "absoluteDate": alarm.absoluteDate.map { $0.timeIntervalSince1970 as Any } ?? NSNull(),
                "proximity": alarm.proximity.rawValue]
            if let location = alarm.structuredLocation {
                var snapshot: [String: Any] = ["title": location.title ?? "", "radius": location.radius]
                if let point = location.geoLocation {
                    snapshot["latitude"] = point.coordinate.latitude; snapshot["longitude"] = point.coordinate.longitude
                }
                record["location"] = snapshot
            }
            return record
        } ?? []
        result["recurrence"] = item.recurrenceRules?.map { rule in
            ["frequency": rule.frequency.rawValue, "interval": rule.interval,
             "calendar": rule.calendarIdentifier, "firstWeekday": rule.firstDayOfTheWeek,
             "weekdays": rule.daysOfTheWeek?.map { ["day": $0.dayOfTheWeek.rawValue, "week": $0.weekNumber] } ?? [],
             "monthDays": rule.daysOfTheMonth ?? [], "months": rule.monthsOfTheYear ?? [],
             "yearDays": rule.daysOfTheYear ?? [], "yearWeeks": rule.weeksOfTheYear ?? [],
             "positions": rule.setPositions ?? [],
             "end": rule.recurrenceEnd?.endDate.map { $0.timeIntervalSince1970 as Any } ?? NSNull(),
             "count": rule.recurrenceEnd?.occurrenceCount ?? 0] as [String: Any]
        } ?? []
        if let event = item as? EKEvent {
            result["start"] = event.startDate.timeIntervalSince1970
            result["end"] = event.endDate.timeIntervalSince1970
            result["timeZone"] = event.timeZone?.identifier ?? ""
            result["allDay"] = event.isAllDay
        }
        return result
    }

    var scheduleBackupFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HubScheduleBackups", isDirectory: true)
    }

    /// Backups are private local app data, written before modifying existing records.
    func saveBackup(kind: String, records: [EKCalendarItem]) throws -> URL {
        let base = scheduleBackupFolder
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let rows = records.map(recordSnapshot)
        let url = base.appendingPathComponent("\(kind)-\(UUID().uuidString).json")
        let data = try JSONSerialization.data(withJSONObject: ["savedAt": ISO8601DateFormatter().string(from: Date()), "records": rows], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }
}

// MARK: - Money roadmap reminders
// Same Preview then Apply contract as Health, with its own marker kind: only reminders whose URL is
// hub://finance/roadmap/<event id> are ever edited. Finance dates never go to Calendar.
extension HubScheduleService {
    /// Written on a reminder Hub completes, so an alert turned back on can tell it from one the owner completed.
    nonisolated static let completedByHub = "Completed by Hub."

    private func roadmapMarker(_ eventID: String) -> URL {
        HubLink.roadmap(eventID)
    }
    private func roadmapEventID(_ url: URL?) -> String? {
        guard let url, url.scheme == "hub", url.host == "finance" else { return nil }
        let parts = url.pathComponents
        return parts.count == 3 && parts[1] == "roadmap" ? parts[2] : nil
    }
    private func roadmapTitle(_ event: RoadmapEvent) -> String {
        event.amount.map { "\(event.title) · \(HubFormat.fullRupees($0))" } ?? event.title
    }

    func fill(_ reminder: EKReminder, for event: RoadmapEvent) {
        reminder.isCompleted = false
        reminder.title = roadmapTitle(event)
        reminder.url = roadmapMarker(event.id)
        reminder.notes = "Hub money roadmap · \(event.direction.rawValue) · \(event.status == .toConfirm ? "to confirm" : "planned"). A planning date, not a payment instruction." + (event.note.map { "\n" + $0 } ?? "")
    }

    func previewRoadmapReminders(store: PlanStore, now: Date = Date()) async throws -> HubSchedulePreview {
        try await permission(.reminder)
        await HubAppleSync.shared.run(store: store)
        guard let roadmap = store.financeWorkspace.roadmap else {
            throw HubScheduleError.message("There is no money roadmap on this \(HubDevice.phone) yet.")
        }
        let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID)
        let reminders = try await reminderItems(in: calendar)
        let owned = reminders.filter { roadmapEventID($0.url) != nil }
        var rows: [HubSchedulePreviewRow] = []
        var operations: [RoadmapOperation] = []
        let candidates = RoadmapEngine.reminders(roadmap, today: HealthEngine.dateString(now))
        for item in candidates {
            let matches = owned.filter { $0.url == roadmapMarker(item.eventID) }
            let when = "\(HubFormat.date(item.date)) \(item.time) \(HubCalendar.timeZoneName)"
            if matches.count > 1 {
                rows.append(row("roadmap-\(item.eventID)", item.title, "Conflict", "Several Hub reminders carry this marker. Resolve the duplicates in Reminders.")); continue
            }
            let existing = matches.first
            let key = LinkedKey(.reminders, .roadmap, item.eventID)
            if let found = LinkedSync.override(store.data, key) {
                rows.append(row("roadmap-\(item.eventID)", item.title, found.action, found.detail)); continue
            }
            if let existing, let planned = roadmap.events.first(where: { $0.id == item.eventID }),
               LinkedSync.keepsOutsideDate(store.data, key, holds: existing.title, wanted: roadmapTitle(planned)) {
                rows.append(row("roadmap-\(item.eventID)", item.title, "Keep", "\(when) · set in Reminders.", revision: stamp(existing))); continue
            }
            // One Hub completed (alert off, done, skipped) is reopened; one the owner completed is left alone.
            let reopens = existing?.isCompleted == true && existing?.notes?.hasSuffix(Self.completedByHub) == true
            if let existing, existing.isCompleted, !reopens {
                rows.append(row("roadmap-\(item.eventID)", item.title, "Keep completed", "Completed in Reminders; retained.", revision: stamp(existing))); continue
            }
            if let existing {
                do { _ = try reminderSchedule(existing, due: item.due, isNew: false) }
                catch {
                    rows.append(row("roadmap-\(item.eventID)", item.title, "Conflict", error.localizedDescription, revision: stamp(existing))); continue
                }
            }
            rows.append(row("roadmap-\(item.eventID)", item.title, existing == nil ? "Create" : "Update",
                            "\(when) · alert at that time." + (reopens ? " Reopens the reminder Hub completed." : ""),
                            revision: existing.map(stamp) ?? ""))
            operations.append(RoadmapOperation(reminder: item, existing: existing))
        }
        let wanted = Set(candidates.map(\.eventID))
        var completions: [EKReminder] = []
        for reminder in owned where !reminder.isCompleted {
            guard let id = roadmapEventID(reminder.url), !wanted.contains(id),
                  let gone = roadmap.retiredReminder(eventID: id) else { continue }
            completions.append(reminder)
            let title = roadmap.events.first { $0.id == id }?.title ?? reminder.title ?? "Deleted item"
            rows.append(row("roadmap-\(id)", title, "Complete", gone.explanation, revision: stamp(reminder)))
        }
        rows = noted(rows, store.data) { id in
            id.hasPrefix("roadmap-") ? LinkedKey(.reminders, .roadmap, String(id.dropFirst("roadmap-".count))) : nil
        }
        let preview = HubSchedulePreview(kind: "Roadmap reminders", destination: calendar?.title ?? "New Hub Health list", rows: rows, createdAt: now)
        preparedRoadmap = RoadmapPlan(preview: preview, roadmap: roadmap, selectedID: store.connections.reminderListID,
                                      resolvedID: calendar?.calendarIdentifier, operations: operations, completions: completions)
        return preview
    }

    func syncRoadmapReminders(store: PlanStore, expectedPreviewID: UUID) async throws -> String {
        guard let plan = preparedRoadmap, plan.preview.id == expectedPreviewID else {
            throw HubScheduleError.message("The approved reminder preview is no longer current. Preview again before applying.")
        }
        guard plan.roadmap == store.financeWorkspace.roadmap, plan.selectedID == store.connections.reminderListID,
              Date().timeIntervalSince(plan.preview.createdAt) < 600 else {
            throw HubScheduleError.message("The roadmap changed or this preview expired. Preview again.")
        }
        let refreshed = try await previewRoadmapReminders(store: store)
        guard let fresh = preparedRoadmap, refreshed.rows == plan.preview.rows, fresh.resolvedID == plan.resolvedID,
              fresh.roadmap == plan.roadmap else {
            throw HubScheduleError.message("Reminders or the destination changed since the preview. Review a fresh preview before applying.")
        }
        let backup = try saveBackup(kind: "roadmap-reminders", records: fresh.operations.compactMap(\.existing) + fresh.completions)
        var created = 0, updated = 0
        do {
            let calendar = try destination(.reminder, resolvedID: fresh.resolvedID)
            for operation in fresh.operations {
                guard let event = fresh.roadmap.events.first(where: { $0.id == operation.reminder.eventID }) else { continue }
                let reminder = operation.existing ?? EKReminder(eventStore: events)
                if operation.existing == nil { reminder.calendar = calendar; created += 1 } else { updated += 1 }
                fill(reminder, for: event)
                let schedule = try reminderSchedule(reminder, due: operation.reminder.due, isNew: operation.existing == nil)
                reminder.dueDateComponents = schedule.due
                reminder.startDateComponents = schedule.start
                reminder.alarms = schedule.alarms
                try events.save(reminder, commit: false)
            }
            for reminder in fresh.completions {
                reminder.isCompleted = true
                reminder.notes = [reminder.notes, Self.completedByHub].compactMap { $0 }.joined(separator: "\n")
                try events.save(reminder, commit: false)
            }
            try events.commit()
            store.connections.reminderListID = calendar.calendarIdentifier
            store.connections.lastReminderSync = ISO8601DateFormatter().string(from: Date())
        } catch { events.reset(); preparedRoadmap = nil; throw error }
        preparedRoadmap = nil
        await HubAppleSync.shared.run(store: store)
        let message = "Saved \(created + updated) roadmap reminders (\(created) created, \(updated) updated), \(fresh.completions.count) completed; the rest retained or conflicted. Backup: \(backup.lastPathComponent)."
        store.connections.syncNote = message
        return message
    }
}
