import Foundation

// The owner's cards, statements and transactions.
// Everything here is personal and lives in cards.json on the phone, never in git. Amounts are INR
// rupees as Double; dates are "YYYY-MM-DD"; nil means not known, never 0.

/// A bill the owner expects to pay with a card every month (for the advisor's unlock value).
public struct CardPlannedBill: Codable, Equatable, Sendable {
    public var label: String
    public var merchantKey: String?
    public var category: CardCategory
    public var paidVia: CardPaidVia?
    public var amountINR: Double
    public var dayOfMonth: Int?

    public init(label: String, merchantKey: String? = nil, category: CardCategory = .other,
                paidVia: CardPaidVia? = nil, amountINR: Double, dayOfMonth: Int? = nil) {
        self.label = label; self.merchantKey = merchantKey; self.category = category
        self.paidVia = paidVia; self.amountINR = amountINR; self.dayOfMonth = dayOfMonth
    }

    private enum CodingKeys: String, CodingKey { case label, merchantKey, category, paidVia, amountINR, dayOfMonth }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.value(.label, or: "")
        merchantKey = try c.decodeIfPresent(String.self, forKey: .merchantKey)
        category = try c.value(.category, or: .other)
        paidVia = try c.decodeIfPresent(CardPaidVia.self, forKey: .paidVia)
        amountINR = try c.decode(Double.self, forKey: .amountINR)
        dayOfMonth = try c.decodeIfPresent(Int.self, forKey: .dayOfMonth)
    }

    public var facts: CardSpendFacts {
        CardSpendFacts(merchantKey: merchantKey, category: category, channel: .online, paidVia: paidVia)
    }
}

/// One of the owner's cards. `id` is used in reminder URLs, so it must pass `RoadmapEngine.isSafeID`.
/// `cycleEndDay` is the last day of the billing cycle (a cycle of the 12th to the 11th has 11);
/// `statementDay` the day the statement is cut; `dueOffsetDays` the days from statement to due date.
/// `hasStoredPassword` only records that a statement password is in the Keychain; the password itself
/// is never in this model.
public struct CardProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var productKey: String
    public var nickname: String
    public var issuer: String
    public var network: CardNetwork
    public var last4: String?
    public var creditLimitINR: Double?
    public var sharedLimitGroup: String?
    public var cycleEndDay: Int?
    public var statementDay: Int?
    public var dueOffsetDays: Int?
    /// True when the days above are the owner's estimate rather than read from a statement.
    public var datesEstimated: Bool
    /// "MM-DD" the card year starts, for `card-year` milestones. nil = not known.
    public var anniversary: String?
    public var isDebit: Bool
    public var active: Bool
    public var chasingMilestoneIds: [String]
    public var plannedBills: [CardPlannedBill]
    /// Spend types the owner has confirmed this card is accepted for. Only consulted for Diners,
    /// which the advisor never assumes is accepted.
    public var acceptedSpendTypes: [CardSpendType]
    public var hasStoredPassword: Bool
    public var note: String?
    /// Bills the owner recorded as paid; nil in files saved before payments were recorded.
    public var billPayments: [CardBillPayment]?

    public init(id: String, productKey: String, nickname: String, issuer: String = "", network: CardNetwork = .unknown,
                last4: String? = nil, creditLimitINR: Double? = nil, sharedLimitGroup: String? = nil,
                cycleEndDay: Int? = nil, statementDay: Int? = nil, dueOffsetDays: Int? = nil,
                datesEstimated: Bool = false, anniversary: String? = nil, isDebit: Bool = false, active: Bool = true,
                chasingMilestoneIds: [String] = [], plannedBills: [CardPlannedBill] = [],
                acceptedSpendTypes: [CardSpendType] = [], hasStoredPassword: Bool = false, note: String? = nil,
                billPayments: [CardBillPayment]? = nil) {
        self.id = id; self.productKey = productKey; self.nickname = nickname; self.issuer = issuer
        self.network = network; self.last4 = last4; self.creditLimitINR = creditLimitINR
        self.sharedLimitGroup = sharedLimitGroup; self.cycleEndDay = cycleEndDay; self.statementDay = statementDay
        self.dueOffsetDays = dueOffsetDays; self.datesEstimated = datesEstimated; self.anniversary = anniversary
        self.isDebit = isDebit; self.active = active; self.chasingMilestoneIds = chasingMilestoneIds
        self.plannedBills = plannedBills; self.acceptedSpendTypes = acceptedSpendTypes
        self.hasStoredPassword = hasStoredPassword; self.note = note; self.billPayments = billPayments
    }

    private enum CodingKeys: String, CodingKey {
        case id, productKey, nickname, issuer, network, last4, creditLimitINR, sharedLimitGroup, cycleEndDay,
             statementDay, dueOffsetDays, datesEstimated, anniversary, isDebit, active, chasingMilestoneIds,
             plannedBills, acceptedSpendTypes, hasStoredPassword, note, billPayments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        productKey = try c.decode(String.self, forKey: .productKey)
        nickname = try c.value(.nickname, or: id)
        issuer = try c.value(.issuer, or: "")
        network = try c.value(.network, or: .unknown)
        last4 = try c.decodeIfPresent(String.self, forKey: .last4)
        creditLimitINR = try c.decodeIfPresent(Double.self, forKey: .creditLimitINR)
        sharedLimitGroup = try c.decodeIfPresent(String.self, forKey: .sharedLimitGroup)
        cycleEndDay = try c.decodeIfPresent(Int.self, forKey: .cycleEndDay)
        statementDay = try c.decodeIfPresent(Int.self, forKey: .statementDay)
        dueOffsetDays = try c.decodeIfPresent(Int.self, forKey: .dueOffsetDays)
        datesEstimated = try c.value(.datesEstimated, or: false)
        anniversary = try c.decodeIfPresent(String.self, forKey: .anniversary)
        isDebit = try c.value(.isDebit, or: false)
        active = try c.value(.active, or: true)
        chasingMilestoneIds = try c.value(.chasingMilestoneIds, or: [])
        plannedBills = try c.value(.plannedBills, or: [])
        acceptedSpendTypes = try c.value(.acceptedSpendTypes, or: []).filter { $0 != .unknown }
        hasStoredPassword = try c.value(.hasStoredPassword, or: false)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        billPayments = try c.decodeIfPresent([CardBillPayment].self, forKey: .billPayments)
    }
}

