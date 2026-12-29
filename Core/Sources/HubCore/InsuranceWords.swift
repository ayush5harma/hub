import Foundation

// What the insurance pages and to-dos say, and the small rules behind them. Kept in Core, beside the
// model, so each sentence and each flag has a test that runs without a device.

public extension InsuranceCover {
    /// "Health cover · Self".
    var displayTitle: String {
        let holder = holder.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(kind.title) cover" + (holder.isEmpty ? "" : " · \(holder)")
    }

    /// "To buy by 12 Mar", "Applied", "Active, renews 5 Apr".
    func stateText(today: String) -> String {
        guard let day = DayWording.short(dueDate, today: today) else { return status.title }
        let passed = dueDate < today
        switch status {
        case .toBuy: return passed ? "To buy, was due \(day)" : "To buy by \(day)"
        case .applied: return status.title
        case .active: return passed ? "Active, renewal date \(day) has passed" : "Active, renews \(day)"
        }
    }

    /// A day to buy by that has passed, or a renewal within the notice or past it.
    func isPressing(today: String) -> Bool {
        switch status {
        case .toBuy: HealthEngine.date(dueDate) != nil && dueDate < today
        case .applied: false
        case .active: daysToRenewal(today: today).map { $0 <= Self.renewalNoticeDays } ?? false
        }
    }

    /// The line under a health cover's name: "Super top-up · Active, renews 5 Apr · 2 quotes". The insurer and
    /// plan lead because a base cover and its top-up otherwise read alike (iPad, 29 Dec 2026).
    func listLine(quotes: Int, today: String) -> String {
        let count = quotes == 0 ? nil : quotes == 1 ? "1 quote" : "\(quotes) quotes"
        return [productName, stateText(today: today), count].compactMap { $0 }.joined(separator: " · ")
    }

    /// The line under a term cover's name: its lien, then the check against the loan.
    func termLine(_ check: LoanCoverCheck) -> String {
        "\(lienText) · \(check.words(active: status == .active))"
    }

    /// A term cover to look at: short of the loan or only of what is drawn so far, records that
    /// disagree, a lien still to do, or a date that presses.
    func needsAttention(_ check: LoanCoverCheck, today: String) -> Bool {
        check.isShort || check.isOnlySoFar || check.recordsDisagree || assignmentStatus == .planned
            || isPressing(today: today)
    }

    /// "Buy by" and "Renews on" share one stored day, which means something else once a cover is bought,
    /// or no longer is. Crossing into or out of Active clears it, and the answer says so for the form
    /// to show; nil when nothing was cleared.
    mutating func changeStatus(to new: CoverStatus) -> String? {
        let crossed = (status == .active) != (new == .active)
        status = new
        guard crossed, !dueDate.isEmpty else { return nil }
        dueDate = ""
        return new == .active ? "The day to buy by was cleared. Enter the renewal date if you know it."
            : "The renewal date was cleared. Enter the day to buy it by if you have one."
    }

    /// With a lien planned or done and no lender named, the home loan's lender, for the form to show
    /// before anything is saved.
    func namingLender(_ lender: String?) -> InsuranceCover {
        guard assignmentStatus != .none, lenderName == nil, let lender else { return self }
        var cover = self
        cover.assignedTo = lender
        return cover
    }
}

public extension LoanCoverCheck {
    var isShort: Bool { if case .short = self { true } else { false } }
    var isOnlySoFar: Bool { if case .coversSoFar = self { true } else { false } }

    /// The draws and the sanction do not agree, whatever the cover comes to.
    var recordsDisagree: Bool {
        switch self {
        case .covers(_, let basis), .coversSoFar(_, _, let basis), .short(_, _, let basis):
            switch basis {
            case .drawRecords: true
            case .outstanding(_, _, _, _, let excess): excess != nil
            case .sanctioned: false
            }
        case .unknown: false
        }
    }

    /// The one check a term cover gets, as Home's row and the cover's page both say it. A cover that
    /// is not active yet covers nothing, so it says what it would do. A shortfall is rounded up: never
    /// "Short by ₹0".
    func words(active: Bool) -> String {
        let answer = switch self {
        case .covers: active ? "Covers the loan" : "Would cover the loan"
        case .coversSoFar: active ? "Covers the balance so far" : "Would cover the balance so far"
        case .short(let gap, _, _): "Short by \(Rupees.text(gap.rounded(.up)))"
        case .unknown: "Loan check not known"
        }
        return recordsDisagree ? "\(answer) · records disagree" : answer
    }

