import SwiftUI
import AppIntents
import HubCore

enum HubSection: String, CaseIterable, AppEnum {
    case home, finance, health
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Hub section" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.home: "Home", .finance: "Finance", .health: "Health"]
    }
}

/// Every screen in HubToolCatalog, by its catalogue id, so Siri and Shortcuts can open any of them.
/// The purchase tools left once the house was bought; a shortcut naming one asks for a screen again.
enum HubTool: String, CaseIterable, AppEnum, Identifiable {
    case evidence, roadmap, repayment, offset, balances, cards, cardImport, whichCard, cardRules, hubConnection, milestones, references, connections
    var id: String { rawValue }
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Hub tool" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.evidence: "Evidence",
         .roadmap: "Money roadmap",
         .repayment: "Home loan payoff",
         .offset: "Offset calculator",
         .balances: "Bank balance",
         .cards: "Cards & rewards",
         .cardImport: "Import a card statement",
         .whichCard: "Which card",
         .cardRules: "Card rules",
         .hubConnection: "Hub connection",
         .milestones: "Milestones",
         .references: "Plan reference",
         .connections: "Reminders and calendar"]
    }
}

struct OpenHubSectionIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Hub section" }
    static var description: IntentDescription { "Open Home, Finance or Health in Hub." }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Section", default: .home) var section: HubSection
    @MainActor func perform() async throws -> some IntentResult {
        HubRouter.shared.openArea(section)
        return .result()
    }
}

struct OpenHubToolIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Hub tool" }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Tool", default: .roadmap) var tool: HubTool
    @MainActor func perform() async throws -> some IntentResult {
        HubRouter.shared.openTool(tool.rawValue)
        return .result()
    }
}

struct AddHubReminderIntent: AppIntent {
    static var title: LocalizedStringResource { "Add Hub reminder" }
    static var description: IntentDescription { "Create a reminder in your selected Hub list. This does not make a payment or book an appointment." }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Due date") var dueDate: Date?
    @Parameter(title: "Section", default: .home) var section: HubSection
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await HubScheduleService.shared.addReminder(title: title, due: dueDate, section: section.rawValue)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

// MARK: Ask Hub actions
// Each intent's work is a static `run` that returns the result line; `perform()` calls it for
// Siri and Shortcuts, and HubActionRunner calls the same `run` when the owner taps Apply on an
// Ask Hub card, so both paths make exactly the same change on this iPhone (EventKit, the plan file).

/// The sections Ask Hub knows, for Siri and Shortcuts.
enum HubAskSection: String, CaseIterable, AppEnum {
    case summary, home, finance, health, moveIn
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Ask Hub section" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.summary: "Today", .home: "Home", .finance: "Finance", .health: "Health", .moveIn: "Move-in"]
    }
    var section: HubAssistantSection { HubAssistantSection(rawValue: rawValue) ?? .summary }
}

/// A due time for a reminder: the time when given, else the roadmap's 09:00 default.
@MainActor enum HubIntentDates {
    static func reminderMoment(_ moment: HubAssistantMoment) -> HubAssistantMoment {
        moment.asReminder
    }
    static func reminderDue(_ moment: HubAssistantMoment) -> Date { reminderMoment(moment).date }
    static func day(_ date: Date) -> String { HealthEngine.dateString(date) }
    static var today: String { HealthEngine.dateString(Date()) }