/// One card bill the owner recorded as paid. It names the bill by the day its statement closed, so it
/// holds for a bill worked out from the card's days as well as for an imported one.
public struct CardBillPayment: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var statementClosed: String
    public var dueDate: String
    public var paidOn: String
    /// nil when the owner did not say how much.
    public var amountINR: Double?

    public init(id: String, statementClosed: String, dueDate: String, paidOn: String, amountINR: Double? = nil) {
        self.id = id; self.statementClosed = statementClosed; self.dueDate = dueDate; self.paidOn = paidOn
        self.amountINR = amountINR
    }
}

public enum CardStatementKind: String, CardFallbackEnum, Equatable {
    case monthly, annual, unknown
    public static let fallback = CardStatementKind.unknown
}

/// Printed statement totals. Balances are signed: positive is owed to the bank, negative a credit balance.
public struct CardStatementTotals: Codable, Equatable, Sendable {
    public var openingBalance: Double?
    public var totalDue: Double?
    public var minimumDue: Double?
    public var creditLimit: Double?
    public var availableLimit: Double?
    public var purchases: Double?
    public var payments: Double?
    public init(openingBalance: Double? = nil, totalDue: Double? = nil, minimumDue: Double? = nil,
                creditLimit: Double? = nil, availableLimit: Double? = nil, purchases: Double? = nil, payments: Double? = nil) {
        self.openingBalance = openingBalance; self.totalDue = totalDue; self.minimumDue = minimumDue
        self.creditLimit = creditLimit; self.availableLimit = availableLimit
        self.purchases = purchases; self.payments = payments
    }
}

public enum CardRewardLineKind: String, CardFallbackEnum, Equatable {
    case cashback, points, valueBack = "value-back", other
    public static let fallback = CardRewardLineKind.other
}

public enum CardRewardUnit: String, CardFallbackEnum, Equatable {
    case inr = "INR", points
    public static let fallback = CardRewardUnit.inr
}

