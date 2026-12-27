import Foundation

/// A billing cycle, inclusive. `statementId` is set when an imported monthly statement defines it;
/// otherwise the cycle is computed from the profile's `cycleEndDay` (or the calendar month when that
/// is not known, with `estimated` true).
public struct CardCycle: Equatable, Hashable, Sendable, Identifiable {
    public let start: String
    public let end: String
    public let statementId: String?
    public let estimated: Bool
    public var id: String { end }
    public func contains(_ date: String) -> Bool { start <= date && date <= end }
}

/// One earn rule's result in one cycle. Amounts are in `unit` (rupees for cashback, points for points).
public struct CardRuleTotal: Equatable, Sendable, Identifiable {
    public let ruleId: String
    public let label: String
    public let unit: CardRewardUnit
    public let creditedTo: CardCreditedTo
    /// Purchases minus refunds that fell under the rule.
    public let netSpendINR: Double
    public let uncapped: Double
    public let capped: Double
    /// Why `capped` is below `uncapped`, for display.
    public let capReason: String?
    /// A cap applies but cannot be applied: its size (a limit, an amount or a referenced rule) or its
    /// period is not known. That cap is left out of `capped`, and the cycle is not checked against it.
    public let capUnknown: Bool
    /// False when the rule's rate is not known: its spend is counted but earns nothing here.
    public let rateKnown: Bool
    public var id: String { ruleId }
}

/// A reward line credited for a cycle, with the label's parts when the label carries them.
public struct CardCreditedLine: Equatable, Sendable {
    public let statementId: String
    public let line: CardRewardLine
    /// "YYYY-MM" the label names (Axis "Sep26" is "2026-09"), nil when it names none.
    public let labelMonth: String?
    public let components: [CardRewardLabelComponent]
}

public struct CardRewardLabelComponent: Equatable, Sendable {
    public let name: String
    public let amount: Double
}

/// Expected and credited rewards for one cycle.
public struct CardCycleRewards: Equatable, Sendable, Identifiable {
    public let cycle: CardCycle
    public let rules: [CardRuleTotal]
    /// Purchases minus refunds that are not excluded (whether or not a rule matched).
    public let eligibleSpendINR: Double
    public let excludedSpendINR: Double
    /// Eligible spend no rule (stacking or not) matched.
    public let unmatchedSpendINR: Double
    /// Manual (provisional) rows counted in this cycle.
    public let provisionalCount: Int
    /// Cashback in rupees after card caps, wherever it is credited.
    public let expectedCashINR: Double
    /// Points after card caps.
    public let expectedPoints: Double
    /// Cash plus points at the card's cash point value; nil when points were earned and that value is
    /// not known, or a matched rule's rate is not known.
    public let expectedValueINR: Double?
    /// The card cap in the card's unit, nil when none applies or it is not known.
    public let cardCap: Double?
    public let cardCapUnknown: Bool
    /// The part that should appear on a statement, in the card's unit: only rules credited to the
    /// statement (cashback) or as points. Partner-wallet and Amazon Pay balance credits are left out.
    public let expectedOnStatement: Double
    public let credited: [CardCreditedLine]
    /// Sum of credited lines in the card's unit.
    public let creditedOnStatement: Double
    /// credited - expected on statement. Real Axis credits do not tie exactly to 1% of spend, so this
    /// is shown, and only a shortfall beyond the tolerance is flagged.
    public let difference: Double
    /// The cycle has imported spend data (rows, or the monthly statement that defines it), is past the
    /// card's credit lag, and a statement late enough to carry its credit is in.
    public let checkable: Bool
    /// Why the cycle cannot be checked, for display; nil exactly when `checkable`.
    public let uncheckableReason: String?
    /// credited < expected by more than max(Rs 5, 5%) on a checkable cycle with known rates.
    public let isShortfall: Bool
    public var id: String { cycle.id }
}

/// Progress towards one milestone in the window containing `today`.
public struct CardMilestoneProgress: Equatable, Sendable, Identifiable {
    public let milestoneId: String
    public let label: String
    public let period: CardPeriod
    /// nil when the window cannot be computed (period unknown, or card year without an anniversary).
    public let windowStart: String?
    public let windowEnd: String?
    public let eligibleSpendINR: Double?
    public let thresholdINR: Double
    /// Times the milestone has paid in this window (first hit included).
    public let hits: Int
    /// True when `maxPerPeriod` has been reached.
    public let maxed: Bool
    /// Spend needed for the next hit; nil when maxed or the window is unknown.
    public let nextThresholdINR: Double?
    public let gapINR: Double?
    /// Days from today to the window's last day (0 on the last day).
    public let daysLeft: Int?
    /// Earned so far in this window; nil when the reward has no stated value of that kind.
    public let earnedPoints: Double?
    public let earnedINR: Double?
    public let chasing: Bool
    public let provisionalIncluded: Bool
    public var id: String { milestoneId }
}

