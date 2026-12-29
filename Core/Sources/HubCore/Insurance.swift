import Foundation

// Insurance as the person records it: what they hold or mean to buy, the quotes they are comparing,
// and a call with an advisor. Every figure is typed by them or set by an update group; one that is
// missing stays "not known" and is never estimated. No policy number and no nominee details are kept.

public enum CoverKind: String, Codable, CaseIterable, Sendable {
    case health, term, accident, other

    public var title: String {
        switch self {
        case .health: "Health"
        case .term: "Term life"
        case .accident: "Accident"
        case .other: "Other"
        }
    }

    /// "health cover", for a sentence.
    public var phrase: String {
        switch self {
        case .health: "health cover"
        case .term: "term cover"
        case .accident: "accident cover"
        case .other: "insurance cover"
        }
    }

    /// Term cover sits beside the home loan; everything else is listed under Health.
    public var isTerm: Bool { self == .term }
}

public enum CoverStatus: String, Codable, CaseIterable, Sendable {
    case toBuy, applied, active

    public var title: String {
        switch self {
        case .toBuy: "To buy"
        case .applied: "Applied"
        case .active: "Active"
        }
    }
}

/// Whether a cover is assigned to a lender, so a claim pays the lender first.
public enum AssignmentStatus: String, Codable, CaseIterable, Sendable {
    case none, planned, done
}

/// A yes or no that a policy paper may not say.
public enum PolicyAnswer: String, Codable, CaseIterable, Sendable {
    case yes, no, unknown

    public var title: String {
        switch self {
        case .yes: "Yes"
        case .no: "No"
        case .unknown: "Not known"
        }
    }
}

public struct InsuranceCover: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var kind: CoverKind
    /// Whose it is, in the person's words.
    public var holder: String
    public var status: CoverStatus
    public var insurer: String
    public var planName: String
    public var coverAmount: Double?
    public var yearlyPremium: Double?
    /// YYYY-MM-DD: the day to buy it by while `toBuy`, the renewal day once `active`; "" when not known.
    public var dueDate: String
    public var policyNote: String
    /// The lender it is assigned to, or is to be; "" when none is named.
    public var assignedTo: String
    public var assignmentStatus: AssignmentStatus

    public init(id: String, kind: CoverKind = .health, holder: String = "", status: CoverStatus = .toBuy, insurer: String = "",
                planName: String = "", coverAmount: Double? = nil, yearlyPremium: Double? = nil, dueDate: String = "",
                policyNote: String = "", assignedTo: String = "", assignmentStatus: AssignmentStatus = .none) {
        self.id = id; self.kind = kind; self.holder = holder; self.status = status; self.insurer = insurer
        self.planName = planName; self.coverAmount = coverAmount; self.yearlyPremium = yearlyPremium
        self.dueDate = dueDate; self.policyNote = policyNote; self.assignedTo = assignedTo
        self.assignmentStatus = assignmentStatus
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, holder, status, insurer, planName, coverAmount, yearlyPremium, dueDate, policyNote
        case assignedTo, assignmentStatus
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.value(.kind, or: .other)
        holder = try c.value(.holder, or: "")
        status = try c.value(.status, or: .toBuy)
        insurer = try c.value(.insurer, or: "")
        planName = try c.value(.planName, or: "")
        coverAmount = try c.decodeIfPresent(Double.self, forKey: .coverAmount)
        yearlyPremium = try c.decodeIfPresent(Double.self, forKey: .yearlyPremium)
        dueDate = try c.value(.dueDate, or: "")
        policyNote = try c.value(.policyNote, or: "")
        assignedTo = try c.value(.assignedTo, or: "")
        assignmentStatus = try c.value(.assignmentStatus, or: .none)
    }

    /// "Insurer · Plan", or whichever of the two is written; nil with neither.
    public var productName: String? { InsuranceText.joined(insurer, planName) }
}

