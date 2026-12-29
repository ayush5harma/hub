import Foundation

// The one list of open to-dos: what is past its day (the Overdue rules, shared with Home) and what
// is coming, ordered by date, so overdue comes first, then today, then the days ahead. Every screen
// that lists or counts to-dos calls this.

public enum TodoList {
    /// Today names the next week; a fuller list per area looks as far as the assistants' agenda.
    public static let soonDays = 7
    /// Leads the id of a card bill typed into the balances sheet, which has no card page to open.
    public static let typedCardPrefix = "typed-"

    /// The one place that says which money roadmap lines are things to do, the same rule as Finance's
    /// "Do next": an open line with an action, or money going out that is due today or overdue. Salary,
    /// forecasts and future bills without an action are the plan, not a to-do.
    static func roadmapActions(_ roadmap: FinanceRoadmap, today: String) -> [RoadmapEvent] {
        roadmap.events.filter { event in
            guard event.status.isOpen else { return false }
            if event.action != nil { return true }
            return event.direction == .outflow && (event.amount ?? 0) > 0 && event.date <= today
        }
    }

    /// Everything open and overdue, or due within `days` of `today`, in the areas shown; then the
    /// chores with no day. Oldest first. `plan.tasks` should carry the live dates and ticks of linked
    /// reminders, and `cards` is the workspace as saved: the day bills are settled through is applied
    /// here. Overdue is `item.isLate(on: today)`.
    public static func items(plan: PlanData, cards: CardsWorkspace, areas: HubAreas = HubAreas(), today: String,
                             days: Int = soonDays) -> [OverdueItem] {
        items(home: plan.homeStatus, tasks: plan.tasks, repairs: plan.snags,
              finance: plan.financeWorkspace ?? FinanceWorkspace(), health: plan.healthWorkspace, cards: cards,
              holdings: plan.holdings, insurance: plan.insurance, today: today, days: days)
            .filter { areas.shows(category: $0.kind.category) }
    }

