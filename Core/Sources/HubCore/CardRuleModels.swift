import Foundation

// Card reward rules.
// Public product facts only: nothing here is personal. A value the source does not state is nil
// and is shown as "not known", never as 0. Every enum decodes an unknown string to its fallback so
// a rule set from a newer hub never fails to load on an older app.

/// A String-backed enum that decodes unknown raw values to `fallback` instead of throwing.
public protocol CardFallbackEnum: RawRepresentable, Codable, Sendable where RawValue == String {
    static var fallback: Self { get }
}

extension CardFallbackEnum {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.fallback
    }
}

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when the key is absent or null.
    func value<T: Decodable>(_ key: Key, or fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

/// What a spend is for. Unknown strings decode to `.other`.
public enum CardCategory: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    case foodDelivery = "food-delivery", quickCommerce = "quick-commerce", groceries, dining, shopping,
         electronics, travel, fuel, utilities, telecom, insurance, rent, education, government,
         entertainment, subscriptions, wallet, jewellery, health, cash, emi, fees, other
    public static let fallback = CardCategory.other
}

/// How the card was presented. Unknown strings decode to `.unknown`.
public enum CardChannel: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    case online, pos, contactless, upiScan = "upi-scan", upiOnline = "upi-online", unknown
    public static let fallback = CardChannel.unknown
}

/// The app or route a bill or order was paid through. Unknown strings decode to `.unknown`, which no
/// rule's `paidVia` list matches.
public enum CardPaidVia: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    case airtelThanks = "airtel-thanks", amazonPay = "amazon-pay", smartbuy, cardDirect = "card-direct", upi, unknown
    public static let fallback = CardPaidVia.unknown
}

public enum CardNetwork: String, CardFallbackEnum, CaseIterable, Equatable {
    case visa, mastercard, rupay, amex, diners, unknown
    public static let fallback = CardNetwork.unknown
}

public enum CardRewardCurrency: String, CardFallbackEnum, Equatable {
    case cashback, points
    public static let fallback = CardRewardCurrency.points
}

/// `stale` is the fallback: a status this build cannot read is treated as needing a refresh.
public enum CardRuleStatus: String, CardFallbackEnum, Equatable {
    case verified, unverified, stale
    public static let fallback = CardRuleStatus.stale
}

/// Where an earn rule's reward lands. Only `statement` and `points` can be seen on a statement.
public enum CardCreditedTo: String, CardFallbackEnum, Equatable {
    case statement, partnerWallet = "partner-wallet", amazonPayBalance = "amazon-pay-balance", points
    public static let fallback = CardCreditedTo.statement
}

/// Cap and milestone periods. `unknown` is the fallback; a window that cannot be computed is reported
/// as unknown rather than guessed. `cycle` is the card's statement cycle; `month`, `quarter` and
/// `year` are calendar periods; `cardYear` runs from the profile's `anniversary`.
public enum CardPeriod: String, CardFallbackEnum, Equatable {
    case txn, cycle, month, quarter, year, cardYear = "card-year", unknown
    public static let fallback = CardPeriod.unknown
}

public enum CardCapKind: String, CardFallbackEnum, Equatable {
    case absolute, multipleOfRule, percentOfLimit, unknown
    public static let fallback = CardCapKind.unknown
}

public enum CardMilestoneRewardKind: String, CardFallbackEnum, Equatable {
    case voucher, points, cashback, rateBoost = "rate-boost", other
    public static let fallback = CardMilestoneRewardKind.other
}

/// INR per reward point. `cashINR` is the plain statement-credit value, `bestINR` the best published
/// redemption (travel, vouchers). nil = not known.
public struct CardPointValue: Codable, Equatable, Sendable {
    public var cashINR: Double?
    public var bestINR: Double?
    public var note: String?
    public init(cashINR: Double? = nil, bestINR: Double? = nil, note: String? = nil) {
        self.cashINR = cashINR; self.bestINR = bestINR; self.note = note
    }
}