/// One offer being compared for a cover. The health facts and the term facts are all optional, and a
/// quote holds only those that apply to its cover's kind.
public struct InsuranceQuote: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    /// The `id` of the cover this quote is for.
    public var coverID: String
    public var insurer: String
    public var planName: String
    public var coverAmount: Double?
    public var yearlyPremium: Double?
    // Health.
    public var roomRentLimit: String
    public var copayPercent: Double?
    public var existingIllnessWaitMonths: Int?
    public var restoration: PolicyAnswer
    public var noClaimBonus: String
    public var hospitalsNearby: String
    // Health and term.
    public var claimRatioPercent: Double?
    /// The year the claim settlement ratio is for, as its source writes it ("2025-26").
    public var claimRatioYear: String
    // Term.
    public var coverUntilAge: Int?
    public var disabilityWaiver: PolicyAnswer
    public var criticalIllnessRider: PolicyAnswer
    /// Where the figures came from.
    public var source: String
    public var asOf: String
    public var note: String
    public var chosen: Bool

    public init(id: String, coverID: String = "", insurer: String = "", planName: String = "", coverAmount: Double? = nil,
                yearlyPremium: Double? = nil, roomRentLimit: String = "", copayPercent: Double? = nil,
                existingIllnessWaitMonths: Int? = nil, restoration: PolicyAnswer = .unknown, noClaimBonus: String = "",
                hospitalsNearby: String = "", claimRatioPercent: Double? = nil, claimRatioYear: String = "",
                coverUntilAge: Int? = nil, disabilityWaiver: PolicyAnswer = .unknown,
                criticalIllnessRider: PolicyAnswer = .unknown, source: String = "", asOf: String = "", note: String = "",
                chosen: Bool = false) {
        self.id = id; self.coverID = coverID; self.insurer = insurer; self.planName = planName
        self.coverAmount = coverAmount; self.yearlyPremium = yearlyPremium; self.roomRentLimit = roomRentLimit
        self.copayPercent = copayPercent; self.existingIllnessWaitMonths = existingIllnessWaitMonths
        self.restoration = restoration; self.noClaimBonus = noClaimBonus; self.hospitalsNearby = hospitalsNearby
        self.claimRatioPercent = claimRatioPercent; self.claimRatioYear = claimRatioYear
        self.coverUntilAge = coverUntilAge; self.disabilityWaiver = disabilityWaiver
        self.criticalIllnessRider = criticalIllnessRider; self.source = source; self.asOf = asOf; self.note = note
        self.chosen = chosen
    }

    private enum CodingKeys: String, CodingKey {
        case id, coverID, insurer, planName, coverAmount, yearlyPremium, roomRentLimit, copayPercent
        case existingIllnessWaitMonths, restoration, noClaimBonus, hospitalsNearby, claimRatioPercent, claimRatioYear
        case coverUntilAge, disabilityWaiver, criticalIllnessRider, source, asOf, note, chosen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        coverID = try c.value(.coverID, or: "")
        insurer = try c.value(.insurer, or: "")
        planName = try c.value(.planName, or: "")
        coverAmount = try c.decodeIfPresent(Double.self, forKey: .coverAmount)
        yearlyPremium = try c.decodeIfPresent(Double.self, forKey: .yearlyPremium)
        roomRentLimit = try c.value(.roomRentLimit, or: "")
        copayPercent = try c.decodeIfPresent(Double.self, forKey: .copayPercent)
        existingIllnessWaitMonths = try c.decodeIfPresent(Int.self, forKey: .existingIllnessWaitMonths)
        restoration = try c.value(.restoration, or: .unknown)
        noClaimBonus = try c.value(.noClaimBonus, or: "")
        hospitalsNearby = try c.value(.hospitalsNearby, or: "")
        claimRatioPercent = try c.decodeIfPresent(Double.self, forKey: .claimRatioPercent)
        claimRatioYear = try c.value(.claimRatioYear, or: "")
        coverUntilAge = try c.decodeIfPresent(Int.self, forKey: .coverUntilAge)
        disabilityWaiver = try c.value(.disabilityWaiver, or: .unknown)
        criticalIllnessRider = try c.value(.criticalIllnessRider, or: .unknown)
        source = try c.value(.source, or: "")
        asOf = try c.value(.asOf, or: "")
        note = try c.value(.note, or: "")
        chosen = try c.value(.chosen, or: false)
    }

    public var productName: String? { InsuranceText.joined(insurer, planName) }
}

