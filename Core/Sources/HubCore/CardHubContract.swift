import Foundation

// What the owner's hub returns. Decoding is lenient in
// the same way as the rest of Core: unknown enum strings fall back, missing lists are empty.

public struct StatementExtractionTotals: Codable, Equatable, Sendable {
    public var openingBalance: Double?
    public var totalDue: Double?
    public var minimumDue: Double?
    public var creditLimit: Double?
    public var availableLimit: Double?
    public var purchases: Double?
    public var payments: Double?
    public init(openingBalance: Double? = nil, totalDue: Double? = nil, minimumDue: Double? = nil, creditLimit: Double? = nil,
                availableLimit: Double? = nil, purchases: Double? = nil, payments: Double? = nil) {
        self.openingBalance = openingBalance; self.totalDue = totalDue; self.minimumDue = minimumDue
        self.creditLimit = creditLimit; self.availableLimit = availableLimit; self.purchases = purchases; self.payments = payments
    }
    var asStatementTotals: CardStatementTotals {
        CardStatementTotals(openingBalance: openingBalance, totalDue: totalDue, minimumDue: minimumDue, creditLimit: creditLimit,
                            availableLimit: availableLimit, purchases: purchases, payments: payments)
    }
}

public struct StatementExtractionTransaction: Codable, Equatable, Sendable {
    public var date: String
    public var description: String
    public var amount: Double
    public var direction: CardTxnDirection
    public var kind: CardTxnKind
    public var channel: CardChannel
    public var merchantKey: String?
    public var category: CardCategory
    /// How the bill or order was paid, when the statement shows it. nil = not stated; an unknown string
    /// decodes to `.unknown`, which no rule matches.
    public var paidVia: CardPaidVia?
    public var international: Bool
    public var currency: String?
    public var foreignAmount: Double?

    public init(date: String, description: String, amount: Double, direction: CardTxnDirection = .debit,
                kind: CardTxnKind = .purchase, channel: CardChannel = .unknown, merchantKey: String? = nil,
                category: CardCategory = .other, paidVia: CardPaidVia? = nil, international: Bool = false,
                currency: String? = nil, foreignAmount: Double? = nil) {
        self.date = date; self.description = description; self.amount = amount; self.direction = direction; self.kind = kind
        self.channel = channel; self.merchantKey = merchantKey; self.category = category; self.paidVia = paidVia
        self.international = international; self.currency = currency; self.foreignAmount = foreignAmount
    }

    private enum CodingKeys: String, CodingKey {
        case date, description, amount, direction, kind, channel, merchantKey, category, paidVia, international, currency,
             foreignAmount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        description = try c.value(.description, or: "")
        amount = try c.decode(Double.self, forKey: .amount)
        direction = try c.value(.direction, or: .debit)
        kind = try c.value(.kind, or: .other)
        channel = try c.value(.channel, or: .unknown)
        merchantKey = try c.decodeIfPresent(String.self, forKey: .merchantKey)
        category = try c.value(.category, or: .other)
        paidVia = try c.decodeIfPresent(CardPaidVia.self, forKey: .paidVia)
        international = try c.value(.international, or: false)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        foreignAmount = try c.decodeIfPresent(Double.self, forKey: .foreignAmount)
    }
}

/// The statement-extract job's result, schemaVersion 1.
public struct StatementExtraction: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var issuer: String?
    public var product: String?
    public var cardLast4: String?
    public var kind: CardStatementKind
    public var periodStart: String?
    public var periodEnd: String?
    public var statementDate: String?
    public var dueDate: String?
    public var totals: StatementExtractionTotals
    public var transactions: [StatementExtractionTransaction]
    public var rewardLines: [CardRewardLine]
    public var rewardSummary: CardRewardSummary?
    public var notes: [String]

    public init(issuer: String? = nil, product: String? = nil, cardLast4: String? = nil, kind: CardStatementKind = .monthly,
                periodStart: String? = nil, periodEnd: String? = nil, statementDate: String? = nil, dueDate: String? = nil,
                totals: StatementExtractionTotals = StatementExtractionTotals(), transactions: [StatementExtractionTransaction] = [],
                rewardLines: [CardRewardLine] = [], rewardSummary: CardRewardSummary? = nil, notes: [String] = []) {
        self.schemaVersion = 1
        self.issuer = issuer; self.product = product; self.cardLast4 = cardLast4; self.kind = kind
        self.periodStart = periodStart; self.periodEnd = periodEnd; self.statementDate = statementDate; self.dueDate = dueDate
        self.totals = totals; self.transactions = transactions; self.rewardLines = rewardLines
        self.rewardSummary = rewardSummary; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, issuer, product, cardLast4, kind, periodStart, periodEnd, statementDate, dueDate, totals,
             transactions, rewardLines, rewardSummary, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, or: 1)
        issuer = try c.decodeIfPresent(String.self, forKey: .issuer)
        product = try c.decodeIfPresent(String.self, forKey: .product)
        cardLast4 = try c.decodeIfPresent(String.self, forKey: .cardLast4)
        kind = try c.value(.kind, or: .unknown)
        periodStart = try c.decodeIfPresent(String.self, forKey: .periodStart)
        periodEnd = try c.decodeIfPresent(String.self, forKey: .periodEnd)
        statementDate = try c.decodeIfPresent(String.self, forKey: .statementDate)
        dueDate = try c.decodeIfPresent(String.self, forKey: .dueDate)
        totals = try c.value(.totals, or: StatementExtractionTotals())
        transactions = try c.value(.transactions, or: [])
        rewardLines = try c.value(.rewardLines, or: [])
        rewardSummary = try c.decodeIfPresent(CardRewardSummary.self, forKey: .rewardSummary)
        notes = try c.value(.notes, or: [])
    }
}