    /// `date`'s day and time as the plan writes them; the day alone when `allDay`.
    static func moment(_ date: Date, allDay: Bool) -> HubAssistantMoment {
        let day = HealthEngine.dateString(date)
        let clock = HealthEngine.calendar.dateComponents([.hour, .minute], from: date)
        let text = allDay ? day : day + String(format: "T%02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
        // dateString always writes a real day and the clock is in range, so this never falls back.
        return HubAssistantMoment(text) ?? HubAssistantMoment(day)!
    }

    /// A date Siri or Shortcuts gave. Midnight reads as the day alone, so a reminder moved to "Saturday"
    /// gets the 09:00 default and a checkpoint keeps its own time, rather than either landing at 00:00.
    static func spoken(_ date: Date) -> HubAssistantMoment {
        moment(date, allDay: isMidnight(date))
    }

    /// The same rule for an event: a start and an end both at midnight are whole days.
    static func spokenAllDay(start: Date, end: Date, allDay: Bool) -> Bool {
        allDay || (isMidnight(start) && isMidnight(end))
    }

    private static func isMidnight(_ date: Date) -> Bool {
        let clock = HealthEngine.calendar.dateComponents([.hour, .minute], from: date)
        return clock.hour == 0 && clock.minute == 0
    }
}

// The voice path of the six edit intents below: the item is picked by name (HubVoiceTargets.swift)
// and optional, so `perform` can say there is nothing to pick instead of asking for one, and asks
// for the item before the date. Moves are confirmed with the title and the new date first.

struct RescheduleHubReminderIntent: AppIntent {
    static var title: LocalizedStringResource { "Move a Hub reminder" }
    static var description: IntentDescription { "Change the due date of a reminder Hub links to, in Reminders on this iPhone. A Health checkpoint's reminder moves the checkpoint in Hub too." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Reminder", requestValueDialog: "Which reminder?") var reminder: HubReminderEntity?
    @Parameter(title: "New due date", requestValueDialog: "When should it be due?") var due: Date?
    static var parameterSummary: some ParameterSummary { Summary("Move \(\.$reminder) to \(\.$due)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let reminder else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.reminders()).isEmpty else {
                return .result(dialog: "Hub links to no open reminders, so there is nothing to move.")
            }
            throw $reminder.needsValueError("Which reminder?")
        }
        if let refusal = HubVoiceTargets.moveRefusal(reminder.target, current: HubVoiceCatalog.reminders()) {
            return .result(dialog: IntentDialog(stringLiteral: refusal))
        }
        guard let due else { throw $due.needsValueError(IntentDialog(stringLiteral: "When should ‘\(reminder.title)’ be due?")) }
        let moment = HubIntentDates.spoken(due)
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.moveQuestion(
            reminder.target, to: HubIntentDates.reminderMoment(moment))))
        return .result(dialog: IntentDialog(stringLiteral: try await HubActionRunner.rescheduleReminder(reminder.id, to: moment,
                                                                                                       store: .shared)))
    }
    @MainActor static func run(reminderID: String, due: Date) async throws -> String {
        let title = try await HubScheduleService.shared.rescheduleReminder(reminderID, due: due)
        return "Moved ‘\(title)’ to \(HubAssistantMoment.displayDay(HubIntentDates.day(due)))."
    }
}

struct CompleteHubReminderIntent: AppIntent {
    static var title: LocalizedStringResource { "Complete a Hub reminder" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Reminder", requestValueDialog: "Which reminder?") var reminder: HubReminderEntity?
    static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$reminder)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let reminder else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.reminders()).isEmpty else {
                return .result(dialog: "Hub links to no open reminders, so there is nothing to complete.")
            }
            throw $reminder.needsValueError("Which reminder?")
        }
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.completeQuestion(reminder.target)))
        return .result(dialog: IntentDialog(stringLiteral: try await Self.run(reminderID: reminder.id)))
    }
    @MainActor static func run(reminderID: String) async throws -> String {
        "Completed ‘\(try await HubScheduleService.shared.completeReminder(reminderID))’."
    }
}

struct AppendHubReminderNoteIntent: AppIntent {
    static var title: LocalizedStringResource { "Add a note to a Hub reminder" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Reminder", requestValueDialog: "Which reminder?") var reminder: HubReminderEntity?
    @Parameter(title: "Note", requestValueDialog: "What should the note say?") var note: String?
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$note) to \(\.$reminder)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let reminder else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.reminders()).isEmpty else {
                return .result(dialog: "Hub links to no open reminders, so there is nothing to add a note to.")
            }
            throw $reminder.needsValueError("Which reminder?")
        }
        guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw $note.needsValueError("What should the note say?")
        }
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.noteQuestion(reminder.target, note: note)))
        return .result(dialog: IntentDialog(stringLiteral: try await Self.run(reminderID: reminder.id, note: note)))
    }
    @MainActor static func run(reminderID: String, note: String) async throws -> String {
        let title = try await HubScheduleService.shared.appendReminderNote(reminderID, note: note, today: HubIntentDates.today)
        return "Added the note to ‘\(title)’."
    }
}

struct CreateHubEventIntent: AppIntent {
    static var title: LocalizedStringResource { "Add an event from Hub" }
    static var description: IntentDescription { "Add an event to your iCloud calendar named Calendar. Hub never writes to Family." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Start") var start: Date
    @Parameter(title: "End") var end: Date
    @Parameter(title: "All day", default: false) var allDay: Bool
    @Parameter(title: "Notes") var notes: String?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await Self.run(title: title, start: start, end: end, allDay: allDay,
                                                                       notes: notes)))
    }
    @MainActor static func run(title: String, start: Date, end: Date, allDay: Bool, notes: String?) async throws -> String {
        let event = try await HubScheduleService.shared.createPersonalEvent(title: title, start: start, end: end, allDay: allDay,
                                                                           notes: notes)
        return "Added ‘\(event.title ?? title)’ to \(event.calendar?.title ?? HubScheduleService.personalCalendarTitle) on \(HubAssistantMoment.displayDay(HubIntentDates.day(start)))."
    }
}