/// A call about insurance that the person noted, so it shows as a to-do until it is done.
public struct AdvisorCall: Codable, Equatable, Sendable {
    public var who: String
    /// YYYY-MM-DD, or "" when no day is set.
    public var date: String
    /// HH:mm, or "".
    public var time: String
    public var note: String
    public var done: Bool

    public init(who: String = "", date: String = "", time: String = "", note: String = "", done: Bool = false) {
        self.who = who; self.date = date; self.time = time; self.note = note; self.done = done
    }

    private enum CodingKeys: String, CodingKey { case who, date, time, note, done }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        who = try c.value(.who, or: "")
        date = try c.value(.date, or: "")
        time = try c.value(.time, or: "")
        note = try c.value(.note, or: "")
        done = try c.value(.done, or: false)
    }
}

public struct InsurancePlan: Codable, Equatable, Sendable {
    public var covers: [InsuranceCover]
    public var quotes: [InsuranceQuote]
    public var advisorCall: AdvisorCall?

    public init(covers: [InsuranceCover] = [], quotes: [InsuranceQuote] = [], advisorCall: AdvisorCall? = nil) {
        self.covers = covers; self.quotes = quotes; self.advisorCall = advisorCall
    }

    private enum CodingKeys: String, CodingKey { case covers, quotes, advisorCall }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        covers = try c.value(.covers, or: [])
        quotes = try c.value(.quotes, or: [])
        advisorCall = try c.decodeIfPresent(AdvisorCall.self, forKey: .advisorCall)
    }

    public var isEmpty: Bool { covers.isEmpty && quotes.isEmpty && advisorCall == nil }

    public func cover(_ id: String) -> InsuranceCover? { covers.first { $0.id == id } }

    public func quotes(for coverID: String) -> [InsuranceQuote] { quotes.filter { $0.coverID == coverID } }

    /// Only a term cover can carry a lien, so one of another kind is saved without it.
    public mutating func save(_ saved: InsuranceCover) {
        var cover = saved
        if !cover.kind.isTerm {
            cover.assignmentStatus = .none
            cover.assignedTo = ""
        }
        if let at = covers.firstIndex(where: { $0.id == cover.id }) { covers[at] = cover } else { covers.append(cover) }
    }

    public mutating func save(_ quote: InsuranceQuote) {
        if let at = quotes.firstIndex(where: { $0.id == quote.id }) { quotes[at] = quote } else { quotes.append(quote) }
    }

    /// A cover takes its quotes with it: nothing else would show them.
    public mutating func removeCover(_ id: String) {
        covers.removeAll { $0.id == id }
        quotes.removeAll { $0.coverID == id }
    }

    public mutating func removeQuote(_ id: String) { quotes.removeAll { $0.id == id } }

    /// Marks one quote of its cover as the choice, or none when `chosen` is false.
    public mutating func choose(quote id: String, _ chosen: Bool = true) {
        guard let picked = quotes.first(where: { $0.id == id }) else { return }
        for at in quotes.indices where quotes[at].coverID == picked.coverID {
            quotes[at].chosen = chosen && quotes[at].id == id
        }
    }

    /// Drops quotes no cover holds, and where a cover has two choices clears them, since which was
    /// meant cannot be told. Says what it changed, as `PlanData.Reading.replaced` names it.
    mutating func repairQuotes() -> [String] {
        var changed: [String] = []
        let held = Set(covers.map(\.id))
        if quotes.contains(where: { !held.contains($0.coverID) }) {
            quotes.removeAll { !held.contains($0.coverID) }
            changed.append("insurance.quotes.coverID")
        }
        let chosen = quotes.filter(\.chosen).map(\.coverID)
        let twice = Set(chosen.filter { id in chosen.filter { $0 == id }.count > 1 })
        if !twice.isEmpty {
            for at in quotes.indices where twice.contains(quotes[at].coverID) { quotes[at].chosen = false }
            changed.append("insurance.quotes.chosen")
        }
        return changed
    }

    /// The cover takes what the quote says, and keeps its own where the quote says nothing.
    public mutating func fillCover(from quoteID: String) {
        guard let quote = quotes.first(where: { $0.id == quoteID }), var cover = cover(quote.coverID) else { return }
        if !quote.insurer.isEmpty { cover.insurer = quote.insurer }
        if !quote.planName.isEmpty { cover.planName = quote.planName }
        cover.coverAmount = quote.coverAmount ?? cover.coverAmount
        cover.yearlyPremium = quote.yearlyPremium ?? cover.yearlyPremium
        save(cover)
    }
}