/// A reward line as printed (for example "Cashback credit Sep26-Base 1%:17").
public struct CardRewardLine: Codable, Equatable, Sendable {
    public var kind: CardRewardLineKind
    public var label: String
    public var amount: Double
    public var unit: CardRewardUnit
    public init(kind: CardRewardLineKind, label: String, amount: Double, unit: CardRewardUnit) {
        self.kind = kind; self.label = label; self.amount = amount; self.unit = unit
    }
    private enum CodingKeys: String, CodingKey { case kind, label, amount, unit }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.value(.kind, or: .other)
        label = try c.value(.label, or: "")
        amount = try c.decode(Double.self, forKey: .amount)
        unit = try c.value(.unit, or: .inr)
    }
}

public struct CardRewardSummary: Codable, Equatable, Sendable {
    public var pointsOpening: Double?
    public var pointsEarned: Double?
    public var pointsRedeemed: Double?
    public var pointsClosing: Double?
    public var cashbackEarned: Double?
    public init(pointsOpening: Double? = nil, pointsEarned: Double? = nil, pointsRedeemed: Double? = nil,
                pointsClosing: Double? = nil, cashbackEarned: Double? = nil) {
        self.pointsOpening = pointsOpening; self.pointsEarned = pointsEarned; self.pointsRedeemed = pointsRedeemed
        self.pointsClosing = pointsClosing; self.cashbackEarned = cashbackEarned
    }
}

public enum CardReconciliationStatus: String, CardFallbackEnum, Equatable {
    case ok, mismatch
    /// Opening balance or total due not printed: the arithmetic cannot be checked.
    case notApplicable = "n/a"
    public static let fallback = CardReconciliationStatus.notApplicable
}

/// opening + debits - credits against the printed total due, tolerance 0.01.
public struct CardReconciliation: Codable, Equatable, Sendable {
    public static let tolerance = 0.01
    public var status: CardReconciliationStatus
    public var openingINR: Double?
    public var debitsINR: Double
    public var creditsINR: Double
    public var computedINR: Double?
    public var printedINR: Double?
    /// computed - printed, rounded to paise.
    public var differenceINR: Double?
    /// True when the statement balanced only after reading an unsigned opening balance and/or total
    /// due as a credit balance (printed "Cr"); `openingINR` and `printedINR` carry the corrected signs.
    public var signsCorrected: Bool
    public init(status: CardReconciliationStatus, openingINR: Double?, debitsINR: Double, creditsINR: Double,
                computedINR: Double?, printedINR: Double?, differenceINR: Double?, signsCorrected: Bool = false) {
        self.status = status; self.openingINR = openingINR; self.debitsINR = debitsINR; self.creditsINR = creditsINR
        self.computedINR = computedINR; self.printedINR = printedINR; self.differenceINR = differenceINR
        self.signsCorrected = signsCorrected
    }

    private enum CodingKeys: String, CodingKey {
        case status, openingINR, debitsINR, creditsINR, computedINR, printedINR, differenceINR, signsCorrected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.value(.status, or: .notApplicable)
        openingINR = try c.decodeIfPresent(Double.self, forKey: .openingINR)
        debitsINR = try c.value(.debitsINR, or: 0)
        creditsINR = try c.value(.creditsINR, or: 0)
        computedINR = try c.decodeIfPresent(Double.self, forKey: .computedINR)
        printedINR = try c.decodeIfPresent(Double.self, forKey: .printedINR)
        differenceINR = try c.decodeIfPresent(Double.self, forKey: .differenceINR)
        signsCorrected = try c.value(.signsCorrected, or: false)
    }

    /// One line for display: "balanced", "balanced (signs corrected)", "off by ₹12.50" or "not checkable".
    public var summary: String {
        switch status {
        case .ok: return signsCorrected ? "balanced (signs corrected)" : "balanced"
        case .mismatch: return "off by " + Rupees.text(abs(differenceINR ?? 0))
        case .notApplicable: return "not checkable"
        }
    }
}

