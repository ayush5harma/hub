import Foundation

/// Where the purchase stands now, as dated records the private plan supplies. The app embeds no
/// property facts: the example plan carries a fictional copy and a personal seed the owner's.
/// Dates are YYYY-MM-DD strings like the rest of the plan, so an unknown date is nil, never a
/// placeholder; amounts are rupees and rates are percent per year, like PurchaseInputs.
public struct HomeStatus: Codable, Equatable, Sendable {
    public var asOf: String
    public var headline: String
    public var phases: [HomePhase]
    public var ownership: [HomeFact]
    public var documents: [HomeDocument]
    public var loan: HomeLoanStatus?
    public var construction: HomeConstruction?
    public var questions: [HomeQuestion]
    public init(asOf: String, headline: String = "", phases: [HomePhase] = [], ownership: [HomeFact] = [],
                documents: [HomeDocument] = [], loan: HomeLoanStatus? = nil,
                construction: HomeConstruction? = nil, questions: [HomeQuestion] = []) {
        self.asOf = asOf; self.headline = headline; self.phases = phases; self.ownership = ownership
        self.documents = documents; self.loan = loan; self.construction = construction; self.questions = questions
    }
}

public enum HomePhaseStatus: String, Codable, CaseIterable, Sendable {
    case done = "Done"
    case current = "In progress"
    case upcoming = "Upcoming"
}

public struct HomePhase: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var status: HomePhaseStatus
    /// The day a done phase finished, or the target of one still ahead; nil when none is known.
    public var date: String?
    public var summary: String
    public init(id: String, title: String, status: HomePhaseStatus, date: String? = nil, summary: String = "") {
        self.id = id; self.title = title; self.status = status; self.date = date; self.summary = summary
    }
}

/// One stated fact with the paper or person it comes from.
public struct HomeFact: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var value: String
    public var source: String
    public var status: EvidenceStatus
    public init(id: String, label: String, value: String, source: String, status: EvidenceStatus) {
        self.id = id; self.label = label; self.value = value; self.source = source; self.status = status
    }
}

public enum HomeDocumentKind: String, Codable, CaseIterable, Sendable {
    case deed, mortgage, loan, agreement, report, receipt, other
}

public struct HomeDocument: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var kind: HomeDocumentKind
    public var reference: String?
    public var date: String?
    /// Where the owner finds it: a file name, or the name of a Photos album.
    public var location: String
    public var status: EvidenceStatus
    public var note: String?
    /// The file name of a copy kept with the app and opened in-app: a masked PDF in the owner's
    /// personal build, or a video. A plain name such as "Sanction letter.pdf", never a path; nil when none.
    public var bundledFile: String?
    public init(id: String, title: String, kind: HomeDocumentKind = .other, reference: String? = nil,
                date: String? = nil, location: String, status: EvidenceStatus, note: String? = nil,
                bundledFile: String? = nil) {
        self.id = id; self.title = title; self.kind = kind; self.reference = reference; self.date = date
        self.location = location; self.status = status; self.note = note; self.bundledFile = bundledFile
    }

    /// True for a name the app may look up: one path component ending in .pdf or a video extension
    /// the walkthrough already plays.
    public static func isValidBundledFile(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let lower = name.lowercased()
        return trimmed == name && !name.isEmpty && !name.contains("/") && !name.contains("\\")
            && !name.hasPrefix(".") && name.count <= 120
            && (["pdf"] + HouseWalkthrough.videoExtensions).contains { lower.hasSuffix("." + $0) }
    }
}

public enum HomeDrawStatus: String, Codable, CaseIterable, Sendable {
    case drawn, planned
    /// The schedule says it was due, and no record shows whether the bank released it.
    case unconfirmed

    /// What the draws page and the sheet call it.
    public var title: String {
        switch self {
        case .drawn: "Drawn"
        case .planned: "Planned"
        case .unconfirmed: "Not confirmed"
        }
    }
}