struct MoveHubEventIntent: AppIntent {
    static var title: LocalizedStringResource { "Move a Hub calendar event" }
    static var description: IntentDescription { "Move a calendar event a Health checkpoint links to; the checkpoint in Hub moves too. Hub never changes the Family calendar." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Event", requestValueDialog: "Which event?") var event: HubEventEntity?
    @Parameter(title: "Start", requestValueDialog: "When should it start?") var start: Date?
    @Parameter(title: "End", requestValueDialog: "When should it end?") var end: Date?
    @Parameter(title: "All day", default: false) var allDay: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("Move \(\.$event) to \(\.$start) until \(\.$end)") { \.$allDay }
    }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let event else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.events()).isEmpty else {
                return .result(dialog: "Hub links to no calendar events, so there is nothing to move.")
            }
            throw $event.needsValueError("Which event?")
        }
        if let refusal = HubVoiceTargets.moveRefusal(event.target, current: HubVoiceCatalog.events()) {
            return .result(dialog: IntentDialog(stringLiteral: refusal))
        }
        guard let start else { throw $start.needsValueError(IntentDialog(stringLiteral: "When should ‘\(event.title)’ start?")) }
        guard let end else { throw $end.needsValueError("When should it end?") }
        let wholeDay = HubIntentDates.spokenAllDay(start: start, end: end, allDay: allDay)
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.moveQuestion(
            event.target, to: HubIntentDates.moment(start, allDay: wholeDay))))
        return .result(dialog: IntentDialog(stringLiteral: try await Self.runSpoken(eventID: event.id, start: start, end: end,
                                                                                    allDay: allDay)))
    }

    /// Siri's move once confirmed: start and end both at midnight are whole days (as a spoken
    /// reminder date is), so neither the event nor its checkpoint lands at 00:00.
    @MainActor static func runSpoken(eventID: String, start: Date, end: Date, allDay: Bool, store: PlanStore = .shared,
                                     move: HubActionRunner.EventMove = MoveHubEventIntent.run(eventID:start:end:allDay:)) async throws -> String {
        try await HubActionRunner.moveEvent(eventID, start: start, end: end,
                                            allDay: HubIntentDates.spokenAllDay(start: start, end: end, allDay: allDay),
                                            store: store, move: move)
    }
    @MainActor static func run(eventID: String, start: Date, end: Date, allDay: Bool) async throws -> String {
        let event = try await HubScheduleService.shared.moveEvent(eventID, start: start, end: end, allDay: allDay)
        return "Moved ‘\(event.title ?? "the event")’ to \(HubAssistantMoment.displayDay(HubIntentDates.day(start)))."
    }
}

struct AddHubTodoIntent: AppIntent {
    static var title: LocalizedStringResource { "Add a Hub to-do" }
    static var description: IntentDescription { "Add a to-do to Hub's house list. It is not linked to a reminder." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Title") var title: String
    @Parameter(title: "Due date") var due: Date?
    @Parameter(title: "Notes") var notes: String?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try Self.run(title: title, due: due.map(HubIntentDates.day), notes: notes)))
    }
    /// New to-dos join the possession and repairs stage, where the house's open work is after registration.
    @MainActor static func run(title: String, due: String?, notes: String?, store: PlanStore = .shared) throws -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HubScheduleError.message("A to-do needs a title.") }
        if let due { guard HealthEngine.date(due) != nil else { throw HubScheduleError.message("That due date is not a real day.") } }
        store.data.tasks.append(JourneyTask(id: "todo-\(UUID().uuidString.lowercased())", stage: .handover, title: title, detail: "",
                                            required: false, dueDate: due ?? "", notes: notes ?? ""))
        return "Added the to-do ‘\(title)’" + (due.map { ", due \(HubAssistantMoment.displayDay($0))." } ?? ".")
    }
}