/// Expected rewards, caps, credited-vs-expected and milestones (spec, Engine semantics 1-5). Pure.
public enum RewardsEngine {
    /// Used when a rule set does not say how long its rewards take to post.
    public static let defaultCreditLagDays = 45
    public static let shortfallFloorINR = 5.0
    public static let shortfallFraction = 0.05

    // MARK: cycles

    /// The monthly statement period containing `date`, else the profile's cycle, else the calendar month.
    /// Only a trusted printed period counts (see `trustedPeriod`).
    public static func cycle(containing date: String, profile: CardProfile, statements: [CardStatement]) -> CardCycle? {
        for s in statements where s.cardId == profile.id && s.kind == .monthly {
            guard let p = trustedPeriod(s, profile: profile), p.start <= date, date <= p.end else { continue }
            return CardCycle(start: p.start, end: p.end, statementId: s.id, estimated: false)
        }
        guard let (y, m, _) = CardDates.parts(date) else { return nil }
        guard let endDay = profile.cycleEndDay, (1...31).contains(endDay) else {
            return CardCycle(start: CardDates.make(y, m, 1), end: CardDates.make(y, m, 31), statementId: nil, estimated: true)
        }
        guard let end = CardDates.nextDay(endDay, onOrAfter: date), let (ey, em, _) = CardDates.parts(end),
              let start = CardDates.adding(days: 1, to: CardDates.make(ey, em - 1, endDay)) else { return nil }
        return CardCycle(start: start, end: end, statementId: nil, estimated: profile.datesEstimated)
    }

    /// The statement's printed period, or nil when it is missing or looks invented. An extraction once
    /// produced a period for a statement that prints none (it ended on the 7th for a card whose cycle
    /// ends on the 11th, and carried no statement date), and that period then split real cycles. So a
    /// period with no statement date beside it must end on the profile's cycle end day (clamped to
    /// short months) to be used; with no cycle end day known it is taken as printed.
    public static func trustedPeriod(_ s: CardStatement, profile: CardProfile) -> (start: String, end: String)? {
        guard let start = s.periodStart, let end = trustedPeriodEnd(s, profile: profile), start <= end else { return nil }
        return (start, end)
    }

    /// The printed period end under the same rule as `trustedPeriod`, with or without a start.
    static func trustedPeriodEnd(_ s: CardStatement, profile: CardProfile) -> String? {
        guard let end = s.periodEnd else { return nil }
        if s.statementDate == nil, let endDay = profile.cycleEndDay, (1...31).contains(endDay) {
            guard let (y, m, _) = CardDates.parts(end), CardDates.make(y, m, endDay) == end else { return nil }
        }
        return end
    }

    // MARK: expected rewards

    /// Signed spend: purchases count, refunds and reversals subtract, everything else is ignored.
    static func signedSpend(_ t: CardTransaction) -> Double? {
        switch (t.kind, t.direction) {
        case (.purchase, .debit): return t.amountINR
        case (.refund, .credit), (.reversal, .credit): return -t.amountINR
        default: return nil
        }
    }

    private static func txnReward(_ rule: CardEarnRule, amount: Double) -> Double {
        if let min = rule.minTxnINR, amount < min { return 0 }
        var reward: Double
        if let rate = rule.rate {
            reward = CardImporter.paise(amount * rate)
        } else if let per = rule.pointsPer, let perINR = rule.perINR, perINR > 0 {
            reward = (amount / perINR).rounded(.down) * per
        } else {
            return 0
        }
        for cap in rule.caps where cap.period == .txn && cap.kind == .absolute {
            if let limit = rule.isPoints ? cap.points : cap.amountINR { reward = Swift.min(reward, limit) }
        }
        return reward
    }

    /// Every cycle with activity or a credited line, oldest first. Calendar-month, quarter and year
    /// caps run across the cycles in order.
    public static func cycleRewards(profile: CardProfile, ruleSet: CardRuleSet, transactions: [CardTransaction],
                                    statements: [CardStatement], today: String) -> [CardCycleRewards] {
        run(profile: profile, ruleSet: ruleSet, transactions: transactions, statements: statements, today: today).rewards
    }