/// One imported statement. Its `id` is derived from the card, kind and period, so importing the same
/// statement again replaces it.
public struct CardStatement: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var cardId: String
    public var kind: CardStatementKind
    public var periodStart: String?
    public var periodEnd: String?
    public var statementDate: String?
    public var dueDate: String?
    public var totals: CardStatementTotals
    public var rewardLines: [CardRewardLine]
    public var rewardSummary: CardRewardSummary?
    /// ISO 8601 instant of the import.
    public var importedAt: String
    /// The model the hub used to extract it, as reported.
    public var model: String?
    public var reconciliation: CardReconciliation
    public var notes: [String]

    public init(id: String, cardId: String, kind: CardStatementKind, periodStart: String? = nil, periodEnd: String? = nil,
                statementDate: String? = nil, dueDate: String? = nil, totals: CardStatementTotals = CardStatementTotals(),
                rewardLines: [CardRewardLine] = [], rewardSummary: CardRewardSummary? = nil, importedAt: String,
                model: String? = nil, reconciliation: CardReconciliation, notes: [String] = []) {
        self.id = id; self.cardId = cardId; self.kind = kind; self.periodStart = periodStart; self.periodEnd = periodEnd
        self.statementDate = statementDate; self.dueDate = dueDate; self.totals = totals; self.rewardLines = rewardLines
        self.rewardSummary = rewardSummary; self.importedAt = importedAt; self.model = model
        self.reconciliation = reconciliation; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case id, cardId, kind, periodStart, periodEnd, statementDate, dueDate, totals, rewardLines, rewardSummary,
             importedAt, model, reconciliation, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        cardId = try c.decode(String.self, forKey: .cardId)
        kind = try c.value(.kind, or: .unknown)
        periodStart = try c.decodeIfPresent(String.self, forKey: .periodStart)
        periodEnd = try c.decodeIfPresent(String.self, forKey: .periodEnd)
        statementDate = try c.decodeIfPresent(String.self, forKey: .statementDate)
        dueDate = try c.decodeIfPresent(String.self, forKey: .dueDate)
        totals = try c.value(.totals, or: CardStatementTotals())
        rewardLines = try c.value(.rewardLines, or: [])
        rewardSummary = try c.decodeIfPresent(CardRewardSummary.self, forKey: .rewardSummary)
        importedAt = try c.value(.importedAt, or: "")
        model = try c.decodeIfPresent(String.self, forKey: .model)
        reconciliation = try c.value(.reconciliation, or: CardReconciliation(
            status: .notApplicable, openingINR: nil, debitsINR: 0, creditsINR: 0, computedINR: nil, printedINR: nil, differenceINR: nil))
        notes = try c.value(.notes, or: [])
    }
}

public enum CardTxnDirection: String, CardFallbackEnum, Equatable {
    case debit, credit
    public static let fallback = CardTxnDirection.debit
}

public enum CardTxnKind: String, CardFallbackEnum, Equatable {
    case purchase, refund, payment, cashback, fee, interest, tax, emi, reversal, other
    public static let fallback = CardTxnKind.other
}

/// Where a transaction came from. Manual rows are provisional: they count everywhere a statement row
/// would, and are superseded when a statement brings the same charge.
public enum CardTxnProvenance: String, CardFallbackEnum, Equatable {
    case statement, manual
    public static let fallback = CardTxnProvenance.statement
}

