import Foundation

/// A rule's reward in one cycle, split the ways period caps group it: by calendar month (a `month`
/// cap is a calendar month, and a cycle of the 12th to the 11th spans two) and by merchant.
struct CapPart: Hashable, Sendable {
    let rule: String
    let month: String
    let merchant: String
}

/// The period caps on a day: what each cap's window has used so far and the current cycle's rewards.
/// The advisor reads the room left under a rule's caps from here.
public struct CardCapState: Sendable {
    /// The rewards of the cycle containing `today`; nil when it has no activity yet.
    public let current: CardCycleRewards?
    let cycle: CardCycle?
    let ledger: [String: Double]
    let profile: CardProfile
    let ruleSet: CardRuleSet
    let today: String

    /// Reward room left on `today` under the rule's own caps for spend at `merchant`, in the rule's
    /// unit (rupees or points); nil when no cap limits it. `unknown` is true when a cap's size or
    /// window is not known; that cap is left out of `room`.
    public func room(for rule: CardEarnRule, merchant: String?) -> (room: Double?, unknown: Bool) {
        guard let cycle else { return (nil, !rule.caps.isEmpty) }
        let part = CapPart(rule: rule.id, month: CardDates.month(today), merchant: merchant ?? "")
        let capped = Dictionary((current?.rules ?? []).map { ($0.ruleId, $0.capped) }, uniquingKeysWith: { a, _ in a })
        var room: Double?, unknown = false
        func limit(to value: Double) { room = Swift.min(room ?? .infinity, Swift.max(0, value)) }
        for (i, cap) in rule.caps.enumerated() {
            switch (cap.period, cap.kind) {
            case (.txn, .absolute):
                guard let amount = rule.isPoints ? cap.points : cap.amountINR else { unknown = true; continue }
                limit(to: amount)
            case (.txn, _):
                unknown = true
            case (_, .multipleOfRule):
                guard cap.period != .unknown, let ref = cap.ruleId, let multiple = cap.multiple, ruleSet.rule(id: ref) != nil else {
                    unknown = true; continue
                }
                limit(to: multiple * (capped[ref] ?? 0) - (capped[rule.id] ?? 0))
            default:
                guard let size = RewardsEngine.capLimit(cap, rule: rule, profile: profile),
                      let group = RewardsEngine.capGroup(of: part, cap: cap, cycle: cycle, profile: profile) else { unknown = true; continue }
                limit(to: size - (ledger[RewardsEngine.ruleCapKey(rule.id, i) + "|" + group] ?? 0))
            }
        }
        return (room, unknown)
    }

    /// Reward room left on `today` under the card caps, in the card's unit; nil when none limits it.
    public func cardRoom(merchant: String?) -> (room: Double?, unknown: Bool) {
        guard let cycle else { return (nil, !ruleSet.cardCaps.isEmpty) }
        let unit: CardRewardUnit = ruleSet.rewardCurrency == .points ? .points : .inr
        let part = CapPart(rule: "", month: CardDates.month(today), merchant: merchant ?? "")
        var room: Double?, unknown = false
        for (i, cap) in ruleSet.cardCaps.enumerated() where cap.kind != .multipleOfRule {
            guard let size = RewardsEngine.cardCapLimit(cap, profile: profile, unit: unit),
                  let group = RewardsEngine.capGroup(of: part, cap: cap, cycle: cycle, profile: profile) else { unknown = true; continue }
            room = Swift.min(room ?? .infinity, Swift.max(0, size - (ledger["card|\(i)|" + group] ?? 0)))
        }
        return (room, unknown)
    }
}

extension RewardsEngine {
    /// The cap state on `today`, after every cycle's rewards (spec, Engine semantics 3 and 6).
    public static func capState(profile: CardProfile, ruleSet: CardRuleSet, transactions: [CardTransaction],
                                statements: [CardStatement], today: String) -> CardCapState {
        let result = run(profile: profile, ruleSet: ruleSet, transactions: transactions, statements: statements, today: today)
        let stmts = statements.filter { $0.cardId == profile.id }
        let cycle = cycle(containing: today, profile: profile, statements: stmts)
        let current = cycle.flatMap { c in result.rewards.first { $0.cycle.end == c.end } }
        return CardCapState(current: current, cycle: cycle, ledger: result.ledger, profile: profile, ruleSet: ruleSet, today: today)
    }