public struct HomeDraw: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var plannedDate: String
    public var amount: Double
    public var status: HomeDrawStatus
    public var drawnOn: String?
    public var note: String?
    public init(id: String, plannedDate: String, amount: Double, status: HomeDrawStatus = .planned,
                drawnOn: String? = nil, note: String? = nil) {
        self.id = id; self.plannedDate = plannedDate; self.amount = amount; self.status = status
        self.drawnOn = drawnOn; self.note = note
    }
}

/// A floating-rate loan's new rate from a day on (a repo change passed on by the lender). The EMI
/// stays as sanctioned; the tenor flexes.
public struct HomeLoanRateChange: Codable, Equatable, Sendable, Identifiable {
    /// "<effectiveFrom>-rate" when the app records it, so one day holds one change.
    public var id: String
    /// YYYY-MM-DD, the first day the new rate applies.
    public var effectiveFrom: String
    /// Percent per year.
    public var annualRate: Double
    public var note: String?
    public init(id: String, effectiveFrom: String, annualRate: Double, note: String? = nil) {
        self.id = id; self.effectiveFrom = effectiveFrom; self.annualRate = annualRate; self.note = note
    }
}

/// How a floating loan's rate follows the policy repo rate, so the hub can look it up: the rate is the repo rate
/// plus `spreadOverRepo`, and `benchmark` is the lender's own name for the rate whose revision date says when a repo
/// change was passed on. `sources` are the pages that publish both.
public struct HomeLoanRateLink: Codable, Equatable, Sendable {
    public var benchmark: String
    /// Percentage points over the repo rate.
    public var spreadOverRepo: Double
    public var sources: [String]
    public init(benchmark: String, spreadOverRepo: Double, sources: [String]) {
        self.benchmark = benchmark; self.spreadOverRepo = spreadOverRepo; self.sources = sources
    }

    public static let benchmarkLimit = 60, sourceLimit = 4, sourceLength = 300
    public static let spreadRange: ClosedRange<Double> = -5...15

    /// An https address with a host, short enough for the hub's job input.
    public static func isUsableSource(_ text: String) -> Bool {
        guard text.count <= sourceLength, !text.contains(where: \.isWhitespace), let url = URL(string: text),
              url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else { return false }
        return true
    }
}

public struct HomeLoanStatus: Codable, Equatable, Sendable {
    public var lender: String
    public var scheme: String
    public var sanctionedOn: String
    public var sanctionedAmount: Double
    /// The sanction's rate, percent per year, in force from `sanctionedOn` until the first entry in
    /// `rateChanges`. A later rate is a change, never an edit of this, so the sanction stays on record.
    public var annualRate: Double
    /// How the rate is set and when it can change, in the lender's own terms.
    public var rateBasis: String
    public var tenureMonths: Int
    /// True when the term was not typed but worked out from the EMI and the rate (HomeLoanEntry);
    /// nil otherwise, and in every plan saved before the app could do that.
    public var tenureWorkedOut: Bool?
    public var moratoriumMonths: Int
    public var emi: Double
    public var firstEMIDate: String
    public var apr: Double?
    public var sanctionValidUntil: String?
    public var prepaymentNote: String?
    public var draws: [HomeDraw]
    public var drawRequirements: [String]
    /// What the bank's loan account statement shows; absent in plans saved before it existed.
    public var account: HomeLoanAccount?
    /// Rates the lender moved to after the sanction, in effectiveFrom order; nil in plans saved
    /// before they existed, and in a plan that never recorded one.
    public var rateChanges: [HomeLoanRateChange]?
    /// YYYY-MM-DD the owner last checked the rate against the lender, change or not.
    public var rateCheckedOn: String?
    /// nil in a plan that does not say how the rate follows the repo rate; the rate is then checked by hand.
    public var rateLink: HomeLoanRateLink?
    public init(lender: String, scheme: String, sanctionedOn: String, sanctionedAmount: Double, annualRate: Double,
                rateBasis: String, tenureMonths: Int, moratoriumMonths: Int, emi: Double, firstEMIDate: String,
                apr: Double? = nil, sanctionValidUntil: String? = nil, prepaymentNote: String? = nil,
                draws: [HomeDraw] = [], drawRequirements: [String] = [], account: HomeLoanAccount? = nil,
                rateChanges: [HomeLoanRateChange]? = nil, rateCheckedOn: String? = nil, rateLink: HomeLoanRateLink? = nil) {
        self.lender = lender; self.scheme = scheme; self.sanctionedOn = sanctionedOn
        self.sanctionedAmount = sanctionedAmount; self.annualRate = annualRate; self.rateBasis = rateBasis
        self.tenureMonths = tenureMonths; self.moratoriumMonths = moratoriumMonths; self.emi = emi
        self.firstEMIDate = firstEMIDate; self.apr = apr; self.sanctionValidUntil = sanctionValidUntil
        self.prepaymentNote = prepaymentNote; self.draws = draws; self.drawRequirements = drawRequirements
        self.account = account; self.rateChanges = rateChanges; self.rateCheckedOn = rateCheckedOn; self.rateLink = rateLink
    }

