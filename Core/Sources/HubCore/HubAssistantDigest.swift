import Foundation

/// The plain-text context Ask Hub sends with a question, one digest per section. Lines go in order
/// of importance and stop at the provider's character budget, so the small on-device model gets
/// the head of the same digest the hub gets whole. Free text from the plan is masked: any run that
/// looks like an account or card number keeps only its last 4 digits. Ids are kept as they are,
/// because actions name records by them.
public enum HubAssistantDigest {
    /// The contract's limit for the hub (`context` 0...12000).
    public static let hubBudget = 12_000
    /// About half the hub's, for Apple's Private Cloud Compute model.
    public static let privateCloudBudget = 6_000
    /// The on-device model's context is about 4,000 tokens, shared with the instructions and the answer.
    public static let onDeviceBudget = 2_500

    /// How many days of the money roadmap Finance sends.
    static let financeDays = 60
    /// How many days ahead Home and Summary look for payments and events.
    static let homeDays = 30
    /// How many of this month's roadmap items a limited roadmap keeps past its limit.
    static let monthCap = 10

    /// `now` gives the Now line (the time of day, which "today" alone cannot say); `catalog` lets
    /// Finance rank the cards as Which card does, and without it nothing is ranked.
    public static func build(_ section: HubAssistantSection, plan: PlanData, cards: CardsWorkspace? = nil,
                             catalog: CardRulesCatalog? = nil, reminders: (any LinkedReminderSource)? = nil,
                             today: String, now: Date, budget: Int) -> String {
        var lines = ["Today: \(HubAssistantMoment.displayDay(today)) (\(today)), \(HubCalendar.timeZoneName). Section: \(section.title).",
                     nowLine(now)]
        let todos = LinkedTasks.merge(plan.tasks, source: reminders).filter { $0.task.isOpen }
            .sorted { ($0.task.dueDate.isEmpty ? "9999" : $0.task.dueDate, $0.task.title) < ($1.task.dueDate.isEmpty ? "9999" : $1.task.dueDate, $1.task.title) }
        switch section {
        case .summary:
            // The loan sits on Summary too: asked there for the rate and the month's interest, Ask Hub
            // had nothing to answer from (on-phone review, Dec 2026). Its first line (rate, EMI) leads;
            // the rest follows the card dues, since the digest is cut from the end and the whole block
            // ahead of them pushed out checkpoints and card dues on the on-device limit (review, Dec 2026).
            // The rate-check line, second when there is one, leads with it: a check that is due must not
            // be among the first lines cut (review, Dec 2026).
            let loan = loanLines(plan, today: today)
            let loanHead = plan.homeStatus?.loan?.rateCheckedOn == nil ? 1 : 2
            lines += sprint(plan, today: today, short: true)
            lines += todoLines(Array(todos.prefix(5)), header: "Next to-dos")
            // The hub's budget has room for the whole month; below it the month stops at `monthCap`.
            lines += roadmapLines(plan, today: today, days: homeDays, limit: 5,
                                  monthCap: budget < hubBudget ? monthCap : nil)
            lines += loan.prefix(loanHead)
            lines += interestLines(plan)
            lines += checkpointLines(plan, today: today, limit: 3)
            lines += moveInLines(plan, short: true)
            lines += cardDueLines(cards, today: today, days: homeDays)
            lines += loan.dropFirst(loanHead)
        case .home:
            lines += houseLines(plan)
            lines += todoLines(todos, header: "Open to-dos")
            lines += loanLines(plan, today: today)
            lines += interestLines(plan)
            lines += paymentLines(plan, today: today)
            lines += moveInLines(plan, short: true)
        case .finance:
            lines += roadmapLines(plan, today: today, days: financeDays, limit: nil)
            lines += loanLines(plan, today: today)
            lines += interestLines(plan)
            lines += cardDueLines(cards, today: today, days: financeDays)
            let rest = financeCardLines(plan)
                + todoLines(todos.filter { $0.task.stage == .funds || $0.task.stage == .sanction }, header: "Money to-dos")
            let head = lines
            // Held money after the Money to-dos, and only the lines that fit whole: a held line that
            // pushed out the loan lines, a card balance or a to-do whose id actions need, or that brought
            // in the left-out note, would cost more than it tells.
            var held = heldLines(plan, today: today)
            while !held.isEmpty && !fitsWhole(head + rest + held, budget: budget) { held.removeLast() }
            let tail = rest + held
            // Two cards a spend when the whole digest fits, else the best one, said in the header, else
            // none: a ranking that does not fit whole would push out card balances and Money to-dos,
            // whose ids actions need (review, Dec 2026).
            let advice = cards.flatMap { cards in catalog.map { CardAdvisor.adviseAll(workspace: cards, catalog: $0, today: today) } } ?? []
            let rankings: [[String]] = [whichCardLines(advice, top: 2), whichCardLines(advice, top: 1)]
            let ranking = rankings.first { fitsWhole(head + $0 + tail, budget: budget) } ?? []
            lines += ranking + tail
        case .health:
            lines += sprint(plan, today: today, short: false)
            lines += checkpointLines(plan, today: today, limit: nil)
        case .moveIn:
            lines += moveInLines(plan, short: false)
        }
        return fit(lines, budget: budget)
    }

