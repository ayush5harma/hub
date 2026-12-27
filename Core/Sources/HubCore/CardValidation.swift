import Foundation

/// Checks for cards.json before it is saved, and for rule sets before they are approved. Lenient in
/// the same way as RoadmapEngine.validate: only what would break the engines or a reminder URL.
public enum CardsValidation {
    public static func validate(_ ws: CardsWorkspace) throws {
        guard Set(ws.profiles.map(\.id)).count == ws.profiles.count, Set(ws.statements.map(\.id)).count == ws.statements.count,
              Set(ws.transactions.map(\.id)).count == ws.transactions.count else {
            throw FinanceError.invalidInput("Duplicate card record")
        }
        for p in ws.profiles {
            guard RoadmapEngine.isSafeID(p.id) else { throw FinanceError.invalidInput("Card id") }
            if let last4 = p.last4, !(last4.count == 4 && last4.allSatisfy(\.isNumber)) { throw FinanceError.invalidInput("Card last 4") }
            for day in [p.cycleEndDay, p.statementDay].compactMap({ $0 }) where !(1...31).contains(day) {
                throw FinanceError.invalidInput("Card cycle or statement day")
            }
            if let offset = p.dueOffsetDays, !(0...60).contains(offset) { throw FinanceError.invalidInput("Card due offset") }
            if let limit = p.creditLimitINR, !(AmountLimit.holds(limit) && limit >= 0) { throw FinanceError.invalidInput("Card limit") }
            let payments = p.billPayments ?? []
            guard Set(payments.map(\.id)).count == payments.count,
                  payments.allSatisfy({ paid in
                      [paid.statementClosed, paid.dueDate, paid.paidOn].allSatisfy { HealthEngine.date($0) != nil }
                          && (paid.amountINR.map { AmountLimit.holds($0) && $0 >= 0 } ?? true)
                  }) else { throw FinanceError.invalidInput("Card payment") }
            for b in p.plannedBills where !(AmountLimit.holds(b.amountINR) && b.amountINR >= 0) { throw FinanceError.invalidInput("Planned bill amount") }
        }
        let cards = Set(ws.profiles.map(\.id))
        for t in ws.transactions {
            guard cards.contains(t.cardId), HealthEngine.date(t.date) != nil, AmountLimit.holds(t.amountINR), t.amountINR >= 0,
                  t.foreignAmount.map(AmountLimit.holds) ?? true else {
                throw FinanceError.invalidInput("Card transaction")
            }
        }
        for o in ws.ruleOverrides {
            let problems = ruleSetProblems(o.current)
            guard problems.isEmpty else { throw FinanceError.invalidInput("Rule set \(o.productKey): \(problems[0])") }
        }
    }

    /// A copy with every rule override that has problems moved to `quarantinedOverrides`, and what
    /// was moved with its first problem. Loading uses it so one bad override does not make the whole
    /// file unreadable (which used to show the seed and let the next save overwrite the owner's data).
    public static func quarantiningInvalidOverrides(_ ws: CardsWorkspace) -> (workspace: CardsWorkspace,
                                                                              moved: [(productKey: String, problem: String)]) {
        var copy = ws
        var moved: [(productKey: String, problem: String)] = []
        copy.ruleOverrides = ws.ruleOverrides.filter { o in
            guard let problem = ruleSetProblems(o.current).first else { return true }
            moved.append((o.productKey, problem))
            copy.quarantinedOverrides.append(o)
            return false
        }
        return (copy, moved)
    }

    /// Outer limits a proposed rule set must stay inside. The hub's model writes these figures, and one
    /// written in the wrong unit (a 25% rate as 25 instead of 0.25) would multiply every reward; the
    /// limits are far from any card's real terms, so they only catch unit and typing slips.
    public static let maxPointsPerINR = 1.0
    public static let maxPerINR = 10_000.0
    public static let maxCapMultiple = 10.0
    public static let maxPointValueINR = 10.0
    public static let maxCreditLagDays = 365

