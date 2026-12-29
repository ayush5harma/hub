import Foundation

/// One line of the sheet's Snapshot tab. Every field is text, as a person reads it.
public struct LedgerSnapshotRow: Codable, Equatable, Sendable {
    public var area: String
    public var section: String
    public var item: String
    public var value: String
    /// The day the figure was true, YYYY-MM-DD; empty when the app shows no date for it.
    public var asOf: String
    public var note: String

    public init(area: String, section: String, item: String, value: String, asOf: String = "", note: String = "") {
        self.area = area; self.section = section; self.item = item; self.value = value; self.asOf = asOf; self.note = note
    }
}

/// The figures the screens show, as rows assistants can read. Each section asks the engine its screen asks,
/// so the sheet cannot disagree with the app; a figure the app does not know has no row. Documents, account
/// and card numbers, references, addresses, body measurements and medication names are never read here, and
/// every name or title someone typed goes through `name` first.
public enum LedgerSnapshot {
    /// The script refuses more.
    public static let maxRows = 200
    private static let maxText = 200
    public static let olderScriptNotice = "The sheet's script is older than this app, so the figures were not written. "
        + "Paste the new Code.gs into the sheet and deploy a new version."
    /// After a disconnect that could not empty the tab: the phone can no longer reach the sheet.
    public static let leftBehindNotice = "Hub could not empty the sheet's Snapshot tab, so any figures written there are "
        + "still in it. Deleting the Snapshot tab in the sheet removes them."

    /// `cards` as they are saved; `areas` are the parts of the app left switched on, and a part that is
    /// switched off is not written.
    public static func rows(plan: PlanData, cards: CardsWorkspace, today: String,
                            areas: HubAreas = HubAreas()) -> [LedgerSnapshotRow] {
        var rows: [LedgerSnapshotRow] = []
        if areas.shows(.money) { rows += bank(plan, today: today) + handCards(plan) }
        if areas.shows(.investments) { rows += investments(plan, today: today) }
        if areas.shows(.tax) { rows += tax(plan, today: today) }
        if areas.shows(.cards) {
            rows += cardBills(cards.settled(through: plan.financeWorkspace?.cardsSettledThrough), plan, today: today)
        }
        if areas.shows(.heldMoney) { rows += held(plan, today: today) }
        if areas.shows(.jobSwitch) { rows += jobSwitch(plan, today: today) }
        if areas.shows(.home) { rows += construction(plan, today: today) }
        if areas.shows(.home) || areas.shows(.homeLoan) { rows += loan(plan, today: today) + draws(plan) }
        if areas.shows(.homeLoan) { rows += payoff(plan, today: today) }
        if areas.shows(.home) { rows += ownership(plan) + moveIn(plan) }
        if areas.shows(.health) { rows += sprint(plan, today: today) + week(plan) + checkpoint(plan, today: today) }
        return capped(masking(identifiers(plan), in: rows))
    }

    /// Past the cap the longest list loses its last rows first, so no part of the app goes missing, and the
    /// last line says how many were left out.
    private static func capped(_ rows: [LedgerSnapshotRow]) -> [LedgerSnapshotRow] {
        guard rows.count > maxRows else { return rows }
        var kept = rows
        while kept.count >= maxRows {
            let lists = Dictionary(grouping: kept.indices) { [kept[$0].area, kept[$0].section] }.values
            // The index settles a tie, so two syncs of one plan write the same rows.
            guard let index = lists.max(by: { ($0.count, $0.last ?? 0) < ($1.count, $1.last ?? 0) })?.last else { break }
            kept.remove(at: index)
        }
        return kept + [line("Snapshot", "Limit", "Rows left out", "\(rows.count - kept.count)",
                            note: ["the tab holds \(maxRows) rows"])]
    }

    /// References and addresses the plan holds in fields of their own, which a title can repeat.
    private static func identifiers(_ plan: PlanData) -> [String] {
        let checks = plan.tasks.compactMap(\.liveCheck)
        return ([plan.propertyAddress] + checks.map(\.reference) + checks.compactMap { $0.lastResult?.caseNumber })
            // Anything shorter is a word or a figure that other rows hold by chance.
            .filter { $0.count >= 6 }
    }