public struct CardRuleSource: Codable, Equatable, Sendable {
    public var url: String
    public var title: String?
    public var checkedOn: String?
    public init(url: String, title: String? = nil, checkedOn: String? = nil) {
        self.url = url; self.title = title; self.checkedOn = checkedOn
    }
}

/// The facts a rule is matched against: a transaction, a planned bill or an advisor spend type.
public struct CardSpendFacts: Equatable, Sendable {
    public var merchantKey: String?
    public var category: CardCategory
    public var channel: CardChannel
    public var paidVia: CardPaidVia?
    public var international: Bool
    public init(merchantKey: String? = nil, category: CardCategory = .other, channel: CardChannel = .unknown,
                paidVia: CardPaidVia? = nil, international: Bool = false) {
        self.merchantKey = merchantKey; self.category = category; self.channel = channel
        self.paidVia = paidVia; self.international = international
    }
}

/// Every non-nil list must contain the spend's value (merchants compare lowercase); nil = any.
/// A spend with no merchant or no paidVia never matches a rule that lists merchants or paidVia.
public struct CardMatch: Codable, Equatable, Sendable {
    public var merchants: [String]?
    public var categories: [CardCategory]?
    public var channels: [CardChannel]?
    public var paidVia: [CardPaidVia]?
    public var international: Bool?
    public init(merchants: [String]? = nil, categories: [CardCategory]? = nil, channels: [CardChannel]? = nil,
                paidVia: [CardPaidVia]? = nil, international: Bool? = nil) {
        self.merchants = merchants; self.categories = categories; self.channels = channels
        self.paidVia = paidVia; self.international = international
    }

    public func matches(_ s: CardSpendFacts) -> Bool {
        if let merchants {
            guard let m = s.merchantKey?.lowercased(), merchants.contains(where: { $0.lowercased() == m }) else { return false }
        }
        if let categories, !categories.contains(s.category) { return false }
        if let channels, !channels.contains(s.channel) { return false }
        if let paidVia {
            guard let p = s.paidVia, paidVia.contains(p) else { return false }
        }
        if let international, international != s.international { return false }
        return true
    }

    /// Number of constrained fields; breaks priority ties in favour of the more specific rule.
    public var specificity: Int {
        [merchants != nil, categories != nil, channels != nil, paidVia != nil, international != nil].filter { $0 }.count
    }
}

/// A limit on a reward. `amountINR` caps cashback; `points` caps a points rule (an addition to the
/// spec's Cap, which only named INR). `percent` is in percent units: 1 means 1%.
/// `multipleOfRule` caps at `multiple` x the referenced rule's capped total in the same period.
public struct CardCap: Codable, Equatable, Sendable {
    public var period: CardPeriod
    public var kind: CardCapKind
    public var amountINR: Double?
    public var points: Double?
    public var ruleId: String?
    public var multiple: Double?
    public var percent: Double?
    public var perMerchant: Bool
    public var note: String?
    public var sourceUrl: String?

    public init(period: CardPeriod, kind: CardCapKind, amountINR: Double? = nil, points: Double? = nil,
                ruleId: String? = nil, multiple: Double? = nil, percent: Double? = nil,
                perMerchant: Bool = false, note: String? = nil, sourceUrl: String? = nil) {
        self.period = period; self.kind = kind; self.amountINR = amountINR; self.points = points
        self.ruleId = ruleId; self.multiple = multiple; self.percent = percent
        self.perMerchant = perMerchant; self.note = note; self.sourceUrl = sourceUrl
    }

    private enum CodingKeys: String, CodingKey {
        case period, kind, amountINR, points, ruleId, multiple, percent, perMerchant, note, sourceUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        period = try c.value(.period, or: .unknown)
        kind = try c.value(.kind, or: .unknown)
        amountINR = try c.decodeIfPresent(Double.self, forKey: .amountINR)
        points = try c.decodeIfPresent(Double.self, forKey: .points)
        ruleId = try c.decodeIfPresent(String.self, forKey: .ruleId)
        multiple = try c.decodeIfPresent(Double.self, forKey: .multiple)
        percent = try c.decodeIfPresent(Double.self, forKey: .percent)
        perMerchant = try c.value(.perMerchant, or: false)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
    }
}

