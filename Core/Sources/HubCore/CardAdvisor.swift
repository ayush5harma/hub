import Foundation

/// One card's answer for a spend type. `valuePer100INR` nil means unranked: a point value, rate or fee
/// the answer depends on is not known.
public struct CardOption: Equatable, Sendable, Identifiable {
    public let cardId: String
    public let nickname: String
    /// The app or route the value assumes (Airtel Thanks, Amazon Pay, ...); nil for a plain card payment.
    public let route: CardPaidVia?
    public let valuePer100INR: Double?
    /// Reward on the Rs 100 itself, after the remaining cap headroom: the best non-stacking rule plus
    /// any stacking rule (Axis: base 1% plus the Zomato/Blinkit value back), wherever it is credited.
    public let directINR: Double?
    /// Extra reward the spend unlocks on another capped rule (Axis: base spend raises the Airtel cap).
    public let unlockINR: Double
    /// Pro-rata value of milestones the owner is chasing.
    public let milestoneINR: Double
    public let feeINR: Double
    public let reason: String
    public var id: String { cardId }
}

public struct CardAdvice: Equatable, Sendable, Identifiable {
    public let spendType: CardSpendType
    /// The best two ranked options, best first.
    public let best: [CardOption]
    /// Every ranked option, best first (includes `best`).
    public let ranked: [CardOption]
    /// Options whose value cannot be computed, with the reason.
    public let unranked: [CardOption]
    public var id: String { spendType.rawValue }
}

/// "Which card for this spend right now" (spec, Engine semantics 6). Pure. Debit cards never appear:
/// none of the spend types is a card bill, which is all a debit card is used for here.
public enum CardAdvisor {
    public static let spendINR = 100.0

    /// What a spend type looks like to the rules, and the routes worth comparing for it.
    public static func spend(for type: CardSpendType) -> (facts: CardSpendFacts, routes: [CardPaidVia]) {
        switch type {
        case .amazon: return (CardSpendFacts(merchantKey: "amazon", category: .shopping, channel: .online), [.cardDirect])
        case .swiggy: return (CardSpendFacts(merchantKey: "swiggy", category: .foodDelivery, channel: .online), [.cardDirect])
        case .zomato: return (CardSpendFacts(merchantKey: "zomato", category: .foodDelivery, channel: .online), [.cardDirect])
        case .blinkit: return (CardSpendFacts(merchantKey: "blinkit", category: .quickCommerce, channel: .online), [.cardDirect])
        case .applePayTap: return (CardSpendFacts(category: .shopping, channel: .contactless), [.cardDirect])
        case .onlineCard: return (CardSpendFacts(category: .shopping, channel: .online), [.cardDirect])
        case .upiScan: return (CardSpendFacts(category: .shopping, channel: .upiScan), [.upi])
        case .airtelBill:
            return (CardSpendFacts(merchantKey: "airtel", category: .telecom, channel: .online), [.airtelThanks, .amazonPay, .cardDirect])
        case .utilityBill:
            return (CardSpendFacts(category: .utilities, channel: .online), [.airtelThanks, .amazonPay, .cardDirect])
        case .fuel: return (CardSpendFacts(category: .fuel, channel: .pos), [.cardDirect])
        case .insurance: return (CardSpendFacts(category: .insurance, channel: .online), [.cardDirect])
        case .international: return (CardSpendFacts(category: .shopping, channel: .online, international: true), [.cardDirect])
        case .unknown: return (CardSpendFacts(), [])
        }
    }

    /// Whether the card can take the spend at all. UPI scan needs a RuPay credit card; Apple Pay does
    /// not carry RuPay or Diners; Diners only where the owner has flagged it accepted.
    public static func canTake(_ type: CardSpendType, profile: CardProfile, network: CardNetwork) -> Bool {
        guard profile.active, !profile.isDebit, type != .unknown else { return false }
        if network == .diners { return profile.acceptedSpendTypes.contains(type) }
        switch type {
        case .upiScan: return network == .rupay
        case .applePayTap: return ![.rupay, .diners].contains(network)
        default: return true
        }
    }

    /// Advice for every spend type, using the workspace's approved rules or the catalog's.
    public static func adviseAll(workspace: CardsWorkspace, catalog: CardRulesCatalog, today: String) -> [CardAdvice] {
        CardSpendType.advised.map { advise($0, workspace: workspace, catalog: catalog, today: today) }
    }

    public static func advise(_ type: CardSpendType, workspace: CardsWorkspace, catalog: CardRulesCatalog, today: String) -> CardAdvice {
        let cards = workspace.profiles.map { ($0, workspace.ruleSet(for: $0.productKey, catalog: catalog)) }
        return advise(type, cards: cards, transactions: workspace.transactions, statements: workspace.statements, today: today)
    }

