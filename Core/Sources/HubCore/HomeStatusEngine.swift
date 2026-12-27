import Foundation

public enum HomeUpcomingKind: String, Equatable, Sendable {
    case draw, stage, question
}

/// A dated thing still open: a loan draw, the construction target, or a question with a due date.
public struct HomeUpcomingItem: Identifiable, Equatable, Sendable {
    /// "<kind>:<source id>", so a draw and a question that share an id stay distinct.
    public var id: String
    public var kind: HomeUpcomingKind
    public var sourceID: String
    public var title: String
    public var date: String
    public var amount: Double?
}

/// Figures read off a HomeStatus and the plan's payments on one day. An unknown stays nil: a loan
/// with no draw schedule has no drawn total, and construction with no matching payment has no paid
/// total, because a zero would claim something nobody recorded.
public struct HomeStatusSummary: Equatable, Sendable {
    /// First phase not done, in the order the plan lists them.
    public let currentPhase: HomePhase?
    /// Draws marked drawn. An unconfirmed draw is not counted until the owner confirms it.
    public let drawnTotal: Double?
    /// Sanctioned amount less the drawn total, never below zero.
    public let remainingToDraw: Double?
    /// Earliest planned or unconfirmed draw on or after today; failing that, the earliest
    /// unconfirmed one, so a draw nobody confirmed does not vanish once its day has passed.
    public let nextDraw: HomeDraw?
    /// An estimate, not a bank figure: drawn total times the annual rate in force today over twelve
    /// (the sanction's when today is unreadable). It ignores the day each draw landed, the lender's
    /// daily balance and any servicing already paid.
    public let monthlyInterestEstimate: Double?
    /// From the loan account's interest entries: everything the bank applied, what the owner has
    /// paid of it, and the rest, which sits in the outstanding balance. nil without an account.
    /// What the bank released stays `drawnTotal`.
    public let interestApplied: Double?
    public let interestPaid: Double?
    public let interestUnpaid: Double?
    /// Gross amount of the construction payments marked paid.
    public let constructionPaid: Double?
    /// Gross amount of the construction payments not yet paid.
    public let constructionPlannedUnpaid: Double?
    /// Contract amount less what is paid, never below zero.
    public let constructionRemaining: Double?
    /// First stage not complete.
    public let nextStage: ConstructionStage?
    /// Whole calendar days from today to the construction target; negative once it has passed.
    public let daysToTarget: Int?
    public let openQuestions: [HomeQuestion]

    private let today: String?
    private let datedItems: [HomeUpcomingItem]

    public init(status: HomeStatus, payments: [PaymentMilestone], today: String) {
        let todayDay = Self.validDay(today)
        self.today = todayDay
        currentPhase = status.phases.first { $0.status != .done }
        openQuestions = status.questions.filter { !$0.resolved }

        if let loan = status.loan, !loan.draws.isEmpty {
            let drawn = loan.draws.filter { $0.status == .drawn }.reduce(0) { $0 + $1.amount }
            drawnTotal = drawn
            remainingToDraw = max(loan.sanctionedAmount - drawn, 0)
            // A rate of 0 is one not entered, and interest at it would read as none owed.
            let rate = todayDay.map(loan.rate(on:)) ?? loan.annualRate
            monthlyInterestEstimate = rate > 0 ? drawn * rate / 1200 : nil
        } else {
            drawnTotal = nil
            remainingToDraw = nil
            monthlyInterestEstimate = nil
        }
        nextDraw = status.loan.flatMap { Self.nextDraw(in: $0.draws, today: todayDay) }
        if let account = status.loan?.account {
            // Summed in paise: applied - paid in Double leaves a tail of 0.0000000001 that a "not yet
            // paid" check would read as unpaid interest. A part payment on the statement leaves its month
            // unticked, but the part it covered is no longer owed.
            let covered = HomeLoanPaymentAllocation(payments: account.payments ?? [], interest: account.interest).covered
            func paise(_ value: Double) -> Int { Int(saturating: (value * 100).rounded()) }
            let applied = account.interest.reduce(0) { $0 + paise($1.amount) }
            let unpaid = account.interest.filter { !$0.isPaid }
                .reduce(0) { $0 + max(paise($1.amount) - paise(covered[$1.id] ?? 0), 0) }
            interestApplied = Double(applied) / 100
            interestPaid = Double(applied - unpaid) / 100
            interestUnpaid = Double(unpaid) / 100
        } else {
            interestApplied = nil
            interestPaid = nil
            interestUnpaid = nil
        }

        let construction = status.construction
        let ids = Set(construction?.paymentIDs ?? [])
        let matched = payments.filter { ids.contains($0.id) }
        if let construction, !matched.isEmpty {
            let paid = matched.filter(\.paid).reduce(0) { $0 + $1.grossAmount }
            constructionPaid = paid
            constructionPlannedUnpaid = matched.filter { !$0.paid }.reduce(0) { $0 + $1.grossAmount }
            constructionRemaining = construction.statedContract.map { max($0 - paid, 0) }
        } else {
            constructionPaid = nil
            constructionPlannedUnpaid = nil
            constructionRemaining = nil
        }
        nextStage = construction?.stages.first { $0.status != .complete }
        daysToTarget = Self.daysToTarget(construction?.targetDate, from: todayDay)
        datedItems = Self.datedItems(status)
    }