enum InsuranceText {
    static func joined(_ first: String, _ second: String) -> String? {
        let parts = [first, second].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// How a term cover stands against the home loan. A cover is said to meet it only when it reaches the
/// largest amount the records could mean (29 Dec 2026). `words` and `basisText` are in InsuranceWords.
public enum LoanCoverCheck: Equatable, Sendable {
    /// Records that come to more than the sanctioned amount.
    public struct Excess: Equatable, Sendable {
        public let total: Double
        public let sanctioned: Double

        public init(total: Double, sanctioned: Double) {
            self.total = total; self.sanctioned = sanctioned
        }
    }

    public enum Basis: Equatable, Sendable {
        /// The balance on the loan account statement dated `asOf`. `releasedSince` is what is owed besides:
        /// draws released after it, and unpaid interest applied after it. `sameDay` (draws dated that day)
        /// and `unconfirmed` (dated before it, not confirmed) are
        /// set only when the chance that they are outside the balance is what stops a plain yes.
        case outstanding(asOf: String, releasedSince: Double = 0, sameDay: Double = 0, unconfirmed: Double = 0,
                         excess: Excess? = nil)
        /// The sanctioned amount, used while no statement is in.
        case sanctioned
        /// No statement, and the draw rows add up to more than the sanction.
        case drawRecords(Excess)
    }

    case covers(loan: Double, basis: Basis)
    /// Meets what is owed now, but the debt may pass the cover. `sanctioned` is nil when no sanctioned
    /// amount is recorded.
    case coversSoFar(loan: Double, sanctioned: Double?, basis: Basis)
    case short(by: Double, loan: Double, basis: Basis)
    /// The cover amount or the loan figure is missing.
    case unknown

    /// Every outcome, first match wins. In the terms used here:
    ///   S        sanctioned amount (may be unrecorded); R: all draw rows added up
    ///   B        the statement's balance, dated D
    ///   dues     interest unpaid and charges at D, both inside B
    ///   since    unpaid interest applied after D: outside B
    ///   owed     B + since + draws marked drawn or not confirmed and dated after D
    ///   could    owed + draws still planned
    ///   same     draws marked drawn or not confirmed and dated D (taken as inside B)
    ///   earlier  draws not confirmed and dated before D (taken as inside B)
    ///   extra    dues + since: what is owed that no draw row holds
    ///   disagree no statement: R > S; with one: R or could - extra is over S by more than 1 rupee
    ///   largest  never under could. Rows that explain the balance (R + extra >= could): could + same +
    ///            earlier, held to R + extra; when they disagree, (what the records come to + extra).
    ///            Rows that do not: could + same + earlier, held to S + extra unless they disagree
    ///   all out  draws marked drawn reach S and none is still planned
    ///
    /// What is inside B: interest applied on or before D, and the statement's unpaid charges, because the
    /// bank's balance is what it released plus those, less prepayments (HomeLoanPaymentAllocation). What
    /// is not: interest applied after D, which a balance dated D cannot hold, and saving such an entry
    /// leaves the balance as it was (HomeStatus.savingInterestEntry). No charge after D is recorded
    /// anywhere: a payment's `charges` is money paid towards them.
    ///
    ///   inputs                                              wording (an active cover)
    ///   no cover amount, no loan, or unusable figures       Loan check not known
    ///   no statement and no S                               Loan check not known
    ///   no statement, cover >= max(S, R)                    Covers the loan
    ///   no statement, cover <  max(S, R)                    Short by max(S, R) - cover
    ///   cover < owed                                        Short by owed - cover
    ///   owed <= cover, not all out and cover < S or no S    Covers the balance so far
    ///   all out or cover >= S, but cover < could            Covers the balance so far
    ///   could <= cover < largest                            Covers the balance so far
    ///   cover >= largest, and all out or cover >= S         Covers the loan
    ///
    /// Where the records disagree, every wording but "not known" ends " · records disagree". A cover
    /// that is not active reads "Would cover ..." for "Covers ...".
    public static func of(coverAmount: Double?, loan: HomeLoanStatus?) -> LoanCoverCheck {
        guard let coverAmount, coverAmount > 0, AmountLimit.holds(coverAmount), let loan else { return .unknown }
        let sanctioned = loan.sanctionedAmount > 0 && AmountLimit.holds(loan.sanctionedAmount) ? loan.sanctionedAmount : nil
        func total(_ matches: (HomeDraw) -> Bool) -> Double { loan.draws.filter(matches).reduce(0) { $0 + max($1.amount, 0) } }
        let rows = total { _ in true }
        guard AmountLimit.holds(rows) else { return .unknown }
        guard let account = loan.account else {
            guard let sanctioned else { return .unknown }
            let most = max(sanctioned, rows)
            let basis: Basis = rows > sanctioned ? .drawRecords(Excess(total: rows, sanctioned: sanctioned)) : .sanctioned
            return coverAmount >= most ? .covers(loan: most, basis: basis)
                : .short(by: most - coverAmount, loan: most, basis: basis)
        }
        // As LoanPlan.terms counts them: a draw not marked planned, released after the statement's day, is
        // owed although the statement does not show it; one dated that day is taken as inside the balance.
        func day(_ draw: HomeDraw) -> String { draw.drawnOn ?? draw.plannedDate }
        let released = total { $0.status != .planned && day($0) > account.asOf }
        let sameDay = total { $0.status != .planned && day($0) == account.asOf }
        let earlier = total { $0.status == .unconfirmed && day($0) < account.asOf }
        let paid = HomeLoanPaymentAllocation(payments: account.payments ?? [], interest: account.interest).covered
        func unpaidInterest(_ matches: (HomeLoanInterestEntry) -> Bool) -> Double {
            account.interest.filter(matches).reduce(0) { $0 + max($1.amount - (paid[$1.id] ?? 0), 0) }
        }
        // Inside the statement's balance, or applied after it and so owed on top (see above).
        let unpaid = unpaidInterest { $0.appliedOn <= account.asOf && ($0.paidOn.map { $0 > account.asOf } ?? true) }
        let since = unpaidInterest { $0.appliedOn > account.asOf && $0.paidOn == nil }
        let owed = account.outstanding + released + since
        let couldOwe = owed + total { $0.status == .planned }
        guard AmountLimit.holds(account.outstanding), account.outstanding >= 0, AmountLimit.holds(couldOwe) else { return .unknown }
        // The sanction is of principal, so a balance carrying unpaid interest or charges is not the records
        // disagreeing with it. As LoanPlan.terms takes them off.
        let dues = max(account.charges ?? 0, 0) + unpaid
        let principal = max(account.outstanding - dues, 0)
        let drawnAndDue = max(principal + couldOwe - account.outstanding - since, rows)
        let excess = sanctioned.flatMap { drawnAndDue > $0 + 1 ? Excess(total: drawnAndDue, sanctioned: $0) : nil }
        func basis(sameDay: Double = 0, unconfirmed: Double = 0) -> Basis {
            .outstanding(asOf: account.asOf, releasedSince: released + since, sameDay: sameDay, unconfirmed: unconfirmed,
                         excess: excess)
        }
        if coverAmount < owed { return .short(by: owed - coverAmount, loan: owed, basis: basis()) }
        // More may be drawn unless the draws marked drawn reach the sanction with none still planned; a
        // balance alone does not say. A cover of the whole sanction needs no such record.
        let allDrawn = sanctioned.map { total { $0.status == .drawn } >= $0 } == true
            && !loan.draws.contains { $0.status == .planned }
        let reachesSanction = sanctioned.map { coverAmount >= $0 } == true
        guard allDrawn || reachesSanction, coverAmount >= couldOwe else {
            return .coversSoFar(loan: owed, sanctioned: sanctioned, basis: basis())
        }
        // A draw the balance may or may not hold cannot put more out than the rows add up to, when the rows
        // explain the balance. Rows that add to less bound nothing: only the sanction does, while the records
        // keep within it. Records past the sanction are held to their own total.
        let extra = dues + since
        let unsure = couldOwe + sameDay + earlier
        let largest: Double
        if rows + extra + 1 < couldOwe {
            largest = max(couldOwe, min(unsure, (excess == nil ? sanctioned.map { $0 + extra } : nil) ?? unsure))
        } else if let excess {
            largest = max(couldOwe, excess.total + extra)
        } else {
            largest = max(couldOwe, min(unsure, rows + extra))
        }
        guard coverAmount >= largest else {
            return .coversSoFar(loan: owed, sanctioned: sanctioned,
                                basis: basis(sameDay: sameDay, unconfirmed: earlier))
        }
        return .covers(loan: owed, basis: basis())
    }
}

/// The comparison rules. They say what a quote holds and what it leaves out; they never rank quotes
/// overall, because the figures typed here are not enough to say which policy is better.
public enum InsuranceCompare {
    public static let maximumQuotes = 4
    /// A wait for an existing illness longer than this is pointed out in words.
    public static let longWaitMonths = 24
    public static let lakh = 100_000.0

    /// Rupees of yearly premium for each lakh of cover; nil when either is missing or the cover is nothing.
    public static func premiumPerLakh(coverAmount: Double?, yearlyPremium: Double?) -> Double? {
        guard let coverAmount, let yearlyPremium, AmountLimit.holds(coverAmount), AmountLimit.holds(yearlyPremium),
              coverAmount > 0, yearlyPremium >= 0 else { return nil }
        let result = yearlyPremium / (coverAmount / lakh)
        return AmountLimit.holds(result) ? result : nil
    }

    /// The quotes with the lowest yearly premium, only when at least two say theirs.
    public static func lowestPremium(_ quotes: [InsuranceQuote]) -> Set<String> {
        best(quotes, \.yearlyPremium, pick: { $0.min() })
    }

    /// The quotes with the largest cover, only when at least two say theirs and they differ.
    public static func largestCover(_ quotes: [InsuranceQuote]) -> Set<String> {
        best(quotes, \.coverAmount, pick: { $0.max() })
    }

    private static func best(_ quotes: [InsuranceQuote], _ value: KeyPath<InsuranceQuote, Double?>,
                             pick: ([Double]) -> Double?) -> Set<String> {
        let known = quotes.compactMap { quote in quote[keyPath: value].map { (id: quote.id, value: $0) } }
        // All alike is not a lowest or a largest.
        guard known.count >= 2, Set(known.map(\.value)).count > 1, let target = pick(known.map(\.value)) else { return [] }
        return Set(known.filter { $0.value == target }.map(\.id))
    }

    /// Room rent wordings that mean there is no limit. Anything else written there is shown as a
    /// limit to check, in the person's own words.
    private static let noRoomRentLimit: Set<String> = [
        "none", "nil", "no", "no limit", "no cap", "no sub-limit", "no sub limit", "no room rent limit",
        "no room rent cap", "no room rent capping", "no capping", "any room", "no limits", "unlimited",
        "no limit on room rent", "no cap on room rent",
    ]

    public static func limitsRoomRent(_ text: String) -> Bool {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        return !word.isEmpty && !noRoomRentLimit.contains(word)
    }

    /// What to read twice in a health quote. A term quote has none of these.
    public static func warnings(_ quote: InsuranceQuote, kind: CoverKind) -> [String] {
        guard kind == .health else { return [] }
        var result: [String] = []
        if limitsRoomRent(quote.roomRentLimit) {
            result.append("Check room rent: \(quote.roomRentLimit.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if let copay = quote.copayPercent, copay > 0 {
            result.append("Co-pay: you pay \(percent(copay)) of each claim")
        }
        if let months = quote.existingIllnessWaitMonths, months > longWaitMonths {
            result.append("Long wait: an existing illness is covered after \(months) months")
        }
        return result
    }

    public static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "Not known" }
        return value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_IN"))) + "%"
    }

    /// The facts a quote of this kind does not say, by their names on the page.
    public static func unknownFacts(_ quote: InsuranceQuote, kind: CoverKind) -> [String] {
        InsuranceFact.facts(for: kind).filter { $0.value(of: quote) == nil }.map(\.title)
    }
}

/// One row of the comparison.
public enum InsuranceFact: String, CaseIterable, Sendable, Identifiable {
    case coverAmount, yearlyPremium, premiumPerLakh
    case roomRentLimit, copay, existingIllnessWait, restoration, noClaimBonus, hospitalsNearby
    case claimRatio, coverUntilAge, disabilityWaiver, criticalIllnessRider

