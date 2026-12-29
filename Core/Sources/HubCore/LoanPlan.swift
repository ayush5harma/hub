import Foundation

/// One month's interest, the only figure any page shows for it: the bank's own entry once it has applied
/// it, else Hub's estimate. Pages once showed three different figures for one month.
public struct LoanMonthInterest: Equatable, Sendable {
    /// "YYYY-MM".
    public let month: String
    public let amount: Double
    public let isBank: Bool
    /// The estimate counts a release that is not marked drawn, as the forecast does.
    public let countsPlannedDraws: Bool

    public init(month: String, amount: Double, isBank: Bool, countsPlannedDraws: Bool) {
        self.month = month; self.amount = amount; self.isBank = isBank; self.countsPlannedDraws = countsPlannedDraws
    }
}

/// Whether one part payment leaves the bank balance at or above the reserve floor, or why that cannot be
/// said. Only `clear` is a reason to suggest it.
public enum PrepaymentCheck: Equatable, Sendable {
    /// The lowest balance from the day it is paid to `through`, the last day money is listed coming in.
    case clear(lowest: Double, date: String, floor: Double, through: String, unknownAmounts: Int)
    /// `withoutIt`: the balance goes under the floor in that time even if this is not paid.
    case short(lowest: Double, date: String, floor: Double, through: String, unknownAmounts: Int, withoutIt: Bool)
    case noRoadmap, noOpeningBalance, noFloor, noAmount
    /// Dated after the last money the roadmap lists coming in, so the balance then is not known.
    case noIncomeListed(through: String)

    public var isClear: Bool {
        if case .clear = self { return true }
        return false
    }
}

/// The home loan's payoff as the owner reads it: what the loan record and the roadmap's part payments
/// give, the other cases beside it, and the debt-free goal. Everything that cannot be worked out says
/// what is missing instead of assuming it.
public struct LoanPlan: Sendable {
    public let loan: HomeLoanStatus?
    public let finance: FinanceWorkspace
    public let today: String
    public let terms: LoanTerms?
    public let gaps: [LoanGap]
    public let problem: LoanPayoffError?
    /// The roadmap's part payments, oldest first, skipped ones left out.
    public let events: [RoadmapEvent]
    /// Of `events`, those without an amount, which no figure can include.
    public let unknownAmountCount: Int
    /// The part payments the engine applies: on the bank statement's day or before, they are already in
    /// its balance.
    public let applied: [LoanPrepayment]
    public let onPlan: LoanPayoff?
    public let emiOnly: LoanPayoff?

    public init(loan: HomeLoanStatus?, finance: FinanceWorkspace?, today: String) {
        let finance = finance ?? FinanceWorkspace()
        self.loan = loan
        self.finance = finance
        self.today = today
        let events = RoadmapEngine.sorted(finance.roadmap?.events ?? [])
            // Every part payment counts, whatever its money direction: a plan written before 3.9 can mark
            // a planned one as no money movement, because the bank forecast does not model the surplus that
            // funds it, and such a line must go on shortening the loan. The form saves a new one as money out.
            .filter { $0.kind == .prepayment && $0.status != .skipped }
        self.events = events
        unknownAmountCount = events.filter { $0.amount == nil }.count

        let (terms, gaps) = Self.terms(loan: loan, addsEarlyInterest: finance.repayment.addsInterestBeforeEMI ?? false)
        self.terms = terms
        self.gaps = gaps
        let statement = loan?.account.flatMap { HeldDay.number($0.asOf) == nil ? nil : $0.asOf }
        applied = events.compactMap { event in
            guard let amount = event.amount, amount > 0, HeldDay.number(event.date) != nil,
                  statement.map({ event.date > $0 }) ?? true else { return nil }
            return LoanPrepayment(date: event.date, amount: amount)
        }
        var problem: LoanPayoffError?
        var onPlan: LoanPayoff?, emiOnly: LoanPayoff?
        if let terms {
            let from = statement == nil ? today : terms.start
            do {
                onPlan = try LoanPayoffEngine.run(terms, prepayments: applied, interestFrom: from)
                emiOnly = try LoanPayoffEngine.run(terms, interestFrom: from)
            } catch {
                problem = error as? LoanPayoffError
                onPlan = nil; emiOnly = nil
            }
        }
        self.problem = problem
        self.onPlan = onPlan
        self.emiOnly = emiOnly
    }