    static func items(home: HomeStatus?, tasks: [JourneyTask], repairs: [SnagItem], finance: FinanceWorkspace,
                      health: HealthWorkspace?, cards: CardsWorkspace, holdings: [HoldingSnapshot] = [],
                      insurance: InsurancePlan? = nil, today: String, days: Int = soonDays) -> [OverdueItem] {
        guard let start = HealthEngine.date(today),
              let last = HealthEngine.calendar.date(byAdding: .day, value: days, to: start) else { return [] }
        let end = HealthEngine.dateString(last)
        let roadmap = finance.roadmap.map { saved in
            var roadmap = saved
            roadmap.events = roadmapActions(saved, today: today)
            return roadmap
        }
        var result = Overdue.unmerged(home: home, tasks: tasks, repairs: repairs, roadmap: roadmap, tax: finance.taxYear,
                                      health: health, today: today)

        func add(_ kind: OverdueKind, _ id: String, _ title: String, _ day: String?, _ amount: Double? = nil,
                 estimated: Bool = false, late: Bool = false) {
            guard let day, HealthEngine.date(day) != nil, late || day >= today, day <= end else { return }
            result.append(OverdueItem(kind: kind, sourceID: id, title: title, date: day, amount: amount, estimated: estimated))
        }
        for (index, draw) in (home?.loan?.draws ?? []).enumerated() where draw.status != .drawn {
            add(.draw, draw.id, "Loan draw \(index + 1)", draw.plannedDate, draw.amount)
        }
        for unpaid in home?.loan?.account?.unpaidInterest ?? []
        where unpaid.entry.appliedOn >= today && unpaid.entry.appliedOn <= end {
            result.append(Overdue.interest(unpaid, day: unpaid.entry.appliedOn, today: today))
        }
        for question in home?.questions ?? [] where !question.resolved {
            add(.question, question.id, question.title, question.dueDate)
        }
        if let construction = home?.construction,
           construction.stages.isEmpty || construction.stages.contains(where: { $0.status != .complete }) {
            add(.constructionTarget, "target", "Construction target date", construction.targetDate)
        }
        for task in tasks where task.isOpen {
            add(.task, task.id, task.title, task.dueDate)
        }
        for repair in repairs where repair.status != .accepted {
            add(.repair, repair.id, repair.issue.isEmpty ? "Repair with no description" : repair.issue, repair.dueDate)
        }
        for event in roadmap?.events ?? [] {
            add(.roadmap, event.id, event.title, event.date, event.amount)
        }
        if let tax = finance.taxYear, !TaxPage.isEmpty(tax),
           let action = TaxEngine.estimate(tax, today: today)?.nextAction, case .dueBy(let day) = action.timing {
            add(.tax, tax.year, "Advance tax", day, action.amount)
        }
        if let health {
            for milestone in health.milestones where !milestone.completed {
                add(.checkpoint, milestone.id, milestone.title, HealthEngine.scheduledDate(for: milestone, in: health))
            }
        }

        // A bill past its date stays until the next statement closes, as Finance words it: Hub
        // cannot know it was paid. A total of zero or less leaves nothing to pay.
        let settled = cards.settled(through: finance.cardsSettledThrough)
        for profile in settled.profiles {
            guard let bill = CardSchedule.overdueBill(for: profile, statements: settled.statements, today: today,
                                                      settledThrough: settled.settledThrough) else { continue }
            result.append(OverdueItem(kind: .cardDue, sourceID: profile.id, title: "\(bill.nickname) card bill",
                                      date: bill.date, amount: bill.amountINR))
        }
        var named = Set<String>()
        for due in CardSchedule.upcoming(settled, today: today)
        where due.kind == .due && (due.amountINR.map { $0 > 0 } ?? true) && !named.contains(due.cardId) {
            named.insert(due.cardId)
            add(.cardDue, due.cardId, "\(due.nickname) card bill", due.date, due.amountINR, estimated: due.estimated)
        }

        // Bills typed into the balances sheet, for cards with no record of their own. A day of no card dues
        // clears them, as it clears the others.
        for card in finance.cards where card.outstanding.map({ $0 > 0 }) ?? true {
            guard let day = card.dueDate, finance.cardsSettledThrough.map({ day > $0 }) ?? true else { continue }
            let name = card.name.lowercased().hasSuffix("card") ? card.name : "\(card.name) card"
            add(.cardDue, typedCardPrefix + card.id, "\(name) bill", day, card.outstanding, late: true)
        }

        if let loan = home?.loan, loan.rateCheckIsDue(asOf: today) {
            add(.loanRate, "rate", "Check the loan rate", today)
        }

        // Money held for someone is asked for, not owed on a day, until a day to return it is set.
        for entry in finance.heldMoney ?? [] where entry.returnBy != nil {
            let settlement = HeldMoneyEngine.settlement(entry, payOn: today)
            guard settlement.amountToPay >= 1 else { continue }
            add(.held, entry.id, "Return money to \(entry.person)", entry.returnBy, settlement.amountToPay,
                estimated: settlement.isEstimate, late: true)
        }
        for lead in finance.jobSwitch?.leads ?? [] where lead.status != .rejected && lead.status != .skipped {
            let title = switch lead.status {
            case .interviewing: "Interview at \(lead.company)"
            case .offer: "Answer the offer from \(lead.company)"
            default: "Next step at \(lead.company)"
            }
            add(.jobStep, lead.id, title, lead.nextDate, late: true)
        }
        if let insurance { result += insuranceRows(insurance, today: today, end: end) }
        // The two chores Investments lists. They have no day, so they are never late.
        let unsorted = holdings.filter { $0.access == nil }.count
        if unsorted > 0 {
            result.append(OverdueItem(kind: .holdingsSort, sourceID: "sort",
                                      title: unsorted == 1 ? "Sort 1 holding" : "Sort \(unsorted) holdings", date: ""))
        }
        let old = holdings.filter { $0.isStale(today: today) }.count
        if old > 0 {
            result.append(OverdueItem(kind: .holdingsStale, sourceID: "old",
                                      title: old == 1 ? "Update 1 old value" : "Update \(old) old values", date: ""))
        }

        // From the saved roadmap: a line covers its to-dos whether or not it is one to list yet.
        let covered = Overdue.covered(Overdue.merged(result, home: home), roadmap: finance.roadmap)
        return Overdue.sorted(mergingRoadmap(covered.items, finance: finance, covering: covered.lines))
    }

    /// A call not yet done, a cover still to buy by a day, a renewal within 30 days, and a lien planned on
    /// an active term cover. Past days stay listed until the record changes, since nothing else says it was
    /// done. A renewal is also held to the window asked for, so Today's "this week" stays true.
    private static func insuranceRows(_ insurance: InsurancePlan, today: String, end: String) -> [OverdueItem] {
        var result: [OverdueItem] = []
        let notice = HealthEngine.date(today)
            .flatMap { HealthEngine.calendar.date(byAdding: .day, value: InsuranceCover.renewalNoticeDays, to: $0) }
            .map(HealthEngine.dateString) ?? today
        func add(_ kind: OverdueKind, _ id: String, _ title: String, _ day: String, _ amount: Double? = nil, by last: String) {
            guard HealthEngine.date(day) != nil, day <= last else { return }
            result.append(OverdueItem(kind: kind, sourceID: id, title: title, date: day, amount: amount))
        }
        if let call = insurance.advisorCall, !call.done {
            let who = call.who.trimmingCharacters(in: .whitespacesAndNewlines)
            add(.advisorCall, advisorCallID, who.isEmpty ? "Advisor call" : "Advisor call with \(who)", call.date, by: end)
        }
        for cover in insurance.covers {
            let holder = cover.holder.trimmingCharacters(in: .whitespacesAndNewlines)
            let what = cover.kind.phrase + (holder.isEmpty ? "" : " for \(holder)")
            let kind: OverdueKind = cover.kind.isTerm ? .termCoverDue : .coverDue
            switch cover.status {
            case .toBuy: add(kind, cover.id, "Buy \(what)", cover.dueDate, cover.yearlyPremium, by: end)
            case .active: add(kind, cover.id, "Renew \(what)", cover.dueDate, cover.yearlyPremium, by: min(end, notice))
            case .applied: break
            }
            if cover.kind.isTerm, cover.status == .active, cover.assignmentStatus == .planned {
                result.append(OverdueItem(kind: .coverLien, sourceID: cover.id,
                                          title: "Assign \(what) to \(cover.lenderName ?? "the lender")", date: ""))
            }
        }
        return result
    }