    /// `cycleRewards` and the cap ledger it leaves: reward used per cap and window.
    static func run(profile: CardProfile, ruleSet: CardRuleSet, transactions: [CardTransaction], statements: [CardStatement],
                    today: String) -> (rewards: [CardCycleRewards], ledger: [String: Double]) {
        let txns = transactions.filter { $0.cardId == profile.id }
        let stmts = statements.filter { $0.cardId == profile.id }
        var cycles: [String: CardCycle] = [:]
        var byCycle: [String: [CardTransaction]] = [:]
        for t in txns where signedSpend(t) != nil {
            guard let c = cycle(containing: t.date, profile: profile, statements: stmts) else { continue }
            cycles[c.end] = c
            byCycle[c.end, default: []].append(t)
        }
        var creditsByCycle: [String: [CardCreditedLine]] = [:]
        for s in stmts where s.kind != .annual {
            for credited in creditedLines(s) {
                let anchor = credited.labelMonth.flatMap { cycleEnding(in: $0, profile: profile, statements: stmts) }
                    ?? statementAnchor(s, profile: profile, transactions: txns).flatMap { cycle(containing: $0, profile: profile, statements: stmts) }
                guard let c = anchor else { continue }
                cycles[c.end] = cycles[c.end] ?? c
                creditsByCycle[c.end, default: []].append(credited)
            }
        }
        // Only a statement that can carry credited lines says a cycle's credit had time to post: an
        // annual statement prints no reward lines here, so counting it turned older cycles with
        // nothing credited into shortfalls.
        let latestStatement = stmts.filter { $0.kind != .annual }
            .compactMap { statementAnchor($0, profile: profile, transactions: txns) }.max()
        let annualIds = Set(stmts.filter { $0.kind == .annual }.map(\.id))
        var ledger: [String: Double] = [:]
        let rewards = cycles.keys.sorted().compactMap { key -> CardCycleRewards? in
            guard let c = cycles[key] else { return nil }
            return evaluate(cycle: c, transactions: byCycle[key] ?? [], credited: creditsByCycle[key] ?? [], profile: profile,
                            ruleSet: ruleSet, today: today, latestStatement: latestStatement, annualIds: annualIds, ledger: &ledger)
        }
        return (rewards, ledger)
    }

    /// Expected rewards for one cycle on its own (period caps longer than a cycle start empty).
    public static func expectedRewards(cycle: CardCycle, transactions: [CardTransaction], profile: CardProfile,
                                       ruleSet: CardRuleSet) -> CardCycleRewards {
        var ledger: [String: Double] = [:]
        return evaluate(cycle: cycle, transactions: transactions.filter { $0.cardId == profile.id && cycle.contains($0.date) },
                        credited: [], profile: profile, ruleSet: ruleSet, today: cycle.end, latestStatement: nil, annualIds: [],
                        ledger: &ledger)
    }