public struct CardTransaction: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var cardId: String
    public var date: String
    public var description: String
    public var merchantKey: String?
    public var category: CardCategory
    public var channel: CardChannel
    public var paidVia: CardPaidVia?
    /// Always positive; `direction` says which way it moved.
    public var amountINR: Double
    public var direction: CardTxnDirection
    public var kind: CardTxnKind
    public var international: Bool
    public var currency: String?
    public var foreignAmount: Double?
    /// nil for a manual row.
    public var statementId: String?
    /// True once the owner changed category, merchant, channel or paidVia; a re-import keeps the edit.
    public var ownerEdited: Bool
    public var provenance: CardTxnProvenance
    public var note: String?

    public init(id: String, cardId: String, date: String, description: String, merchantKey: String? = nil,
                category: CardCategory = .other, channel: CardChannel = .unknown, paidVia: CardPaidVia? = nil,
                amountINR: Double, direction: CardTxnDirection = .debit, kind: CardTxnKind = .purchase,
                international: Bool = false, currency: String? = nil, foreignAmount: Double? = nil,
                statementId: String? = nil, ownerEdited: Bool = false, provenance: CardTxnProvenance = .statement,
                note: String? = nil) {
        self.id = id; self.cardId = cardId; self.date = date; self.description = description
        self.merchantKey = merchantKey; self.category = category; self.channel = channel; self.paidVia = paidVia
        self.amountINR = amountINR; self.direction = direction; self.kind = kind; self.international = international
        self.currency = currency; self.foreignAmount = foreignAmount; self.statementId = statementId
        self.ownerEdited = ownerEdited; self.provenance = provenance; self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case id, cardId, date, description, merchantKey, category, channel, paidVia, amountINR, direction, kind,
             international, currency, foreignAmount, statementId, ownerEdited, provenance, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        cardId = try c.decode(String.self, forKey: .cardId)
        date = try c.decode(String.self, forKey: .date)
        description = try c.value(.description, or: "")
        merchantKey = try c.decodeIfPresent(String.self, forKey: .merchantKey)
        category = try c.value(.category, or: .other)
        channel = try c.value(.channel, or: .unknown)
        paidVia = try c.decodeIfPresent(CardPaidVia.self, forKey: .paidVia)
        amountINR = try c.decode(Double.self, forKey: .amountINR)
        direction = try c.value(.direction, or: .debit)
        kind = try c.value(.kind, or: .other)
        international = try c.value(.international, or: false)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        foreignAmount = try c.decodeIfPresent(Double.self, forKey: .foreignAmount)
        statementId = try c.decodeIfPresent(String.self, forKey: .statementId)
        ownerEdited = try c.value(.ownerEdited, or: false)
        provenance = try c.value(.provenance, or: .statement)
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }

    public var isProvisional: Bool { provenance == .manual }
    public var facts: CardSpendFacts {
        CardSpendFacts(merchantKey: merchantKey, category: category, channel: channel, paidVia: paidVia, international: international)
    }
}

/// An approved rule set for a product, replacing the bundled catalog's entry, with up to five earlier
/// versions kept for undo (newest first).
public struct CardRuleOverride: Codable, Equatable, Sendable {
    public static let historyLimit = 5
    public var productKey: String
    public var current: CardRuleSet
    /// "YYYY-MM-DD"; empty when not known (a version approved before its date was kept).
    public var approvedOn: String
    public var history: [CardRuleSet]
    /// When each `history` version was approved, newest first. It may be shorter than `history` in a
    /// file saved before it was kept; it lines up from the front, as both only grow at the front.
    public var historyApprovedOn: [String]
    public init(productKey: String, current: CardRuleSet, approvedOn: String, history: [CardRuleSet] = [],
                historyApprovedOn: [String] = []) {
        self.productKey = productKey; self.current = current; self.approvedOn = approvedOn; self.history = history
        self.historyApprovedOn = historyApprovedOn
    }
    private enum CodingKeys: String, CodingKey { case productKey, current, approvedOn, history, historyApprovedOn }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        productKey = try c.decode(String.self, forKey: .productKey)
        current = try c.decode(CardRuleSet.self, forKey: .current)
        approvedOn = try c.value(.approvedOn, or: "")
        history = try c.value(.history, or: [])
        historyApprovedOn = try c.value(.historyApprovedOn, or: [])
    }
}

/// What a seed has ever added to a workspace, so a later launch adds only what is new in the seed.
/// Without it a seed merged on every launch brought back what the owner had removed: a provisional
/// row a statement had superseded (counted twice), a deleted mask term.
public struct CardsSeedRecord: Codable, Equatable, Sendable {
    public var profiles: [String]
    public var transactions: [String]
    /// Lowercased, as mask terms match case-insensitively.
    public var maskTerms: [String]

    public init(profiles: [String] = [], transactions: [String] = [], maskTerms: [String] = []) {
        self.profiles = profiles; self.transactions = transactions; self.maskTerms = maskTerms
    }