public enum TermsCardStatus: String, CardFallbackEnum, Equatable {
    case verified, unverified, failed
    public static let fallback = TermsCardStatus.failed
}

public enum TermsFetchedVia: String, CardFallbackEnum, Equatable {
    case direct, safari, unknown
    public static let fallback = TermsFetchedVia.unknown
}

public struct TermsSourceResult: Codable, Equatable, Sendable {
    public var url: String
    public var title: String?
    public var fetchedVia: TermsFetchedVia
    public var ok: Bool
    public var note: String?
    public init(url: String, title: String? = nil, fetchedVia: TermsFetchedVia = .direct, ok: Bool, note: String? = nil) {
        self.url = url; self.title = title; self.fetchedVia = fetchedVia; self.ok = ok; self.note = note
    }
    private enum CodingKeys: String, CodingKey { case url, title, fetchedVia, ok, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        fetchedVia = try c.value(.fetchedVia, or: .unknown)
        ok = try c.value(.ok, or: false)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// One card's proposed rules from a terms-extract job. A `failed` card carries no rule set.
public struct TermsCardResult: Codable, Equatable, Sendable {
    public var cardKey: String
    public var status: TermsCardStatus
    public var checkedOn: String?
    public var sources: [TermsSourceResult]
    public var ruleSet: CardRuleSet?
    public var notes: [String]
    public init(cardKey: String, status: TermsCardStatus, checkedOn: String? = nil, sources: [TermsSourceResult] = [],
                ruleSet: CardRuleSet? = nil, notes: [String] = []) {
        self.cardKey = cardKey; self.status = status; self.checkedOn = checkedOn; self.sources = sources
        self.ruleSet = ruleSet; self.notes = notes
    }
    private enum CodingKeys: String, CodingKey { case cardKey, status, checkedOn, sources, ruleSet, notes }
    /// A rule set this app cannot read fails only its own card: one malformed proposal used to make the
    /// whole terms result unreadable, losing every other card's proposal with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cardKey = try c.decode(String.self, forKey: .cardKey)
        var status = try c.value(.status, or: TermsCardStatus.failed)
        checkedOn = try c.decodeIfPresent(String.self, forKey: .checkedOn)
        sources = try c.value(.sources, or: [])
        var notes = try c.value(.notes, or: [String]())
        if status == .failed {
            ruleSet = nil
        } else {
            do { ruleSet = try c.decodeIfPresent(CardRuleSet.self, forKey: .ruleSet) } catch {
                ruleSet = nil
                status = .failed
                notes.append("The proposed rules could not be read by this app version, so this card was not updated.")
            }
        }
        self.status = status
        self.notes = notes
    }
}

/// The terms-extract job's result.
public struct TermsResult: Codable, Equatable, Sendable {
    public var cards: [TermsCardResult]
    public init(cards: [TermsCardResult] = []) { self.cards = cards }
    private enum CodingKeys: String, CodingKey { case cards }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cards = try c.value(.cards, or: [])
    }
}

/// The advisor's spend types (spec, Engine semantics 6). Unknown strings decode to `.unknown`, which
/// the advisor ignores.
public enum CardSpendType: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    case amazon, swiggy, zomato, blinkit, applePayTap = "apple-pay-tap", onlineCard = "online-card",
         upiScan = "upi-scan", airtelBill = "airtel-bill", utilityBill = "utility-bill", fuel, insurance,
         international, unknown
    public static let fallback = CardSpendType.unknown
    /// Every spend type the advisor answers for.
    public static var advised: [CardSpendType] { allCases.filter { $0 != .unknown } }
}

/// The bundled public rule sets (CardRulesCatalog.json).
public struct CardRulesCatalog: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var updatedOn: String?
    public var ruleSets: [CardRuleSet]
    public init(updatedOn: String? = nil, ruleSets: [CardRuleSet] = []) {
        self.schemaVersion = 1; self.updatedOn = updatedOn; self.ruleSets = ruleSets
    }
    private enum CodingKeys: String, CodingKey { case schemaVersion, updatedOn, ruleSets }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, or: 1)
        updatedOn = try c.decodeIfPresent(String.self, forKey: .updatedOn)
        ruleSets = try c.value(.ruleSets, or: [])
    }
    public func ruleSet(for productKey: String) -> CardRuleSet? { ruleSets.first { $0.productKey == productKey } }
}
