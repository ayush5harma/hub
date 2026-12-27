import Foundation

// Outlook: how each area is doing over the long run, from fixed rules over the
// plan. No score is invented: a verdict is one of four words and always carries its reason. An
// unknown figure makes a verdict "Not set" or "Watch", never a zero, and Health is never
// "Behind" because Hub does not measure health outcomes, only whether the sprint is running.

public enum OutlookVerdict: String, CaseIterable, Sendable {
    case onTrack, watch, behind, notSet

    public var word: String {
        switch self {
        case .onTrack: "On track"
        case .watch: "Watch"
        case .behind: "Behind"
        case .notSet: "Not set"
        }
    }

    /// The share of its arc segment a verdict fills on the Overview gauge; nil draws the outline
    /// only, so "Not set" never looks like an empty (zero) score.
    public var fill: Double? {
        switch self {
        case .onTrack: 1
        case .watch: 0.66
        case .behind: 0.44
        case .notSet: nil
        }
    }
}

public enum OutlookArea: String, CaseIterable, Sendable, Identifiable {
    case house, cash, loan, health, moveIn = "move-in"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .house: "House"
        case .cash: "Cash"
        case .loan: "Loan"
        case .health: "Health"
        case .moveIn: "Move-in"
        }
    }

    /// The rule in words, for Outlook's About.
    public var rule: String {
        switch self {
        case .house:
            "House is on track before the possession target with every loan draw confirmed and no question open; "
                + "watch when a draw is unconfirmed, a question is open or no target is set; behind once the target "
                + "passes before handover; not set without a house status. Stages carry no dates of their own."
        case .cash:
            "Cash is on track when the money roadmap's lowest point is at or above the reserve floor; watch when a "
                + "month has an amount that is not known; behind when the low point is under the floor; not set "
                + "without a roadmap or a floor."
        case .loan:
            "Loan is on track when the current repayment plan clears the loan by the debt-free goal; watch when the "
                + "plan cannot be compared with it, or when the loan rate has not been checked with the lender for over a "
                + "month once a check is on record; behind when it clears the loan after the goal; not set without a goal."
        case .health:
            "Health is on track while the sprint runs with no checkpoint overdue; watch when a checkpoint is overdue "
                + "or the sprint has ended; never behind, because Hub does not measure health outcomes; not set "
                + "without a sprint start date."
        case .moveIn:
            "Move-in is on track when everything is bought (or already in the house) or possession is more than "
                + "\(OutlookRules.moveInWatchDays) days away; watch within \(OutlookRules.moveInWatchDays) days with "
                + "items not bought; behind once possession has passed with items open; not set without items."
        }
    }
}

public struct OutlookResult: Equatable, Sendable, Identifiable {
    public let area: OutlookArea
    public let verdict: OutlookVerdict
    /// One sentence with the owner's own figures.
    public let reason: String
    /// The "yyyy-MM-dd" the area's figures were recorded, when the plan keeps one.
    public let asOf: String?

    public var id: String { area.rawValue }

