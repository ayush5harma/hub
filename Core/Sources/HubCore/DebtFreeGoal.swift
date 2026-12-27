import Foundation

/// The owner's "debt-free by" month ("YYYY-MM") against a projected payoff month. Pure Foundation
/// so the Home loan page draws what this returns and the comparison is tested once.
public enum DebtFreeGoal {
    /// The first and last years a goal may name: a loan simulation never runs past 1,200 months.
    private static let years = 1900...2200

    /// Year and month of a goal text; nil unless it is exactly "YYYY-MM" with a real month.
    public static func parse(_ text: String) -> (year: Int, month: Int)? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.count == 7, parts.count == 2, parts[0].count == 4, parts[1].count == 2,
              let year = Int(parts[0]), years.contains(year),
              let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        return (year, month)
    }

    public static func isValid(_ text: String) -> Bool { parse(text) != nil }

    /// Whole months from `from` to `to` ("YYYY-MM" both); positive when `to` is later.
    public static func months(from: String, to: String) -> Int? {
        guard let a = parse(from), let b = parse(to) else { return nil }
        return (b.year * 12 + b.month) - (a.year * 12 + a.month)
    }

    /// The first day of the goal month in the Hub calendar, for a chart's goal rule.
    public static func date(_ goal: String) -> Date? {
        guard let parts = parse(goal) else { return nil }
        return ChartBucketing.calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: 1))
    }

    /// The plan's payoff month against the goal. `computed` is false when no payoff could be worked
    /// out at all, which is not the same as a loan that is never repaid.
    public static func status(goal: String?, payoffMonth: String?, computed: Bool = true) -> DebtFreeGoalStatus {
        guard let goal, !goal.isEmpty else { return .notSet }
        guard parse(goal) != nil else { return .unreadable }
        guard computed else { return .planUnknown(.loanIncomplete) }
        guard let payoffMonth else { return .planUnknown(.notRepaidInSimulation) }
        guard let difference = months(from: payoffMonth, to: goal) else { return .unreadable }
        if difference > 0 { return .ahead(months: difference) }
        if difference == 0 { return .onGoal }
        return .behind(months: -difference)
    }
}

public enum DebtFreeGoalStatus: Equatable, Sendable {
    /// No goal entered.
    case notSet
    /// The stored text is not a "YYYY-MM" month.
    case unreadable
    /// There is no payoff month to compare, so nothing is claimed either way.
    case planUnknown(DebtFreeGoalPlanGap)
    /// The plan clears the loan this many months before the goal month.
    case ahead(months: Int)
    /// The plan clears the loan in the goal month.
    case onGoal
    /// The plan clears the loan this many months after the goal month.
    case behind(months: Int)
}

public enum DebtFreeGoalPlanGap: Equatable, Sendable {
    /// The loan record lacks something a payoff needs.
    case loanIncomplete
    /// The loan is not repaid within the 1,200-month simulation.
    case notRepaidInSimulation
}