    public var id: String { rawValue }

    public static func facts(for kind: CoverKind) -> [InsuranceFact] {
        let money: [InsuranceFact] = [.coverAmount, .yearlyPremium, .premiumPerLakh]
        return switch kind {
        case .health: money + [.roomRentLimit, .copay, .existingIllnessWait, .restoration, .noClaimBonus, .hospitalsNearby,
                               .claimRatio]
        case .term: money + [.coverUntilAge, .claimRatio, .disabilityWaiver, .criticalIllnessRider]
        case .accident, .other: money
        }
    }

    public var title: String {
        switch self {
        case .coverAmount: "Cover"
        case .yearlyPremium: "Premium a year"
        case .premiumPerLakh: "Premium per lakh of cover"
        case .roomRentLimit: "Room rent limit"
        case .copay: "Co-pay"
        case .existingIllnessWait: "Wait for existing illness"
        case .restoration: "Restores cover after a claim"
        case .noClaimBonus: "No-claim bonus"
        case .hospitalsNearby: "Hospitals nearby"
        case .claimRatio: "Claims settled"
        case .coverUntilAge: "Covers you until age"
        case .disabilityWaiver: "Premium waived on disability"
        case .criticalIllnessRider: "Critical illness rider"
        }
    }

    /// What the quote says, or nil when it says nothing: the page then writes "Not known".
    public func value(of quote: InsuranceQuote) -> String? {
        func words(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func answer(_ value: PolicyAnswer) -> String? { value == .unknown ? nil : value.title }
        switch self {
        case .coverAmount: return quote.coverAmount.map(Rupees.text)
        case .yearlyPremium: return quote.yearlyPremium.map(Rupees.text)
        case .premiumPerLakh:
            return InsuranceCompare.premiumPerLakh(coverAmount: quote.coverAmount, yearlyPremium: quote.yearlyPremium)
                .map { Rupees.text($0.rounded()) }
        case .roomRentLimit: return words(quote.roomRentLimit)
        case .copay: return quote.copayPercent.map(InsuranceCompare.percent)
        case .existingIllnessWait:
            return quote.existingIllnessWaitMonths.map { $0 == 1 ? "1 month" : "\($0) months" }
        case .restoration: return answer(quote.restoration)
        case .noClaimBonus: return words(quote.noClaimBonus)
        case .hospitalsNearby: return words(quote.hospitalsNearby)
        case .claimRatio:
            return quote.claimRatioPercent.map { ratio in
                InsuranceCompare.percent(ratio) + (words(quote.claimRatioYear).map { " in \($0)" } ?? ", year not known")
            }
        case .coverUntilAge: return quote.coverUntilAge.map(String.init)
        case .disabilityWaiver: return answer(quote.disabilityWaiver)
        case .criticalIllnessRider: return answer(quote.criticalIllnessRider)
        }
    }
}

public extension InsuranceCover {
    /// How many days before a renewal day it counts as a to-do.
    static let renewalNoticeDays = 30

    /// "Lien: assigned to <lender>", "Lien: to do" or "No lien".
    var lienText: String {
        switch assignmentStatus {
        case .done: "Lien: assigned to \(lenderName ?? "the lender")"
        case .planned: "Lien: to do"
        case .none: "No lien"
        }
    }

    var lenderName: String? {
        let name = assignedTo.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Whole days from `today` to the renewal of an active cover; nil for any other cover or no day.
    func daysToRenewal(today: String) -> Int? {
        status == .active ? DayWording.days(from: today, to: dueDate) : nil
    }
}
