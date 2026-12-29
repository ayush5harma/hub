import Foundation

// The roadmap changes a person makes by hand: repeating a line each month, carrying a change to the later
// months of such a run, deleting a line, and the assumptions beside them.

/// Why the reminder Hub made for a line should now be completed.
public enum RoadmapReminderRetirement: Equatable, Sendable {
    case done, skipped, alertOff, deleted

    public var explanation: String {
        switch self {
        case .done: "Marked done in Hub; its reminder is completed."
        case .skipped: "Marked skipped in Hub; its reminder is completed."
        case .alertOff: "Its alert is off in Hub; its reminder is completed."
        case .deleted: "Deleted in Hub; its reminder is completed."
        }
    }
}

extension RoadmapKind {
    public var title: String {
        switch self {
        case .salary: "Salary"
        case .emi: "Loan EMI"
        case .construction: "Construction"
        case .tax: "Tax"
        case .insurance: "Insurance"
        case .investment: "Investment"
        case .bill: "Bill"
        case .transfer: "Transfer"
        case .milestone: "Milestone"
        case .deadline: "Deadline"
        case .review: "Review"
        case .prepayment: "Loan prepayment"
        case .other: "Other"
        }
    }
}

public enum RoadmapSeries {
    /// The money direction the editor saves. A part payment has no Money choice: a new one, or a line turned
    /// into one, is money out, so it cannot shorten the loan without leaving the bank. A part payment the
    /// plan already holds keeps what it had, because plans written before 3.9 mark planned ones as no money
    /// movement and an edit to the amount must not also move the bank forecast (29 Dec 2026).
    public static func savedDirection(kind: RoadmapKind, chosen: RoadmapDirection, editing: RoadmapEvent?) -> RoadmapDirection {
        guard kind == .prepayment else { return chosen }
        if let editing, editing.kind == .prepayment { return editing.direction }
        return .outflow
    }

    /// The most lines one "repeat monthly" may add: ten years.
    public static let maximumMonths = 120
    public static let monthsRange = 2...maximumMonths

    /// `first` and a copy of it in each of the following months, `months` lines in all. Every day is taken
    /// from the first one, so a line on the 31st is on 28 February and back on 31 March.
    public static func monthly(_ first: RoadmapEvent, months: Int, newID: () -> String) -> [RoadmapEvent] {
        let count = min(max(months, 1), maximumMonths)
        return (0..<count).map { offset in
            guard offset > 0 else { return first }
            var next = first
            next.id = newID()
            next.date = LoanPayoffEngine.addingMonths(first.date, offset)
            return next
        }
    }

    /// Whether two dates are the same day of their months. A month's last day stands for any later day, so a
    /// run on the 30th or 31st still holds its February line.
    static func sameDayOfMonth(_ a: String, _ b: String) -> Bool {
        guard let dayA = day(a), let dayB = day(b) else { return false }
        return dayA == dayB || (isMonthEnd(a) && dayB > dayA) || (isMonthEnd(b) && dayA > dayB)
    }

    /// Calendar months from one date's month to the other's; 0 when either cannot be read.
    static func months(from: String, to: String) -> Int {
        func index(_ date: String) -> Int? {
            guard day(date) != nil, let year = Int(date.prefix(4)), let month = Int(date.dropFirst(5).prefix(2)) else { return nil }
            return year * 12 + month
        }
        guard let start = index(from), let end = index(to) else { return 0 }
        return end - start
    }

    static func day(_ date: String) -> Int? { HeldDay.number(date) == nil ? nil : Int(date.suffix(2)) }

    private static func isMonthEnd(_ date: String) -> Bool {
        HeldDay.number(date).map { HeldDay.monthEnd($0) == $0 } ?? false
    }

    /// `date`'s month on day `day`, or on the month's last day when it has no such day.
    static func moving(_ date: String, toDay day: Int) -> String {
        guard let number = HeldDay.number(date) else { return date }
        let first = HeldDay.monthStart(number)
        return HeldDay.text(min(first + max(day, 1) - 1, HeldDay.monthEnd(number)))
    }
}

extension FinanceRoadmap {
    /// The later lines of the monthly run `event` belongs to: the same title, kind and amount on the same day
    /// of a later month, and still open. Lines marked done or skipped are never part of a change. Empty when
    /// any month holds two such lines: they are two runs that nothing stored can tell apart.
    public func laterInSeries(of event: RoadmapEvent) -> [RoadmapEvent] {
        let month = String(event.date.prefix(7))
        // Every prepayment Hub adds has one title and the EMI's day, so the amount is what separates two runs.
        let alike = RoadmapEngine.sorted(events).filter {
            $0.id != event.id && $0.status.isOpen && $0.title == event.title && $0.kind == event.kind
                && $0.amount == event.amount && String($0.date.prefix(7)) >= month
                && RoadmapSeries.sameDayOfMonth($0.date, event.date)
        }
        let months = [month] + alike.map { String($0.date.prefix(7)) }
        return Set(months).count == months.count ? alike : []
    }

