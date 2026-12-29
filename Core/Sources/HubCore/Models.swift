import Foundation

public enum EvidenceStatus: String, Codable, CaseIterable, Sendable {
    case documentVerified = "Document verified"
    case providerSnapshot = "Provider snapshot"
    case reported = "Reported"
    case scenario = "Scenario"
    case pending = "Pending"
}

public struct EvidenceItem: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var summary: String
    public var status: EvidenceStatus
    public var asOf: String
    public var source: String
    public var url: String?
    public var important: Bool
    public init(id: String, title: String, summary: String, status: EvidenceStatus, asOf: String, source: String, url: String? = nil, important: Bool = false) {
        self.id=id; self.title=title; self.summary=summary; self.status=status; self.asOf=asOf; self.source=source; self.url=url; self.important=important
    }
}

public struct BankOffer: Identifiable, Codable, Sendable {
    public var id: String
    public var name: String
    public var product: String
    public var rate: Double?
    public var offsetRate: Double?
    public var quotedOn: String
    public var status: EvidenceStatus
    public var servicing: String
    public var structure: String
    public var costs: String
    public var questions: [String]
    public var sourceURLs: [String]
    public var notes: String
    public init(id: String, name: String, product: String, rate: Double? = nil, offsetRate: Double? = nil, quotedOn: String = "", status: EvidenceStatus = .pending, servicing: String = "", structure: String = "", costs: String = "", questions: [String] = [], sourceURLs: [String] = [], notes: String = "") {
        self.id=id; self.name=name; self.product=product; self.rate=rate; self.offsetRate=offsetRate; self.quotedOn=quotedOn; self.status=status; self.servicing=servicing; self.structure=structure; self.costs=costs; self.questions=questions; self.sourceURLs=sourceURLs; self.notes=notes
    }
}

public struct PurchaseInputs: Codable, Equatable, Sendable {
    /// Zero means not entered, here and for the loan and both rates. No screen may print it as a figure.
    public var price: Double = 0
    public var requestedLoan: Double = 0
    public var annualRate: Double = 0
    public var years: Int = 20
    public var bankAcceptedCost: Double?
    public var bankValuation: Double?
    public var sanctionedLoan: Double?
    public var stampValue: Double?
    public var stampDuty: Double?
    public var registrationFee: Double?
    public var gst: Double?
    public var otherFees: Double?
    public var mortgageCharges: Double?
    public var renovationBudget: Double?
    public var renovationLoan: Double?
    public var renovationRate: Double?
    public var renovationYears: Int?
    public var alreadyPaid: Double?
    public var tokenRequested: Double?
    public var sellerResident: Bool?
    public var registeredAgreement: Bool = false
    public var isPromoterSale: Bool?
    public var bankCash: Double = 0
    public var emergencyReserve: Double?
    public var operatingReserve: Double?
    public var cardDues: Double = 0
    public var taxReserve: Double?
    public var otherCommitted: Double?
    public var confirmedAdditionalCash: Double = 0
    public var confirmedNetRedemptions: Double = 0
    public var monthlyNetIncome: Double = 0
    public var monthlySpending: Double?
    public var otherMonthlyEMIs: Double?
    public var monthlySIPs: Double?
    public var expectedMonthlySurplus: Double?
    public var closingDate: String = ""
    public var offsetBalance: Double = 0
    public var offsetRate: Double = 0
    public var alternativeAfterTaxYield: Double = 0
    public var annualOffsetFees: Double = 0
    public var inputNotes: String = ""
    public init() {}
}

public enum TaxClass: String, Codable, CaseIterable, Sendable {
    case equityOriented = "Equity / equity-oriented fund"
    case slabRate = "Slab-rate instrument"
    case unverified = "Classification pending"
}

public struct TaxLot: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var instrument: String
    public var folio: String
    public var acquiredOn: String
    public var units: Double
    public var unitCost: Double
    public var taxClass: TaxClass
    public var exitLoadPercent: Double
    public var exitLoadDays: Int
    public var sttPercent: Double? = nil
    public init(id: String = UUID().uuidString, instrument: String, folio: String = "", acquiredOn: String, units: Double, unitCost: Double, taxClass: TaxClass = .equityOriented, exitLoadPercent: Double = 0, exitLoadDays: Int = 0, sttPercent: Double? = nil) {
        self.id=id; self.instrument=instrument; self.folio=folio; self.acquiredOn=acquiredOn; self.units=units; self.unitCost=unitCost; self.taxClass=taxClass; self.exitLoadPercent=exitLoadPercent; self.exitLoadDays=exitLoadDays; self.sttPercent=sttPercent
    }
}