    /// Whether `fit` keeps every line: it reserves room for its left-out note, so a plain length
    /// check could pass a digest that `fit` then cuts.
    static func fitsWhole(_ lines: [String], budget: Int) -> Bool {
        fit(lines, budget: budget) == lines.joined(separator: "\n")
    }

    /// Keeps whole lines while they fit, then says how many were left out.
    static func fit(_ lines: [String], budget: Int) -> String {
        var kept: [String] = []
        var used = 0
        for (index, line) in lines.enumerated() {
            let cost = line.count + (kept.isEmpty ? 0 : 1)
            let note = "[\(lines.count - index) more lines left out to fit]"
            let reserve = index == lines.count - 1 ? 0 : note.count + 1
            guard used + cost + reserve <= budget else {
                let remaining = lines.count - index
                let marker = "[\(remaining) more line\(remaining == 1 ? "" : "s") left out to fit]"
                if used + marker.count + 1 <= budget { kept.append(marker) }
                break
            }
            kept.append(line)
            used += cost
        }
        return kept.joined(separator: "\n")
    }

    // MARK: Masking

    private static let longDigits = try! NSRegularExpression(pattern: #"\d{9,}"#)
    private static let groupedCard = try! NSRegularExpression(pattern: #"\b\d{4}(?:[ -]\d{4}){2,3}\b"#)

    /// Card and account numbers down to their last 4 digits: nine or more digits in a row, or
    /// card-style groups of four. Dates (8 digits with hyphens) and grouped rupee amounts never match.
    public static func mask(_ text: String) -> String {
        // First the statement rules for card numbers: 15 and 14 digit ones, and groups split by dots
        // or wide gaps, matched neither pattern below (2026-12-27).
        var result = maskingCardNumbers(text, mask: "••••", leavingMasked: true).0
        for pattern in [groupedCard, longDigits] {
            let matches = pattern.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                guard let range = Range(match.range, in: result) else { continue }
                let digits = result[range].filter(\.isNumber)
                result.replaceSubrange(range, with: "••••" + String(digits.suffix(4)))
            }
        }
        return result
    }

    /// One line of free text from the plan: masked, newlines folded, cut to `limit`.
    static func clean(_ text: String?, limit: Int = 160) -> String {
        let folded = (text ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " / ")
        return HubAssistantValidator.clip(mask(folded), limit)
    }

    // MARK: Amounts

    /// "₹28,537": the app's one rupee voice. It was "Rs 28,537" until 3.2; the hub's model reads either, and
    /// with the sign here its answers quote amounts the way every screen shows them.
    static func rupees(_ value: Double) -> String { Rupees.text(value) }

    static func day(_ ymd: String) -> String {
        HealthEngine.date(ymd) == nil ? ymd : "\(ymd) (\(HubAssistantMoment.weekday(ymd)))"
    }

    /// "Now: Sun 6 Dec 2026, 16:34", in the Today line's zone.
    static func nowLine(_ now: Date) -> String {
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: now)
        return "Now: \(HubAssistantMoment.displayDay(HealthEngine.dateString(now))), "
            + String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The last day of `ymd`'s month.
    static func monthEnd(_ ymd: String) -> String {
        guard let date = HealthEngine.date(ymd),
              let interval = HealthEngine.calendar.dateInterval(of: .month, for: date),
              let last = HealthEngine.calendar.date(byAdding: .day, value: -1, to: interval.end) else { return ymd }
        return HealthEngine.dateString(last)
    }

    public static func addingDays(_ days: Int, to ymd: String) -> String {
        guard let date = HealthEngine.date(ymd),
              let later = HealthEngine.calendar.date(byAdding: .day, value: days, to: date) else { return ymd }
        return HealthEngine.dateString(later)
    }

    // MARK: Home

    static func houseLines(_ plan: PlanData) -> [String] {
        guard let status = plan.homeStatus else { return ["House: no status in the plan yet."] }
        let headline = clean(status.headline, limit: 240)
        var lines = ["House (as of \(status.asOf))" + (headline.isEmpty ? "" : ": \(headline)")]
        if let phase = status.phases.first(where: { $0.status == .current }) {
            lines.append("Current phase: \(clean(phase.title))")
        }
        return lines
    }

    static func todoLines(_ todos: [LinkedTask], header: String) -> [String] {
        guard !todos.isEmpty else { return ["\(header): none open."] }
        return ["\(header) (todoID; reminderID when linked to Apple Reminders):"] + todos.map { linked in
            let task = linked.task
            var line = "- todoID \(task.id): \(clean(task.title)); due \(task.dueDate.isEmpty ? "no date" : day(task.dueDate))"
            if let id = HubAssistantTargets.cleanID(task.reminderID) {
                line += "; reminderID \(id)"
                if linked.isLive, let notes = linked.notesPreview { line += "; reminder notes: \(clean(notes, limit: 120))" }
            }
            // The live check's last answer, so Ask Hub can say where the application stands and how fresh
            // that is; the application number itself stays out.
            if let check = task.liveCheck, check.kind.isSupported, let result = check.lastResult {
                let checked = TaskLiveCheck.date(result.checkedAt).map { day(HealthEngine.dateString($0)) } ?? clean(result.checkedAt)
                // A land record says whether the person is listed and their own share; no other owner is in it.
                let share = check.kind == .mpBhulekhOwnerRecord ? result.ownerShare.map { ", share \(clean($0))" } ?? "" : ""
                line += "; \(check.kind.sourceName) status: \(clean(result.plainSummary))\(share) (checked \(checked))"
            }
            return line
        }
    }

    /// The rate is the one in force today; a floating loan's sanction rate and its change follow, so
    /// Ask Hub never quotes the sanction rate as current.
    static func loanLines(_ plan: PlanData, today: String) -> [String] {
        guard let loan = plan.homeStatus?.loan else { return [] }
        // A rate or EMI of 0 is one the owner has not entered, and Ask Hub must not read it out as nought.
        var rate = loan.rate(on: today) > 0 ? "\(loan.rate(on: today))% a year" : "rate not set"
        if let change = loan.rateChange(on: today) {
            rate += " (sanctioned at \(loan.annualRate)%, \(change.annualRate)% since \(day(change.effectiveFrom)))"
        } else if loan.statedRate != nil {
            rate += " (the sanction's rate)"
        }
        if let next = loan.sortedRateChanges.first(where: { $0.effectiveFrom > today }) {
            rate += ", \(next.annualRate)% from \(day(next.effectiveFrom))"
        }
        var lines = ["Home loan: \(clean(loan.lender, limit: 60)), sanctioned \(rupees(loan.sanctionedAmount)) on \(loan.sanctionedOn), "
                     + "\(rate), EMI \(loan.statedEMI.map(rupees) ?? "not set") from \(day(loan.firstEMIDate)), "
                     + "\(loan.moratoriumMonths)-month moratorium."]
        if let checked = loan.rateCheckedOn {
            lines.append("Loan rate last checked with the lender on \(day(checked))"
                         + (loan.rateCheckIsDue(asOf: today) ? "; a check is due." : "."))
        }
        if let account = loan.account {
            lines.append("Loan account statement of \(account.asOf): outstanding \(rupees(account.outstanding)).")
        }
        // The same figures as Loan & draws (HomeStatusSummary): only draws marked drawn count, and with
        // none drawn yet the total is zero, not nil, so the line waits for the first draw.
        if let status = plan.homeStatus {
            let summary = HomeStatusSummary(status: status, payments: plan.payments, today: today)
            if let drawn = summary.drawnTotal, drawn > 0 {
                lines.append("Drawn so far \(rupees(drawn)) of \(rupees(loan.sanctionedAmount)) sanctioned.")
            }
        }
        // The one figure every page shows for the month (LoanPlan), so an answer cannot quote another.
        if let interest = LoanPlan(loan: loan, finance: plan.financeWorkspace, today: today).interestThisMonth, interest.amount > 0 {
            lines.append(interest.isBank ? "This month's loan interest: \(rupees(interest.amount)), as the bank applied it."
                         : "This month's loan interest: about \(rupees(interest.amount.rounded())) (an estimate).")
        }
        let planned = loan.draws.filter { $0.status != .drawn }
        for draw in planned.prefix(3) {
            lines.append("- Planned loan draw \(rupees(draw.amount)) on \(draw.plannedDate.isEmpty ? "no date" : day(draw.plannedDate)).")
        }
        return lines
    }

    static func interestLines(_ plan: PlanData) -> [String] {
        let entries = plan.homeStatus?.loan?.account?.interest ?? []
        guard !entries.isEmpty else { return [] }
        let unpaid = entries.filter { !$0.isPaid }.sorted { $0.appliedOn < $1.appliedOn }
        let lastPaid = entries.filter(\.isPaid).max { $0.appliedOn < $1.appliedOn }
        var lines = ["Loan interest (interestID; the bank applies it on the last day of each month):"]
        if let lastPaid {
            lines.append("- last paid: interestID \(lastPaid.id), \(rupees(lastPaid.amount)) applied \(lastPaid.appliedOn), paid \(lastPaid.paidOn ?? "")")
        }
        lines += unpaid.map { "- UNPAID: interestID \($0.id), \(rupees($0.amount)) applied \(day($0.appliedOn))" }
        if unpaid.isEmpty { lines.append("- nothing unpaid") }
        return lines
    }

    static func paymentLines(_ plan: PlanData, today: String) -> [String] {
        let payments = plan.payments.filter { !$0.paid }.sorted { $0.date < $1.date }
        let horizon = addingDays(homeDays, to: today)
        let roadmap = (plan.financeWorkspace?.roadmap?.events ?? [])
            .filter { $0.status.isOpen && $0.direction == .outflow && $0.date >= today && $0.date <= horizon }
            .sorted { $0.date < $1.date }
        guard !payments.isEmpty || !roadmap.isEmpty else { return ["Upcoming payments: none recorded in the next \(homeDays) days."] }
        var lines = ["Upcoming payments:"]
        lines += payments.prefix(5).map { "- \(clean($0.title)): \(rupees($0.grossAmount)) due \($0.date.isEmpty ? "no date" : day($0.date))" }
        lines += roadmap.prefix(5).map { "- \(clean($0.title)): \($0.amount.map(rupees) ?? "amount unknown") on \(day($0.date))" }
        return lines
    }

    // MARK: Finance

    /// A 30 or 60 day window always reaches the month's end, so a Summary digest that stopped at 30 Dec
    /// and missed an item on the 31st (on-phone review, Dec 2026) was cut by its five-item limit. The
    /// month's open items now stay past the limit, up to `monthCap` when one is given, so the first of
    /// a busy month does not crowd out what follows on a small budget; the month's loan items stay past
    /// the cap too, by kind `emi` (the kind the bundled plans give the loan's monthly payment; an item
    /// recorded under another kind is not singled out). A cap that leaves items out says how many, so
    /// the assistant does not read the list as the whole month (review, Dec 2026).
    static func roadmapLines(_ plan: PlanData, today: String, days: Int, limit: Int?, monthCap: Int? = nil) -> [String] {
        guard let roadmap = plan.financeWorkspace?.roadmap else { return [] }
        let horizon = addingDays(days, to: today), monthEnd = monthEnd(today)
        var events = RoadmapEngine.sorted(roadmap.events).filter { $0.status.isOpen && $0.date >= today && $0.date <= horizon }
        var unlisted = 0
        if let limit {
            let thisMonth = events.prefix { $0.date <= monthEnd }
            let kept = events.prefix(max(limit, min(thisMonth.count, monthCap ?? thisMonth.count)))
            let loanItems = thisMonth.dropFirst(kept.count).filter { $0.kind == .emi }
            unlisted = max(thisMonth.count - kept.count - loanItems.count, 0)
            events = Array(kept) + loanItems
        }
        guard !events.isEmpty else { return ["Money roadmap: nothing open in the next \(days) days."] }
        let more = unlisted == 0 ? [] : ["- +\(unlisted) more open item\(unlisted == 1 ? "" : "s") this month, not listed to fit."]
        return ["Money roadmap, next \(days) days (open items):"] + events.map { event in
            let sign = event.direction == .inflow ? "in" : event.direction == .outflow ? "out" : "note"
            let amount = event.amount.map(rupees) ?? "amount unknown"
            let state = event.status == .toConfirm ? ", to confirm" : ""
            return "- \(day(event.date)) \(clean(event.title)): \(sign) \(amount)\(state)"
        } + more
    }

    static func cardDueLines(_ cards: CardsWorkspace?, today: String, days: Int) -> [String] {
        guard let cards else { return [] }
        let horizon = addingDays(days, to: today)
        let lastFour = Dictionary(cards.profiles.map { ($0.id, $0.last4) }, uniquingKeysWith: { first, _ in first })
        let dues = CardSchedule.upcoming(cards, today: today).filter { $0.kind == .due && $0.date <= horizon }
        guard !dues.isEmpty else { return [] }
        return ["Card payments due:"] + dues.map { item in
            let ending = (lastFour[item.cardId] ?? nil).map { " ending \(String($0.filter(\.isNumber).suffix(4)))" } ?? ""
            let amount = item.amountINR.map(rupees) ?? "amount not known yet"
            return "- \(clean(item.nickname, limit: 60))\(ending): \(amount) due \(day(item.date))\(item.estimated ? " (estimated date)" : "")"
        }
    }

    /// Which card's ranking (CardAdvisor, as the Which card screen shows it): per spend, the best
    /// `top` cards with what ₹100 earns. Nicknames are plan text, so they are masked like the rest.
    static func whichCardLines(_ advice: [CardAdvice], top: Int) -> [String] {
        let ranked = advice.filter { !$0.best.isEmpty }
        guard !ranked.isEmpty else { return [] }
        let header = "Which card for ₹100 of spend today, after caps used this cycle (\(top >= 2 ? "top two" : "best card only, to fit")):"
        return [header] + ranked.map { item in
            "- \(item.spendType.rawValue.replacingOccurrences(of: "-", with: " ")): " + item.best.prefix(top).map { option in
                let route = option.route.map { " via \($0.rawValue.replacingOccurrences(of: "-", with: " "))" } ?? ""
                return "\(clean(option.nickname, limit: 60))\(route) \(option.valuePer100INR.map(rupees) ?? "value not known")"
            }.joined(separator: "; ")
        }
    }

    /// One line per person whose money sits in the owner's account (HeldMoney), worked out to pay today. The
    /// interest is what is still owed of it after tax, so the two figures answer "how much, and how much of
    /// that is interest".
    static func heldLines(_ plan: PlanData, today: String) -> [String] {
        (plan.financeWorkspace?.heldMoney ?? []).map { entry in
            let result = HeldMoneyEngine.settlement(entry, payOn: today)
            let interest = max(result.interestNet - result.interestPaid, 0)
            let estimate = result.months.contains { $0.source != .credited } ? " (an estimate)" : ""
            return "Held for \(clean(entry.person, limit: 60)): \(HeldMoneyText.rupees(result.amountToPay)) to pay today, "
                + "of which interest \(HeldMoneyText.rupees(interest)) after tax\(estimate)."
        }
    }

    static func financeCardLines(_ plan: PlanData) -> [String] {
        let cards = (plan.financeWorkspace?.cards ?? []).filter { $0.outstanding != nil || $0.dueDate != nil }
        guard !cards.isEmpty else { return [] }
        return ["Card balances recorded in the plan:"] + cards.map {
            "- \(clean($0.name, limit: 60)): \($0.outstanding.map(rupees) ?? "balance unknown"), due \($0.dueDate.map(day) ?? "no date")"
        }
    }

    // MARK: Health

    static func sprint(_ plan: PlanData, today: String, short: Bool) -> [String] {
        guard let health = plan.healthWorkspace, HealthEngine.date(health.startDate) != nil,
              let now = HealthEngine.date(today) else { return ["Health sprint: not set up."] }
        let dayNumber = HealthEngine.dayNumber(in: health, on: now) ?? 0
        let end = HealthEngine.endDate(in: health) ?? "unknown"
        var lines: [String]
        if dayNumber < 1 {
            lines = ["Health sprint: starts \(day(health.startDate)), \(health.durationDays) days, ends \(end)."]
        } else if dayNumber > health.durationDays {
            lines = ["Health sprint: ended \(end) (started \(health.startDate))."]
        } else {
            lines = ["Health sprint: day \(dayNumber) of \(health.durationDays) (day 1 \(day(health.startDate)), last day \(day(end)))."]
        }
        let todays = HealthEngine.habits(in: health, on: now)
        lines.append(todays.isEmpty ? "Today's plan: nothing scheduled."
                     : "Today's plan: " + todays.map { "\($0.time.isEmpty ? "any time" : $0.time) \(clean($0.title, limit: 60))" }.joined(separator: "; "))
        guard !short else { return lines }
        let blocks = health.habits.filter(\.enabled).sorted { ($0.time, $0.title) < ($1.time, $1.title) }
        if !blocks.isEmpty {
            lines.append("This week's plan blocks (each repeats on the days shown):")
            lines += blocks.map { habit in
                let days = habit.weekdays.isEmpty ? "daily" : habit.weekdays.sorted { (($0 + 5) % 7) < (($1 + 5) % 7) }
                    .map(HubAssistantMoment.weekdayName).joined(separator: " ")
                let length = habit.durationMinutes.map { ", \($0) min" } ?? ""
                return "- \(habit.time.isEmpty ? "any time" : habit.time) \(clean(habit.title, limit: 80))\(length), \(days)"
            }
        }
        return lines
    }

    static func checkpointLines(_ plan: PlanData, today: String, limit: Int?) -> [String] {
        guard let health = plan.healthWorkspace else { return [] }
        let dated = health.milestones.filter { !$0.completed }
            .compactMap { milestone in HealthEngine.scheduledDate(for: milestone, in: health).map { (milestone, $0) } }
            .sorted { $0.1 < $1.1 }
        let overdue = dated.filter { $0.1 < today }
        var upcoming = dated.filter { $0.1 >= today }
        if let limit { upcoming = Array(upcoming.prefix(limit)) }
        guard !overdue.isEmpty || !upcoming.isEmpty else { return ["Health checkpoints: none open."] }
        func line(_ pair: (HealthMilestone, String), _ prefix: String) -> String {
            let (milestone, date) = pair
            var text = "- \(prefix)\(clean(milestone.title, limit: 80)) on \(day(date))\(milestone.time.isEmpty ? "" : " \(milestone.time)")"
            if let id = HubAssistantTargets.cleanID(milestone.reminderID) { text += "; reminderID \(id)" }
            if let id = HubAssistantTargets.cleanID(milestone.calendarEventID) { text += "; eventID \(id)" }
            return text
        }
        return ["Health checkpoints (reminderID / eventID when linked):"]
            + overdue.prefix(limit ?? overdue.count).map { line($0, "OVERDUE: ") } + upcoming.map { line($0, "") }
    }

    // MARK: Move-in

    static func moveInLines(_ plan: PlanData, short: Bool) -> [String] {
        guard let moveIn = plan.moveIn, !moveIn.items.isEmpty else { return ["Move-in list: empty."] }
        if short {
            return ["Move-in list for \(moveIn.month): " + moveIn.itemsToBuy.map { clean($0.title, limit: 40) }.joined(separator: ", ")]
        }
        var lines = ["Move-in list for \(moveIn.month)\(moveIn.city.isEmpty ? "" : " in \(clean(moveIn.city, limit: 40))"):"]
        let totals = moveIn.totals
        if let budget = totals.budgetINR {
            lines.append("Total budget \(rupees(budget)) (\(totals.itemsWithoutBudget) items without a budget).")
        }
        for group in moveIn.groups {
            lines.append("\(clean(group.category, limit: 40)):")
            lines += group.items.map { item in
                // An item the house already has has no budget or price to tell; the walkthrough note says why.
                var text = "- \(clean(item.title, limit: 60)): \(item.status == .inHouse ? "already in the house" : item.status.rawValue)"
                if item.status != .inHouse, let budget = item.budgetINR { text += ", budget \(rupees(budget))" }
                if item.status != .inHouse, let price = item.priceINR { text += ", quoted or paid \(rupees(price)) (the price that counts)" }
                if item.status == .inHouse {
                    // No price tells anything for what the house already has.
                } else if let chosen = item.chosenOption {
                    text += ", chosen \(clean(chosen.name, limit: 50))\(chosen.priceINR.map { " at \(rupees($0))" } ?? "")"
                } else if let cheapest = item.cheapestVerifiedOption, let price = cheapest.priceINR {
                    text += ", cheapest checked option \(rupees(price))"
                }
                if let seenAt = item.seenAt { text += ", seen in the walkthrough at \(HouseWalkthrough.clock(seenAt))" }
                if let note = item.houseNote, !clean(note, limit: 1).isEmpty { text += ", walkthrough: \(clean(note, limit: houseNoteChars))" }
                return text
            }
        }
        return lines + walkthroughLines(moveIn)
    }

    /// Each walkthrough note is cut to this many characters in the digest; the item's full note stays in the plan.
    static let houseNoteChars = 160

    /// The walkthrough after the items, so the on-device limit cuts it first: what each room shows
    /// and what was looked for and not seen. Room ids are not sent, since no action names a room.
    static func walkthroughLines(_ plan: MoveInPlan) -> [String] {
        guard let walkthrough = plan.walkthrough, !walkthrough.rooms.isEmpty else { return [] }
        var lines = ["House walkthrough video, recorded \(walkthrough.recordedOn), rooms in order:"]
        for room in walkthrough.rooms {
            var text = "- \(clean(room.name, limit: 40)) (from \(HouseWalkthrough.clock(room.startSeconds)))"
            if !room.present.isEmpty { text += "; seen: " + room.present.prefix(8).map { clean($0, limit: 40) }.joined(separator: ", ") }
            if !room.missing.isEmpty { text += "; not seen: " + room.missing.prefix(8).map { clean($0, limit: 40) }.joined(separator: ", ") }
            lines.append(text)
        }
        return lines
    }
}

/// The instructions every provider gets with an Ask Hub question.
public enum HubAssistantPrompt {
    public static func instructions(section: HubAssistantSection, today: String, actions: [HubActionKind]) -> String {
        """
        You are Hub, the owner's planning assistant for the \(section.title) section of his Hub app. \
        Today is \(HubAssistantMoment.displayDay(today)) (\(today)), \(HubCalendar.timeZoneName) (\(HubCalendar.timeZone.identifier)).
        Answer only from the context you are given; say plainly when the context does not hold the answer. \
        Never invent amounts, dates or ids. Keep the answer short, plain text, no markdown.
        Propose actions only when the owner asked for a change; otherwise return no actions. \
        Nothing changes until the owner taps Apply on each one.
        Allowed actions (use the ids exactly as they appear in the context): \
        \(actions.map(\.signature).joined(separator: "; ")).
        Dates are "YYYY-MM-DD" or "YYYY-MM-DDTHH:MM" in \(HubCalendar.timeZoneName); amounts are rupees as numbers. \
        Each action has a one-line "why". At most \(HubAssistantValidator.maximumActions) actions.
        """
    }

    public static func prompt(question: String, context: String) -> String {
        "Context:\n\(context)\n\nQuestion: \(question)"
    }
}