    /// What the check was made against, with the statement's date when it is the statement's figure,
    /// and where the records do not agree with the sanction, that they do not.
    func basisText(today: String) -> String {
        func past(_ excess: Excess) -> String {
            "more than the \(Rupees.text(excess.sanctioned)) sanctioned: check the draws and the sanction"
        }
        func against(_ loan: Double, _ basis: Basis) -> String {
            switch basis {
            case .sanctioned:
                return "Against \(Rupees.text(loan)) sanctioned"
            case .drawRecords(let excess):
                return "Against \(Rupees.text(loan)) in your draw records, " + past(excess)
            case .outstanding(let asOf, let released, let sameDay, let unconfirmed, let excess):
                let day = DayWording.short(asOf, today: today).map { " on \($0)" } ?? ""
                var sentences = [released > 0
                    ? "Against \(Rupees.text(loan)) owed: \(Rupees.text(loan - released)) outstanding on the loan\(day) "
                        + "and \(Rupees.text(released)) drawn or due since"
                    : "Against \(Rupees.text(loan)) outstanding on the loan\(day)"]
                if let excess {
                    sentences.append("Principal and draws come to \(Rupees.text(excess.total)), " + past(excess))
                }
                if sameDay > 0 {
                    sentences.append("\(Rupees.text(sameDay)) drawn on the statement's day is taken as inside that balance; "
                        + "if it is not, that much more is owed")
                }
                if unconfirmed > 0 {
                    sentences.append("\(Rupees.text(unconfirmed)) not confirmed, dated before the statement, is taken as "
                        + "inside that balance; if it is not, that much more is owed")
                }
                return sentences.joined(separator: ". ")
            }
        }
        switch self {
        case .covers(let loan, let basis), .short(_, let loan, let basis):
            return against(loan, basis)
        case .coversSoFar(let loan, let sanctioned, let basis):
            let text = against(loan, basis)
            // The basis has already said why this is not a plain yes.
            if case .outstanding(_, _, let sameDay, let unconfirmed, let excess) = basis,
               sameDay > 0 || unconfirmed > 0 || excess != nil { return text }
            let rest = sanctioned.map { "\(Rupees.text($0)) is sanctioned, and Hub has no record that it is all drawn" }
                ?? "The sanctioned amount is not known, so more may still be drawn"
            return text + ". " + rest
        case .unknown:
            return "Needs the cover amount and the home loan"
        }
    }
}