    public init(area: OutlookArea, verdict: OutlookVerdict, reason: String, asOf: String? = nil) {
        self.area = area; self.verdict = verdict; self.reason = reason
        self.asOf = asOf.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// How reasons write money, days and months. The app passes its own compact voice; `plain` is
/// Core's exact rupees and "2 Jan 2027" dates.
public struct OutlookFormat: Sendable {
    public var money: @Sendable (Double) -> String
    /// "yyyy-MM-dd" to words.
    public var day: @Sendable (String) -> String
    /// "yyyy-MM" to words.
    public var month: @Sendable (String) -> String

    public init(money: @escaping @Sendable (Double) -> String, day: @escaping @Sendable (String) -> String,
                month: @escaping @Sendable (String) -> String) {
        self.money = money; self.day = day; self.month = month
    }

    public static let plain = OutlookFormat(
        money: { Rupees.text($0) },
        day: { text in HealthEngine.date(text).map { words($0, "d MMM yyyy") } ?? text },
        month: { text in HealthEngine.date(text + "-01").map { words($0, "MMM yyyy") } ?? text })

    private static func words(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = HealthEngine.calendar
        formatter.timeZone = HealthEngine.calendar.timeZone
        formatter.locale = Locale(identifier: "en_IN")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

public enum OutlookRules {
    /// The owner's window (29 Nov 2026): Move-in needs watching from 60 days before possession.
    public static let moveInWatchDays = 60

    /// Every area, in Outlook's order, from one plan on one day ("yyyy-MM-dd").
    public static func evaluate(_ plan: PlanData, today: String, format: OutlookFormat = .plain) -> [OutlookResult] {
        let summary = plan.homeStatus.map { HomeStatusSummary(status: $0, payments: plan.payments, today: today) }
        let payoff = LoanPlan(loan: plan.homeStatus?.loan, finance: plan.financeWorkspace, today: today)
        return [
            house(plan.homeStatus, payments: plan.payments, today: today, format: format),
            cash(plan.financeWorkspace?.roadmap, format: format),
            loan(goal: payoff.goal, payoffMonth: payoff.onPlan?.closeMonth, computed: payoff.onPlan != nil,
                 loanEntered: payoff.loan != nil, asOf: plan.homeStatus?.asOf, format: format,
                 rateCheckDue: plan.homeStatus?.loan?.rateCheckIsDue(asOf: today) ?? false),
            health(plan.healthWorkspace, today: today, format: format),
            moveIn(plan.moveIn, daysToPossession: summary?.daysToTarget),
        ]
    }

    // MARK: House

    public static func house(_ status: HomeStatus?, payments: [PaymentMilestone], today: String,
                             format: OutlookFormat = .plain) -> OutlookResult {
        guard let status else {
            return OutlookResult(area: .house, verdict: .notSet, reason: "No house status is in the plan.")
        }
        let summary = HomeStatusSummary(status: status, payments: payments, today: today)
        let handover = status.phases.first { $0.id.lowercased() == "handover" || $0.title.lowercased() == "handover" }
        if handover?.status == .done {
            return OutlookResult(area: .house, verdict: .onTrack, reason: "The house is handed over.", asOf: status.asOf)
        }
        let target = status.construction?.targetDate
        if let days = summary.daysToTarget, days < 0, let target {
            return OutlookResult(area: .house, verdict: .behind,
                                 reason: "The \(format.day(target)) possession target has passed and the house is not handed over.",
                                 asOf: status.asOf)
        }
        let unconfirmed = status.loan?.draws.filter { $0.status == .unconfirmed }.count ?? 0
        let open = summary.openQuestions.count
        var concerns: [String] = []
        if unconfirmed > 0 { concerns.append(unconfirmed == 1 ? "1 loan draw is not confirmed" : "\(unconfirmed) loan draws are not confirmed") }
        if open > 0 { concerns.append(open == 1 ? "1 question is open" : "\(open) questions are open") }
        if summary.daysToTarget == nil { concerns.append("no possession target date is set") }
        if !concerns.isEmpty {
            return OutlookResult(area: .house, verdict: .watch, reason: sentence(concerns), asOf: status.asOf)
        }
        var reason = "\(count(summary.daysToTarget ?? 0, "day")) to the \(format.day(target ?? "")) possession target"
        reason += summary.nextStage.map { "; next stage: \($0.title)." } ?? "."
        return OutlookResult(area: .house, verdict: .onTrack, reason: reason, asOf: status.asOf)
    }

    // MARK: Cash

    public static func cash(_ roadmap: FinanceRoadmap?, format: OutlookFormat = .plain) -> OutlookResult {
        guard let roadmap else {
            return OutlookResult(area: .cash, verdict: .notSet, reason: "No money roadmap is in the plan.")
        }
        guard let floor = roadmap.reserveFloor else {
            return OutlookResult(area: .cash, verdict: .notSet, reason: "No reserve floor is set.", asOf: roadmap.asOf)
        }
        guard let trough = RoadmapEngine.trough(roadmap) else {
            return OutlookResult(area: .cash, verdict: .watch,
                                 reason: "No month's low is known: the roadmap needs an opening balance.", asOf: roadmap.asOf)
        }
        let low = "Lowest \(format.money(trough.balance)) on \(format.day(trough.date))"
        if trough.balance < floor {
            return OutlookResult(area: .cash, verdict: .behind,
                                 reason: "\(low), \(format.money(floor - trough.balance)) under the \(format.money(floor)) floor.",
                                 asOf: roadmap.asOf)
        }
        // A month from the opening balance on with no low, or with an amount nobody knows, may dip lower.
        let opening = roadmap.openingBalance.map { String($0.asOf.prefix(7)) } ?? ""
        let unknown = RoadmapEngine.months(roadmap).filter { $0.month >= opening && ($0.lowBalance == nil || $0.unknownAmountCount > 0) }
        if !unknown.isEmpty {
            let months = unknown.count == 1 ? "1 month has" : "\(unknown.count) months have"
            return OutlookResult(area: .cash, verdict: .watch,
                                 reason: "\(low), but \(months) an amount that is not known, so the low point may be lower.",
                                 asOf: roadmap.asOf)
        }
        return OutlookResult(area: .cash, verdict: .onTrack,
                             reason: "\(low), \(format.money(trough.balance - floor)) above the \(format.money(floor)) floor.",
                             asOf: roadmap.asOf)
    }

    // MARK: Loan

    /// The loan against the debt-free goal. `rateCheckDue` (HomeLoanStatus.rateCheckIsDue) makes it at
    /// least Watch: on a floating rate an unchecked month can hide a rise that moves the payoff. Behind
    /// stays Behind; the rate sentence leads when it is the reason for Watch and follows otherwise.
    public static func loan(goal: String?, payoffMonth: String?, computed: Bool, loanEntered: Bool = false, asOf: String? = nil,
                            format: OutlookFormat = .plain, rateCheckDue: Bool = false) -> OutlookResult {
        let status = DebtFreeGoal.status(goal: goal, payoffMonth: payoffMonth, computed: computed)
        let result = loanAgainstGoal(goal: goal, status: status, payoffMonth: payoffMonth, loanEntered: loanEntered,
                                     asOf: asOf, format: format)
        guard rateCheckDue else { return result }
        let unchecked = "The loan rate has not been checked for over a month."
        switch result.verdict {
        case .onTrack, .notSet:
            return OutlookResult(area: .loan, verdict: .watch, reason: "\(unchecked) \(result.reason)", asOf: result.asOf)
        case .watch, .behind:
            return OutlookResult(area: .loan, verdict: result.verdict, reason: "\(result.reason) \(unchecked)", asOf: result.asOf)
        }
    }

    private static func loanAgainstGoal(goal: String?, status: DebtFreeGoalStatus, payoffMonth: String?, loanEntered: Bool,
                                        asOf: String?, format: OutlookFormat) -> OutlookResult {
        guard let goal, !goal.isEmpty else {
            return OutlookResult(area: .loan, verdict: .notSet, reason: "No debt-free goal is set.", asOf: asOf)
        }
        let goalWords = DebtFreeGoal.isValid(goal) ? format.month(goal) : goal
        let payoff = payoffMonth.map(format.month) ?? ""
        switch status {
        case .notSet:
            return OutlookResult(area: .loan, verdict: .notSet, reason: "No debt-free goal is set.", asOf: asOf)
        case .unreadable:
            return OutlookResult(area: .loan, verdict: .watch, reason: "The goal \"\(goal)\" is not a month.", asOf: asOf)
        case .planUnknown(.loanIncomplete):
            let why = loanEntered ? "The loan record is incomplete" : "No loan is entered"
            return OutlookResult(area: .loan, verdict: .watch,
                                 reason: "\(why), so nothing can be compared with the \(goalWords) goal.", asOf: asOf)
        case .planUnknown(.notRepaidInSimulation):
            return OutlookResult(area: .loan, verdict: .watch,
                                 reason: "Your plan does not repay the loan.", asOf: asOf)
        case .ahead(let months):
            return OutlookResult(area: .loan, verdict: .onTrack,
                                 reason: "Your plan clears the loan in \(payoff), \(duration(months)) before the \(goalWords) goal.",
                                 asOf: asOf)
        case .onGoal:
            return OutlookResult(area: .loan, verdict: .onTrack,
                                 reason: "Your plan clears the loan in the goal month, \(goalWords).", asOf: asOf)
        case .behind(let months):
            return OutlookResult(area: .loan, verdict: .behind,
                                 reason: "Your plan clears the loan in \(payoff), \(duration(months)) after the \(goalWords) goal.",
                                 asOf: asOf)
        }
    }

    /// Months against the goal as Debt-free's signed number: negative ahead of it (sooner), positive
    /// behind it, 0 in the goal month; nil when there is nothing to compare.
    public static func debtFreeMonths(_ status: DebtFreeGoalStatus) -> Int? {
        switch status {
        case .ahead(let months): -months
        case .onGoal: 0
        case .behind(let months): months
        case .notSet, .unreadable, .planUnknown: nil
        }
    }

    // MARK: Health

    public static func health(_ workspace: HealthWorkspace?, today: String, format: OutlookFormat = .plain) -> OutlookResult {
        guard let workspace, let start = HealthEngine.date(workspace.startDate), let now = HealthEngine.date(today) else {
            return OutlookResult(area: .health, verdict: .notSet, reason: "No sprint start date is set.", asOf: workspace?.sourceDate)
        }
        let overdue = workspace.milestones.compactMap { milestone -> (String, String)? in
            guard !milestone.completed, let date = HealthEngine.scheduledDate(for: milestone, in: workspace), date < today else { return nil }
            return (milestone.title, date)
        }.sorted { $0.1 < $1.1 }
        if let first = overdue.first {
            var reason = "\(first.0) was due \(format.day(first.1))"
            reason += overdue.count > 1 ? " and \(overdue.count - 1) more \(overdue.count == 2 ? "is" : "are") overdue." : "."
            return OutlookResult(area: .health, verdict: .watch, reason: reason, asOf: workspace.sourceDate)
        }
        let day = HealthEngine.dayNumber(in: workspace, on: now) ?? 0
        if now < start {
            return OutlookResult(area: .health, verdict: .onTrack,
                                 reason: "The sprint starts on \(format.day(workspace.startDate)).", asOf: workspace.sourceDate)
        }
        if day > workspace.durationDays {
            let end = HealthEngine.endDate(in: workspace).map(format.day) ?? format.day(workspace.startDate)
            return OutlookResult(area: .health, verdict: .watch,
                                 reason: "The sprint ended on \(end); choose a new start to keep going.", asOf: workspace.sourceDate)
        }
        return OutlookResult(area: .health, verdict: .onTrack,
                             reason: "Day \(day) of \(workspace.durationDays), with no checkpoint overdue.", asOf: workspace.sourceDate)
    }

    // MARK: Move-in

    public static func moveIn(_ plan: MoveInPlan?, daysToPossession days: Int?) -> OutlookResult {
        guard let plan, !plan.items.isEmpty else {
            return OutlookResult(area: .moveIn, verdict: .notSet, reason: "No move-in items are listed.")
        }
        // Items already in the house need no buying: they are out of the count, not counted as bought.
        let total = plan.itemsToBuy.count
        let open = plan.stillToBuy.count
        let notBought = "\(open) of \(total) items \(open == 1 ? "is" : "are") not bought"
        if open == 0 {
            let inHouse = plan.items.count - total
            return OutlookResult(area: .moveIn, verdict: .onTrack,
                                 reason: total == 0 ? "Everything is already in the house."
                                     : inHouse == 0 ? "All \(count(total, "item")) are bought."
                                     : "All \(count(total, "item")) are bought; \(inHouse) already in the house.")
        }
        guard let days else {
            return OutlookResult(area: .moveIn, verdict: .watch, reason: "\(notBought) and no possession date is set.")
        }
        if days < 0 {
            return OutlookResult(area: .moveIn, verdict: .behind, reason: "Possession has passed and \(notBought).")
        }
        if days <= moveInWatchDays {
            return OutlookResult(area: .moveIn, verdict: .watch, reason: "\(count(days, "day")) to possession and \(notBought).")
        }
        return OutlookResult(area: .moveIn, verdict: .onTrack,
                             reason: "\(count(days, "day")) to possession, outside the \(moveInWatchDays)-day window; \(notBought) yet.")
    }

    // MARK: Overview

    public static func onTrackCount(_ results: [OutlookResult]) -> Int { results.filter { $0.verdict == .onTrack }.count }

    /// The Overview headline: how many areas need the owner (watch or behind), in words.
    public static func headline(_ results: [OutlookResult]) -> String {
        let needs = results.filter { $0.verdict == .watch || $0.verdict == .behind }.count
        let notSet = results.filter { $0.verdict == .notSet }.count
        if !results.isEmpty, notSet == results.count { return "Nothing to Measure Yet" }
        switch needs {
        case 0: return notSet == 0 ? "Every Area Is on Track" : "Nothing Needs You"
        case 1: return "One Area Needs You"
        default: return "\(numberWord(needs)) Areas Need You"
        }
    }

    /// One sentence naming the areas under each verdict, worst first.
    public static func summary(_ results: [OutlookResult]) -> String {
        let phrases: [(OutlookVerdict, String)] = [(.behind, "behind"), (.watch, "to watch"), (.onTrack, "on track"), (.notSet, "not set")]
        let parts = phrases.compactMap { verdict, phrase -> String? in
            let names = results.filter { $0.verdict == verdict }.map(\.area.title)
            return names.isEmpty ? nil : "\(list(names)) \(phrase)"
        }
        guard let first = parts.first else { return "" }
        return ([first] + parts.dropFirst()).joined(separator: "; ") + "."
    }

    // MARK: Words

    static func duration(_ months: Int) -> String {
        let years = months / 12, rest = months % 12
        if years == 0 { return count(rest, "month") }
        if rest == 0 { return count(years, "year") }
        return "\(count(years, "year")) \(count(rest, "month"))"
    }

    private static func count(_ value: Int, _ noun: String) -> String { "\(value) \(noun)\(value == 1 ? "" : "s")" }

    private static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    private static func numberWord(_ value: Int) -> String {
        let words = ["Zero", "One", "Two", "Three", "Four", "Five"]
        return words.indices.contains(value) ? words[value] : "\(value)"
    }

    /// Joins concerns into one capitalised sentence.
    private static func sentence(_ parts: [String]) -> String {
        let text = list(parts)
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}
