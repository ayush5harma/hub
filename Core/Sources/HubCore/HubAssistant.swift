import Foundation

// "Ask Hub": the request and reply of the hub's `assistant` job
// (the hub answers in the same shape), the app's own check of a reply against the plan, and the
// plain-text context each section sends. Every provider (Claude via the hub, Apple Private Cloud
// Compute, Apple on device) answers in this one shape, so validation and the action cards never
// depend on who answered.

/// Where Ask Hub was opened; it picks the context digest, the suggested prompts and the allowed actions.
public enum HubAssistantSection: String, Codable, Sendable, CaseIterable, Identifiable {
    case summary, home, finance, health, moveIn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .summary: "Today"
        case .home: "Home"
        case .finance: "Finance"
        case .health: "Health"
        case .moveIn: "Move-in"
        }
    }

    /// What the model may propose here. Reminders and Calendar work everywhere but Move-in; each
    /// section adds what belongs to it, so a Health answer never offers to mark loan interest paid.
    public var allowedActions: [HubActionKind] {
        let reminders: [HubActionKind] = [.createReminder, .rescheduleReminder, .completeReminder, .appendReminderNote]
        switch self {
        case .summary:
            return reminders + [.createEvent, .moveEvent, .addTodo, .rescheduleTodo, .completeTodo, .markInterestPaid]
        case .home:
            return reminders + [.createEvent, .moveEvent, .addTodo, .rescheduleTodo, .completeTodo, .markInterestPaid,
                                .addMoveInItem]
        case .finance:
            return reminders + [.createEvent, .addTodo, .rescheduleTodo, .completeTodo, .markInterestPaid]
        case .health:
            return reminders + [.createEvent, .moveEvent]
        case .moveIn:
            return [.addMoveInItem, .createReminder, .addTodo]
        }
    }
}

/// The contract's action kinds; the raw values are the wire names.
public enum HubActionKind: String, Codable, Sendable, CaseIterable {
    case createReminder, rescheduleReminder, completeReminder, appendReminderNote
    case createEvent, moveEvent
    case addTodo, rescheduleTodo, completeTodo
    case addMoveInItem
    case markInterestPaid
    // "Update with AI" on the Finance pages (HubUpdate.swift). No section of Ask Hub offers these: a hub
    // that does not know them rejects the whole request, which must not break an ordinary question.
    case completeRoadmapItem, rescheduleRoadmapItem, setRoadmapAmount, addRoadmapItem
    case setBankBalance, setHoldingValue, addHolding, addLoanPrepayment

    /// The fields this kind carries, as the model is told them.
    public var signature: String {
        switch self {
        case .createReminder: "createReminder {title, due?, notes?}"
        case .rescheduleReminder: "rescheduleReminder {reminderID, due}"
        case .completeReminder: "completeReminder {reminderID}"
        case .appendReminderNote: "appendReminderNote {reminderID, notes}"
        case .createEvent: "createEvent {title, start, end, notes?}"
        case .moveEvent: "moveEvent {eventID, start, end}"
        case .addTodo: "addTodo {title, due?, notes?}"
        case .rescheduleTodo: "rescheduleTodo {todoID, due}"
        case .completeTodo: "completeTodo {todoID}"
        case .addMoveInItem: "addMoveInItem {itemName, category, budgetINR?, needs?}"
        case .markInterestPaid: "markInterestPaid {interestID, paidOn}"
        case .completeRoadmapItem: "completeRoadmapItem {itemID, doneOn?}"
        case .rescheduleRoadmapItem: "rescheduleRoadmapItem {itemID, due}"
        case .setRoadmapAmount: "setRoadmapAmount {itemID, amountINR}"
        case .addRoadmapItem: "addRoadmapItem {title, due, direction, amountINR?, notes?}"
        case .setBankBalance: "setBankBalance {amountINR, asOf}"
        case .setHoldingValue: "setHoldingValue {holdingID, valueINR, asOf}"
        case .addHolding: "addHolding {title, valueINR, asOf, access?}"
        case .addLoanPrepayment: "addLoanPrepayment {due, amountINR}"
        }
    }
}

// MARK: Wire shapes

/// POST /app/jobs input for `{"type":"assistant"}`.
public struct HubAssistantRequest: Codable, Equatable, Sendable {
    public static let questionLimit = 2_000
    public static let contextLimit = 12_000

    public var section: HubAssistantSection
    public var question: String
    /// Today, YYYY-MM-DD in Hub's calendar.
    public var today: String
    public var context: String
    public var actions: [HubActionKind]
    /// Text the owner pasted ("Update with AI"), left out of the request when nil: a hub from before the field
    /// rejects a key it does not know.
    public var pasted: String?