    /// Saves `edited` and carries what changed of its amount, title and date to the later lines of the run it
    /// was in before the change. Each later line takes the new day of the month and moves by as many months as
    /// this one did, so no month ends up with two; its other fields stay its own.
    public func savingThisAndLater(_ edited: RoadmapEvent) -> FinanceRoadmap {
        guard let index = events.firstIndex(where: { $0.id == edited.id }) else { return self }
        let original = events[index]
        let later = Set(laterInSeries(of: original).map(\.id))
        var next = self
        next.events[index] = edited
        let day = RoadmapSeries.day(edited.date)
        let months = RoadmapSeries.months(from: original.date, to: edited.date)
        let moves = months != 0 || (day != nil && day != RoadmapSeries.day(original.date))
        for i in next.events.indices where later.contains(next.events[i].id) {
            if edited.amount != original.amount { next.events[i].amount = edited.amount }
            if edited.title != original.title { next.events[i].title = edited.title }
            if moves, let day {
                let month = LoanPayoffEngine.addingMonths(String(next.events[i].date.prefix(7)) + "-01", months)
                next.events[i].date = RoadmapSeries.moving(month, toDay: day)
            }
        }
        return next
    }

    /// Takes a line off the roadmap and remembers its id, so only a line deleted here has its reminder
    /// completed: another device on the same Reminders list may hold lines this one never had.
    public func removingEvent(id: String) -> FinanceRoadmap {
        guard events.contains(where: { $0.id == id }) else { return self }
        var next = self
        next.events.removeAll { $0.id == id }
        next.deletedEventIDs = Array(((deletedEventIDs ?? []).filter { $0 != id } + [id]).suffix(Self.deletedKept))
        return next
    }

    static let deletedKept = 500

    /// Nil while the line's reminder should stay: it still asks for one, even past its day, or this phone
    /// knows nothing about it.
    public func retiredReminder(eventID: String) -> RoadmapReminderRetirement? {
        guard let event = events.first(where: { $0.id == eventID }) else {
            return deletedEventIDs?.contains(eventID) == true ? .deleted : nil
        }
        switch event.status {
        case .done: return .done
        case .skipped: return .skipped
        case .planned, .toConfirm: return event.remind ? nil : .alertOff
        }
    }

    /// Replaces the assumption with the same id, or adds it at the end.
    public func savingAssumption(_ assumption: RoadmapAssumption) -> FinanceRoadmap {
        var next = self
        if let index = next.assumptions.firstIndex(where: { $0.id == assumption.id }) {
            next.assumptions[index] = assumption
        } else {
            next.assumptions.append(assumption)
        }
        return next
    }

    public func removingAssumption(id: String) -> FinanceRoadmap {
        var next = self
        next.assumptions.removeAll { $0.id == id }
        return next
    }
}

/// What else changes when a line is deleted, for the confirmation to say before it happens. Worked out from
/// the plan with and without the line, so a `covers` link, a ticked bill and the loan are all seen.
public enum RoadmapDeletionEffects {
    public static func sentences(deleting id: String, plan: PlanData, cards: CardsWorkspace, today: String) -> [String] {
        guard let finance = plan.financeWorkspace, let roadmap = finance.roadmap,
              roadmap.events.contains(where: { $0.id == id }) else { return [] }
        var left = finance
        left.roadmap = roadmap.removingEvent(id: id)
        var without = plan
        without.financeWorkspace = left

        // Ten years ahead, so a bill the line stood for counts though it is not due this week.
        func listed(_ plan: PlanData) -> [OverdueItem] {
            TodoList.items(plan: plan, cards: cards, today: today, days: 3_653)
        }
        let before = Set(listed(plan).map(\.id))
        var said = listed(without)
            .filter { $0.kind != .roadmap && !before.contains($0.id) }
            .map { "The to-do \u{201C}\($0.title)\u{201D} will be listed again." }

        func payoffMonth(_ finance: FinanceWorkspace) -> String? {
            LoanPlan(loan: plan.homeStatus?.loan, finance: finance, today: today).onPlan?.closedOn
                .map { String($0.prefix(7)) }
        }
        if let was = payoffMonth(finance) {
            if let now = payoffMonth(left) {
                if now != was { said.append("Your debt-free month moves from \(HeldMoneyText.month(was)) to \(HeldMoneyText.month(now)).") }
            } else {
                said.append("Without it the loan has no payoff month.")
            }
        }
        return said
    }
}