    static func ruleCapKey(_ ruleId: String, _ index: Int) -> String { "\(ruleId)|\(index)" }

    static func capLimit(_ cap: CardCap, rule: CardEarnRule, profile: CardProfile) -> Double? {
        switch cap.kind {
        case .absolute: return rule.isPoints ? cap.points : cap.amountINR
        case .percentOfLimit: return cap.percent.flatMap { p in profile.creditLimitINR.map { $0 * p / 100 } }
        default: return nil
        }
    }

    static func cardCapLimit(_ cap: CardCap, profile: CardProfile, unit: CardRewardUnit) -> Double? {
        switch cap.kind {
        case .percentOfLimit: return cap.percent.flatMap { p in profile.creditLimitINR.map { $0 * p / 100 } }
        case .absolute: return unit == .points ? cap.points : cap.amountINR
        default: return nil
        }
    }

    /// A per-transaction cap the engine cannot apply: no amount in the rule's unit, or a kind other
    /// than absolute. It used to be skipped silently, so the reward looked uncapped and known.
    static func isUnusableTxnCap(_ cap: CardCap, rule: CardEarnRule) -> Bool {
        cap.period == .txn && (cap.kind != .absolute || (rule.isPoints ? cap.points : cap.amountINR) == nil)
    }

    /// The window a part falls in under a cap: its calendar month for `month`, the cycle for `cycle`,
    /// and for quarter, year and card year the window holding the cycle's last day (a cycle is
    /// counted whole in one of those). The merchant is appended for a per-merchant cap. nil when the
    /// period is unknown or the window cannot be worked out (a card year with no anniversary): such a
    /// cap used to run per cycle without saying so.
    static func capGroup(of part: CapPart, cap: CardCap, cycle: CardCycle, profile: CardProfile) -> String? {
        let window: String?
        switch cap.period {
        case .month: window = "month:" + part.month
        case .cycle: window = "cycle:" + cycle.end
        case .quarter, .year, .cardYear:
            window = self.window(cap.period, containing: cycle.end, profile: profile, statements: []).map { "\(cap.period.rawValue):\($0.start)" }
        case .txn, .unknown: window = nil
        }
        return window.map { cap.perMerchant ? $0 + "|" + part.merchant : $0 }
    }

    /// The parts with each group the cap makes held to `limit` less what earlier cycles used in that
    /// group's window. nil when the cap's window cannot be worked out.
    static func trim(_ parts: [CapPart: Double], cap: CardCap, key: String, limit: Double, cycle: CardCycle,
                     profile: CardProfile, ledger: [String: Double]) -> [CapPart: Double]? {
        let probe = CapPart(rule: "", month: CardDates.month(cycle.end), merchant: "")
        guard capGroup(of: probe, cap: cap, cycle: cycle, profile: profile) != nil else { return nil }
        var groups: [String: [CapPart]] = [:]
        for part in parts.keys {
            guard let group = capGroup(of: part, cap: cap, cycle: cycle, profile: profile) else { return nil }
            groups[group, default: []].append(part)
        }
        var out = parts
        for (group, members) in groups {
            let sum = members.reduce(0) { $0 + (parts[$1] ?? 0) }
            let room = Swift.max(0, limit - (ledger[key + "|" + group] ?? 0))
            guard sum > room + 1e-9 else { continue }
            for m in members { out[m] = (parts[m] ?? 0) * room / sum }
        }
        return out
    }

    static func total(_ parts: [CapPart: Double]) -> Double { parts.values.reduce(0, +) }