    /// The terms from the record. With a bank statement the past is the statement's: its balance, less
    /// interest and charges still unpaid (the owner pays those), and only what was released after it.
    static func terms(loan: HomeLoanStatus?, addsEarlyInterest: Bool) -> (LoanTerms?, [LoanGap]) {
        guard let loan else { return (nil, [.record]) }
        var gaps: [LoanGap] = []
        let usable = loan.draws.filter { $0.amount > 0 && HeldDay.number($0.drawnOn ?? $0.plannedDate) != nil }
        let statement = loan.account.flatMap { account in HeldDay.number(account.asOf).map { (account, $0) } }
        if usable.isEmpty && statement == nil { gaps.append(.draws) }
        if !(loan.annualRate > 0) { gaps.append(.rate) }
        if !(loan.emi > 0) { gaps.append(.emi) }
        if HeldDay.number(loan.firstEMIDate) == nil { gaps.append(.firstEMIDate) }
        guard gaps.isEmpty else { return (nil, gaps) }

        func date(_ draw: HomeDraw) -> String { draw.drawnOn ?? draw.plannedDate }
        var start: String
        var opening = 0.0
        var draws: [LoanTerms.Draw] = []
        if let (account, day) = statement {
            start = HeldDay.text(day + 1)
            opening = account.outstanding - (account.charges ?? 0)
            if !addsEarlyInterest {
                let covered = HomeLoanPaymentAllocation(payments: account.payments ?? [], interest: account.interest).covered
                opening -= account.interest
                    .filter { $0.appliedOn <= account.asOf && ($0.paidOn.map { $0 > account.asOf } ?? true) }
                    .reduce(0) { $0 + max($1.amount - (covered[$1.id] ?? 0), 0) }
            }
            opening = max(LoanPayoffEngine.paise(opening), 0)
            for draw in usable {
                switch draw.status {
                // Planned and not marked drawn: the bank has not released it, whatever its date.
                case .planned: draws.append(.init(date: max(draw.plannedDate, start), amount: draw.amount))
                case .drawn, .unconfirmed: if date(draw) > account.asOf { draws.append(.init(date: date(draw), amount: draw.amount)) }
                }
            }
        } else {
            draws = usable.map { .init(date: date($0), amount: $0.amount) }
            start = draws.map(\.date).min() ?? loan.sanctionedOn
        }
        return (LoanTerms(start: start, openingBalance: opening, draws: draws, annualRate: loan.annualRate,
                          rateChanges: loan.sortedRateChanges, emi: loan.emi, firstEMIDate: loan.firstEMIDate,
                          addsEarlyInterest: addsEarlyInterest), [])
    }

    private var interestFrom: String { loan?.account.flatMap { HeldDay.number($0.asOf) == nil ? nil : terms?.start } ?? today }

    // MARK: Goal

    public var goal: String? { finance.repayment.debtFreeGoal.flatMap { $0.isEmpty ? nil : $0 } }

    public var goalStatus: DebtFreeGoalStatus {
        DebtFreeGoal.status(goal: goal, payoffMonth: onPlan?.closeMonth, computed: onPlan != nil)
    }

    /// The smallest extra every month, in whole hundreds, that closes the loan by the goal month; nil
    /// when the plan already does, or when not even paying everything does.
    public var extraToMeetGoal: Double? {
        guard case .behind = goalStatus, let goal, let terms else { return nil }
        func meets(_ extra: Double) -> Bool {
            projection(monthly: extra, oneOff: 0)?.closeMonth.map { $0 <= goal } ?? false
        }
        var high = max(1, ((terms.openingBalance + terms.draws.reduce(0) { $0 + $1.amount }) / 100).rounded(.up))
        guard meets(high * 100) else { return nil }
        var low = 0.0
        while high - low > 1 {
            let middle = ((low + high) / 2).rounded(.down)
            if meets(middle * 100) { high = middle } else { low = middle }
        }
        return high * 100
    }