    /// The recorded changes, earliest first. Equal days keep their saved order, though validation
    /// refuses two changes on one day.
    public var sortedRateChanges: [HomeLoanRateChange] {
        (rateChanges ?? []).enumerated()
            .sorted { ($0.element.effectiveFrom, $0.offset) < ($1.element.effectiveFrom, $1.offset) }
            .map(\.element)
    }

    /// The rate in force on `day` (YYYY-MM-DD): the last change from that day or earlier, else the
    /// sanction's. ISO days compare as text, so no calendar is needed.
    public func rate(on day: String) -> Double {
        sortedRateChanges.last { $0.effectiveFrom <= day }?.annualRate ?? annualRate
    }

    /// The change behind the rate in force on `day`; nil while the sanction's rate holds.
    public func rateChange(on day: String) -> HomeLoanRateChange? {
        sortedRateChanges.last { $0.effectiveFrom <= day }
    }

    /// True once the rate has gone unchecked more than `afterDays` days before `asOf`. Only a plan
    /// that has recorded a check or a change is ever due: one that never opted in (an empty change
    /// list included) is not nagged. A check dated after `asOf` is due too: it cannot have happened
    /// yet, and left alone it would silence the nudge until that day; No change stamps today over it.
    /// This lives here rather than in validation because a saved plan that fails validation is set
    /// aside on load, which is far worse than a nudge. An unreadable day is never due.
    public func rateCheckIsDue(asOf: String, afterDays: Int = 31) -> Bool {
        guard rateCheckedOn != nil || !(rateChanges ?? []).isEmpty, let today = HealthEngine.date(asOf) else { return false }
        guard let checked = rateCheckedOn else { return true }
        guard let day = HealthEngine.date(checked),
              let days = HealthEngine.calendar.dateComponents([.day], from: day, to: today).day else { return false }
        return days < 0 || days > afterDays
    }
}

/// The loan account as the bank's statement shows it. While building, the bank applies "part period
/// interest" on the last day of each month and adds it to the balance, so the outstanding amount is
/// what it released plus interest not yet paid, less anything prepaid. `asOf` and `outstanding` come
/// from a statement and change only with the next one; the interest entries are the owner's record of
/// each month. The optional fields arrived with statement uploads and are absent in older plans.
public struct HomeLoanAccount: Codable, Equatable, Sendable {
    /// The statement's date.
    public var asOf: String
    public var outstanding: Double
    /// Which statement or message the balance comes from.
    public var source: String?
    public var interest: [HomeLoanInterestEntry]
    /// Money paid into the account, as the statements show it.
    public var payments: [HomeLoanPayment]?
    /// Of the account the statements are for, so another account's cannot be saved over this one.
    public var accountLast4: String?
    /// The last day the latest statement covers.
    public var statementTo: String?
    /// Charges in `outstanding` that nothing has paid yet.
    public var charges: Double?
    public init(asOf: String, outstanding: Double, source: String? = nil, interest: [HomeLoanInterestEntry] = [],
                payments: [HomeLoanPayment]? = nil, accountLast4: String? = nil, statementTo: String? = nil, charges: Double? = nil) {
        self.asOf = asOf; self.outstanding = outstanding; self.source = source; self.interest = interest
        self.payments = payments; self.accountLast4 = accountLast4; self.statementTo = statementTo; self.charges = charges
    }
}