struct RescheduleHubTodoIntent: AppIntent {
    static var title: LocalizedStringResource { "Move a Hub to-do" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "To-do", requestValueDialog: "Which to-do?") var todo: HubTodoEntity?
    @Parameter(title: "New due date", requestValueDialog: "When should it be due?") var due: Date?
    static var parameterSummary: some ParameterSummary { Summary("Move \(\.$todo) to \(\.$due)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let todo else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.todos()).isEmpty else {
                return .result(dialog: "Hub has no open to-dos, so there is nothing to move.")
            }
            throw $todo.needsValueError("Which to-do?")
        }
        if let refusal = HubVoiceTargets.moveRefusal(todo.target, current: HubVoiceCatalog.todos()) {
            return .result(dialog: IntentDialog(stringLiteral: refusal))
        }
        guard let due else { throw $due.needsValueError(IntentDialog(stringLiteral: "When should ‘\(todo.title)’ be due?")) }
        let day = HubIntentDates.day(due)
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.moveQuestion(
            todo.target, to: HubIntentDates.moment(due, allDay: true))))
        HubVoiceCatalog.readLinkedReminders()
        return .result(dialog: IntentDialog(stringLiteral: try await Self.run(todoID: todo.id, due: day)))
    }
    /// A to-do whose reminder Hub can read moves the reminder too, since the live date wins on the next read.
    @MainActor static func run(todoID: String, due: String, store: PlanStore = .shared) async throws -> String {
        guard let task = store.data.tasks.first(where: { $0.id == todoID }) else {
            throw HubScheduleError.message("That to-do is no longer in Hub.")
        }
        guard let moment = HubAssistantMoment(due), !moment.hasTime else {
            throw HubScheduleError.message("That due date is not a real day.")
        }
        if LinkedReminderStore.shared.isLive(task), let reminderID = task.reminderID {
            try await HubScheduleService.shared.rescheduleReminder(reminderID, due: HubIntentDates.reminderDue(moment))
        }
        // Found again after the wait: the list may have changed while Reminders was updated.
        guard let index = store.data.tasks.firstIndex(where: { $0.id == todoID }) else {
            throw HubScheduleError.message("The reminder moved, but the to-do was removed from Hub meanwhile.")
        }
        store.data.tasks[index].dueDate = due
        return "Moved ‘\(task.title)’ to \(HubAssistantMoment.displayDay(due))."
    }
}

struct CompleteHubTodoIntent: AppIntent {
    static var title: LocalizedStringResource { "Complete a Hub to-do" }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "To-do", requestValueDialog: "Which to-do?") var todo: HubTodoEntity?
    static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$todo)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let todo else {
            guard !HubVoiceTargets.suggested(HubVoiceCatalog.todos()).isEmpty else {
                return .result(dialog: "Hub has no open to-dos, so there is nothing to complete.")
            }
            throw $todo.needsValueError("Which to-do?")
        }
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: HubVoiceTargets.completeQuestion(todo.target)))
        // A linked to-do ticks its reminder only when Hub has read it (PlanStore.setTaskComplete).
        HubVoiceCatalog.readLinkedReminders()
        return .result(dialog: IntentDialog(stringLiteral: try Self.run(todoID: todo.id)))
    }
    @MainActor static func run(todoID: String, store: PlanStore = .shared) throws -> String {
        guard let task = store.data.tasks.first(where: { $0.id == todoID }) else {
            throw HubScheduleError.message("That to-do is no longer in Hub.")
        }
        try store.setTaskComplete(todoID, true)
        return "Marked ‘\(task.title)’ done."
    }
}

struct MarkLoanInterestPaidIntent: AppIntent {
    static var title: LocalizedStringResource { "Mark loan interest paid" }
    static var description: IntentDescription { "Record that a month's home loan interest is paid. This does not make a payment." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Interest entry ID") var interestID: String
    @Parameter(title: "Paid on") var paidOn: Date
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try Self.run(interestID: interestID, paidOn: HubIntentDates.day(paidOn))))
    }
    @MainActor static func run(interestID: String, paidOn: String, store: PlanStore = .shared) throws -> String {
        guard var entry = store.data.homeStatus?.loan?.account?.interest.first(where: { $0.id == interestID }) else {
            throw HubScheduleError.message("That interest entry is no longer in Hub.")
        }
        guard HealthEngine.date(paidOn) != nil, paidOn >= entry.appliedOn else {
            throw HubScheduleError.message("The payment date must be a real day on or after the bank applied the interest.")
        }
        entry.paidOn = paidOn
        store.saveInterestEntry(entry)
        return "Marked \(PlanStore.rupees(entry.amount)) of interest (applied \(HubAssistantMoment.displayDay(entry.appliedOn))) paid on \(HubAssistantMoment.displayDay(paidOn))."
    }
}