    // MARK: Trying more

    /// The first of the day of the month the EMI falls on, after today and not before the statement.
    private var firstExtraDate: String? {
        guard let terms else { return nil }
        let after = max(today, HeldDay.number(terms.start).map { HeldDay.text($0 - 1) } ?? today)
        guard let firstDay = HeldDay.number(terms.firstEMIDate), let afterDay = HeldDay.number(after) else { return nil }
        // Start safely before the answer: no month is longer than 31 days or shorter than 28.
        let gap = afterDay - firstDay
        var k = gap < 0 ? gap / 28 - 2 : gap / 31 - 1
        while LoanPayoffEngine.addingMonths(terms.firstEMIDate, k) <= after { k += 1 }
        return LoanPayoffEngine.addingMonths(terms.firstEMIDate, k)
    }

    private func monthly(_ amount: Double, from date: String, months: Int = LoanPayoffEngine.maximumEMIs) -> [LoanPrepayment] {
        guard amount > 0 else { return [] }
        return (0..<months).map { LoanPrepayment(date: LoanPayoffEngine.addingMonths(date, $0), amount: amount) }
    }

    private func extras(monthly amount: Double, oneOff: Double) -> [LoanPrepayment] {
        var result = firstExtraDate.map { monthly(amount, from: $0) } ?? []
        if oneOff > 0, let terms { result.append(LoanPrepayment(date: max(today, terms.start), amount: oneOff)) }
        return result
    }

    /// The plan with this much more every month and once today. Nothing is saved.
    public func projection(monthly amount: Double, oneOff: Double) -> LoanPayoff? {
        guard onPlan != nil, let terms else { return nil }
        return try? LoanPayoffEngine.run(terms, prepayments: applied + extras(monthly: amount, oneOff: oneOff),
                                         interestFrom: interestFrom)
    }

    /// The roadmap events "Add to my plan" writes: the one-off, then one a month until the loan closes.
    public func prepaymentEvents(monthly amount: Double, oneOff: Double,
                                 newID: () -> String = { String(UUID().uuidString.prefix(8)).lowercased() }) -> [RoadmapEvent] {
        guard let closed = projection(monthly: amount, oneOff: oneOff)?.closedOn else { return [] }
        return extras(monthly: amount, oneOff: oneOff).sorted { $0.date < $1.date }.filter { $0.date <= closed }.map {
            Self.event(date: $0.date, amount: $0.amount, id: "loan-prepay-\($0.date)-\(newID())")
        }
    }