    private static func evaluate(cycle: CardCycle, transactions: [CardTransaction], credited: [CardCreditedLine],
                                 profile: CardProfile, ruleSet: CardRuleSet, today: String, latestStatement: String?,
                                 annualIds: Set<String>, ledger: inout [String: Double]) -> CardCycleRewards {
        var eligible = 0.0, excluded = 0.0, unmatched = 0.0
        var spend: [String: Double] = [:], reward: [String: Double] = [:], parts: [CapPart: Double] = [:]
        for t in transactions {
            guard let signed = signedSpend(t) else { continue }
            if ruleSet.exclusions.contains(t.category) { excluded += signed; continue }
            eligible += signed
            // The best non-stacking rule and every stacking rule each earn on the row, so stacked
            // spend also counts in the base rule's total that multiple-of-base caps read.
            let rules = ruleSet.rules(for: t.facts)
            if rules.isEmpty { unmatched += signed; continue }
            for rule in rules {
                let r = txnReward(rule, amount: t.amountINR) * (signed < 0 ? -1 : 1)
                spend[rule.id, default: 0] += signed
                reward[rule.id, default: 0] += r
                parts[CapPart(rule: rule.id, month: CardDates.month(t.date), merchant: t.merchantKey ?? ""), default: 0] += r
            }
        }
        let unit: CardRewardUnit = ruleSet.rewardCurrency == .points ? .points : .inr
        let active = ruleSet.earn.filter { spend[$0.id] != nil }
        let ruled = applyRuleCaps(active, ruleSet: ruleSet, parts: parts, cycle: cycle, profile: profile, unit: unit, ledger: ledger)
        let totals = active.map { rule in
            CardRuleTotal(ruleId: rule.id, label: rule.label, unit: rule.isPoints ? .points : .inr, creditedTo: rule.creditedTo,
                          netSpendINR: CardImporter.paise(spend[rule.id] ?? 0), uncapped: reward[rule.id] ?? 0,
                          capped: ruled.capped[rule.id] ?? 0, capReason: ruled.reasons[rule.id], capUnknown: ruled.unknown.contains(rule.id),
                          rateKnown: rule.isRateKnown)
        }
        // Card caps on the whole reward, in the card's unit.
        let cardRules = Set(active.filter { ($0.isPoints ? CardRewardUnit.points : .inr) == unit }.map(\.id))
        let carded = applyCardCaps(ruleSet, rules: cardRules, parts: ruled.parts, cycle: cycle, profile: profile, unit: unit, ledger: ledger)
        record(active, cardRules: cardRules, ruleSet: ruleSet, parts: carded.parts, cycle: cycle, profile: profile, ledger: &ledger)
        func earned(_ include: (CardEarnRule) -> Bool) -> Double {
            let ids = Set(active.filter(include).map(\.id))
            return carded.parts.reduce(0) { ids.contains($1.key.rule) ? $0 + $1.value : $0 }
        }
        let cash = earned { !$0.isPoints }, points = earned(\.isPoints)
        let visible = earned { cardRules.contains($0.id) && [.statement, .points].contains($0.creditedTo) }
        let cardCap = carded.cap, cardCapUnknown = carded.unknown
        let anyUnknownRate = totals.contains { !$0.rateKnown && $0.netSpendINR != 0 }
        let value: Double? = anyUnknownRate ? nil
            : points == 0 ? cash : ruleSet.pointValue?.cashINR.map { cash + points * $0 }
        let creditedTotal = credited.filter { ($0.line.unit == .points) == (unit == .points) }.reduce(0) { $0 + $1.line.amount }
        let lag = ruleSet.creditLagDays ?? defaultCreditLagDays
        let due = CardDates.adding(days: lag, to: cycle.end) ?? cycle.end
        // A cycle that exists only because a credit line names it has nothing to compare the credit to:
        // an E2E run showed +90 against zero spend for a month whose statement was never imported.
        // Annual statements feed quarter and year totals, not cycle reconciliation (spec, Engine semantics 1).
        let onlyAnnual = cycle.statementId == nil && !transactions.isEmpty
            && transactions.allSatisfy { $0.statementId.map(annualIds.contains) == true }
        let uncheckableReason: String? = if transactions.isEmpty && cycle.statementId == nil {
            "no spend data imported for this cycle"
        } else if onlyAnnual {
            "only an annual statement covers this cycle"
        } else if today <= due {
            "rewards for this cycle can post until \(due)"
        } else if !(latestStatement.map { $0 >= due } ?? false) {
            "no statement imported yet that is late enough to carry this cycle's credit"
        } else if anyUnknownRate {
            "a reward rate on this card is not known"
        } else if cardCapUnknown {
            "a card cap on this card is not known"
        } else if totals.contains(where: { $0.capUnknown && $0.uncapped > 0 }) {
            "a reward cap on this card is not known"
        } else {
            nil
        }
        let checkable = uncheckableReason == nil
        let shortfall = checkable && visible > 0 && creditedTotal < visible - Swift.max(shortfallFloorINR, shortfallFraction * visible)
        return CardCycleRewards(cycle: cycle, rules: totals, eligibleSpendINR: CardImporter.paise(eligible),
                                excludedSpendINR: CardImporter.paise(excluded), unmatchedSpendINR: CardImporter.paise(unmatched),
                                provisionalCount: transactions.filter(\.isProvisional).count,
                                expectedCashINR: CardImporter.paise(cash), expectedPoints: points, expectedValueINR: value.map(CardImporter.paise),
                                cardCap: cardCap, cardCapUnknown: cardCapUnknown, expectedOnStatement: CardImporter.paise(visible),
                                credited: credited, creditedOnStatement: CardImporter.paise(creditedTotal),
                                difference: CardImporter.paise(creditedTotal - visible), checkable: checkable,
                                uncheckableReason: uncheckableReason, isShortfall: shortfall)
    }