/// Ask Hub from Siri or Shortcuts. It only answers: an action needs a card the owner can read
/// before tapping Apply, and Siri cannot show one, so the request offers the model no actions.
struct AskHubIntent: AppIntent {
    static var title: LocalizedStringResource { "Ask Hub" }
    static var description: IntentDescription { "Ask about your house, money or health plan. Answers come from your Hub's Claude when connected, else Apple Intelligence." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Question", requestValueDialog: "What do you want to ask Hub?") var question: String
    @Parameter(title: "Section", default: .summary) var section: HubAskSection
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await HubAssistantService().ask(section: section.section, question: question, allowActions: false)
        return .result(dialog: IntentDialog(stringLiteral: "\(outcome.result.answer)\n(\(outcome.provider.label))"))
    }
}

struct SyncHubHealthRemindersIntent: AppIntent {
    static var title: LocalizedStringResource { "Update Hub health reminders" }
    static var description: IntentDescription { "Update the dated health milestones shown in Hub. Clinical items awaiting confirmation are skipped." }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        HubRouter.shared.openArea(.health)
        let service = HubScheduleService.shared
        let preview = try await service.previewHealthReminders(store: .shared)
        // A removal is applied only where its title can be read first.
        guard !preview.rows.contains(where: { ["Conflict", "Check", "Remove"].contains($0.action) }) else {
            HubRouter.shared.openTool(HubTool.connections.rawValue)
            return .result(dialog: "Some reminders need a look before they are changed or removed. Review them in Hub Connections; no changes were made.")
        }
        guard preview.writableCount > 0 else {
            HubRouter.shared.openTool(HubTool.connections.rawValue)
            return .result(dialog: "No reminder changes are ready. Review skipped items or conflicts in Hub Connections.")
        }
        try await requestConfirmation(dialog: IntentDialog(stringLiteral: "Apply \(preview.writableCount) health reminder changes to \(preview.destination)? Checkpoint start and due times will be aligned. Absolute time alerts will be replaced with a due-time alert; other relative offsets are kept. Clinical items awaiting confirmation are skipped."))
        let message = try await service.syncHealthReminders(store: .shared, expectedPreviewID: preview.id)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct HubShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenHubSectionIntent(), phrases: ["Open \(\.$section) in \(.applicationName)"],
                    shortTitle: "Open section", systemImageName: "square.grid.3x1.below.line.grid.1x2")
        AppShortcut(intent: OpenHubToolIntent(), phrases: ["Open \(\.$tool) in \(.applicationName)"],
                    shortTitle: "Open tool", systemImageName: "square.grid.2x2")
        AppShortcut(intent: AskHubIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) about \(\.$section)"],
                    shortTitle: "Ask Hub", systemImageName: "sparkles")
        // A spoken title matches the reminders Siri learnt at the last updateAppShortcutParameters();
        // the plain phrase starts the intent and Siri asks which one.
        AppShortcut(intent: RescheduleHubReminderIntent(),
                    phrases: ["Move \(\.$reminder) in \(.applicationName)",
                              "Reschedule \(\.$reminder) in \(.applicationName)",
                              "Move a reminder in \(.applicationName)",
                              "Reschedule a reminder in \(.applicationName)"],
                    shortTitle: "Move reminder", systemImageName: "calendar.badge.clock")
        // "Mark ... done", not "Move ...": a to-do and its linked reminder share a title, and two
        // shortcuts with the same verb would leave Siri guessing which list was meant.
        AppShortcut(intent: CompleteHubTodoIntent(),
                    phrases: ["Mark \(\.$todo) done in \(.applicationName)",
                              "Complete \(\.$todo) in \(.applicationName)",
                              "Complete a to-do in \(.applicationName)"],
                    shortTitle: "Complete to-do", systemImageName: "checkmark.circle")
        AppShortcut(intent: AddHubTodoIntent(), phrases: ["Add a to-do in \(.applicationName)"],
                    shortTitle: "Add to-do", systemImageName: "checklist.unchecked")
        AppShortcut(intent: CreateHubEventIntent(), phrases: ["Add an event in \(.applicationName)"],
                    shortTitle: "Add event", systemImageName: "calendar.badge.plus")
        AppShortcut(intent: AddHubReminderIntent(), phrases: ["Add a reminder in \(.applicationName)"],
                    shortTitle: "Add reminder", systemImageName: "checklist")
        AppShortcut(intent: SyncHubHealthRemindersIntent(), phrases: ["Update health reminders in \(.applicationName)"],
                    shortTitle: "Update reminders", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: AddMoveInItemIntent(), phrases: ["Add an item to my move-in list in \(.applicationName)"],
                    shortTitle: "Add move-in item", systemImageName: "cart.badge.plus")
    }
}