    public static func event(date: String, amount: Double, id: String) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: "Loan prepayment", kind: .prepayment, direction: .outflow,
                     amount: amount, status: .planned, source: "Added on the Home loan page")
    }

    // MARK: Job switch

    public enum PayLevel: String, CaseIterable, Sendable { case floor, target }

    public enum SwitchNeed: Equatable, Sendable {
        case jobRecord, pay(PayLevel), takeHomeNow, switchMonth, loan
    }

    public enum SwitchCase: Equatable, Sendable {
        case needs(SwitchNeed)
        /// The offer's take-home is not above today's, so nothing extra goes to the loan.
        case noRaise(takeHome: Double)
        case ready(LoanPayoff, takeHome: Double, extra: Double)
    }

    public func jobSwitch(_ level: PayLevel) -> SwitchCase {
        guard let record = finance.jobSwitch else { return .needs(.jobRecord) }
        guard let pay = level == .floor ? record.profile.minFixedAnnual : record.profile.targetFixedAnnual else {
            return .needs(.pay(level))
        }
        guard let now = record.current?.monthlyInHand,
              let takeHome = JobOfferCheck(fixedAnnual: pay).estimate(current: record.current, profile: record.profile).monthlyInHand
        else { return .needs(.takeHomeNow) }
        let share = min(max(finance.repayment.incrementAllocationPercent, 0), 100)
        let extra = ((takeHome - now) * share / 100).rounded(.down)
        guard extra > 0 else { return .noRaise(takeHome: takeHome) }
        guard let month = finance.repayment.jobSwitchMonth, DebtFreeGoal.isValid(month) else { return .needs(.switchMonth) }
        guard onPlan != nil, let terms, var date = firstExtraDate else { return .needs(.loan) }
        while String(date.prefix(7)) < month { date = LoanPayoffEngine.addingMonths(date, 1) }
        guard let payoff = try? LoanPayoffEngine.run(terms, prepayments: applied + monthly(extra, from: date),
                                                     interestFrom: interestFrom) else { return .needs(.loan) }
        return .ready(payoff, takeHome: takeHome, extra: extra)
    }

    // MARK: Reserve floor

    public enum ReserveCheck: Equatable, Sendable {
        case noRoadmap, noOpeningBalance, noFloor
        /// The lowest running balance up to `through`, the last day the roadmap lists money coming in.
        /// `belowWithout`: it goes under the floor even with nothing extra.
        case checked(lowest: Double, date: String, floor: Double, through: String, unknownAmounts: Int, belowWithout: Bool)
    }

    /// Whether the roadmap's cash stays above the floor with the extra paid as well. Beyond the last
    /// listed income the roadmap would show only money going out, so the check stops there.
    public func reserveCheck(monthly amount: Double, oneOff: Double) -> ReserveCheck {
        guard var roadmap = finance.roadmap else { return .noRoadmap }
        guard let opening = roadmap.openingBalance, let openingDay = HeldDay.number(opening.asOf) else { return .noOpeningBalance }
        guard let floor = roadmap.reserveFloor else { return .noFloor }
        let through = lastIncomeDay(roadmap)
        var plain = roadmap
        plain.events.removeAll { $0.date > through }
        // The engine takes an event on the opening day as already inside the balance.
        let earliest = HeldDay.text(openingDay + 1)
        roadmap.events += prepaymentEvents(monthly: amount, oneOff: oneOff, newID: { UUID().uuidString }).map {
            var event = $0
            event.date = max(event.date, earliest)
            return event
        }
        roadmap.events.removeAll { $0.date > through }
        guard let trough = RoadmapEngine.trough(roadmap) else { return .noOpeningBalance }
        return .checked(lowest: trough.balance, date: trough.date, floor: floor, through: through,
                        unknownAmounts: trough.unknownAmountCount,
                        belowWithout: RoadmapEngine.trough(plain)?.isBelowFloor ?? false)
    }

    // MARK: Facts

    /// Releases marked drawn, as Home counts them; nil with no draw schedule.
    public var drawnSoFar: Double? {
        guard let draws = loan?.draws, !draws.isEmpty else { return nil }
        return draws.filter { $0.status == .drawn }.reduce(0) { $0 + $1.amount }
    }

    public var isBeforeFirstEMI: Bool { loan.map { HeldDay.number($0.firstEMIDate) != nil && today < $0.firstEMIDate } ?? false }

    // MARK: A month's interest

    public var interestThisMonth: LoanMonthInterest? { interest(month: String(today.prefix(7))) }

    /// The bank's entries for the month; else the forecast's row for it, which counts releases still
    /// planned. A record too thin for a forecast still estimates the current month, on what is drawn.
    public func interest(month: String) -> LoanMonthInterest? {
        let bank = loan?.account?.interest.filter { $0.appliedOn.hasPrefix(month) } ?? []
        if !bank.isEmpty {
            return LoanMonthInterest(month: month, amount: LoanPayoffEngine.paise(bank.reduce(0) { $0 + $1.amount }),
                                     isBank: true, countsPlannedDraws: false)
        }
        if let onPlan {
            return onPlan.rows.first { $0.month == month }.map {
                LoanMonthInterest(month: month, amount: $0.interest, isBank: false, countsPlannedDraws: countsPlannedDraws(by: month))
            }
        }
        guard month == String(today.prefix(7)), let loan, let drawn = drawnSoFar, drawn > 0 else { return nil }
        let rate = loan.rate(on: today)
        guard rate > 0 else { return nil }
        return LoanMonthInterest(month: month, amount: LoanPayoffEngine.paise(drawn * rate / 1_200), isBank: false,
                                 countsPlannedDraws: false)
    }

    /// The same choice of releases as `terms` makes, up to the end of `month`.
    private func countsPlannedDraws(by month: String) -> Bool {
        let statement = loan?.account.flatMap { HeldDay.number($0.asOf) == nil ? nil : $0.asOf }
        return (loan?.draws ?? []).contains { draw in
            let date = draw.drawnOn ?? draw.plannedDate
            guard draw.status != .drawn, draw.amount > 0, HeldDay.number(date) != nil, String(date.prefix(7)) <= month else { return false }
            return draw.status == .planned || statement.map { date > $0 } ?? true
        }
    }

    // MARK: Whether to pay it

    /// The last day the roadmap lists money coming in. Past it the roadmap shows only money going out,
    /// so no balance after it says anything.
    private func lastIncomeDay(_ roadmap: FinanceRoadmap) -> String {
        let moving = roadmap.events.filter { $0.status != .skipped }
        return moving.filter { $0.direction == .inflow }.map(\.date).max() ?? moving.map(\.date).max()
            ?? roadmap.openingBalance?.asOf ?? today
    }

    /// The balance event by event from the day `event` is paid, with it and every part payment dated up
    /// to it; later ones are judged when their turn comes.
    public func check(_ event: RoadmapEvent) -> PrepaymentCheck {
        guard let roadmap = finance.roadmap else { return .noRoadmap }
        guard let opening = roadmap.openingBalance, let openingDay = HeldDay.number(opening.asOf) else { return .noOpeningBalance }
        guard let floor = roadmap.reserveFloor else { return .noFloor }
        guard event.amount != nil else { return .noAmount }
        let through = lastIncomeDay(roadmap)
        // One already past is still to be paid: from today, and never inside the opening balance.
        let paid = max(event.date, today, HeldDay.text(openingDay + 1))
        guard paid <= through else { return .noIncomeListed(through: through) }
        let others = roadmap.events.filter {
            $0.id != event.id && !($0.kind == .prepayment && $0.status.isOpen && $0.date > event.date)
        }
        var moved = event
        moved.date = paid

        func lowest(_ events: [RoadmapEvent]) -> (balance: Double, date: String, unknown: Int) {
            var balance = opening.amount
            var unknown = 0
            var low: (balance: Double, date: String)?
            for item in RoadmapEngine.sorted(events)
            where item.direction != .neutral && item.status != .skipped && item.date > opening.asOf && item.date <= through {
                if item.date > paid, low == nil { low = (balance, paid) }
                guard let amount = item.amount else { unknown += 1; continue }
                balance += item.direction == .inflow ? amount : -amount
                if item.date >= paid, low == nil || balance < low!.balance { low = (balance, item.date) }
            }
            let found = low ?? (balance, paid)
            return (found.balance, found.date, unknown)
        }

        // Nothing is paid before `paid`, so both runs start from the same balance.
        let with = lowest(others + [moved])
        if with.balance >= floor {
            return .clear(lowest: with.balance, date: with.date, floor: floor, through: through, unknownAmounts: with.unknown)
        }
        return .short(lowest: with.balance, date: with.date, floor: floor, through: through, unknownAmounts: with.unknown,
                      withoutIt: lowest(others).balance < floor)
    }

    /// Part payments not yet made, those the engine applies.
    public var openPrepayments: [RoadmapEvent] {
        let statement = loan?.account?.asOf ?? ""
        return events.filter { $0.status.isOpen && $0.date > statement }
    }

    public var prepaymentsBeforeFirstEMI: [RoadmapEvent] {
        guard let first = loan?.firstEMIDate else { return [] }
        return openPrepayments.filter { $0.date < first }
    }
}