    public init(section: HubAssistantSection, question: String, today: String, context: String, actions: [HubActionKind],
                pasted: String? = nil) {
        self.section = section; self.question = question; self.today = today; self.context = context; self.actions = actions
        self.pasted = pasted
    }

    /// A request inside the contract's limits: the question trimmed and 1...2000 characters, the
    /// context cut to 12,000 characters, today a real day.
    public static func make(section: HubAssistantSection, question: String, today: String, context: String,
                            actions: [HubActionKind]? = nil) throws -> HubAssistantRequest {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { throw HubAssistantError.emptyQuestion }
        guard asked.count <= questionLimit else { throw HubAssistantError.questionTooLong(questionLimit) }
        guard HealthEngine.date(today) != nil else { throw HubAssistantError.invalidToday(today) }
        return HubAssistantRequest(section: section, question: asked, today: today,
                                   context: String(context.prefix(contextLimit)),
                                   actions: actions ?? section.allowedActions)
    }
}

/// One proposed action as it arrives: every field optional and read leniently, so one malformed
/// field drops that action (with a reason) instead of the whole answer.
public struct HubProposedAction: Codable, Equatable, Sendable {
    public var kind: String
    public var why: String?
    public var title: String?
    public var due: String?
    public var notes: String?
    public var reminderID: String?
    public var start: String?
    public var end: String?
    public var eventID: String?
    public var todoID: String?
    public var itemName: String?
    public var category: String?
    public var budgetINR: Double?
    public var needs: String?
    public var interestID: String?
    public var paidOn: String?
    public var itemID: String?
    public var doneOn: String?
    public var amountINR: Double?
    public var direction: String?
    public var asOf: String?
    public var holdingID: String?
    public var valueINR: Double?
    public var access: String?
    /// Names of fields that were sent with a value of the wrong type. An optional one would otherwise read as
    /// left out, and the change would be offered without it.
    public private(set) var malformed: Set<String> = []

    public init(kind: String, why: String? = nil, title: String? = nil, due: String? = nil, notes: String? = nil,
                reminderID: String? = nil, start: String? = nil, end: String? = nil, eventID: String? = nil,
                todoID: String? = nil, itemName: String? = nil, category: String? = nil, budgetINR: Double? = nil,
                needs: String? = nil, interestID: String? = nil, paidOn: String? = nil, itemID: String? = nil,
                doneOn: String? = nil, amountINR: Double? = nil, direction: String? = nil, asOf: String? = nil,
                holdingID: String? = nil, valueINR: Double? = nil, access: String? = nil) {
        self.kind = kind; self.why = why; self.title = title; self.due = due; self.notes = notes
        self.reminderID = reminderID; self.start = start; self.end = end; self.eventID = eventID; self.todoID = todoID
        self.itemName = itemName; self.category = category; self.budgetINR = budgetINR; self.needs = needs
        self.interestID = interestID; self.paidOn = paidOn
        self.itemID = itemID; self.doneOn = doneOn; self.amountINR = amountINR; self.direction = direction
        self.asOf = asOf; self.holdingID = holdingID; self.valueINR = valueINR; self.access = access
    }

    private enum CodingKeys: String, CodingKey {
        case kind, why, title, due, notes, reminderID, start, end, eventID, todoID, itemName, category, budgetINR, needs
        case interestID, paidOn, itemID, doneOn, amountINR, direction, asOf, holdingID, valueINR, access
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
        kind = text(.kind) ?? ""
        why = text(.why); title = text(.title); due = text(.due); notes = text(.notes)
        reminderID = text(.reminderID); start = text(.start); end = text(.end); eventID = text(.eventID)
        todoID = text(.todoID); itemName = text(.itemName); category = text(.category); needs = text(.needs)
        interestID = text(.interestID); paidOn = text(.paidOn)
        budgetINR = (try? c.decodeIfPresent(Double.self, forKey: .budgetINR)) ?? nil
        itemID = text(.itemID); doneOn = text(.doneOn); direction = text(.direction); asOf = text(.asOf)
        holdingID = text(.holdingID); access = text(.access)
        func number(_ key: CodingKeys) -> Double? { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? nil }
        amountINR = number(.amountINR); valueINR = number(.valueINR)
        for (key, value) in [(CodingKeys.doneOn, doneOn as Any?), (.notes, notes), (.access, access), (.amountINR, amountINR)]
        where value == nil && c.contains(key) && (try? c.decodeNil(forKey: key)) == false {
            malformed.insert(key.stringValue)
        }
    }
}

/// The job's result. Entries of `actions` that are not objects are counted, not decoded.
public struct HubAssistantReply: Codable, Equatable, Sendable {
    public var answer: String
    public var actions: [HubProposedAction]
    /// Array entries that could not be read as an action at all.
    public var unreadableActions = 0
    /// What the hub itself left out and why, when it says so (an optional `dropped` list of lines);
    /// shown beside the app's own reasons so nothing disappears unexplained.
    public var hubDropped: [String] = []