    private static func masked(_ secrets: [String], in text: String) -> String {
        secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "[id]", options: .caseInsensitive) }
    }

    private static func masking(_ secrets: [String], in rows: [LedgerSnapshotRow]) -> [LedgerSnapshotRow] {
        rows.map { row in
            var row = row
            row.item = masked(secrets, in: row.item); row.value = masked(secrets, in: row.value)
            row.note = masked(secrets, in: row.note)
            return row
        }
    }

    /// A name or title, typed by hand or read from a file. Four or more digits together in one are more likely
    /// the end of an account or card number, a folio or a weight than anything a reader needs. The whole
    /// identifiers are masked first, or their digits would go and leave the rest behind.
    private static func name(_ text: String, _ plan: PlanData) -> String {
        clean(masked(identifiers(plan), in: text))
            .replacingOccurrences(of: "[0-9]{4,}", with: "[number]", options: .regularExpression)
    }

    /// Two rows of one name are told apart by a count.
    private static func numbered(_ name: String, _ seen: inout [String: Int]) -> String {
        seen[name, default: 0] += 1
        let count = seen[name, default: 1]
        return count == 1 ? name : "\(name) (\(count))"
    }

    // MARK: Text

    /// Whole rupees with Indian grouping, the voice of the agenda's amounts.
    static func rupees(_ value: Double) -> String {
        "Rs " + value.formatted(.number.locale(Locale(identifier: "en_IN")).precision(.fractionLength(0)))
    }

    /// Every number straight after the word for a survey number: the word, an optional "number" and
    /// punctuation, then a number or a list of them. "[id]" counts as one, for a list whose first number
    /// the record already masked. A sum written straight after the word goes too, which is accepted.
    private static let surveyNumbers: String = {
        let word = #"(?:khasra|खसरा|survey)(?!\p{L})\s*(?:(?:numbers?|nos?|नं|क्रमांक)(?!\p{L})\.?)?[\s:\-]*"#
        let number = #"(?:\[id\]|[0-9]+(?:/[0-9]+)*)"#
        let joint = #"(?:\s*[,&]\s*|\s+(?:and|व|एवं)\s+)"#
        return "(?i)(\(word))\(number)(?:\(joint)\(number))*"
    }()

    /// Titles and names are typed by hand or read from files, so anything shaped like an account or card
    /// number, a PAN, an email address or a link is masked before it leaves the phone.
    static func clean(_ text: String) -> String {
        var result = text
        // An office's numbers are also known by their shape, because a title can repeat one after the to-do
        // that held it was deleted: RCMS case and application numbers, and a survey number after its word.
        for (pattern, mask) in [(#"https?://\S+"#, "[link]"), (#"\S+@\S+\.\S+"#, "[email]"),
                                (#"(?<![0-9])[0-9]{1,8}/\p{L}[\p{L}\p{M}]{0,5}-[0-9]{1,3}/(?:19|20)[0-9]{2}(?:-[0-9]{2,4})?"#, "[id]"),
                                (#"\b[0-9]{4,}-[A-Z]{2,6}-[0-9]{4,}\b"#, "[id]"),
                                (surveyNumbers, "$1[id]"),
                                (#"\b[A-Z]{5}[0-9]{4}[A-Z]\b"#, "[id]"), (#"[0-9](?:[ -]?[0-9]){8,}"#, "[number]")] {
            result = result.replacingOccurrences(of: pattern, with: mask, options: .regularExpression)
        }
        return String(result.prefix(maxText))
    }

    private static func day(_ text: String?) -> String {
        text.flatMap { HeldDay.number($0) == nil ? nil : $0 } ?? ""
    }

    private static func line(_ area: String, _ section: String, _ item: String, _ value: String,
                             asOf: String? = nil, note: [String?] = []) -> LedgerSnapshotRow {
        LedgerSnapshotRow(area: area, section: section, item: clean(item), value: clean(value), asOf: day(asOf),
                          note: clean(note.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "; ")))
    }

    /// No row for an amount that is not known.
    private static func money(_ area: String, _ section: String, _ item: String, _ amount: Double?,
                              asOf: String? = nil, note: [String?] = []) -> [LedgerSnapshotRow] {
        guard let amount, amount.isFinite else { return [] }
        return [line(area, section, item, rupees(amount), asOf: asOf, note: note)]
    }

    // MARK: Finance

    static func bank(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let finance = plan.financeWorkspace else { return [] }
        var rows = money("Finance", "Bank", "Bank balance", finance.bankCash, asOf: finance.asOf)
        // Two accounts at one bank are told apart by a count: their numbers stay on the phone.
        var seen: [String: Int] = [:]
        for account in finance.accounts ?? [] {
            rows += money("Finance", "Bank", numbered(name(account.bank, plan), &seen), account.balance, asOf: account.asOf)
        }
        if let roadmap = finance.roadmap {
            if let trough = RoadmapEngine.lowestAhead(roadmap, today: today) {
                rows += money("Finance", "Bank", "Lowest balance ahead", trough.balance, asOf: roadmap.openingBalance?.asOf,
                              note: ["on \(trough.date)", trough.isBelowFloor ? "below the reserve" : nil,
                                     trough.unknownAmountCount > 0 ? "some amounts are not set" : nil])
            }
            rows += money("Finance", "Bank", "Reserve floor", roadmap.reserveFloor)
        }
        return rows
    }

    /// The hand-kept card list under Accounts, card dues and notes.
    static func handCards(_ plan: PlanData) -> [LedgerSnapshotRow] {
        (plan.financeWorkspace?.cards ?? []).flatMap { card in
            money("Finance", "Card dues noted", name(card.name, plan), card.outstanding,
                  note: [card.dueDate.flatMap { day($0).isEmpty ? nil : "due \($0)" }])
        }
    }

    static func investments(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        let summary = HoldingsSummary(plan.holdings, today: today)
        var rows = money("Finance", "Investments", "All investments", summary.total, asOf: summary.oldestAsOf)
        for section in summary.sections {
            rows += money("Finance", "Investments", section.group.title, section.total, note: ["total"])
            for holding in section.holdings {
                rows += money("Finance", "Investments", name(holding.name, plan), holding.value, asOf: holding.asOf,
                              note: [section.group.title,
                                     holding.availableOn.flatMap { day($0).isEmpty ? nil : "available \($0)" }])
            }
        }
        return rows
    }

    /// Only the tax year today falls in: an earlier year's record would read as this year's.
    static func tax(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let record = plan.financeWorkspace?.taxYear, record.year == TaxPage.taxYear(containing: today),
              !TaxPage.isEmpty(record), let estimate = TaxEngine.estimate(record, today: today) else { return [] }
        let figures = TaxPage.headline(record, estimate)
        let asOf = TaxPage.oldestAsOf(record)
        let year = "tax year \(record.year), an estimate"
        func tax(_ item: String, _ amount: Double?, _ note: String? = nil) -> [LedgerSnapshotRow] {
            money("Finance", "Tax", item, amount, asOf: asOf, note: [year, note])
        }
        var rows = tax("Total tax for the year", figures.totalTax)
        rows += tax("Taken from salary by March", figures.fromSalary)
        rows += tax("Taken from salary so far", figures.salaryCutSoFar, figures.salaryAsOfMonth.map { "to \($0)" })
        rows += tax(figures.paidByOthersToo ? "Paid by you or cut by others" : "Already paid by you", figures.paidBesides)
        rows += tax("Tax left to pay", figures.leftToPay)
        if figures.refundDue >= 0.5 { rows += tax("Refund due", figures.refundDue) }
        if estimate.instalments.contains(where: { $0.amountDue >= 1 }) {
            for instalment in estimate.instalments {
                rows += tax("Advance tax by \(instalment.dueDate)", instalment.amountDue,
                            "includes the earlier instalments; paid by then \(rupees(instalment.paidByThen))")
            }
        }
        if figures.leftToPay != nil, let next = estimate.nextAction {
            let when = switch next.timing {
            case .overdue(let since): "overdue since \(since)"
            case .dueBy(let date): "due \(date)"
            case .withReturn: "paid with the return"
            }
            rows += tax("Next tax payment", next.amount, when)
        }
        return rows
    }

    static func cardBills(_ cards: CardsWorkspace, _ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        cards.profiles.filter { $0.active && !$0.isDebit }.flatMap { profile -> [LedgerSnapshotRow] in
            let overdue = CardSchedule.overdueBill(for: profile, statements: cards.statements, today: today,
                                                   settledThrough: cards.settledThrough)
            guard let bill = overdue ?? CardSchedule.next(for: profile, statements: cards.statements, today: today,
                                                          settledThrough: cards.settledThrough).first(where: { $0.kind == .due })
            else { return [] }
            let notes = [bill.estimated ? "estimated date" : nil, overdue != nil ? "date has passed" : nil]
            let card = name(bill.nickname, plan)
            var rows = [line("Finance", "Cards", "\(card), due date", bill.date, note: notes)]
            if let amount = bill.amountINR {
                rows += money("Finance", "Cards", "\(card), \(amount < 0 ? "in credit" : "amount due")", abs(amount),
                              note: ["due \(bill.date)"])
            }
            return rows
        }
    }

    static func held(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        (plan.financeWorkspace?.heldMoney ?? []).flatMap { entry in
            let result = HeldMoneyEngine.settlement(entry, payOn: today)
            let person = name(entry.person, plan)
            return money("Finance", "Held for others", "\(person), amount held", entry.principal, asOf: entry.heldFrom)
                + money("Finance", "Held for others", "\(person), to pay today", result.amountToPay, asOf: today,
                        note: [result.isEstimate ? "an estimate" : nil])
        }
    }

    static func jobSwitch(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let record = plan.financeWorkspace?.jobSwitch else { return [] }
        var rows = money("Finance", "Job switch", "Target fixed pay a year", record.profile.targetFixedAnnual)
        for status in JobLeadStatus.allCases {
            let count = record.leads.filter { $0.status == status }.count
            if count > 0 { rows.append(line("Finance", "Job switch", "Leads: \(status.rawValue)", "\(count)")) }
        }
        if let next = record.leads.filter({ $0.status == .interviewing }).compactMap(\.nextDate).filter({ $0 >= today }).min() {
            rows.append(line("Finance", "Job switch", "Next interview", next))
        }
        return rows
    }

    // MARK: Home

    static func construction(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let status = plan.homeStatus else { return [] }
        let summary = HomeStatusSummary(status: status, payments: plan.payments, today: today)
        var rows: [LedgerSnapshotRow] = []
        if let phase = summary.currentPhase {
            rows.append(line("Home", "Construction", "Current phase", name(phase.title, plan),
                             note: [phase.date.flatMap { day($0).isEmpty ? nil : "target \($0)" }]))
        }
        if let stages = status.construction?.stages, !stages.isEmpty {
            let done = stages.filter { $0.status == .complete }.count
            rows.append(line("Home", "Construction", "Stages complete", "\(done) of \(stages.count)"))
        }
        if let next = summary.nextStage { rows.append(line("Home", "Construction", "Next stage", name(next.title, plan))) }
        if let target = status.construction?.targetDate, !day(target).isEmpty {
            rows.append(line("Home", "Construction", "Possession target", target))
        }
        return rows
    }

    static func loan(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let status = plan.homeStatus, let loan = status.loan else { return [] }
        let summary = HomeStatusSummary(status: status, payments: plan.payments, today: today)
        var rows: [LedgerSnapshotRow] = []
        if loan.sanctionedAmount > 0 {
            rows += money("Home", "Loan", "Sanctioned amount", loan.sanctionedAmount, asOf: loan.sanctionedOn)
        }
        rows += money("Home", "Loan", "Released so far", summary.drawnTotal)
        let rate = loan.rate(on: today)
        if rate > 0 {
            let percent = rate.formatted(.number.locale(Locale(identifier: "en_IN")).precision(.fractionLength(0...2)))
            rows.append(line("Home", "Loan", "Interest rate", "\(percent)% a year"))
        }
        if !loan.rateBasis.isEmpty { rows.append(line("Home", "Loan", "Rate type", name(loan.rateBasis, plan))) }
        rows += money("Home", "Loan", "EMI", loan.statedEMI)
        if !day(loan.firstEMIDate).isEmpty { rows.append(line("Home", "Loan", "First EMI date", loan.firstEMIDate)) }
        // With no interest entries the totals are nought only because nothing was recorded.
        if let account = loan.account, !account.interest.isEmpty {
            rows += money("Home", "Loan", "Interest paid", summary.interestPaid, asOf: account.asOf)
            rows += money("Home", "Loan", "Interest unpaid", summary.interestUnpaid, asOf: account.asOf)
        }
        return rows
    }

    static func draws(_ plan: PlanData) -> [LedgerSnapshotRow] {
        (plan.homeStatus?.loan?.draws ?? []).enumerated().flatMap { index, draw in
            // A planned day is a note, not the day the figure was true.
            money("Home", "Draws", "Draw \(index + 1)", draw.amount > 0 ? draw.amount : nil, asOf: draw.drawnOn,
                  note: [draw.status.title, day(draw.drawnOn).isEmpty && !day(draw.plannedDate).isEmpty
                         ? "planned \(draw.plannedDate)" : nil])
        }
    }

    static func payoff(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let loan = plan.homeStatus?.loan else { return [] }
        let payoff = LoanPlan(loan: loan, finance: plan.financeWorkspace, today: today)
        var rows: [LedgerSnapshotRow] = []
        let amounts = payoff.openPrepayments.compactMap(\.amount)
        if !amounts.isEmpty {
            let without = payoff.openPrepayments.count - amounts.count
            rows += money("Home", "Loan", "Planned prepayments", amounts.reduce(0, +),
                          note: [without > 0 ? "\(without) more without an amount" : nil])
        }
        if let month = payoff.onPlan?.closeMonth { rows.append(line("Home", "Loan", "Debt-free on your plan", month)) }
        if let month = payoff.emiOnly?.closeMonth { rows.append(line("Home", "Loan", "Debt-free on EMI only", month)) }
        return rows
    }

    /// The mutation and land-record to-dos, in the words of their row. The reference and case numbers that
    /// the checks are made with are not read.
    static func ownership(_ plan: PlanData) -> [LedgerSnapshotRow] {
        let surveys = plan.tasks.flatMap { $0.liveCheck?.landRecord?.surveys ?? [] }.map(\.surveyNo).filter { !$0.isEmpty }
        return plan.tasks.filter { !$0.isRetired }.compactMap { task in
            guard let status = task.liveCheck?.statusLine, let checked = task.liveCheck?.lastResult?.checkedAt else { return nil }
            // A title can repeat the survey number. Too short to mask in every row, where it is a day or a count.
            let title = surveys.reduce(task.title) { title, survey in
                title.replacingOccurrences(of: "(?<![0-9/])\(NSRegularExpression.escapedPattern(for: survey))(?![0-9/])",
                                           with: "[id]", options: .regularExpression)
            }
            return line("Home", "Mutation", name(title, plan), status, asOf: TaskLiveCheck.date(checked).map(HealthEngine.dateString))
        }
    }

    static func moveIn(_ plan: PlanData) -> [LedgerSnapshotRow] {
        guard let moveIn = plan.moveIn, !moveIn.items.isEmpty else { return [] }
        let totals = moveIn.totals
        var rows = money("Home", "Move-in", "Budget", totals.budgetINR,
                         note: [totals.itemsWithoutBudget > 0 ? "\(totals.itemsWithoutBudget) items without a budget" : nil])
        rows += money("Home", "Move-in", "Chosen so far", totals.chosenINR)
        rows.append(line("Home", "Move-in", "Items bought", "\(moveIn.count(.bought)) of \(moveIn.itemsToBuy.count)"))
        return rows
    }

    // MARK: Health

    static func sprint(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let health = plan.healthWorkspace, HealthEngine.date(health.startDate) != nil,
              let now = HealthEngine.date(today), let end = HealthEngine.endDate(in: health) else { return [] }
        var rows: [LedgerSnapshotRow] = []
        if let number = HealthEngine.dayNumber(in: health, on: now), (1...max(health.durationDays, 1)).contains(number) {
            rows.append(line("Health", "Sprint", "Sprint day", "\(number) of \(health.durationDays)", asOf: today))
        }
        rows.append(line("Health", "Sprint", "Sprint start", health.startDate))
        rows.append(line("Health", "Sprint", "Sprint end", end))
        return rows
    }

    /// Training and movement blocks only: other categories can name a medication or a clinic, and a block
    /// waiting for a clinician is left out for the same reason.
    static func week(_ plan: PlanData) -> [LedgerSnapshotRow] {
        var seen: [String: Int] = [:]
        return (plan.healthWorkspace?.habits ?? [])
            .filter { $0.enabled && $0.appleCoverage == nil && !$0.requiresClinicalConfirmation
                && ["Training", "Movement"].contains($0.category) }
            .sorted { ($0.time, $0.title) < ($1.time, $1.title) }
            .map { habit in
                let days = habit.weekdays.isEmpty ? "daily" : habit.weekdays.sorted { (($0 + 5) % 7) < (($1 + 5) % 7) }
                    .map(HubAssistantMoment.weekdayName).joined(separator: " ")
                // By its kind: a title is typed freely and can name a weight.
                return line("Health", "Week", numbered(habit.category, &seen), days,
                            note: [habit.time, habit.durationMinutes.map { "\($0) min" }])
            }
    }

    /// The next open checkpoint, as its date alone: a title is typed freely and can name a weight or a drug.
    static func checkpoint(_ plan: PlanData, today: String) -> [LedgerSnapshotRow] {
        guard let health = plan.healthWorkspace else { return [] }
        let next = health.milestones.filter { !$0.completed }
            .compactMap { HealthEngine.scheduledDate(for: $0, in: health) }
            .filter { $0 >= today }
            .min()
        return next.map { [line("Health", "Checkpoint", "Next checkpoint", $0)] } ?? []
    }
}