public struct HoldingSnapshot: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var value: Double
    public var invested: Double?
    public var asOf: String
    public var status: EvidenceStatus
    public var source: String
    public var note: String
    /// Nil until the owner sorts it; never guessed from the name. Absent in plans saved before it existed.
    public var access: HoldingAccess?
    /// The day a locked holding unlocks or matures, YYYY-MM-DD.
    public var availableOn: String?
    /// The owner's intention for the money, in his words.
    public var plannedUse: String?
    public init(id: String, name: String, value: Double, invested: Double? = nil, asOf: String, status: EvidenceStatus, source: String, note: String = "",
                access: HoldingAccess? = nil, availableOn: String? = nil, plannedUse: String? = nil) {
        self.id=id; self.name=name; self.value=value; self.invested=invested; self.asOf=asOf; self.status=status; self.source=source; self.note=note
        self.access=access; self.availableOn=availableOn; self.plannedUse=plannedUse
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, value, invested, asOf, status, source, note, access, availableOn, plannedUse
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        value = try c.decode(Double.self, forKey: .value)
        invested = try c.decodeIfPresent(Double.self, forKey: .invested)
        asOf = try c.decode(String.self, forKey: .asOf)
        status = try c.decode(EvidenceStatus.self, forKey: .status)
        source = try c.decode(String.self, forKey: .source)
        note = try c.decode(String.self, forKey: .note)
        // A word this build does not know reads as not sorted rather than failing the whole plan.
        access = try c.decodeIfPresent(String.self, forKey: .access).flatMap(HoldingAccess.init(rawValue:))
        availableOn = try c.decodeIfPresent(String.self, forKey: .availableOn)
        plannedUse = try c.decodeIfPresent(String.self, forKey: .plannedUse)
    }
}

public enum PurchaseStage: String, Codable, CaseIterable, Sendable {
    case meeting
    case diligence = "Title & inspection"
    case agreement = "Sale agreement"
    case sanction = "Loan sanction"
    case funds = "Funds & payments"
    case registration = "Registration"
    case handover = "Possession & repairs"
    case aftercare = "After purchase"
}

public struct JourneyTask: Identifiable, Codable, Sendable {
    public var id: String
    public var stage: PurchaseStage
    public var title: String
    public var detail: String
    public var required: Bool
    public var complete: Bool
    public var dueDate: String
    public var notes: String
    /// True once later facts make the check obsolete. It stays on record with its notes but leaves
    /// the progress counts and the open list. Absent in plans saved before it existed.
    public var retired: Bool?
    /// The Apple Reminder that tracks this to-do: its external identifier
    /// (EKCalendarItem.calendarItemExternalIdentifier), or a local calendarItemIdentifier. While
    /// Hub can read that reminder, its due date, completion and notes win over the fields above,
    /// which stay as the fallback. Absent in plans saved before it existed.
    public var reminderID: String?
    /// A web page the to-do is done on, such as an office's case-status search. Absent in plans
    /// saved before it existed, and never written for a to-do without one.
    public var link: TaskLink?
    /// An office's status page Hub reads itself, with the last answer. Absent in plans saved before
    /// it existed, and never written for a to-do without one.
    public var liveCheck: TaskLiveCheck?
    /// Ticked in Hub while its reminder repeated, so only Hub has the tick: it stands until the reminder is
    /// ticked too or the person unticks it here. Absent in plans saved before it existed.
    public var tickedInHub: Bool?
    public init(id: String, stage: PurchaseStage, title: String, detail: String, required: Bool = true, complete: Bool = false, dueDate: String = "", notes: String = "", retired: Bool? = nil, reminderID: String? = nil, link: TaskLink? = nil, liveCheck: TaskLiveCheck? = nil) {
        self.id=id; self.stage=stage; self.title=title; self.detail=detail; self.required=required; self.complete=complete; self.dueDate=dueDate; self.notes=notes; self.retired=retired; self.reminderID=reminderID; self.link=link; self.liveCheck=liveCheck
    }
    public var isRetired: Bool { retired == true }
    /// Still ahead of the owner: not ticked and not retired.
    public var isOpen: Bool { !complete && !isRetired }
}

/// A to-do's web page. `note` is what the owner pastes into the page (a case or registration
/// number), kept beside the link because such sites rarely take it in the URL. Plan validation
/// accepts https only; `webURL` repeats the check so a view never opens anything else.
public struct TaskLink: Codable, Sendable, Equatable {
    public var title: String
    public var url: String
    public var note: String?
    public init(title: String, url: String, note: String? = nil) {
        self.title = title; self.url = url; self.note = note
    }

    /// The page to open, or nil unless the link is an https URL with a host.
    public var webURL: URL? {
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        return parts.url
    }