    public init(answer: String, actions: [HubProposedAction] = []) {
        self.answer = answer; self.actions = actions
    }

    private enum CodingKeys: String, CodingKey { case answer, actions, dropped }
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        answer = try c.decode(String.self, forKey: .answer)
        actions = []
        // The hub sends `dropped` as a count of the proposed actions it removed (wrong kind, missing or malformed field,
        // past the eighth); a list of lines is read too, for a hub that explains each one.
        if let count = (try? c.decodeIfPresent(Int.self, forKey: .dropped)) ?? nil {
            hubDropped = count > 0 ? ["\(count) suggested change\(count == 1 ? "" : "s") that did not meet its rules"] : []
        } else {
            let dropped = (try? c.decodeIfPresent([String].self, forKey: .dropped)) ?? nil
            hubDropped = Array((dropped ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(20))
        }
        guard c.contains(.actions), (try? c.decodeNil(forKey: .actions)) == false,
              var list = try? c.nestedUnkeyedContainer(forKey: .actions) else { return }
        while !list.isAtEnd {
            if let action = try? list.decode(HubProposedAction.self) {
                actions.append(action)
            } else {
                unreadableActions += 1
                guard (try? list.decode(Skip.self)) != nil else { break }
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(answer, forKey: .answer)
        try c.encode(actions, forKey: .actions)
    }
}

public enum HubAssistantError: LocalizedError, Equatable {
    case emptyQuestion
    case questionTooLong(Int)
    case invalidToday(String)
    case emptyAnswer

    public var errorDescription: String? {
        switch self {
        case .emptyQuestion: "Type a question first."
        case .questionTooLong(let limit): "Keep the question under \(limit) characters."
        case .invalidToday(let day): "Today's date could not be read (\(day))."
        case .emptyAnswer: "The answer was empty."
        }
    }
}

// MARK: Dates

/// A contract date: "YYYY-MM-DD" or "YYYY-MM-DDTHH:MM", in the phone's zone.
public struct HubAssistantMoment: Equatable, Hashable, Sendable, Comparable {
    public let day: String
    /// "HH:MM", or nil for a whole day.
    public let time: String?

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(omittingEmptySubsequences: false) { $0 == "T" || $0 == " " }
        guard (1...2).contains(parts.count), HealthEngine.date(String(parts[0])) != nil else { return nil }
        day = String(parts[0])
        guard parts.count == 2 else { time = nil; return }
        let clock = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard clock.count == 2, clock[0].count == 2, clock[1].count == 2,
              let hour = Int(clock[0]), let minute = Int(clock[1]), (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        time = String(parts[1])
    }

    /// The instant in the phone's zone; a whole day starts at midnight.
    public var date: Date {
        var components = HealthEngine.calendar.dateComponents([.year, .month, .day], from: HealthEngine.date(day)!)
        if let time {
            components.hour = Int(time.prefix(2)); components.minute = Int(time.suffix(2))
        }
        return HealthEngine.calendar.date(from: components)!
    }

    public var hasTime: Bool { time != nil }
    /// The day and time a reminder is saved with: one given as a whole day rings at the roadmap's 09:00.
    public var asReminder: HubAssistantMoment {
        hasTime ? self : HubAssistantMoment("\(day)T\(RoadmapEngine.defaultReminderTime)") ?? self
    }
    public var text: String { time.map { "\(day)T\($0)" } ?? day }

    /// "Fri 27 Nov 2026" or "Fri 27 Nov 2026, 09:30", the same on every device.
    public var display: String {
        let base = HubAssistantMoment.displayDay(day)
        return time.map { "\(base), \($0)" } ?? base
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.date < rhs.date }

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Fri 27 Nov 2026" for a YYYY-MM-DD day; the input unchanged when it is not a real day.
    public static func displayDay(_ day: String) -> String {
        guard let date = HealthEngine.date(day) else { return day }
        let c = HealthEngine.calendar.dateComponents([.weekday, .day, .month, .year], from: date)
        return "\(weekdays[c.weekday! - 1]) \(c.day!) \(months[c.month! - 1]) \(c.year!)"
    }

    /// "Fri" for a YYYY-MM-DD day.
    public static func weekday(_ day: String) -> String {
        guard let date = HealthEngine.date(day) else { return "" }
        return weekdays[HealthEngine.calendar.component(.weekday, from: date) - 1]
    }

    static func weekdayName(_ calendarWeekday: Int) -> String {
        (1...7).contains(calendarWeekday) ? weekdays[calendarWeekday - 1] : "?"
    }
}

// MARK: Validated actions

/// One action after the app's checks, with typed values.
public enum HubActionChange: Equatable, Sendable {
    case createReminder(title: String, due: HubAssistantMoment?, notes: String?)
    case rescheduleReminder(reminderID: String, due: HubAssistantMoment)
    case completeReminder(reminderID: String)
    case appendReminderNote(reminderID: String, notes: String)
    case createEvent(title: String, start: HubAssistantMoment, end: HubAssistantMoment, notes: String?)
    case moveEvent(eventID: String, start: HubAssistantMoment, end: HubAssistantMoment)
    /// To-dos carry a day only (JourneyTask.dueDate).
    case addTodo(title: String, due: String?, notes: String?)
    case rescheduleTodo(todoID: String, due: String)
    case completeTodo(todoID: String)
    case addMoveInItem(itemName: String, category: String, budgetINR: Double?, needs: String?)
    case markInterestPaid(interestID: String, paidOn: String)
    case completeRoadmapItem(itemID: String, doneOn: String?)
    /// Roadmap items are dated by day; `time` is nil unless one was given, which leaves the item's own.
    case rescheduleRoadmapItem(itemID: String, date: String, time: String?)
    case setRoadmapAmount(itemID: String, amountINR: Double)
    case addRoadmapItem(title: String, date: String, time: String?, direction: RoadmapDirection, amountINR: Double?,
                        notes: String?)
    case setBankBalance(amountINR: Double, asOf: String)
    case setHoldingValue(holdingID: String, valueINR: Double, asOf: String)
    case addHolding(title: String, valueINR: Double, asOf: String, access: HoldingAccess?)
    case addLoanPrepayment(date: String, amountINR: Double)

    public var kind: HubActionKind {
        switch self {
        case .createReminder: .createReminder
        case .rescheduleReminder: .rescheduleReminder
        case .completeReminder: .completeReminder
        case .appendReminderNote: .appendReminderNote
        case .createEvent: .createEvent
        case .moveEvent: .moveEvent
        case .addTodo: .addTodo
        case .rescheduleTodo: .rescheduleTodo
        case .completeTodo: .completeTodo
        case .addMoveInItem: .addMoveInItem
        case .markInterestPaid: .markInterestPaid
        case .completeRoadmapItem: .completeRoadmapItem
        case .rescheduleRoadmapItem: .rescheduleRoadmapItem
        case .setRoadmapAmount: .setRoadmapAmount
        case .addRoadmapItem: .addRoadmapItem
        case .setBankBalance: .setBankBalance
        case .setHoldingValue: .setHoldingValue
        case .addHolding: .addHolding
        case .addLoanPrepayment: .addLoanPrepayment
        }
    }
}

/// An action card's content: what it acts on and exactly what changes.
public struct HubAssistantAction: Identifiable, Equatable, Sendable {
    /// Position in the model's list, stable for the life of one answer.
    public let id: Int
    public let why: String
    public let change: HubActionChange
    /// "Reminder ‘Call the builder’", "New calendar event".
    public let target: String
    /// The current value; nil when the action creates something.
    public let before: String?
    public let after: String
    /// What else the change does that the line above does not say.
    public let caution: String?

    public init(id: Int, why: String, change: HubActionChange, target: String, before: String?, after: String,
                caution: String? = nil) {
        self.id = id; self.why = why; self.change = change; self.target = target; self.before = before; self.after = after
        self.caution = caution
    }

    /// "Insurance premium: 5 Jan → 12 Jan", "New: Car service, 12 Jan".
    public var preview: String { "\(target): " + (before.map { "\($0) → " } ?? "") + after }
    /// The same for VoiceOver, which reads the arrow as a symbol's name.
    public var spokenPreview: String { "\(target): " + (before.map { "from \($0) to " } ?? "") + after }

    public var kind: HubActionKind { change.kind }

    /// Whether the change is ticked when first shown. A bank balance is not: what was pasted is usually one
    /// account's, and saving it over the total of all accounts would wreck the roadmap's projection.
    public var startsTicked: Bool { kind != .setBankBalance }
}

/// What the app shows: the answer, the actions that passed, and one line per action that did not.
public struct HubAssistantResult: Equatable, Sendable {
    public var answer: String
    public var actions: [HubAssistantAction]
    public var dropped: [String]
    public init(answer: String, actions: [HubAssistantAction] = [], dropped: [String] = []) {
        self.answer = answer; self.actions = actions; self.dropped = dropped
    }
}

/// The records an action may name, read from the plan (and the live reminders) when the question was asked.
public struct HubAssistantTargets: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var title: String
        /// YYYY-MM-DD or YYYY-MM-DDTHH:MM, nil when undated.
        public var when: String?
        public var done: Bool
        /// True for a Health checkpoint's reminder or event: moving it moves the checkpoint in Hub too.
        public var checkpoint: Bool
        public init(title: String, when: String? = nil, done: Bool = false, checkpoint: Bool = false) {
            self.title = title; self.when = when; self.done = done; self.checkpoint = checkpoint
        }
    }