public extension AdvisorCall {
    /// "18:30" as "6:30 pm", the app's own wording of a time; anything else as written.
    static func clockText(_ time: String) -> String {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return time }
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return "\(shown):\(minute < 10 ? "0" : "")\(minute) \(hour < 12 ? "am" : "pm")"
    }

    /// "An advisor · 12 Mar at 6:30 pm · Done".
    func line(today: String) -> String {
        let day = DayWording.short(date, today: today) ?? "No day set"
        let when = time.isEmpty ? day : "\(day) at \(Self.clockText(time))"
        let who = who.trimmingCharacters(in: .whitespacesAndNewlines)
        return [who.isEmpty ? nil : who, when, done ? "Done" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

public extension InsurancePlan {
    /// Listed under Health: every cover that is not term life.
    var healthCovers: [InsuranceCover] { covers.filter { !$0.kind.isTerm } }
    var termCovers: [InsuranceCover] { covers.filter(\.kind.isTerm) }

    func canAddQuote(for coverID: String) -> Bool { quotes(for: coverID).count < InsuranceCompare.maximumQuotes }

    mutating func setAssignment(cover id: String, _ status: AssignmentStatus) {
        guard var changed = cover(id) else { return }
        changed.assignmentStatus = status
        save(changed)
    }

    /// Whether an insurance to-do is still to be done, read from its record: leaving the list is not
    /// the same as being settled, since a day moved past the two months, or cleared, also takes a row
    /// off it. False for every other kind.
    func isOpen(_ kind: OverdueKind, _ sourceID: String, today: String) -> Bool {
        switch kind {
        case .advisorCall:
            return advisorCall?.done == false
        case .coverLien:
            return cover(sourceID).map { $0.status == .active && $0.assignmentStatus == .planned } ?? false
        case .coverDue, .termCoverDue:
            guard let cover = cover(sourceID) else { return false }
            switch cover.status {
            case .toBuy: return true
            case .applied: return false
            case .active: return cover.daysToRenewal(today: today).map { $0 <= InsuranceCover.renewalNoticeDays } ?? false
            }
        default:
            return false
        }
    }

    /// The record an insurance to-do stands for is gone.
    func isDeleted(_ kind: OverdueKind, _ sourceID: String) -> Bool {
        switch kind {
        case .advisorCall: advisorCall == nil
        case .coverDue, .termCoverDue, .coverLien: cover(sourceID) == nil
        default: false
        }
    }

    /// The paragraphs of an insurance to-do's "What".
    func todoWhat(_ kind: OverdueKind, _ sourceID: String) -> [String] {
        let parts: [String?]
        switch kind {
        case .advisorCall:
            parts = [advisorCall.flatMap { $0.time.isEmpty ? nil : "At \(AdvisorCall.clockText($0.time))." },
                     advisorCall?.note]
        case .coverDue, .termCoverDue, .coverLien:
            let cover = cover(sourceID)
            let amount = cover.flatMap { cover in cover.coverAmount.map { "\(Rupees.text($0)) of \(cover.kind.phrase)." } }
            parts = [amount, cover?.productName, cover?.policyNote]
        default:
            parts = []
        }
        return parts.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func todoWhy(_ kind: OverdueKind, _ sourceID: String) -> String {
        switch kind {
        case .advisorCall: "You noted this call."
        case .coverDue, .termCoverDue:
            cover(sourceID)?.status == .active ? "A policy that is not renewed in time can lapse."
                : "You set this day to buy it by."
        case .coverLien: "With the cover assigned, a claim goes to the lender first, towards the loan."
        default: ""
        }
    }
}

public extension PlanData {
    /// The plan with its insurance part changed and checked, or nil when nothing changed. With nothing
    /// left the part is taken out, as a plan without it was saved.
    func editingInsurance(_ edit: (inout InsurancePlan) -> Void) throws -> PlanData? {
        var insurance = insurance ?? InsurancePlan()
        edit(&insurance)
        var next = self
        next.insurance = insurance.isEmpty ? nil : insurance
        guard next.insurance != self.insurance else { return nil }
        try PlanValidation.validate(next)
        return next
    }
}

public extension InsuranceCompare {
    static let footnote = "These are the figures you typed. Check the policy wording before you choose or pay."
    static let noScoreNote =
        "Premium per lakh is the yearly premium divided by the cover in lakhs. Hub gives no score: you choose."

    /// A quote by its insurer and plan, or by its place when it names neither.
    static func name(_ quote: InsuranceQuote, number: Int) -> String { quote.productName ?? "Quote \(number)" }

    /// What a value is marked with among the quotes beside it.
    static func mark(_ fact: InsuranceFact, _ quote: InsuranceQuote, among quotes: [InsuranceQuote]) -> String? {
        switch fact {
        case .yearlyPremium where lowestPremium(quotes).contains(quote.id): "Lowest premium"
        case .coverAmount where largestCover(quotes).contains(quote.id): "Largest cover"
        default: nil
        }
    }

    /// One cell as VoiceOver says it: whose it is, the fact, and its mark.
    static func spoken(_ fact: InsuranceFact, _ quote: InsuranceQuote, number: Int, among quotes: [InsuranceQuote]) -> String {
        [name(quote, number: number), "\(fact.title): \(fact.value(of: quote) ?? "Not known")", mark(fact, quote, among: quotes)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// "Not known: co-pay, no-claim bonus", or nil with every fact there.
    static func missingLine(_ quote: InsuranceQuote, kind: CoverKind) -> String? {
        let unknown = unknownFacts(quote, kind: kind)
        return unknown.isEmpty ? nil : "Not known: " + unknown.map { $0.lowercased() }.joined(separator: ", ")
    }

    /// Only a health quote has wordings Hub points out, so only there is "nothing flagged" worth saying.
    static func clearLine(_ quote: InsuranceQuote, kind: CoverKind) -> String? {
        guard kind == .health, warnings(quote, kind: kind).isEmpty, missingLine(quote, kind: kind) == nil else { return nil }
        return "Nothing flagged"
    }

    /// Whether the "To check" row has anything to say for any of these quotes.
    static func hasChecks(_ quotes: [InsuranceQuote], kind: CoverKind) -> Bool {
        kind == .health || quotes.contains { !warnings($0, kind: kind).isEmpty || missingLine($0, kind: kind) != nil }
    }
}