    /// The one advisor call a plan holds, as its to-do names it.
    public static let advisorCallID = "call"

    /// The roadmap often carries a line for a bill that Hub also knows from its own record. They are
    /// one payment: a card bill or the advance tax stays as the roadmap line, which can be ticked, and
    /// a month's loan interest stays as the interest, which can be recorded. A line already done or
    /// skipped takes the bill with it, unless a line names that bill in `covers`: then closing it leaves the
    /// bill to be recorded. `covering` are the lines that already stand for a record's to-do.
    private static func mergingRoadmap(_ items: [OverdueItem], finance: FinanceWorkspace,
                                       covering: Set<String>) -> [OverdueItem] {
        guard let events = finance.roadmap?.events else { return items }
        var result = items
        let named = Set(events.flatMap { ($0.covers ?? []).compactMap(\.ref) })
        func same(_ a: Double?, _ b: Double?) -> Bool {
            guard let a, let b else { return false }
            return abs(a - b) < 1
        }
        /// Folds `bill` into the roadmap line `event`: the line stays when it is listed, the bill goes
        /// when the line is closed, and both stay as they were when the line is neither.
        func fold(_ bill: OverdueItem, into event: RoadmapEvent) {
            let ref = TodoRef(kind: bill.kind, sourceID: bill.sourceID)
            if let at = result.firstIndex(where: { $0.kind == .roadmap && $0.sourceID == event.id }) {
                result[at] = result[at].covering(ref,
                                                 amount: result[at].amount == nil ? bill.amount : nil)
                result.removeAll { $0.id == bill.id }
            } else if !event.status.isOpen && !named.contains(ref) {
                result.removeAll { $0.id == bill.id }
            }
        }
        let outflows = events.filter { $0.direction == .outflow }
        for bill in items {
            switch bill.kind {
            case .tax:
                // Only a line made for the advance tax: a person can pick Tax for any line, and a
                // property tax of the same month once hid the bill. A line naming it is `covered`'s.
                if let event = outflows.first(where: {
                    $0.kind == .tax && $0.id.hasPrefix(TaxPage.advancePrefix) && $0.date.prefix(7) == bill.date.prefix(7)
                }) {
                    fold(bill, into: event)
                }
            case .cardDue:
                if let event = outflows.first(where: { $0.date == bill.date && same($0.amount, bill.amount) }) {
                    fold(bill, into: event)
                }
            case .loanInterest:
                guard let event = outflows.first(where: {
                    $0.status.isOpen && !covering.contains($0.id) && $0.date.prefix(7) == bill.date.prefix(7)
                        && same($0.amount, bill.amount)
                }), let at = result.firstIndex(where: { $0.id == bill.id }) else { continue }
                result[at] = result[at].covering(TodoRef(kind: .roadmap, sourceID: event.id))
                result.removeAll { $0.kind == .roadmap && $0.sourceID == event.id }
            default:
                continue
            }
        }
        return result
    }

    /// Today's one line: how much waits and when, with the noun, so the count is never bare. Chores
    /// with no day are not counted.
    public static func headline(_ items: [OverdueItem], today: String) -> String {
        let dated = items.filter { !$0.date.isEmpty }
        let overdue = dated.filter { $0.isLate(on: today) }.count
        let dueToday = dated.filter { $0.date == today }.count
        let later = dated.count - overdue - dueToday
        func things(_ count: Int) -> String { count == 1 ? "1 thing" : "\(count) things" }
        if overdue > 0 {
            let rest = dueToday + later
            return rest == 0 ? "\(things(overdue)) overdue." : "\(things(overdue)) overdue, \(rest) more due this week."
        }
        if dueToday > 0 {
            return later == 0 ? "\(things(dueToday)) due today." : "\(things(dueToday)) due today, \(later) more this week."
        }
        return later == 0 ? "Nothing due this week." : "\(things(later)) due this week."
    }
}