    public var reminders: [String: Item]
    public var events: [String: Item]
    public var todos: [String: Item]
    public var interest: [String: HomeLoanInterestEntry]

    /// The money records "Update with AI" can change.
    public var money: HubMoneyTargets

    /// The title of the calendar a new event goes to, when the device could read it.
    public var eventCalendarTitle: String?
    /// What the plan alone says about it, for a card made before the calendars can be read.
    var eventCalendarFromPlan = "your default calendar"

    /// "the calendar ‘Work’", as a card names where a new event goes.
    var eventCalendarWords: String { eventCalendarTitle.map { "the calendar ‘\($0)’" } ?? eventCalendarFromPlan }

    public init(reminders: [String: Item] = [:], events: [String: Item] = [:], todos: [String: Item] = [:],
                interest: [String: HomeLoanInterestEntry] = [:], money: HubMoneyTargets = HubMoneyTargets()) {
        self.reminders = reminders; self.events = events; self.todos = todos; self.interest = interest
        self.money = money
    }

    /// The reminders linked from to-dos and health checkpoints, the checkpoints' calendar events,
    /// the open and done to-dos (retired ones are not offered), and the loan's interest entries.
    /// `extraReminders` adds reminders the app found by other means (Hub-owned roadmap reminders).
    public init(plan: PlanData, reminders source: (any LinkedReminderSource)?, extraReminders: [String: Item] = [:]) {
        var reminders = extraReminders
        var todos: [String: Item] = [:]
        for linked in LinkedTasks.merge(plan.tasks, source: source) where !linked.task.isRetired {
            let task = linked.task
            let due = task.dueDate.isEmpty ? nil : task.dueDate
            todos[task.id] = Item(title: task.title, when: due, done: task.complete)
            if let id = HubAssistantTargets.cleanID(task.reminderID) {
                reminders[id] = Item(title: linked.reminder?.title ?? task.title, when: due, done: task.complete)
            }
        }
        var events: [String: Item] = [:]
        if let health = plan.healthWorkspace {
            for milestone in health.milestones {
                let day = HealthEngine.scheduledDate(for: milestone, in: health)
                let when = day.map { day in HubAssistantTargets.timeText(milestone.time).map { "\(day)T\($0)" } ?? day }
                let item = Item(title: milestone.title, when: when, done: milestone.completed, checkpoint: true)
                if let id = HubAssistantTargets.cleanID(milestone.reminderID) { reminders[id] = item }
                if let id = HubAssistantTargets.cleanID(milestone.calendarEventID) { events[id] = item }
            }
        }
        var interest: [String: HomeLoanInterestEntry] = [:]
        for entry in plan.homeStatus?.loan?.account?.interest ?? [] { interest[entry.id] = entry }
        self.init(reminders: reminders, events: events, todos: todos, interest: interest, money: HubMoneyTargets(plan: plan))
        let name = plan.calendarRules.eventCalendarName
        if !name.isEmpty {
            eventCalendarFromPlan = "the calendar ‘\(name)’"
        } else if plan.hubConnections?.eventCalendarID.isEmpty == false {
            eventCalendarFromPlan = "the calendar chosen in Connections"
        }
    }