/// One credit on the loan account. What it paid (interest, then the loan) is worked out by
/// `HomeLoanPaymentAllocation`, not stored, so it cannot disagree with the interest rows.
public struct HomeLoanPayment: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var paidOn: String
    /// The whole credit, as the statement prints it, so a later upload recognises it.
    public var amount: Double
    public var note: String?
    /// The part of `amount` that paid charges rather than interest or the loan.
    public var charges: Double?
    public init(id: String, paidOn: String, amount: Double, note: String? = nil, charges: Double? = nil) {
        self.id = id; self.paidOn = paidOn; self.amount = amount; self.note = note; self.charges = charges
    }
}

/// One month's interest as the bank applied it, and whether the owner has paid it.
public struct HomeLoanInterestEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    /// The day the bank applied it (the last day of the month on the statement).
    public var appliedOn: String
    public var amount: Double
    /// nil until paid.
    public var paidOn: String?
    public var note: String?
    public init(id: String, appliedOn: String, amount: Double, paidOn: String? = nil, note: String? = nil) {
        self.id = id; self.appliedOn = appliedOn; self.amount = amount; self.paidOn = paidOn; self.note = note
    }
    public var isPaid: Bool { paidOn != nil }
}

public enum ConstructionStageStatus: String, Codable, CaseIterable, Sendable {
    case notStarted, inProgress, complete
}

public struct ConstructionStage: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var amount: Double
    /// What the agreement says must be true before this payment falls due.
    public var condition: String
    public var status: ConstructionStageStatus
    public var note: String?
    public init(id: String, title: String, amount: Double, condition: String,
                status: ConstructionStageStatus = .notStarted, note: String? = nil) {
        self.id = id; self.title = title; self.amount = amount; self.condition = condition
        self.status = status; self.note = note
    }
}

public struct HomeConstruction: Codable, Equatable, Sendable {
    public var builder: String
    public var agreementDate: String
    public var contractAmount: Double
    public var durationNote: String
    public var targetDate: String?
    public var signedByAllParties: Bool
    public var stages: [ConstructionStage]
    /// Ids of PlanData.payments that are construction payments; the engine sums those.
    public var paymentIDs: [String]
    public var lastProgress: String?
    public var lastProgressDate: String?
    public init(builder: String, agreementDate: String, contractAmount: Double, durationNote: String = "",
                targetDate: String? = nil, signedByAllParties: Bool = false, stages: [ConstructionStage] = [],
                paymentIDs: [String] = [], lastProgress: String? = nil, lastProgressDate: String? = nil) {
        self.builder = builder; self.agreementDate = agreementDate; self.contractAmount = contractAmount
        self.durationNote = durationNote; self.targetDate = targetDate; self.signedByAllParties = signedByAllParties
        self.stages = stages; self.paymentIDs = paymentIDs; self.lastProgress = lastProgress
        self.lastProgressDate = lastProgressDate
    }
}

/// Something to settle with a person or a paper. Resolving it is the owner's tick, not a fact.
public struct HomeQuestion: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var dueDate: String?
    public var resolved: Bool
    /// The loan draw the question asks about, so the two are one to-do. Absent in most plans.
    public var drawID: String?
    public init(id: String, title: String, detail: String = "", dueDate: String? = nil, resolved: Bool = false,
                drawID: String? = nil) {
        self.id = id; self.title = title; self.detail = detail; self.dueDate = dueDate; self.resolved = resolved
        self.drawID = drawID
    }
}