    /// The same summary for the day containing `today`, read in the owner's calendar.
    public init(status: HomeStatus, payments: [PaymentMilestone], today: Date) {
        self.init(status: status, payments: payments, today: HealthEngine.dateString(today))
    }

    /// Open dated items from today through `days` days ahead, soonest first. Items already past
    /// are in `overdue`, not here.
    public func upcoming(within days: Int) -> [HomeUpcomingItem] {
        guard let today, days >= 0, let end = Self.addingDays(days, to: today) else { return [] }
        return datedItems.filter { $0.date >= today && $0.date <= end }
    }

    /// Open dated items whose day has passed, oldest first: a draw nobody confirmed, a question
    /// past its due date.
    public var overdue: [HomeUpcomingItem] {
        guard let today else { return [] }
        return datedItems.filter { $0.date < today }
    }

    // MARK: Helpers

    /// ISO days sort as text, so a day that parses can be compared as a string.
    private static func validDay(_ text: String?) -> String? {
        guard let text, HealthEngine.date(text) != nil else { return nil }
        return text
    }

    private static func nextDraw(in draws: [HomeDraw], today: String?) -> HomeDraw? {
        // "~" sorts after every digit, so a draw with an unreadable day comes last.
        func key(_ draw: HomeDraw) -> String { validDay(draw.plannedDate) ?? "~" }
        func earliest(_ list: [HomeDraw]) -> HomeDraw? { list.min { key($0) < key($1) } }
        let open = draws.filter { $0.status != .drawn }
        if let today, let ahead = earliest(open.filter { validDay($0.plannedDate).map { $0 >= today } ?? false }) {
            return ahead
        }
        return earliest(open.filter { $0.status == .unconfirmed })
    }

    private static func daysToTarget(_ target: String?, from today: String?) -> Int? {
        guard let today, let target = validDay(target),
              let from = HealthEngine.date(today), let to = HealthEngine.date(target) else { return nil }
        return HealthEngine.calendar.dateComponents([.day], from: from, to: to).day
    }

    private static func addingDays(_ days: Int, to day: String) -> String? {
        guard let start = HealthEngine.date(day),
              let end = HealthEngine.calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        return HealthEngine.dateString(end)
    }

    private static func datedItems(_ status: HomeStatus) -> [HomeUpcomingItem] {
        var items: [HomeUpcomingItem] = []
        for draw in status.loan?.draws ?? [] where draw.status != .drawn {
            guard let day = validDay(draw.plannedDate) else { continue }
            items.append(HomeUpcomingItem(id: "draw:\(draw.id)", kind: .draw, sourceID: draw.id,
                                          title: "Loan draw", date: day, amount: draw.amount))
        }
        // With no stages listed there is nothing to say the build is finished, so its target stays.
        if let construction = status.construction, let day = validDay(construction.targetDate),
           construction.stages.isEmpty || construction.stages.contains(where: { $0.status != .complete }) {
            items.append(HomeUpcomingItem(id: "stage:target", kind: .stage, sourceID: "target",
                                          title: "Construction target date", date: day, amount: nil))
        }
        for question in status.questions where !question.resolved {
            guard let day = validDay(question.dueDate) else { continue }
            items.append(HomeUpcomingItem(id: "question:\(question.id)", kind: .question, sourceID: question.id,
                                          title: question.title, date: day, amount: nil))
        }
        return items.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
    }
}

// MARK: Edits

/// Each edit returns a new value and leaves the receiver alone. An id that is not there, or a
/// day that is not a real YYYY-MM-DD, changes nothing, so a stale tap cannot write a guess.
public extension HomeStatus {
    /// Marking a draw drawn records the day it was released; any other status clears that day.
    /// A drawn mark without a day keeps the day the draw already had.
    func settingDrawStatus(id: String, status: HomeDrawStatus, on day: String?) -> HomeStatus {
        guard var loan, let index = loan.draws.firstIndex(where: { $0.id == id }) else { return self }
        if status == .drawn {
            if let day {
                guard HealthEngine.date(day) != nil else { return self }
                loan.draws[index].drawnOn = day
            }
        } else {
            loan.draws[index].drawnOn = nil
        }
        loan.draws[index].status = status
        var result = self
        result.loan = loan
        return result
    }