    static func cleanID(_ id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return id
    }

    /// "HH:MM" when the plan's time reads as one.
    static func timeText(_ time: String) -> String? {
        let trimmed = time.trimmingCharacters(in: .whitespaces)
        return HubAssistantMoment("2000-01-01T\(trimmed)") != nil ? trimmed : nil
    }
}

/// Checks a reply against the plan before anything is shown: ids exist, dates are real India-time
/// dates ahead of `now` (a whole day from today on; a time later than now), an end is after its
/// start, amounts are finite and not negative, at most eight actions.
/// Without `now`, only the day is compared.
/// What fails is dropped with a reason the sheet shows; nothing is repaired or guessed.
public enum HubAssistantValidator {
    public static let maximumActions = 8
    public static let answerLimit = 2_000
    static let titleLimit = 200
    static let notesLimit = 1_000

    public static func validate(_ reply: HubAssistantReply, allowed: [HubActionKind], targets: HubAssistantTargets,
                                today: String, now: Date? = nil) throws -> HubAssistantResult {
        let answer = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw HubAssistantError.emptyAnswer }
        var result = HubAssistantResult(answer: String(answer.prefix(answerLimit)))
        result.dropped += reply.hubDropped.map { "Your Hub left out: " + clip(firstLine($0), notesLimit) }
        if reply.unreadableActions > 0 {
            result.dropped.append(count(reply.unreadableActions, "proposed action") + " could not be read.")
        }
        for (index, proposed) in reply.actions.enumerated() {
            guard result.actions.count < maximumActions else {
                result.dropped.append("Only the first \(maximumActions) actions are shown; \(reply.actions.count - index) more were left out.")
                break
            }
            switch check(proposed, id: index, allowed: allowed, targets: targets, today: today, now: now) {
            // Listed twice, an addition would be saved twice.
            case .success(let action) where result.actions.contains(where: { $0.change == action.change }):
                result.dropped.append("Left out: the same change was listed twice.")
            case .success(let action): result.actions.append(action)
            case .failure(let reason): result.dropped.append(reason.text)
            }
        }
        return result
    }

    struct Reason: Error { let text: String }

    /// The card line for a checkpoint's reminder or event: Apply re-dates the checkpoint as well.
    static let movesCheckpoint = "; also moves the checkpoint in Hub"

    static func check(_ p: HubProposedAction, id: Int, allowed: [HubActionKind], targets: HubAssistantTargets,
                      today: String, now: Date? = nil) -> Result<HubAssistantAction, Reason> {
        guard let kind = HubActionKind(rawValue: p.kind) else {
            return .failure(Reason(text: "An action of an unknown kind (\(clip(p.kind, 40))) was left out."))
        }
        guard allowed.contains(kind) else {
            return .failure(Reason(text: "A \(kind.rawValue) action is not offered here and was left out."))
        }
        let why = clip(plain(firstLine(p.why ?? "")), titleLimit)
        func fail(_ text: String) -> Result<HubAssistantAction, Reason> { .failure(Reason(text: "\(kind.rawValue): \(text)")) }
        func ok(_ change: HubActionChange, target: String, before: String?, after: String) -> Result<HubAssistantAction, Reason> {
            .success(HubAssistantAction(id: id, why: why, change: change, target: target, before: before, after: after))
        }
        func required(_ text: String?, _ limit: Int, lines: Bool = false) -> String? {
            let cleaned = plain(text ?? "", lines: lines)
            return cleaned.isEmpty ? nil : clip(cleaned, limit)
        }
        // Notes and needs, which keep their lines.
        func optional(_ text: String?, _ limit: Int) -> String? { required(text, limit, lines: true) }
        // What is written is what is shown: every stored note is in the preview (2026-12-27).
        func noted(_ text: String?, _ label: String = "Note") -> String { text.map { "\n\(label): \($0)" } ?? "" }
        func moment(_ text: String?) -> HubAssistantMoment?? {
            guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return .some(nil) }
            guard let parsed = HubAssistantMoment(text) else { return nil }
            return .some(parsed)
        }
        func when(_ text: String?) -> String { text.flatMap(HubAssistantMoment.init)?.display ?? "No date" }
        func past(_ moment: HubAssistantMoment) -> Bool { isPast(moment, today: today, now: now) }

        switch kind {
        case .createReminder:
            guard let title = required(p.title, titleLimit) else { return fail("a reminder needs a title.") }
            guard let due = moment(p.due) else { return fail("‘\(clip(p.due ?? "", 30))’ is not a real date.") }
            if let due, past(due) { return fail("the due date \(due.display) is in the past.") }
            let notes = optional(p.notes, notesLimit)
            return ok(.createReminder(title: title, due: due, notes: notes), target: "New reminder ‘\(title)’",
                      before: nil, after: (due.map { "Due \($0.asReminder.display)" } ?? "No due date") + noted(notes))
        case .rescheduleReminder:
            guard let id = HubAssistantTargets.cleanID(p.reminderID), let item = targets.reminders[id] else {
                return fail("no reminder Hub knows has that id.")
            }
            guard let parsed = moment(p.due), let due = parsed else { return fail("the new due date is missing or not a real date.") }
            guard !past(due) else { return fail("the new due date \(due.display) is in the past.") }
            return ok(.rescheduleReminder(reminderID: id, due: due), target: "Reminder ‘\(item.title)’",
                      before: "Due \(when(item.when))", after: "Due \(due.asReminder.display)" + (item.checkpoint ? movesCheckpoint : ""))
        case .completeReminder:
            guard let id = HubAssistantTargets.cleanID(p.reminderID), let item = targets.reminders[id] else {
                return fail("no reminder Hub knows has that id.")
            }
            guard !item.done else { return fail("‘\(item.title)’ is already completed.") }
            return ok(.completeReminder(reminderID: id), target: "Reminder ‘\(item.title)’", before: "Open", after: "Completed")
        case .appendReminderNote:
            guard let id = HubAssistantTargets.cleanID(p.reminderID), let item = targets.reminders[id] else {
                return fail("no reminder Hub knows has that id.")
            }
            guard let notes = optional(p.notes, notesLimit) else { return fail("there is no note to add.") }
            return ok(.appendReminderNote(reminderID: id, notes: notes), target: "Reminder ‘\(item.title)’",
                      before: nil, after: "Adds the note: \(notes)")
        case .createEvent:
            guard let title = required(p.title, titleLimit) else { return fail("an event needs a title.") }
            switch span(p.start, p.end, today: today, now: now) {
            case .failure(let reason): return fail(reason.text)
            case .success(let (start, end)):
                let notes = optional(p.notes, notesLimit)
                return ok(.createEvent(title: title, start: start, end: end, notes: notes),
                          target: "New event ‘\(title)’ in \(targets.eventCalendarWords)", before: nil, after: spanText(start, end) + noted(notes))
            }
        case .moveEvent:
            guard let id = HubAssistantTargets.cleanID(p.eventID), let item = targets.events[id] else {
                return fail("no calendar event Hub knows has that id.")
            }
            switch span(p.start, p.end, today: today, now: now) {
            case .failure(let reason): return fail(reason.text)
            case .success(let (start, end)):
                return ok(.moveEvent(eventID: id, start: start, end: end), target: "Event ‘\(item.title)’",
                          before: when(item.when), after: spanText(start, end) + (item.checkpoint ? movesCheckpoint : ""))
            }
        case .addTodo:
            guard let title = required(p.title, titleLimit) else { return fail("a to-do needs a title.") }
            guard let due = moment(p.due) else { return fail("‘\(clip(p.due ?? "", 30))’ is not a real date.") }
            if let due, due.day < today { return fail("the due date \(due.display) is in the past.") }
            let notes = optional(p.notes, notesLimit)
            return ok(.addTodo(title: title, due: due?.day, notes: notes), target: "New to-do ‘\(title)’", before: nil,
                      after: (due.map { "Due \(HubAssistantMoment.displayDay($0.day))" } ?? "No due date") + noted(notes))
        case .rescheduleTodo:
            guard let id = HubAssistantTargets.cleanID(p.todoID), let item = targets.todos[id] else {
                return fail("no to-do has that id.")
            }
            guard !item.done else { return fail("‘\(item.title)’ is already done.") }
            guard let parsed = moment(p.due), let due = parsed else { return fail("the new due date is missing or not a real date.") }
            guard due.day >= today else { return fail("the new due date \(due.display) is in the past.") }
            return ok(.rescheduleTodo(todoID: id, due: due.day), target: "To-do ‘\(item.title)’",
                      before: "Due \(item.when.map(HubAssistantMoment.displayDay) ?? "no date")",
                      after: "Due \(HubAssistantMoment.displayDay(due.day))")
        case .completeTodo:
            guard let id = HubAssistantTargets.cleanID(p.todoID), let item = targets.todos[id] else {
                return fail("no to-do has that id.")
            }
            guard !item.done else { return fail("‘\(item.title)’ is already done.") }
            return ok(.completeTodo(todoID: id), target: "To-do ‘\(item.title)’", before: "Open", after: "Done")
        case .addMoveInItem:
            guard let name = required(p.itemName, titleLimit) else { return fail("an item needs a name.") }
            guard let category = required(p.category, 60) else { return fail("an item needs a category.") }
            if let budget = p.budgetINR, !AmountLimit.holds(budget) || budget < 0 {
                return fail("the budget must be a positive amount in rupees.")
            }
            let budgetText = p.budgetINR.map { ", budget \(Rupees.text($0))" } ?? ""
            let needs = optional(p.needs, 500)
            return ok(.addMoveInItem(itemName: name, category: category, budgetINR: p.budgetINR, needs: needs),
                      target: "Move-in list", before: nil, after: "Adds ‘\(name)’ under \(category)\(budgetText)" + noted(needs, "Needs"))
        case .markInterestPaid:
            guard let id = HubAssistantTargets.cleanID(p.interestID), let entry = targets.interest[id] else {
                return fail("no loan interest entry has that id.")
            }
            guard !entry.isPaid else { return fail("that month's interest is already marked paid.") }
            guard let paidOn = p.paidOn?.trimmingCharacters(in: .whitespaces), HealthEngine.date(paidOn) != nil else {
                return fail("the payment date is missing or not a real date.")
            }
            guard paidOn <= today else { return fail("the payment date \(HubAssistantMoment.displayDay(paidOn)) is in the future.") }
            guard paidOn >= entry.appliedOn else { return fail("the payment date is before the bank applied the interest.") }
            guard entry.amount.isFinite, entry.amount >= 0 else { return fail("that entry's amount is not a usable number.") }
            let applied = HubAssistantMoment.displayDay(entry.appliedOn)
            return ok(.markInterestPaid(interestID: id, paidOn: paidOn),
                      target: "Loan interest of \(Rupees.text(entry.amount)) applied \(applied)",
                      before: "Unpaid", after: "Paid on \(HubAssistantMoment.displayDay(paidOn))")
        case .completeRoadmapItem, .rescheduleRoadmapItem, .setRoadmapAmount, .addRoadmapItem, .setBankBalance,
             .setHoldingValue, .addHolding, .addLoanPrepayment:
            return checkMoney(p, kind: kind, id: id, why: why, money: targets.money, today: today)
        }
    }

    /// Before today, or today at a time that has passed. A whole day today is ahead.
    static func isPast(_ moment: HubAssistantMoment, today: String, now: Date?) -> Bool {
        if moment.day < today { return true }
        guard moment.hasTime, let now else { return false }
        return moment.date <= now
    }

    /// Start and end both whole days or both timed; the end after the start (a whole-day event
    /// may end on its start day); not before today, nor earlier today than `now`.
    static func span(_ start: String?, _ end: String?, today: String,
                     now: Date? = nil) -> Result<(HubAssistantMoment, HubAssistantMoment), Reason> {
        guard let start = start.flatMap(HubAssistantMoment.init), let end = end.flatMap(HubAssistantMoment.init) else {
            return .failure(Reason(text: "the start or end is missing or not a real date."))
        }
        guard start.hasTime == end.hasTime else {
            return .failure(Reason(text: "the start and end must both have a time, or both be whole days."))
        }
        guard start.hasTime ? end > start : end.day >= start.day else {
            return .failure(Reason(text: "the end (\(end.display)) is not after the start (\(start.display))."))
        }
        guard !isPast(start, today: today, now: now) else { return .failure(Reason(text: "the start \(start.display) is in the past.")) }
        return .success((start, end))
    }

    static func spanText(_ start: HubAssistantMoment, _ end: HubAssistantMoment) -> String {
        if start.hasTime, start.day == end.day, let endTime = end.time { return "\(start.display) to \(endTime)" }
        if !start.hasTime, start.day == end.day { return "\(start.display), all day" }
        return "\(start.display) to \(end.display)"
    }

    static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// Model-written text as it may be shown and stored. Control and format characters (direction
    /// overrides, zero width, tags), variation selectors and blank glyphs can make a preview read differently
    /// from what is written, so they go. The two joiners stay between Indic letters, where Hindi and its
    /// neighbours use them to shape a conjunct (2026-12-27). A title is one line; a note keeps its lines,
    /// with no run of blank ones to push text out of sight.
    static func plain(_ text: String, lines: Bool = false) -> String {
        var cleaned = String.UnicodeScalarView()
        let scalars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
        /// A letter or mark of Devanagari through Sinhala.
        func indic(_ index: Int) -> Bool {
            guard scalars.indices.contains(index), (0x0900...0x0DFF).contains(scalars[index].value) else { return false }
            switch scalars[index].properties.generalCategory {
            case .otherLetter, .modifierLetter, .nonspacingMark, .spacingMark: return true
            default: return false
            }
        }
        // Hangul fillers and the blank Braille pattern draw nothing, though Unicode calls them letters and symbols;
        // nor do the combining grapheme joiner and the two Khmer inherent vowels, which Unicode calls marks.
        let blank: Set<Unicode.Scalar> = ["\u{115F}", "\u{1160}", "\u{3164}", "\u{FFA0}", "\u{2800}",
                                          "\u{034F}", "\u{17B4}", "\u{17B5}"]
        for (index, scalar) in scalars.enumerated() {
            if scalar == "\u{200C}" || scalar == "\u{200D}" {
                if indic(index - 1), indic(index + 1) { cleaned.append(scalar) }
            } else if blank.contains(scalar) || scalar.properties.isVariationSelector {
                continue
            } else if CharacterSet.newlines.contains(scalar) {
                cleaned.append(lines ? "\n" : " ")
            } else if scalar == "\t" {
                cleaned.append(" ")
            } else {
                switch scalar.properties.generalCategory {
                case .control, .format: continue
                default: cleaned.append(scalar)
                }
            }
        }
        let rows = String(cleaned).split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(separator: " ").joined(separator: " ") }
        var kept: [String] = []
        for row in rows where !(row.isEmpty && kept.last?.isEmpty ?? true) { kept.append(row) }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    static func count(_ value: Int, _ singular: String) -> String { "\(value) \(singular)\(value == 1 ? "" : "s")" }
}