    public static func advise(_ type: CardSpendType, cards: [(CardProfile, CardRuleSet?)], transactions: [CardTransaction],
                              statements: [CardStatement], today: String) -> CardAdvice {
        var ranked: [CardOption] = [], unranked: [CardOption] = []
        for (profile, ruleSet) in cards {
            let network = profile.network != .unknown ? profile.network : (ruleSet?.network ?? .unknown)
            guard canTake(type, profile: profile, network: network) else { continue }
            guard let ruleSet else {
                unranked.append(CardOption(cardId: profile.id, nickname: profile.nickname, route: nil, valuePer100INR: nil, directINR: nil,
                                           unlockINR: 0, milestoneINR: 0, feeINR: 0, reason: "Reward rules not known"))
                continue
            }
            // One run of the engine per card: every route reads the same caps.
            let state = RewardsEngine.capState(profile: profile, ruleSet: ruleSet, transactions: transactions, statements: statements,
                                               today: today)
            let options = spend(for: type).routes.map {
                option(type, route: $0, profile: profile, ruleSet: ruleSet, state: state, transactions: transactions,
                       statements: statements, today: today)
            }
            if let best = options.filter({ $0.valuePer100INR != nil }).max(by: { ($0.valuePer100INR ?? 0) < ($1.valuePer100INR ?? 0) }) {
                ranked.append(best)
            } else if let first = options.first {
                unranked.append(first)
            }
        }
        ranked.sort { a, b in
            let x = a.valuePer100INR ?? 0, y = b.valuePer100INR ?? 0
            return abs(x - y) > 1e-9 ? x > y : a.cardId < b.cardId
        }
        return CardAdvice(spendType: type, best: Array(ranked.prefix(2)), ranked: ranked, unranked: unranked)
    }