/// One way the card earns. Cashback rules carry `rate` (a fraction: 0.25 = 25%); points rules carry
/// `pointsPer` points for every full `perINR` rupees. A rule with neither is "earns, rate not known".
/// `rate: 0` says the category earns nothing unless a higher-priority rule matches.
/// `countsTowardBase` false keeps the rule's spend out of milestone eligible spend (for example
/// partner value-back the terms do not count).
/// `stacks` true (an addition to the spec): the rule earns IN ADDITION to the best non-stacking rule
/// for the same spend, with its own `minTxnINR` and caps, instead of competing with it on priority.
/// Its `countsTowardBase` is not consulted for milestones; the non-stacking rule decides that.
public struct CardEarnRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var priority: Int
    public var isBase: Bool
    public var match: CardMatch
    public var rate: Double?
    public var pointsPer: Double?
    public var perINR: Double?
    public var minTxnINR: Double?
    public var caps: [CardCap]
    public var creditedTo: CardCreditedTo
    public var countsTowardBase: Bool
    public var stacks: Bool
    public var sourceUrl: String?
    public var note: String?

    public init(id: String, label: String, priority: Int = 0, isBase: Bool = false, match: CardMatch = CardMatch(),
                rate: Double? = nil, pointsPer: Double? = nil, perINR: Double? = nil, minTxnINR: Double? = nil,
                caps: [CardCap] = [], creditedTo: CardCreditedTo = .statement, countsTowardBase: Bool = true,
                stacks: Bool = false, sourceUrl: String? = nil, note: String? = nil) {
        self.id = id; self.label = label; self.priority = priority; self.isBase = isBase; self.match = match
        self.rate = rate; self.pointsPer = pointsPer; self.perINR = perINR; self.minTxnINR = minTxnINR
        self.caps = caps; self.creditedTo = creditedTo; self.countsTowardBase = countsTowardBase
        self.stacks = stacks; self.sourceUrl = sourceUrl; self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, priority, isBase, match, rate, pointsPer, perINR, minTxnINR, caps, creditedTo,
             countsTowardBase, stacks, sourceUrl, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.value(.label, or: id)
        priority = try c.value(.priority, or: 0)
        isBase = try c.value(.isBase, or: false)
        match = try c.value(.match, or: CardMatch())
        rate = try c.decodeIfPresent(Double.self, forKey: .rate)
        pointsPer = try c.decodeIfPresent(Double.self, forKey: .pointsPer)
        perINR = try c.decodeIfPresent(Double.self, forKey: .perINR)
        minTxnINR = try c.decodeIfPresent(Double.self, forKey: .minTxnINR)
        caps = try c.value(.caps, or: [])
        creditedTo = try c.value(.creditedTo, or: .statement)
        countsTowardBase = try c.value(.countsTowardBase, or: true)
        stacks = try c.value(.stacks, or: false)
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }

    /// True when the rule earns points rather than cashback.
    public var isPoints: Bool { pointsPer != nil || perINR != nil }
    /// True when the rule says what it earns (a cashback rate, or both points figures).
    public var isRateKnown: Bool { rate != nil || (pointsPer != nil && perINR != nil) }
}

public struct CardMilestoneReward: Codable, Equatable, Sendable {
    public var kind: CardMilestoneRewardKind
    public var valueINR: Double?
    public var points: Double?
    /// For `rate-boost`: the total cashback rate once reached, as a fraction (an addition to the spec).
    public var rate: Double?
    public var note: String?
    public init(kind: CardMilestoneRewardKind, valueINR: Double? = nil, points: Double? = nil,
                rate: Double? = nil, note: String? = nil) {
        self.kind = kind; self.valueINR = valueINR; self.points = points; self.rate = rate; self.note = note
    }
    private enum CodingKeys: String, CodingKey { case kind, valueINR, points, rate, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.value(.kind, or: .other)
        valueINR = try c.decodeIfPresent(Double.self, forKey: .valueINR)
        points = try c.decodeIfPresent(Double.self, forKey: .points)
        rate = try c.decodeIfPresent(Double.self, forKey: .rate)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// Spend `thresholdINR` in one `period` window to earn `reward`. With `repeatEveryINR`, every further
/// step earns `repeatReward` (or `reward` when nil). `maxPerPeriod` caps the number of times the
/// milestone pays in one window, the first hit included.
public struct CardMilestone: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var period: CardPeriod
    public var thresholdINR: Double
    public var repeatEveryINR: Double?
    public var maxPerPeriod: Int?
    public var reward: CardMilestoneReward
    public var repeatReward: CardMilestoneReward?
    public var eligibleExcludes: [CardCategory]
    public var sourceUrl: String?
    public var note: String?