    /// What is wrong with a rule set (empty when usable): duplicate ids, a multiple-of-rule cap that
    /// names no rule, and figures outside their units: a rate is a fraction (0...1), a percent is
    /// 0...100, a multiple 0 < x <= 10, points at most 1 per rupee per `perINR` up to Rs 10,000, a
    /// point value at most Rs 10, and thresholds above 0. `pointsPer: 0`, like `rate: 0`, is allowed:
    /// it is how a rule says a spend earns nothing.
    public static func ruleSetProblems(_ set: CardRuleSet) -> [String] {
        var problems: [String] = []
        let ids = set.earn.map(\.id)
        if Set(ids).count != ids.count { problems.append("duplicate earn rule ids") }
        if Set(set.milestones.map(\.id)).count != set.milestones.count { problems.append("duplicate milestone ids") }
        for value in [set.pointValue?.cashINR, set.pointValue?.bestINR].compactMap({ $0 }) where !within(value, 0...maxPointValueINR) {
            problems.append("point value \(Rupees.text(value)) is outside ₹0 to ₹\(Int(maxPointValueINR))")
        }
        if let lag = set.creditLagDays, !(0...maxCreditLagDays).contains(lag) { problems.append("credit lag of \(lag) days") }
        for r in set.earn {
            for v in [r.rate, r.pointsPer, r.perINR, r.minTxnINR].compactMap({ $0 }) where !(AmountLimit.holds(v) && v >= 0) {
                problems.append("rule \(r.id) has a negative or invalid figure")
            }
            if let rate = r.rate, rate > 1 { problems.append("rule \(r.id) rate \(rate) is above 1 (rates are fractions: 0.25 is 25%)") }
            if let per = r.perINR, per == 0 { problems.append("rule \(r.id) earns per ₹0") }
            if let per = r.perINR, per > maxPerINR { problems.append("rule \(r.id) earns per \(Rupees.text(per))") }
            if let points = r.pointsPer, let per = r.perINR, per > 0, points / per > maxPointsPerINR {
                problems.append("rule \(r.id) earns \(points) points per \(Rupees.text(per)), more than 1 point per rupee")
            }
            problems += r.caps.flatMap { capProblems($0, owner: "rule \(r.id)", in: set) }
        }
        problems += set.cardCaps.flatMap { capProblems($0, owner: "card cap", in: set) }
        for m in set.milestones {
            if !(AmountLimit.holds(m.thresholdINR) && m.thresholdINR > 0) { problems.append("milestone \(m.id) threshold") }
            if let step = m.repeatEveryINR, !(AmountLimit.holds(step) && step >= 1) { problems.append("milestone \(m.id) repeat step") }
            if let max = m.maxPerPeriod, max <= 0 { problems.append("milestone \(m.id) maximum per period") }
            for reward in [m.reward] + (m.repeatReward.map { [$0] } ?? []) {
                for v in [reward.valueINR, reward.points].compactMap({ $0 }) where !(AmountLimit.holds(v) && v >= 0) {
                    problems.append("milestone \(m.id) reward")
                }
                if let rate = reward.rate, !within(rate, 0...1) { problems.append("milestone \(m.id) rate \(rate) is not a fraction") }
            }
        }
        for f in set.fees {
            if let percent = f.percent, !within(percent, 0...100) { problems.append("fee \(f.id) percent \(percent)") }
            if let min = f.minTxnINR, !(AmountLimit.holds(min) && min >= 0) { problems.append("fee \(f.id) minimum") }
            if let threshold = f.monthlyThresholdINR, !(AmountLimit.holds(threshold) && threshold > 0) { problems.append("fee \(f.id) threshold") }
        }
        return problems
    }

    private static func capProblems(_ c: CardCap, owner: String, in set: CardRuleSet) -> [String] {
        var problems: [String] = []
        if c.kind == .multipleOfRule && (c.ruleId.flatMap(set.rule(id:)) == nil || c.multiple == nil) {
            problems.append("\(owner) caps on a missing rule")
        }
        if let multiple = c.multiple, !(multiple.isFinite && multiple > 0 && multiple <= maxCapMultiple) {
            problems.append("\(owner) cap multiple \(multiple) is outside 0 to \(Int(maxCapMultiple))")
        }
        if let percent = c.percent, !within(percent, 0...100) { problems.append("\(owner) cap percent \(percent) is outside 0 to 100") }
        for v in [c.amountINR, c.points].compactMap({ $0 }) where !(AmountLimit.holds(v) && v >= 0) {
            problems.append("\(owner) cap amount is negative or invalid")
        }
        return problems
    }

    private static func within(_ v: Double, _ range: ClosedRange<Double>) -> Bool { v.isFinite && range.contains(v) }
}