    private enum CodingKeys: String, CodingKey { case profiles, transactions, maskTerms }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.value(.profiles, or: [])
        transactions = try c.value(.transactions, or: [])
        maskTerms = try c.value(.maskTerms, or: [])
    }

    /// The record with `seed` added; sorted so an unchanged record encodes to the same bytes.
    func adding(_ seed: CardsSeed) -> CardsSeedRecord {
        CardsSeedRecord(profiles: Array(Set(profiles + seed.profiles.map(\.id))).sorted(),
                        transactions: Array(Set(transactions + seed.transactions.map(\.id))).sorted(),
                        maskTerms: Array(Set(maskTerms + seed.maskTerms.map { $0.lowercased() })).sorted())
    }
}

/// Everything in cards.json.
public struct CardsWorkspace: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var profiles: [CardProfile]
    public var statements: [CardStatement]
    public var transactions: [CardTransaction]
    public var ruleOverrides: [CardRuleOverride]
    /// Approved overrides a saved file carried that fail validation (a newer build's tighter check, or
    /// a damaged file). Kept but not applied, so a check never throws away what the owner approved.
    public var quarantinedOverrides: [CardRuleOverride]
    /// Terms masked out of statement text before it leaves the phone (name variants, address lines).
    public var maskTerms: [String]
    /// ISO 8601 instant of the last terms refresh, nil if never.
    public var lastRulesRefresh: String?
    /// nil only in a file saved before the record existed; `seeded(with:)` migrates it.
    public var seededIds: CardsSeedRecord?
    /// Ids of typed rows a statement replaced or the owner removed. An exported cards file, or a build made
    /// from it, still holds them, and without this they came back and were counted twice. nil in files
    /// saved before it, and in a workspace that has removed none.
    public var removedRowIds: [String]?
    /// The day through which the owner owed nothing on any card (`FinanceWorkspace.cardsSettledThrough`):
    /// a bill whose statement closed on or before it is paid. Not saved with the cards: it belongs to the
    /// plan, and whoever asks for a schedule sets it on the copy they pass.
    public var settledThrough: String? = nil

    public init(profiles: [CardProfile] = [], statements: [CardStatement] = [], transactions: [CardTransaction] = [],
                ruleOverrides: [CardRuleOverride] = [], quarantinedOverrides: [CardRuleOverride] = [], maskTerms: [String] = [],
                lastRulesRefresh: String? = nil, seededIds: CardsSeedRecord? = CardsSeedRecord()) {
        self.schemaVersion = Self.currentSchemaVersion
        self.profiles = profiles; self.statements = statements; self.transactions = transactions
        self.ruleOverrides = ruleOverrides; self.quarantinedOverrides = quarantinedOverrides; self.maskTerms = maskTerms
        self.lastRulesRefresh = lastRulesRefresh; self.seededIds = seededIds
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profiles, statements, transactions, ruleOverrides, quarantinedOverrides, maskTerms, lastRulesRefresh,
             seededIds, removedRowIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, or: Self.currentSchemaVersion)
        profiles = try c.value(.profiles, or: [])
        statements = try c.value(.statements, or: [])
        transactions = try c.value(.transactions, or: [])
        ruleOverrides = try c.value(.ruleOverrides, or: [])
        quarantinedOverrides = try c.value(.quarantinedOverrides, or: [])
        maskTerms = try c.value(.maskTerms, or: [])
        lastRulesRefresh = try c.decodeIfPresent(String.self, forKey: .lastRulesRefresh)
        seededIds = try c.decodeIfPresent(CardsSeedRecord.self, forKey: .seededIds)
        removedRowIds = try c.decodeIfPresent([String].self, forKey: .removedRowIds)
    }

    /// Without the typed row `id`, remembering that it is gone.
    public func removingManualRow(id: String) -> CardsWorkspace {
        guard transactions.contains(where: { $0.id == id && $0.provenance == .manual }) else { return self }
        var copy = self
        copy.transactions.removeAll { $0.id == id && $0.provenance == .manual }
        copy.forget([id])
        return copy
    }

    mutating func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        removedRowIds = (removedRowIds ?? []) + ids.filter { !(removedRowIds ?? []).contains($0) }
    }

    public func profile(id: String) -> CardProfile? { profiles.first { $0.id == id } }

    /// A copy that knows the day through which every card bill was paid.
    public func settled(through day: String?) -> CardsWorkspace {
        var copy = self
        copy.settledThrough = day
        return copy
    }

    /// The approved override for the product if there is one, else the catalog's rule set.
    public func ruleSet(for productKey: String, catalog: CardRulesCatalog) -> CardRuleSet? {
        ruleOverrides.first { $0.productKey == productKey }?.current ?? catalog.ruleSet(for: productKey)
    }

    /// A copy with `ruleSet` approved for its product; the replaced version goes to the history. The
    /// product's set-aside versions are dropped: this newer version supersedes them, and their warning
    /// never cleared otherwise.
    public func approving(_ ruleSet: CardRuleSet, on date: String) -> CardsWorkspace {
        var copy = self
        copy.quarantinedOverrides.removeAll { $0.productKey == ruleSet.productKey }
        if let i = copy.ruleOverrides.firstIndex(where: { $0.productKey == ruleSet.productKey }) {
            let old = copy.ruleOverrides[i]
            let history = Array(([old.current] + old.history).prefix(CardRuleOverride.historyLimit))
            let dates = Array(([old.approvedOn] + old.historyApprovedOn).prefix(CardRuleOverride.historyLimit))
            copy.ruleOverrides[i] = CardRuleOverride(productKey: ruleSet.productKey, current: ruleSet, approvedOn: date, history: history,
                                                     historyApprovedOn: dates)
        } else {
            copy.ruleOverrides.append(CardRuleOverride(productKey: ruleSet.productKey, current: ruleSet, approvedOn: date))
        }
        return copy
    }

    /// A copy without the set-aside version `override`, for the owner dismissing its warning.
    public func droppingQuarantined(_ override: CardRuleOverride) -> CardsWorkspace {
        var copy = self
        copy.quarantinedOverrides.removeAll { $0 == override }
        return copy
    }

    /// A copy with the product's override stepped back one version, dated when that version was
    /// approved; with no history left the override is removed and the catalog applies again.
    public func undoingOverride(for productKey: String) -> CardsWorkspace {
        var copy = self
        guard let i = copy.ruleOverrides.firstIndex(where: { $0.productKey == productKey }) else { return copy }
        let o = copy.ruleOverrides[i]
        if let previous = o.history.first {
            copy.ruleOverrides[i] = CardRuleOverride(productKey: productKey, current: previous, approvedOn: o.historyApprovedOn.first ?? "",
                                                     history: Array(o.history.dropFirst()),
                                                     historyApprovedOn: Array(o.historyApprovedOn.dropFirst()))
        } else {
            copy.ruleOverrides.remove(at: i)
        }
        return copy
    }

    /// A copy with the seed's profiles, mask terms and manual transactions added when this workspace
    /// has never been given them (`seededIds`) and does not hold them. Never overwrites anything on the
    /// phone, and never brings back what the owner or an import removed. A profile's planned bills and
    /// chased milestones come with the profile and are not merged on their own.
    public func seeded(with seed: CardsSeed) -> CardsWorkspace {
        var copy = self
        let record = seededIds ?? migratedRecord(for: seed)
        let ids = Set(profiles.map(\.id)).union(record.profiles)
        let arriving = seed.profiles.filter { !ids.contains($0.id) }
        copy.profiles += arriving
        let terms = Set(maskTerms.map { $0.lowercased() }).union(record.maskTerms)
        copy.maskTerms += seed.maskTerms.filter { !terms.contains($0.lowercased()) }
        // An exported cards file carries history: a card's statements, their rows and its approved rules
        // arrive with the card and only then, so no later launch brings back what was removed or undone.
        let history = Set((seed.statements ?? []).map(\.id))
        let cards = Set(arriving.map(\.id))
        let products = Set(arriving.map(\.productKey))
        let statements = (seed.statements ?? []).filter { statement in
            cards.contains(statement.cardId) && !copy.statements.contains { $0.id == statement.id }
        }
        copy.statements += statements
        let brought = Set(statements.map(\.id))
        let txnIds = Set(transactions.map(\.id)).union(record.transactions).union(removedRowIds ?? [])
        // A row for a card that is not here (removed since) would make every later save fail validation.
        let present = Set(copy.profiles.map(\.id))
        copy.transactions += seed.transactions.filter { !txnIds.contains($0.id) && present.contains($0.cardId) }.compactMap { t in
            if let statement = t.statementId, history.contains(statement) { return brought.contains(statement) ? t : nil }
            var m = t; m.provenance = .manual; m.statementId = nil; return m
        }
        copy.ruleOverrides += (seed.ruleOverrides ?? []).filter { rule in
            products.contains(rule.productKey) && !copy.ruleOverrides.contains { $0.productKey == rule.productKey }
        }
        copy.quarantinedOverrides += (seed.quarantinedOverrides ?? []).filter {
            products.contains($0.productKey) && !copy.quarantinedOverrides.contains($0)
        }
        if copy.lastRulesRefresh == nil && !arriving.isEmpty { copy.lastRulesRefresh = seed.lastRulesRefresh }
        copy.seededIds = record.adding(seed)
        return copy
    }

    /// The record for a file saved before records were kept, when every launch merged the whole seed.
    /// What it holds now counts as seeded. A seed transaction it lacks was superseded by a statement or
    /// removed, so it counts as seeded too: adding it back would count the charge twice. A seed profile
    /// it lacks is new, as a file that old was written before the app could remove a card (`removingProfile` records it); a seed mask term it lacks is added once
    /// more, as masking too much is the safe side.
    private func migratedRecord(for seed: CardsSeed) -> CardsSeedRecord {
        CardsSeedRecord(profiles: profiles.map(\.id), transactions: transactions.map(\.id) + seed.transactions.map(\.id),
                        maskTerms: maskTerms.map { $0.lowercased() })
    }
}