    func settingStageStatus(id: String, status: ConstructionStageStatus) -> HomeStatus {
        guard var construction, let index = construction.stages.firstIndex(where: { $0.id == id }) else { return self }
        construction.stages[index].status = status
        var result = self
        result.construction = construction
        return result
    }

    /// Adds a month's interest entry, or replaces the one with its id. The statement's balance and
    /// date stay as they are: they change only with the next statement. Refused (no change) without a
    /// loan account, with an unreal day, a negative or non-finite amount, or a payment before the
    /// day the bank applied it.
    func savingInterestEntry(_ entry: HomeLoanInterestEntry) -> HomeStatus {
        guard var loan, var account = loan.account, !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              HealthEngine.date(entry.appliedOn) != nil, entry.amount.isFinite, entry.amount >= 0 else { return self }
        if let paid = entry.paidOn, HealthEngine.date(paid) == nil || paid < entry.appliedOn { return self }
        if let index = account.interest.firstIndex(where: { $0.id == entry.id }) {
            account.interest[index] = entry
        } else {
            account.interest.append(entry)
        }
        account.interest.sort { $0.appliedOn < $1.appliedOn }
        loan.account = account
        var result = self
        result.loan = loan
        return result
    }

    func removingInterestEntry(id: String) -> HomeStatus {
        guard var loan, var account = loan.account, account.interest.contains(where: { $0.id == id }) else { return self }
        account.interest.removeAll { $0.id == id }
        loan.account = account
        var result = self
        result.loan = loan
        return result
    }

    func settingQuestionResolved(id: String, resolved: Bool) -> HomeStatus {
        guard let index = questions.firstIndex(where: { $0.id == id }) else { return self }
        var result = self
        result.questions[index].resolved = resolved
        return result
    }

    /// Records the lender's new rate from `effectiveFrom` on (replacing a change already on that
    /// day) and that the rate was checked on `checkedOn`. Refused (no change) without a loan, with
    /// an unreal day, a day before the sanction, or a rate outside 0 to 100 percent.
    func recordingLoanRate(effectiveFrom: String, annualRate: Double, note: String?, checkedOn: String) -> HomeStatus {
        guard var loan, HealthEngine.date(effectiveFrom) != nil, HealthEngine.date(checkedOn) != nil,
              effectiveFrom >= loan.sanctionedOn, annualRate.isFinite, (0...100).contains(annualRate) else { return self }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        var changes = (loan.rateChanges ?? []).filter { $0.effectiveFrom != effectiveFrom }
        changes.append(HomeLoanRateChange(id: "\(effectiveFrom)-rate", effectiveFrom: effectiveFrom, annualRate: annualRate,
                                          note: trimmed?.isEmpty == false ? trimmed : nil))
        loan.rateChanges = changes
        loan.rateChanges = loan.sortedRateChanges
        loan.rateCheckedOn = checkedOn
        var result = self
        result.loan = loan
        return result
    }

    /// The owner checked the rate with the lender and it had not changed.
    func markingLoanRateChecked(on day: String) -> HomeStatus {
        guard var loan, HealthEngine.date(day) != nil else { return self }
        loan.rateCheckedOn = day
        var result = self
        result.loan = loan
        return result
    }

    /// Takes a change recorded by mistake off the loan; unchanged when no change has that id. The last
    /// one gone leaves nil, so the plan reads (and encodes) as one that never changed. The check day
    /// stays: the owner did check, whatever was mistyped.
    func removingLoanRate(id: String) -> HomeStatus {
        guard var loan, let changes = loan.rateChanges, changes.contains(where: { $0.id == id }) else { return self }
        let kept = changes.filter { $0.id != id }
        loan.rateChanges = kept.isEmpty ? nil : kept
        var result = self
        result.loan = loan
        return result
    }
}

public extension HomeLoanStatus {
    /// The rate the loan ends on: the last change's, else the sanction's. No clock is needed, so a
    /// change dated ahead counts once recorded.
    var latestRate: Double { sortedRateChanges.last?.annualRate ?? annualRate }
}

public extension PlanData {
    /// The rate change on the loan. The loan is the one place the rate is kept: the payoff pages read
    /// it from here, so nothing is copied into the finance workspace.
    func recordingLoanRate(effectiveFrom: String, annualRate: Double, note: String?, checkedOn: String) -> PlanData {
        editingLoanRate { $0.recordingLoanRate(effectiveFrom: effectiveFrom, annualRate: annualRate, note: note, checkedOn: checkedOn) }
    }

    /// A mistaken change taken off the loan.
    func removingLoanRate(id: String) -> PlanData {
        editingLoanRate { $0.removingLoanRate(id: id) }
    }

    private func editingLoanRate(_ edit: (HomeStatus) -> HomeStatus) -> PlanData {
        guard let status = homeStatus else { return self }
        var result = self
        result.homeStatus = edit(status)
        return result
    }
}