    /// The note with surrounding blanks trimmed, or nil when there is nothing to copy.
    public var copyableNote: String? {
        guard let text = note?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

public enum SnagStatus: String, Codable, CaseIterable, Sendable {
    case open = "Open"
    case agreed = "Builder agreed"
    case repaired = "Repair claimed"
    case accepted = "Reinspected & accepted"
}

public struct SnagItem: Identifiable, Codable, Sendable {
    public var id: String = UUID().uuidString
    public var room: String = ""
    public var issue: String = ""
    public var agreedFix: String = ""
    public var responsible: String = ""
    public var dueDate: String = ""
    public var status: SnagStatus = .open
    public var notes: String = ""
    public var photoNames: [String] = []
    public init() {}
}

public struct FurnitureItem: Identifiable, Codable, Sendable {
    public var id: String
    public var name: String
    public var disposition: String
    public var condition: String
    public var agreedValue: Double?
    public var confirmed: Bool
    /// Free text, like a task's or snag's notes. Absent in plans saved before it existed.
    public var notes: String?
    public init(id: String, name: String, disposition: String = "To confirm", condition: String = "Inspect", agreedValue: Double? = nil, confirmed: Bool = false, notes: String? = nil) {
        self.id=id; self.name=name; self.disposition=disposition; self.condition=condition; self.agreedValue=agreedValue; self.confirmed=confirmed; self.notes=notes
    }
}

public struct PaymentMilestone: Identifiable, Codable, Sendable {
    public var id: String = UUID().uuidString
    public var title: String = ""
    public var date: String = ""
    public var grossAmount: Double = 0
    public var tdsWithheld: Double = 0
    public var paid: Bool = false
    public var receipt: String = ""
    public var note: String = ""
    public init() {}
}

/// A dated claim or draft for the meeting. Its status describes the source, not approval.
public struct MeetingReference: Identifiable, Codable, Sendable {
    public var id: String
    public var title: String
    public var summary: String
    public var asOf: String
    public var status: EvidenceStatus
    public var source: String
    public var url: String?

    public init(id: String, title: String, summary: String, asOf: String, status: EvidenceStatus, source: String, url: String? = nil) {
        self.id = id; self.title = title; self.summary = summary; self.asOf = asOf
        self.status = status; self.source = source; self.url = url
    }
}

public struct MeetingPreparation: Codable, Sendable {
    public var referenceBrief: [MeetingReference] = []
    public var lenderRouteNotes: [MeetingReference] = []
    public var liquidityTokenGuidance: [MeetingReference] = []
    public var agreementAnnexureDraft: [MeetingReference] = []
    public var outcome: String = ""
    public var nextAction: String = ""
    /// Used only when this module is first added to an older saved plan.
    public var recommendedSnags: [SnagItem] = []
    public init() {}
}

public struct PlanData: Codable, Sendable {
    public var schemaVersion: Int = PlanData.currentSchemaVersion
    public var title: String = ""
    public var asOf: String = ""
    public var propertyName: String = "Your home"
    public var propertyAddress: String = ""
    public var mapURL: String = "https://maps.apple.com/"
    public var meetingDate: String = ""
    public var advertisedPlotSqFt: Double = 0
    public var approvedPlotSqM: Double = 0
    public var inputs: PurchaseInputs = .init()
    public var banks: [BankOffer] = []
    public var evidence: [EvidenceItem] = []
    public var holdings: [HoldingSnapshot] = []
    public var lots: [TaxLot] = []
    public var tasks: [JourneyTask] = []
    public var snags: [SnagItem] = []
    public var furniture: [FurnitureItem] = []
    public var payments: [PaymentMilestone] = []
    public var decisionWorkspace: DecisionWorkspace? = nil
    public var financeWorkspace: FinanceWorkspace? = nil
    /// The shared sheet: what is waiting to be sent to it and what it suggested. Its address and key are in
    /// the Keychain, never here. Nil when no ledger is connected.
    public var ledger: LedgerState? = nil
    public var healthWorkspace: HealthWorkspace? = nil
    public var propertyReview: PropertyReviewData? = nil
    /// Where the purchase stands now. Optional so every plan saved before it existed still decodes
    /// and re-encodes without the key.
    public var homeStatus: HomeStatus? = nil
    public var hubConnections: HubConnections? = nil
    public var meetingPreparation: MeetingPreparation? = nil
    /// Things to buy in the possession month; optional so older plans decode and re-encode without it.
    public var moveIn: MoveInPlan? = nil
    /// Covers, quotes and an advisor call; absent until the person or an update group records one.
    public var insurance: InsurancePlan? = nil
    /// Facts patches shipped in the bundled seed; the phone's own plan never needs to carry them.
    public var pendingPatches: [PlanPatchGroup]? = nil
    /// Which patch groups this phone has already decided, applied or skipped.
    public var appliedPatches: [AppliedPatch]? = nil
    public var meetingNotes: String = ""
    public var negotiationTarget: Double?
    public var maximumOffer: Double?
    public var selectedBankID: String = ""
    public var generalNotes: String = ""
    public init() {}

    /// What a person with no plan starts from: nothing but the day it was made.
    public static func blank(today: String) -> PlanData {
        var plan = PlanData()
        plan.asOf = today
        plan.hubConnections = .forNewPlan
        return plan
    }
}