    private static func option(_ type: CardSpendType, route: CardPaidVia, profile: CardProfile, ruleSet: CardRuleSet,
                               state: CardCapState, transactions: [CardTransaction], statements: [CardStatement],
                               today: String) -> CardOption {
        var facts = spend(for: type).facts
        facts.paidVia = route
        let shownRoute: CardPaidVia? = [.cardDirect, .upi].contains(route) ? nil : route
        func result(_ value: Double?, direct: Double?, unlock: Double = 0, milestone: Double = 0, fee: Double = 0, _ reason: String) -> CardOption {
            CardOption(cardId: profile.id, nickname: profile.nickname, route: shownRoute, valuePer100INR: value.map(CardImporter.paise),
                       directINR: direct.map(CardImporter.paise), unlockINR: CardImporter.paise(unlock),
                       milestoneINR: CardImporter.paise(milestone), feeINR: CardImporter.paise(fee), reason: reason)
        }
        let via = shownRoute.map { " via \(routeName($0))" } ?? ""
        if ruleSet.exclusions.contains(facts.category) { return result(0, direct: 0, "Excluded from rewards\(via)") }

        let totals = Dictionary((state.current?.rules ?? []).map { ($0.ruleId, $0) }, uniquingKeysWith: { a, _ in a })
        let cardUnitIsPoints = ruleSet.rewardCurrency == .points
        let cardRoom = state.cardRoom(merchant: facts.merchantKey)
        // The card caps' room in rupees, shared by every rule in the card's unit that earns on the spend.
        var cardLeft = cardRoom.room.map { cardUnitIsPoints ? $0 * (ruleSet.pointValue?.cashINR ?? 0) : $0 }

        var parts: [String] = []
        var direct = 0.0
        let rule = ruleSet.rule(for: facts)
        let stacked = ruleSet.stackingRules(for: facts)
        for (i, earning) in ((rule.map { [$0] } ?? []) + stacked).enumerated() {
            guard let gross = perHundred(earning, ruleSet: ruleSet) else {
                return result(nil, direct: nil, "\(earning.label)\(via): \(earning.isRateKnown ? "point value" : "earn rate") not known")
            }
            let own = state.room(for: earning, merchant: facts.merchantKey)
            var room = own.room.map { earning.isPoints ? $0 * (ruleSet.pointValue?.cashINR ?? 0) : $0 }
            let sharesCardCap = earning.isPoints == cardUnitIsPoints
            if sharesCardCap, let left = cardLeft { room = Swift.min(room ?? .infinity, left) }
            let got = room.map { Swift.min(gross, Swift.max(0, $0)) } ?? gross
            direct += got
            if sharesCardCap, let left = cardLeft { cardLeft = left - got }
            var text = (i > 0 ? "plus " : "") + "\(earning.label) \(Rupees.text(got))"
            if got < gross - 1e-9 { text += got <= 0 ? " (cap reached)" : " (cap nearly reached)" }
            if own.unknown || (sharesCardCap && cardRoom.unknown) { text += " (a cap is not known)" }
            if let min = earning.minTxnINR { text += " on orders of \(Rupees.text(min))+" }
            if earning.creditedTo != .statement && earning.creditedTo != .points { text += " to \(creditName(earning.creditedTo))" }
            parts.append(text)
        }
        if parts.isEmpty { parts.append("No earn rule") }

        // Base spend that raises another rule's multiple-of-base cap while planned bills still need it.
        // Only base reward the base rule's own caps still allow raises it: past those caps a rupee of
        // base spend earns nothing and unlocks nothing.
        var unlock = 0.0
        if let rule, let rate = rule.rate {
            let baseRoom = state.room(for: rule, merchant: facts.merchantKey).room
            let extraBase = Swift.min(spendINR * rate, Swift.max(0, baseRoom ?? .infinity))
            for other in ruleSet.earn where other.id != rule.id && extraBase > 0 {
                for cap in other.caps where cap.kind == .multipleOfRule && cap.ruleId == rule.id {
                    guard let multiple = cap.multiple, let otherRate = other.rate else { continue }
                    let t = totals[other.id]
                    let planned = profile.plannedBills.filter { ruleSet.rule(for: $0.facts)?.id == other.id }.reduce(0) { $0 + $1.amountINR }
                    let unpaid = Swift.max(0, planned - Swift.max(0, t?.netSpendINR ?? 0))
                    let potential = (t?.uncapped ?? 0) + unpaid * otherRate
                    let allowed = multiple * (totals[rule.id]?.capped ?? 0)
                    let headroom = Swift.max(0, potential - allowed)
                    let gain = Swift.min(extraBase * multiple, headroom)
                    if gain > 0 {
                        unlock += gain
                        parts.append("unlocks \(Rupees.text(gain)) of \(other.label) (\(Rupees.text(headroom)) still capped)")
                    }
                }
            }
        }

        var milestone = 0.0
        for m in ruleSet.milestones where profile.chasingMilestoneIds.contains(m.id) {
            guard !ruleSet.exclusions.contains(facts.category), !m.eligibleExcludes.contains(facts.category),
                  rule?.countsTowardBase ?? true else { continue }
            let p = RewardsEngine.milestoneProgress(m, profile: profile, ruleSet: ruleSet, transactions: transactions,
                                                    statements: statements, today: today)
            guard p.windowStart != nil, !p.maxed else { continue }
            let reward = p.hits == 0 ? m.reward : (m.repeatReward ?? m.reward)
            let step = p.hits == 0 ? m.thresholdINR : (m.repeatEveryINR ?? m.thresholdINR)
            guard step > 0, let worth = reward.valueINR ?? reward.points.flatMap({ pts in ruleSet.pointValue?.cashINR.map { pts * $0 } }) else {
                parts.append("\(m.label) value not known"); continue
            }
            let share = worth / step * spendINR
            milestone += share
            parts.append("\(Rupees.text(share)) towards \(m.label)")
        }

        var fee = 0.0
        for f in ruleSet.fees where f.match.matches(facts) {
            guard let percent = f.percent else {
                return result(nil, direct: direct, "\(f.label)\(via): fee rate not known")
            }
            let charge = spendINR * percent / 100 * (f.gstOnFee ? 1 + CardFee.gstRate : 1)
            fee += charge
            parts.append("minus \(Rupees.text(charge)) \(f.label)")
        }
        let value = direct + unlock + milestone - fee
        return result(value, direct: direct, unlock: unlock, milestone: milestone, fee: fee,
                      "\(Rupees.text(value)) per ₹100\(via): " + parts.joined(separator: "; "))
    }

    /// Reward per Rs 100 in rupees before caps, pro rata for points; nil when the rate or point value is not known.
    static func perHundred(_ rule: CardEarnRule, ruleSet: CardRuleSet) -> Double? {
        if let rate = rule.rate { return spendINR * rate }
        guard let per = rule.pointsPer, let perINR = rule.perINR, perINR > 0, let value = ruleSet.pointValue?.cashINR else { return nil }
        return spendINR / perINR * per * value
    }

    private static func creditName(_ c: CardCreditedTo) -> String {
        switch c {
        case .statement: return "the statement"
        case .partnerWallet: return "the partner wallet"
        case .amazonPayBalance: return "Amazon Pay balance"
        case .points: return "points"
        }
    }

    private static func routeName(_ r: CardPaidVia) -> String {
        switch r {
        case .airtelThanks: return "Airtel Thanks"
        case .amazonPay: return "Amazon Pay"
        case .smartbuy: return "SmartBuy"
        case .cardDirect: return "card"
        case .upi: return "UPI"
        case .unknown: return "unknown route"
        }
    }

}