    static func format(_ v: Double) -> String {
        v == v.rounded() ? String(Int(saturating: v)) : String(format: "%.2f", v)
    }

    // MARK: credited lines

    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Splits an issuer's reward label. "Cashback credit Jul26-NONTELECOM:31~TELECOM:62~OTHERS:31"
    /// names 2026-07 and three parts; "Cashback credit Sep26-Base 1%:17" names 2026-09 and one part.
    public static func parseRewardLabel(_ label: String) -> (month: String?, components: [CardRewardLabelComponent]) {
        var month: String?
        let lower = label.lowercased()
        if let regex = try? NSRegularExpression(pattern: #"(?<![a-z])(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[ -']?(\d{2})(?!\d)"#),
           let m = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let r1 = Range(m.range(at: 1), in: lower), let r2 = Range(m.range(at: 2), in: lower),
           let idx = monthNames.firstIndex(of: String(lower[r1])), let yy = Int(lower[r2]) {
            month = String(format: "%04d-%02d", 2000 + yy, idx + 1)
        }
        var components: [CardRewardLabelComponent] = []
        for part in label.split(separator: "~") {
            let pieces = part.split(separator: ":")
            guard pieces.count == 2, let amount = Double(pieces[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let name = pieces[0].split(separator: "-").last.map(String.init) ?? String(pieces[0])
            components.append(CardRewardLabelComponent(name: name.trimmingCharacters(in: .whitespaces), amount: amount))
        }
        return (month, components)
    }

    /// Label words that mark a printed balance (opening, closing, total available points) rather than
    /// a credit. Extractions list such lines among the reward lines; counting them as credited made a
    /// points card look hugely over-credited.
    public static let balanceLabelWords = ["opening", "closing", "available", "balance"]

    public static func isBalanceLine(_ line: CardRewardLine) -> Bool {
        let label = line.label.lowercased()
        return balanceLabelWords.contains(where: label.contains)
    }

    /// What a statement credited: its reward lines minus balance lines. Points come from the reward
    /// summary's `pointsEarned` when it is printed (it is the statement's own total, where the points
    /// lines may be a partial or overlapping breakdown), else from the points lines.
    static func creditedLines(_ s: CardStatement) -> [CardCreditedLine] {
        let summaryPoints = s.rewardSummary?.pointsEarned
        var lines = s.rewardLines.filter { !isBalanceLine($0) && !(summaryPoints != nil && $0.unit == .points) }.map { line -> CardCreditedLine in
            let parsed = parseRewardLabel(line.label)
            return CardCreditedLine(statementId: s.id, line: line, labelMonth: parsed.month, components: parsed.components)
        }
        if let earned = summaryPoints {
            lines.append(CardCreditedLine(statementId: s.id, line: CardRewardLine(kind: .points, label: "Points earned (summary)",
                                                                                  amount: earned, unit: .points),
                                          labelMonth: nil, components: []))
        }
        return lines
    }

    /// The cycle that ends inside the named month.
    private static func cycleEnding(in month: String, profile: CardProfile, statements: [CardStatement]) -> CardCycle? {
        guard let (y, m, _) = CardDates.parts(month + "-01") else { return nil }
        let day = profile.cycleEndDay ?? 31
        return cycle(containing: CardDates.make(y, m, day), profile: profile, statements: statements)
    }

    /// The last date a statement covers: its trusted period's end, else statement date, else its last row.
    static func statementAnchor(_ s: CardStatement, profile: CardProfile, transactions: [CardTransaction]) -> String? {
        trustedPeriodEnd(s, profile: profile) ?? s.statementDate ?? transactions.filter { $0.statementId == s.id }.map(\.date).max()
    }

    // MARK: milestones

    /// The `period` window containing `date`: calendar month, quarter and year; the card's cycle; the
    /// card year from `anniversary`. nil when it cannot be computed.
    public static func window(_ period: CardPeriod, containing date: String, profile: CardProfile,
                              statements: [CardStatement]) -> (start: String, end: String)? {
        guard let (y, m, d) = CardDates.parts(date) else { return nil }
        switch period {
        case .month: return (CardDates.make(y, m, 1), CardDates.make(y, m, 31))
        case .quarter:
            let q = (m - 1) / 3 * 3 + 1
            return (CardDates.make(y, q, 1), CardDates.make(y, q + 2, 31))
        case .year: return (CardDates.make(y, 1, 1), CardDates.make(y, 12, 31))
        case .cycle:
            return cycle(containing: date, profile: profile, statements: statements).map { ($0.start, $0.end) }
        case .cardYear:
            guard let a = profile.anniversary, let (_, am, ad) = CardDates.parts("2000-" + a) else { return nil }
            let startYear = (m, d) >= (am, ad) ? y : y - 1
            let start = CardDates.make(startYear, am, ad)
            return CardDates.adding(days: -1, to: CardDates.make(startYear + 1, am, ad)).map { (start, $0) }
        case .txn, .unknown: return nil
        }
    }

    /// Spend that counts toward milestones: purchases minus refunds, not excluded by the card or the
    /// milestone, and not under a non-stacking rule that does not count toward base.
    public static func milestoneSpend(_ milestone: CardMilestone, ruleSet: CardRuleSet, transactions: [CardTransaction]) -> Double {
        transactions.reduce(0) { sum, t in
            guard let signed = signedSpend(t), !ruleSet.exclusions.contains(t.category),
                  !milestone.eligibleExcludes.contains(t.category),
                  ruleSet.rule(for: t.facts)?.countsTowardBase ?? true else { return sum }
            return sum + signed
        }
    }

    public static func milestoneProgress(_ milestone: CardMilestone, profile: CardProfile, ruleSet: CardRuleSet,
                                         transactions: [CardTransaction], statements: [CardStatement], today: String) -> CardMilestoneProgress {
        let chasing = profile.chasingMilestoneIds.contains(milestone.id)
        guard let w = window(milestone.period, containing: today, profile: profile, statements: statements) else {
            return CardMilestoneProgress(milestoneId: milestone.id, label: milestone.label, period: milestone.period, windowStart: nil,
                                         windowEnd: nil, eligibleSpendINR: nil, thresholdINR: milestone.thresholdINR, hits: 0, maxed: false,
                                         nextThresholdINR: nil, gapINR: nil, daysLeft: nil, earnedPoints: nil, earnedINR: nil,
                                         chasing: chasing, provisionalIncluded: false)
        }
        let inWindow = transactions.filter { $0.cardId == profile.id && w.start <= $0.date && $0.date <= w.end }
        let spend = CardImporter.paise(milestoneSpend(milestone, ruleSet: ruleSet, transactions: inWindow))
        var hits = spend >= milestone.thresholdINR ? 1 : 0
        if hits == 1, let step = milestone.repeatEveryINR, step > 0 {
            hits += Int(saturating: ((spend - milestone.thresholdINR) / step).rounded(.down))
        }
        var maxed = false
        if let cap = milestone.maxPerPeriod, hits >= cap { hits = cap; maxed = true }
        if milestone.repeatEveryINR == nil, hits >= 1 { maxed = true }
        let next: Double? = maxed ? nil : hits == 0 ? milestone.thresholdINR
            : milestone.repeatEveryINR.map { milestone.thresholdINR + Double(hits) * $0 }
        let repeatReward = milestone.repeatReward ?? milestone.reward
        func earned(_ first: Double?, _ again: Double?) -> Double? {
            guard hits > 0 else { return first == nil ? nil : 0 }
            guard let first else { return nil }
            if hits == 1 { return first }
            return again.map { first + Double(hits - 1) * $0 }
        }
        return CardMilestoneProgress(milestoneId: milestone.id, label: milestone.label, period: milestone.period,
                                     windowStart: w.start, windowEnd: w.end, eligibleSpendINR: spend,
                                     thresholdINR: milestone.thresholdINR, hits: hits, maxed: maxed, nextThresholdINR: next,
                                     gapINR: next.map { CardImporter.paise(Swift.max(0, $0 - spend)) },
                                     daysLeft: CardDates.days(from: today, to: w.end),
                                     earnedPoints: earned(milestone.reward.points, repeatReward.points),
                                     earnedINR: earned(milestone.reward.valueINR, repeatReward.valueINR),
                                     chasing: chasing, provisionalIncluded: inWindow.contains(where: \.isProvisional))
    }

    /// Progress on every milestone of the card's rule set.
    public static func milestones(profile: CardProfile, ruleSet: CardRuleSet, transactions: [CardTransaction],
                                  statements: [CardStatement], today: String) -> [CardMilestoneProgress] {
        ruleSet.milestones.map {
            milestoneProgress($0, profile: profile, ruleSet: ruleSet, transactions: transactions, statements: statements, today: today)
        }
    }
}
