import HubCore
import Foundation

/// What applying one Ask Hub card did, in a line the card shows.
enum HubActionOutcome: Equatable {
    case done(String)
    case failed(String)
}

/// Applies one validated Ask Hub action on this iPhone by calling the matching App Intent's `run`,
/// the code Siri and Shortcuts run, so a card and a spoken request make the same change. One action
/// per call, only after the owner taps Apply; a failure is returned, never skipped silently.
@MainActor
enum HubActionRunner {
    static func apply(_ action: HubAssistantAction, store: PlanStore = .shared) async -> HubActionOutcome {
        do {
            return .done(try await run(action.change, store: store))
        } catch is CancellationError {
            return .failed("Stopped before the change was made.")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func run(_ change: HubActionChange, store: PlanStore) async throws -> String {
        switch change {
        case .createReminder(let title, let due, let notes):
            return try await HubScheduleService.shared.createAssistantReminder(title: title, due: due.map(HubIntentDates.reminderDue),
                                                                               notes: notes)
        case .rescheduleReminder(let reminderID, let due):
            return try await rescheduleReminder(reminderID, to: due, store: store)
        case .completeReminder(let reminderID):
            return try await CompleteHubReminderIntent.run(reminderID: reminderID)
        case .appendReminderNote(let reminderID, let notes):
            return try await AppendHubReminderNoteIntent.run(reminderID: reminderID, note: notes)
        case .createEvent(let title, let start, let end, let notes):
            return try await CreateHubEventIntent.run(title: title, start: start.date, end: eventEnd(start: start, end: end),
                                                      allDay: !start.hasTime, notes: notes)
        case .moveEvent(let eventID, let start, let end):
            return try await moveEvent(eventID, start: start.date, end: eventEnd(start: start, end: end), allDay: !start.hasTime,
                                       store: store)
        case .addTodo(let title, let due, let notes):
            return try AddHubTodoIntent.run(title: title, due: due, notes: notes, store: store)
        case .rescheduleTodo(let todoID, let due):
            return try await RescheduleHubTodoIntent.run(todoID: todoID, due: due, store: store)
        case .completeTodo(let todoID):
            return try CompleteHubTodoIntent.run(todoID: todoID, store: store)
        case .markInterestPaid(let interestID, let paidOn):
            return try MarkLoanInterestPaidIntent.run(interestID: interestID, paidOn: paidOn, store: store)
        case .addMoveInItem(let itemName, let category, let budgetINR, let needs):
            return try addMoveInItem(itemName, category: category, budgetINR: budgetINR, needs: needs, store: store)
        case .completeRoadmapItem, .rescheduleRoadmapItem, .setRoadmapAmount, .addRoadmapItem, .setBankBalance,
             .setHoldingValue, .addHolding, .addLoanPrepayment:
            store.data = try store.data.applyingUpdates([change])
            return "Saved."
        }
    }

    typealias ReminderMove = @MainActor (_ reminderID: String, _ due: Date) async throws -> String
    typealias EventMove = @MainActor (_ eventID: String, _ start: Date, _ end: Date, _ allDay: Bool) async throws -> String

    /// Moves a reminder, and the Health checkpoint linked to it. Ask Hub's Apply and Siri
    /// (RescheduleHubReminderIntent) both come here, so the checkpoint follows either way. `move`
    /// is the EventKit edit, replaced in tests.
    static func rescheduleReminder(_ reminderID: String, to due: HubAssistantMoment, store: PlanStore,
                                   move: ReminderMove = RescheduleHubReminderIntent.run(reminderID:due:)) async throws -> String {
        let line = try await move(reminderID, HubIntentDates.reminderDue(due))
        return line + movingCheckpoint(linkedTo: reminderID, .reminder, to: due, store: store)
    }

    /// Moves one calendar event, and the Health checkpoint linked to it; shared with Siri
    /// (MoveHubEventIntent) like `rescheduleReminder`.
    static func moveEvent(_ eventID: String, start: Date, end: Date, allDay: Bool, store: PlanStore,
                          move: EventMove = MoveHubEventIntent.run(eventID:start:end:allDay:)) async throws -> String {
        let line = try await move(eventID, start, end, allDay)
        return line + movingCheckpoint(linkedTo: eventID, .event, to: HubIntentDates.moment(start, allDay: allDay), store: store)
    }

    /// A reminder or event a Health checkpoint links to was just moved: the checkpoint in the plan
    /// moves with it, or the next Health Reminders or Calendar sync would put the old date back.
    /// The card said so before Apply (HubAssistantValidator.movesCheckpoint). Returns what to add
    /// to the result line; empty when no checkpoint links to the id.
    static func movingCheckpoint(linkedTo id: String, _ link: HealthEngine.MilestoneLink, to moment: HubAssistantMoment,
                                 store: PlanStore) -> String {
        guard let workspace = store.data.healthWorkspace,
              let moved = HealthEngine.movingMilestone(linkedTo: id, link, to: moment.day, time: moment.time, in: workspace)
        else { return "" }
        store.healthWorkspace = moved.workspace
        return " The checkpoint ‘\(moved.title)’ in Hub moved with it."
    }

    /// A whole-day event's end is the start of the day after its last day, as EventKit stores it.
    static func eventEnd(start: HubAssistantMoment, end: HubAssistantMoment) -> Date {
        guard !start.hasTime else { return end.date }
        return HealthEngine.calendar.date(byAdding: .day, value: 1, to: end.date) ?? end.date
    }

    /// Adds the item the way the Add item form and Siri do (PlanStore.addMoveInItem, a research record) and starts
    /// its research: the hub when it runs shopping jobs, else Apple Intelligence.
    static func addMoveInItem(_ name: String, category: String, budgetINR: Double?, needs: String?, store: PlanStore) throws -> String {
        guard store.data.moveIn != nil else {
            throw HubScheduleError.message("There is no move-in list in this plan yet.")
        }
        guard let id = store.addMoveInItem(name: name, category: category, budgetINR: budgetINR, needs: needs),
              let item = store.data.moveIn?.item(id) else {
            throw HubScheduleError.message("The item needs a name, and a budget of zero or more.")
        }
        MoveInResearchModel.shared.start(store: store)
        MoveInResearchModel.shared.research(itemID: id, store: store)
        return "Added ‘\(item.title)’ to the move-in list under \(item.category); research has started."
    }
}
