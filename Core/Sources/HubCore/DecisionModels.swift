import Foundation

public struct DecisionWorkspace: Codable, Sendable {
    public var tokenOptions: [TokenOption]
    public var protections: [DecisionProtection]
    public var scenarios: [PurchaseScenario]
    public var bankTerms: [BankDecisionTerms]
    public var meetingOutcome: String
    public var nextAction: String

    public init(tokenOptions: [TokenOption] = [], protections: [DecisionProtection] = [],
                scenarios: [PurchaseScenario] = [], bankTerms: [BankDecisionTerms] = [],
                meetingOutcome: String = "", nextAction: String = "") {
        self.tokenOptions = tokenOptions; self.protections = protections
        self.scenarios = scenarios; self.bankTerms = bankTerms
        self.meetingOutcome = meetingOutcome; self.nextAction = nextAction
    }

    public static var empty: DecisionWorkspace {
        DecisionWorkspace(protections: ProtectionKind.allCases.map {
            DecisionProtection(id: $0.rawValue, kind: $0)
        })
    }
}

public struct TokenOption: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var amount: Double?
    public var refundable: Bool?
    public var refundTerms: String
    public var status: EvidenceStatus
    public init(id: String, title: String, amount: Double? = nil, refundable: Bool? = nil,
                refundTerms: String = "", status: EvidenceStatus = .pending) {
        self.id = id; self.title = title; self.amount = amount; self.refundable = refundable
        self.refundTerms = refundTerms; self.status = status
    }
}

public enum ProtectionKind: String, Codable, CaseIterable, Sendable {
    case writtenPrice, paymentRecipient, refundClause, titleReview, loanFailureClause
    case paymentSchedule, inventory, possessionTerms

    public var displayTitle: String {
        switch self {
        case .writtenPrice: "Written price"
        case .paymentRecipient: "Verified payment recipient"
        case .refundClause: "Written refund clause"
        case .titleReview: "Title review"
        case .loanFailureClause: "Loan failure clause"
        case .paymentSchedule: "Payment schedule"
        case .inventory: "Included inventory"
        case .possessionTerms: "Possession terms"
        }
    }
}

public struct DecisionProtection: Identifiable, Codable, Sendable {
    public var id: String
    public var kind: ProtectionKind
    public var confirmed: Bool
    public var evidence: String
    public init(id: String, kind: ProtectionKind, confirmed: Bool = false, evidence: String = "") {
        self.id = id; self.kind = kind; self.confirmed = confirmed; self.evidence = evidence
    }
}

public struct PurchaseScenario: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var asOf: String
    public var inputs: PurchaseInputs
    public var funding: [ScenarioFunding]
    public init(id: String, title: String, notes: String = "", asOf: String = "",
                inputs: PurchaseInputs = .init(), funding: [ScenarioFunding] = []) {
        self.id = id; self.title = title; self.notes = notes; self.asOf = asOf
        self.inputs = inputs; self.funding = funding
    }
}

public enum FundingAvailability: String, Codable, CaseIterable, Sendable {
    case available, expected, conditional, marketValue
}

public struct ScenarioFunding: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var amount: Double?
    public var availability: FundingAvailability
    public var availableOn: String
    public var status: EvidenceStatus
    public var note: String
    public var purchaseUsable: Bool
    public init(id: String, title: String, amount: Double? = nil,
                availability: FundingAvailability = .expected, availableOn: String = "",
                status: EvidenceStatus = .pending, note: String = "", purchaseUsable: Bool = true) {
        self.id = id; self.title = title; self.amount = amount; self.availability = availability
        self.availableOn = availableOn; self.status = status; self.note = note
        self.purchaseUsable = purchaseUsable
    }
}

public struct BankDecisionTerms: Identifiable, Codable, Sendable {
    public var id: String
    public var bankID: String
    public var processingFee: Double?
    public var otherUpfrontFees: Double?
    public var annualFees: Double?
    public var offsetAvailable: Bool?
    public var confirmedOffsetRate: Double?
    public var expectedAverageOffset: Double?
    public var quoteStatus: EvidenceStatus
    public var quotedOn: String
    public var conditions: String
    public init(id: String, bankID: String, processingFee: Double? = nil,
                otherUpfrontFees: Double? = nil, annualFees: Double? = nil,
                offsetAvailable: Bool? = nil, confirmedOffsetRate: Double? = nil,
                expectedAverageOffset: Double? = nil, quoteStatus: EvidenceStatus = .pending,
                quotedOn: String = "", conditions: String = "") {
        self.id = id; self.bankID = bankID; self.processingFee = processingFee
        self.otherUpfrontFees = otherUpfrontFees; self.annualFees = annualFees
        self.offsetAvailable = offsetAvailable; self.confirmedOffsetRate = confirmedOffsetRate
        self.expectedAverageOffset = expectedAverageOffset; self.quoteStatus = quoteStatus
        self.quotedOn = quotedOn; self.conditions = conditions
    }
}

public struct TokenDecisionResult: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let amount: Double?
    public let currentCash: Double?
    public let cashAfterToken: Double?
    public let cumulativeAdvance: Double?
    public let advanceCap: Double?
    public let capExcess: Double?
    public let refundable: Bool?
    public let unconfirmedProtections: [ProtectionKind]
    public let warnings: [String]
}

public struct ScenarioDecisionResult: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let purchase: PurchaseResult
    public let currentCash: Double?
    public let availableFunding: Double
    public let expectedFunding: Double
    public let conditionalFunding: Double
    public let marketValueFunding: Double
    public let excludedFunding: Double
    public let spendableCash: Double?
    public let fundingGap: Double?
    public let provisionalFundingGap: Double?
    public let indicativeGapAfterMarketSales: Double?
    public let monthlySurplus: Double?
    public let stressMonthlySurplus: Double?
    public let fullyFunded: Bool
    public let warnings: [String]
}

public struct BankDecisionResult: Identifiable, Sendable {
    public let id: String
    public let bankName: String
    public let product: String
    public let rate: Double?
    public let emi: Double?
    public let offsetRate: Double?
    public let offsetEMI: Double?
    public let upfrontFees: Double?
    public let annualFees: Double?
    public let offsetAnnualNetBenefit: Double?
    public let reportedStatus: EvidenceStatus
    public let quoteStatus: EvidenceStatus
    public let quotedOn: String
    public let conditions: String
    public let warnings: [String]
}

public struct StageProgress: Identifiable, Sendable {
    public var id: PurchaseStage { stage }
    public let stage: PurchaseStage
    public let completed: Int
    public let total: Int
    public let requiredRemaining: Int
}