    public init(id: String, label: String, period: CardPeriod, thresholdINR: Double, repeatEveryINR: Double? = nil,
                maxPerPeriod: Int? = nil, reward: CardMilestoneReward, repeatReward: CardMilestoneReward? = nil,
                eligibleExcludes: [CardCategory] = [], sourceUrl: String? = nil, note: String? = nil) {
        self.id = id; self.label = label; self.period = period; self.thresholdINR = thresholdINR
        self.repeatEveryINR = repeatEveryINR; self.maxPerPeriod = maxPerPeriod; self.reward = reward
        self.repeatReward = repeatReward; self.eligibleExcludes = eligibleExcludes
        self.sourceUrl = sourceUrl; self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, period, thresholdINR, repeatEveryINR, maxPerPeriod, reward, repeatReward,
             eligibleExcludes, sourceUrl, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.value(.label, or: id)
        period = try c.value(.period, or: .unknown)
        thresholdINR = try c.decode(Double.self, forKey: .thresholdINR)
        repeatEveryINR = try c.decodeIfPresent(Double.self, forKey: .repeatEveryINR)
        maxPerPeriod = try c.decodeIfPresent(Int.self, forKey: .maxPerPeriod)
        reward = try c.value(.reward, or: CardMilestoneReward(kind: .other))
        repeatReward = try c.decodeIfPresent(CardMilestoneReward.self, forKey: .repeatReward)
        eligibleExcludes = try c.value(.eligibleExcludes, or: [])
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// A charge for using the card on matching spend: `percent` (1 = 1%) of the amount, plus GST at 18%
/// on the fee when `gstOnFee`. nil `percent` = a fee exists but its rate is not known.
public struct CardFee: Codable, Equatable, Identifiable, Sendable {
    public static let gstRate = 0.18
    public var id: String
    public var label: String
    public var match: CardMatch
    public var percent: Double?
    public var gstOnFee: Bool
    public var minTxnINR: Double?
    public var monthlyThresholdINR: Double?
    public var sourceUrl: String?
    public var note: String?

    public init(id: String, label: String, match: CardMatch = CardMatch(), percent: Double? = nil, gstOnFee: Bool = true,
                minTxnINR: Double? = nil, monthlyThresholdINR: Double? = nil, sourceUrl: String? = nil, note: String? = nil) {
        self.id = id; self.label = label; self.match = match; self.percent = percent; self.gstOnFee = gstOnFee
        self.minTxnINR = minTxnINR; self.monthlyThresholdINR = monthlyThresholdINR
        self.sourceUrl = sourceUrl; self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, match, percent, gstOnFee, minTxnINR, monthlyThresholdINR, sourceUrl, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.value(.label, or: id)
        match = try c.value(.match, or: CardMatch())
        percent = try c.decodeIfPresent(Double.self, forKey: .percent)
        gstOnFee = try c.value(.gstOnFee, or: true)
        minTxnINR = try c.decodeIfPresent(Double.self, forKey: .minTxnINR)
        monthlyThresholdINR = try c.decodeIfPresent(Double.self, forKey: .monthlyThresholdINR)
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// A card product's public reward rules. `creditLagDays` (an addition to the spec) is how many days
/// after a cycle ends its reward is normally credited; shortfalls are only flagged after it.
public struct CardRuleSet: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var productKey: String
    public var issuer: String
    public var product: String
    public var network: CardNetwork
    public var rewardCurrency: CardRewardCurrency
    public var pointValue: CardPointValue?
    public var effectiveFrom: String?
    public var verifiedOn: String?
    public var status: CardRuleStatus
    public var sources: [CardRuleSource]
    public var earn: [CardEarnRule]
    public var exclusions: [CardCategory]
    public var cardCaps: [CardCap]
    public var milestones: [CardMilestone]
    public var fees: [CardFee]
    public var creditLagDays: Int?
    public var notes: [String]

    public init(productKey: String, issuer: String, product: String, network: CardNetwork = .unknown,
                rewardCurrency: CardRewardCurrency, pointValue: CardPointValue? = nil, effectiveFrom: String? = nil,
                verifiedOn: String? = nil, status: CardRuleStatus = .unverified, sources: [CardRuleSource] = [],
                earn: [CardEarnRule] = [], exclusions: [CardCategory] = [], cardCaps: [CardCap] = [],
                milestones: [CardMilestone] = [], fees: [CardFee] = [], creditLagDays: Int? = nil, notes: [String] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.productKey = productKey; self.issuer = issuer; self.product = product; self.network = network
        self.rewardCurrency = rewardCurrency; self.pointValue = pointValue; self.effectiveFrom = effectiveFrom
        self.verifiedOn = verifiedOn; self.status = status; self.sources = sources; self.earn = earn
        self.exclusions = exclusions; self.cardCaps = cardCaps; self.milestones = milestones; self.fees = fees
        self.creditLagDays = creditLagDays; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, productKey, issuer, product, network, rewardCurrency, pointValue, effectiveFrom,
             verifiedOn, status, sources, earn, exclusions, cardCaps, milestones, fees, creditLagDays, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, or: Self.currentSchemaVersion)
        productKey = try c.decode(String.self, forKey: .productKey)
        issuer = try c.value(.issuer, or: "")
        product = try c.value(.product, or: productKey)
        network = try c.value(.network, or: .unknown)
        rewardCurrency = try c.value(.rewardCurrency, or: .points)
        pointValue = try c.decodeIfPresent(CardPointValue.self, forKey: .pointValue)
        effectiveFrom = try c.decodeIfPresent(String.self, forKey: .effectiveFrom)
        verifiedOn = try c.decodeIfPresent(String.self, forKey: .verifiedOn)
        status = try c.value(.status, or: .stale)
        sources = try c.value(.sources, or: [])
        earn = try c.value(.earn, or: [])
        exclusions = try c.value(.exclusions, or: [])
        cardCaps = try c.value(.cardCaps, or: [])
        milestones = try c.value(.milestones, or: [])
        fees = try c.value(.fees, or: [])
        creditLagDays = try c.decodeIfPresent(Int.self, forKey: .creditLagDays)
        notes = try c.value(.notes, or: [])
    }

    public func rule(id: String) -> CardEarnRule? { earn.first { $0.id == id } }

    /// The non-stacking earn rule a spend falls under: highest priority, then the more specific match,
    /// then id. nil when the category is excluded or no such rule matches.
    public func rule(for spend: CardSpendFacts) -> CardEarnRule? {
        guard !exclusions.contains(spend.category) else { return nil }
        return earn.filter { !$0.stacks && $0.match.matches(spend) }.min { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            if a.match.specificity != b.match.specificity { return a.match.specificity > b.match.specificity }
            return a.id < b.id
        }
    }

    /// The stacking rules that earn on the spend on top of `rule(for:)`, in rule order; empty when
    /// the category is excluded.
    public func stackingRules(for spend: CardSpendFacts) -> [CardEarnRule] {
        guard !exclusions.contains(spend.category) else { return [] }
        return earn.filter { $0.stacks && $0.match.matches(spend) }
    }

    /// Every rule that earns on the spend: the best non-stacking rule first, then the stacking ones.
    public func rules(for spend: CardSpendFacts) -> [CardEarnRule] {
        (rule(for: spend).map { [$0] } ?? []) + stackingRules(for: spend)
    }
}