    /// The rules' own caps: absolute and percent-of-limit caps first, then multiples of other rules'
    /// capped totals. Returns the trimmed parts, each rule's capped total, why a rule was capped, and
    /// the rules with a cap that is not known (left unapplied).
    static func applyRuleCaps(_ active: [CardEarnRule], ruleSet: CardRuleSet, parts start: [CapPart: Double], cycle: CardCycle,
                              profile: CardProfile, unit: CardRewardUnit, ledger: [String: Double])
        -> (parts: [CapPart: Double], capped: [String: Double], reasons: [String: String], unknown: Set<String>) {
        var parts = start, reasons: [String: String] = [:], unknown: Set<String> = []
        for rule in active {
            if rule.caps.contains(where: { isUnusableTxnCap($0, rule: rule) }) { unknown.insert(rule.id) }
            for (i, cap) in rule.caps.enumerated() where cap.period != .txn && cap.kind != .multipleOfRule {
                let mine = parts.filter { $0.key.rule == rule.id }
                guard let limit = capLimit(cap, rule: rule, profile: profile),
                      let trimmed = trim(mine, cap: cap, key: ruleCapKey(rule.id, i), limit: limit, cycle: cycle, profile: profile,
                                         ledger: ledger) else {
                    unknown.insert(rule.id); continue
                }
                if total(trimmed) < total(mine) - 1e-9 { reasons[rule.id] = capText(cap, limit: limit, unit: unit) }
                parts.merge(trimmed) { _, new in new }
            }
        }
        var capped: [String: Double] = [:]
        for (part, value) in parts { capped[part.rule, default: 0] += value }
        for rule in active {
            for cap in rule.caps where cap.kind == .multipleOfRule {
                guard cap.period != .unknown, let ref = cap.ruleId, let multiple = cap.multiple, let refRule = ruleSet.rule(id: ref) else {
                    unknown.insert(rule.id); continue
                }
                let limit = Swift.max(0, multiple * (capped[ref] ?? 0))
                let current = capped[rule.id] ?? 0
                guard current > limit + 1e-9 else { continue }
                for (part, value) in parts where part.rule == rule.id { parts[part] = current > 0 ? value * limit / current : 0 }
                capped[rule.id] = limit
                reasons[rule.id] = "Capped at \(format(multiple))x \(refRule.label) (\(format(limit)))"
            }
        }
        return (parts, capped, reasons, unknown)
    }

    /// Card caps on the whole reward in the card's unit, over the parts of `rules` (the rules in that
    /// unit). Returns the trimmed parts, the smallest cap, and whether a card cap is not known.
    static func applyCardCaps(_ ruleSet: CardRuleSet, rules: Set<String>, parts start: [CapPart: Double], cycle: CardCycle,
                              profile: CardProfile, unit: CardRewardUnit, ledger: [String: Double])
        -> (parts: [CapPart: Double], cap: Double?, unknown: Bool) {
        var parts = start, smallest: Double?, unknown = false
        for (i, cap) in ruleSet.cardCaps.enumerated() where cap.kind != .multipleOfRule {
            guard let limit = cardCapLimit(cap, profile: profile, unit: unit),
                  let trimmed = trim(parts.filter { rules.contains($0.key.rule) }, cap: cap, key: "card|\(i)", limit: limit,
                                     cycle: cycle, profile: profile, ledger: ledger) else {
                unknown = true; continue
            }
            parts.merge(trimmed) { _, new in new }
            smallest = Swift.min(smallest ?? limit, limit)
        }
        return (parts, smallest, unknown)
    }

    /// Adds what each period cap's groups finally earned to the ledger, once every trim is known. A
    /// quarter or year cap recorded before a multiple-of-base or card cap cut the reward left later
    /// cycles less room than the bank does.
    static func record(_ active: [CardEarnRule], cardRules: Set<String>, ruleSet: CardRuleSet, parts: [CapPart: Double],
                       cycle: CardCycle, profile: CardProfile, ledger: inout [String: Double]) {
        func add(_ subset: [CapPart: Double], cap: CardCap, key: String) {
            var sums: [String: Double] = [:]
            for (part, value) in subset {
                guard let group = capGroup(of: part, cap: cap, cycle: cycle, profile: profile) else { return }
                sums[group, default: 0] += value
            }
            for (group, sum) in sums { ledger[key + "|" + group, default: 0] += Swift.max(0, sum) }
        }
        for rule in active {
            for (i, cap) in rule.caps.enumerated() where cap.period != .txn && cap.kind != .multipleOfRule {
                add(parts.filter { $0.key.rule == rule.id }, cap: cap, key: ruleCapKey(rule.id, i))
            }
        }
        for (i, cap) in ruleSet.cardCaps.enumerated() where cap.kind != .multipleOfRule {
            add(parts.filter { cardRules.contains($0.key.rule) }, cap: cap, key: "card|\(i)")
        }
    }

    static func capText(_ cap: CardCap, limit: Double, unit: CardRewardUnit) -> String {
        let what = unit == .points ? "\(format(limit)) points" : Rupees.text(limit)
        return "Capped at \(what)\(cap.perMerchant ? " per merchant" : "") per \(cap.period == .month ? "calendar month" : cap.period.rawValue)"
    }
}