/// CardsPersonal.json / CardsExample.json: what a fresh phone starts with.
public struct CardsSeed: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var profiles: [CardProfile]
    public var maskTerms: [String]
    /// Provisional rows known before their statement arrives, seeded as `manual`. A row whose
    /// `statementId` names one of `statements` is that statement's and stays one.
    public var transactions: [CardTransaction]
    // What an exported profile carries besides, each absent from a file that has none (ProfileExport).
    public var statements: [CardStatement]?
    public var ruleOverrides: [CardRuleOverride]?
    public var quarantinedOverrides: [CardRuleOverride]?
    public var lastRulesRefresh: String?
    /// For a card read from a file, which of the fields with a default the file left out, so an import does
    /// not take a default for something the file says. Not written.
    public private(set) var unstated: [String: Set<String>] = [:]

    public init(profiles: [CardProfile] = [], maskTerms: [String] = [], transactions: [CardTransaction] = [],
                statements: [CardStatement]? = nil, ruleOverrides: [CardRuleOverride]? = nil,
                quarantinedOverrides: [CardRuleOverride]? = nil, lastRulesRefresh: String? = nil) {
        self.schemaVersion = CardsWorkspace.currentSchemaVersion
        self.profiles = profiles; self.maskTerms = maskTerms; self.transactions = transactions
        self.statements = statements; self.ruleOverrides = ruleOverrides
        self.quarantinedOverrides = quarantinedOverrides; self.lastRulesRefresh = lastRulesRefresh
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, profiles, maskTerms, transactions, statements, ruleOverrides, quarantinedOverrides,
             lastRulesRefresh
    }
    private struct Stated: Decodable {
        var id: String
        var active: Bool?
        var isDebit: Bool?
        var datesEstimated: Bool?
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, or: CardsWorkspace.currentSchemaVersion)
        profiles = try c.value(.profiles, or: [])
        for said in try c.value(.profiles, or: [Stated]()) {
            let missing = Set([said.active == nil ? "active" : nil, said.isDebit == nil ? "isDebit" : nil,
                               said.datesEstimated == nil ? "datesEstimated" : nil].compactMap { $0 })
            if !missing.isEmpty { unstated[said.id] = missing }
        }
        maskTerms = try c.value(.maskTerms, or: [])
        transactions = try c.value(.transactions, or: [])
        statements = try c.decodeIfPresent([CardStatement].self, forKey: .statements)
        ruleOverrides = try c.decodeIfPresent([CardRuleOverride].self, forKey: .ruleOverrides)
        quarantinedOverrides = try c.decodeIfPresent([CardRuleOverride].self, forKey: .quarantinedOverrides)
        lastRulesRefresh = try c.decodeIfPresent(String.self, forKey: .lastRulesRefresh)
    }
}
