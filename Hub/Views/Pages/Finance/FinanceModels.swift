import Foundation
import HubCore

// What the Finance pages say, derived from the plan. Plain values (no views) so the rules about
// unknowns, windows and the debt-free goal are tested without a screen.

enum FinanceDays {
    /// Whole days from one "yyyy-MM-dd" to another in the Hub calendar; nil when either is not a date.
    static func between(_ from: String, _ to: String) -> Int? {
        guard let a = ChartBucketing.date(from), let b = ChartBucketing.date(to) else { return nil }
        return ChartBucketing.calendar.dateComponents([.day], from: a, to: b).day
    }

    /// "Today", "Tomorrow", "In 9 days", "3 days ago".
    static func phrase(_ days: Int) -> String {
        switch days {
        case 0: "Today"
        case 1: "Tomorrow"
        case 2...: "In \(days) days"
        case -1: "Yesterday"
        default: "\(-days) days ago"
        }
    }
}

// MARK: - Home loan

/// The loan's payoff (LoanPlan) as the Home loan page, the Finance card and Outlook draw it.
struct HomeLoanModel {
    let plan: LoanPlan

    init(_ finance: FinanceWorkspace, loan: HomeLoanStatus?, today: String = HealthEngine.dateString(Date())) {
        plan = LoanPlan(loan: loan, finance: finance, today: today)
    }

    /// "Aug 2034": the month the plan clears the loan.
    var payoffText: String? { plan.onPlan?.closeMonth.map(HubFormat.monthYear) }
    var goalText: String? { plan.goal.map { DebtFreeGoal.isValid($0) ? HubFormat.monthYear($0) : $0 } }
    var goalStatus: DebtFreeGoalStatus { plan.goalStatus }

    /// A short mini-chart series of the plan's balance, empty without a payoff.
    func miniBalances(count: Int = 10) -> [Double?] {
        guard let rows = plan.onPlan?.rows, rows.count > 1 else { return [] }
        let step = max(1, rows.count / count)
        var picked = stride(from: 0, to: rows.count, by: step).map { Optional(rows[$0].balance) }
        if rows.count % step != 1 { picked.append(rows.last?.balance) }
        return picked
    }

    struct Chart {
        let window: ChartWindow
        let series: [HubChartSeries]
        let goalRule: HubChartRule?
        let summary: String
    }

    /// What is owed over time: the plan, the EMI alone and, when it can be worked out, a job switch at
    /// the target pay. Nil without a payoff.
    func chart() -> Chart? {
        guard let onPlan = plan.onPlan, let emiOnly = plan.emiOnly else { return nil }
        var lines: [(id: String, name: String, stroke: HubChartSeries.Stroke, payoff: LoanPayoff)] = [
            ("current", "On your plan", .solid, onPlan), ("emi", "EMI only", .dashed, emiOnly),
        ]
        if case .ready(let payoff, _, _) = plan.jobSwitch(.target) {
            lines.append(("switch", "Job switch, target pay", .dotted, payoff))
        }
        let dates = lines.flatMap { $0.payoff.rows }.compactMap { ChartBucketing.date($0.date) }
        guard let first = dates.min(), let last = dates.max(),
              let window = ChartWindow.make(.fullTerm, anchor: first, span: first...last) else { return nil }
        let series = lines.map { line in
            let points = line.payoff.rows.compactMap { row in
                ChartBucketing.date(row.date).map { ChartPoint(date: $0, value: row.balance) }
            }
            return HubChartSeries(id: line.id, name: line.name, mark: .line, stroke: line.stroke,
                                  emphasized: line.id == "current",
                                  points: line.id == "current" ? .latest : .none,
                                  values: ChartBucketing.buckets(points, in: window, aggregation: .last).compactMap { bucket in
                                      bucket.value.map { HubChartPoint(date: bucket.start, value: $0) }
                                  })
        }
        let goalDate = plan.goal.flatMap { DebtFreeGoal.date($0) }
        let rule = goalDate.flatMap { window.start...window.end ~= $0 ? HubChartRule(label: "Goal", date: $0) : nil }
        let summary = lines.map { line in
            "\(line.name): " + (line.payoff.closeMonth.map { "paid off in \(HubFormat.monthYear($0))" } ?? "never paid off")
        }.joined(separator: ". ") + "."
        return Chart(window: window, series: series, goalRule: rule, summary: summary)
    }
}

// MARK: - Cash

/// The roadmap's running balance event by event, and its window-by-window chart. Follows
/// RoadmapEngine: neutral and skipped events never move money, an event on or before the opening
/// date is already in the balance, and an event without an amount is unknown and moves nothing, so
/// it draws a hollow point and never a zero.
struct RoadmapCashModel {
    struct Step {
        let iso: String
        let date: Date
        /// Running balance after the event; nil when its amount is unknown.
        let balance: Double?
    }

    struct Chart {
        let window: ChartWindow
        let unit: ChartBucketUnit
        let points: [HubChartPoint]
        /// The lowest running balance inside the window and the day it is reached.
        let lowest: (balance: Double, iso: String)?
        let unknownCount: Int
        let floorInView: Bool
    }

    let roadmap: FinanceRoadmap
    let today: String
    let steps: [Step]

    init(roadmap: FinanceRoadmap, today: String) {
        self.roadmap = roadmap
        self.today = today
        var running = roadmap.openingBalance?.amount
        let openingDate = roadmap.openingBalance?.asOf
        var steps: [Step] = []
        for event in RoadmapEngine.sorted(roadmap.events) where event.direction != .neutral && event.status != .skipped {
            guard let openingDate, event.date > openingDate, let date = ChartBucketing.date(event.date) else { continue }
            guard let amount = event.amount else {
                steps.append(Step(iso: event.date, date: date, balance: nil))
                continue
            }
            running = (running ?? 0) + (event.direction == .inflow ? amount : -amount)
            steps.append(Step(iso: event.date, date: date, balance: running))
        }
        self.steps = steps
    }

    /// Cash needs an opening balance: without one there is no running balance to draw.
    var hasOpening: Bool { roadmap.openingBalance != nil }

    /// The shortest range that holds the lowest balance ahead, so the chart never stops short of the dip
    /// the headline names.
    var openingRange: ChartRange {
        guard let low = RoadmapEngine.lowestAhead(roadmap, today: today), let date = ChartBucketing.date(low.date) else { return .sixMonths }
        for range in [ChartRange.sixMonths, .year] {
            if let window = window(range), date <= window.end { return range }
        }
        return .all
    }

    /// "No money coming in after 28 Jan", when the low ahead comes after the last money listed coming
    /// in: what follows is payments with nothing against them, which is a gap in the roadmap before it
    /// is a shortfall.
    var incomeStops: String? {
        guard let low = RoadmapEngine.lowestAhead(roadmap, today: today), low.isBelowFloor else { return nil }
        let last = roadmap.events.filter { $0.direction == .inflow && $0.status != .skipped }.map(\.date).max()
        guard let last, last >= today else { return "No money coming in is listed" }
        return low.date > last ? "No money coming in after \(HubFormat.shortDate(last))" : nil
    }

    /// The three largest payments still to make up to a low under the floor.
    var causes: [RoadmapEvent] {
        guard let low = RoadmapEngine.lowestAhead(roadmap, today: today), low.isBelowFloor,
              let opening = roadmap.openingBalance else { return [] }
        return Array(RoadmapEngine.sorted(roadmap.events)
            .filter { $0.direction == .outflow && $0.status.isOpen && $0.amount != nil && $0.date > opening.asOf
                && $0.date >= today && $0.date <= low.date }
            .sorted { ($0.amount ?? 0) > ($1.amount ?? 0) }
            .prefix(3))
    }

    private func window(_ range: ChartRange) -> ChartWindow? {
        guard let anchor = ChartBucketing.date(today) else { return nil }
        let start = ChartBucketing.calendar.startOfDay(for: anchor)
        let last = steps.last.map { max($0.date, start) } ?? start
        return ChartWindow.make(range, anchor: anchor, direction: .future, span: start...last, unit: .day)
    }

    /// A point for each day something moves, so a dip between two salaries is drawn at its own depth,
    /// and one at each end of the window so the line spans it.
    func chart(_ range: ChartRange) -> Chart? {
        guard let opening = roadmap.openingBalance, let openingDay = ChartBucketing.date(opening.asOf),
              let window = window(range) else { return nil }
        let windowEnd = ChartBucketing.calendar.date(byAdding: .day, value: 1, to: window.end) ?? window.end
        let inside = steps.filter { $0.date >= window.start && $0.date < windowEnd }
        let carried = steps.last { $0.date < window.start && $0.balance != nil }?.balance ?? opening.amount
        var carry = carried
        var points: [HubChartPoint] = []
        let first = max(window.start, openingDay)
        if first < windowEnd, inside.first?.date != first { points.append(HubChartPoint(date: first, value: carry)) }
        for (date, day) in Dictionary(grouping: inside, by: \.date).sorted(by: { $0.key < $1.key }) {
            if let value = day.last(where: { $0.balance != nil })?.balance { carry = value }
            points.append(day.contains { $0.balance == nil }
                          ? HubChartPoint(date: date, value: nil, lowerBound: carry)
                          : HubChartPoint(date: date, value: carry))
        }
        if let last = points.last, last.date < window.end { points.append(HubChartPoint(date: window.end, value: carry)) }
        var low: (balance: Double, iso: String)?
        // The balance the window opens with is a candidate low; so is the opening balance itself when
        // it falls inside the window (the engine counts it in its own month).
        if openingDay < window.start {
            low = (carried, ChartBucketing.isoString(window.start))
        } else if openingDay <= window.end {
            low = (opening.amount, opening.asOf)
        }
        for step in inside {
            if let balance = step.balance, low == nil || balance < low!.balance { low = (balance, step.iso) }
        }
        let unknown = inside.filter { $0.balance == nil }.count
        return Chart(window: window, unit: window.unit, points: points, lowest: low, unknownCount: unknown,
                     floorInView: roadmap.reserveFloor != nil)
    }
}

extension ChartBucketing {
    /// "yyyy-MM-dd" of a date in the Hub calendar.
    static func isoString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

// MARK: - The Finance page

/// Which rows of the one to-do list the money pages show: everything late, whatever its area, so the
/// overdue count is the number Today gives, and of what is still ahead only the money. Money comes first,
/// so an old home or health item does not push a late bill out of the rows the page shows.
enum FinanceToDo {
    static func rows(_ items: [OverdueItem], today: String) -> [OverdueItem] {
        let money = items.filter { $0.area == .finance }
        let otherLate = items.filter { $0.area != .finance && $0.isLate(on: today) }
        return money.filter { $0.isLate(on: today) } + otherLate + money.filter { !$0.isLate(on: today) }
    }
}

/// The one line under each destination on the Finance page: what it holds now, and as of when.
enum FinanceRowStatus {
    /// The lowest balance is left to the page's headline, which sits above this row.
    /// Counted from the one to-do list, so it says what Today and the roadmap say is overdue.
    static func roadmap(_ roadmap: FinanceRoadmap?, todos: [OverdueItem], today: String) -> String {
        guard roadmap != nil else { return "No roadmap on this \(HubDevice.phone)" }
        // The caller's list runs further ahead than a week, and the sentence says "this week".
        let week = todos.filter { (DayWording.days(from: today, to: $0.date) ?? 0) <= TodoList.soonDays }
        return TodoList.headline(week, today: today)
    }

    static func loan(_ model: HomeLoanModel, sanction: HomeLoanStatus?) -> String {
        let drawn = sanction.flatMap { loan -> String? in
            guard !loan.draws.isEmpty else { return "\(HubFormat.compactRupees(loan.sanctionedAmount)) sanctioned" }
            let total = loan.draws.filter { $0.status == .drawn }.reduce(0) { $0 + $1.amount }
            return "\(HubFormat.compactRupees(total)) drawn"
        }
        let free = model.payoffText.map { "debt-free \($0) on plan" }
        let parts = [drawn, free].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return sanction != nil ? "Add the first payment date to see when you are debt-free" : "Add the loan to see when you are debt-free"
    }

    static func cards(_ next: CardScheduleItem?, hasCards: Bool) -> String {
        guard hasCards else { return "No cards set up on this \(HubDevice.phone)" }
        guard let next else { return "Nothing due" }
        let day = HubFormat.shortDate(next.date)
        let about = next.estimated ? "about " : ""
        guard let amount = next.amountINR else { return "Next bill \(about)\(day), amount not known" }
        return amount > 0 ? "Next \(HubFormat.fullRupees(amount)) on \(about)\(day)" : "Nothing to pay on \(about)\(day)"
    }

    static func investments(total: Double?, count: Int, asOf: String?) -> String {
        guard let total else { return HoldingsTaxPage.howHoldingsArrive }
        return "\(HubFormat.compactRupees(total)) across \(HubFormat.count(count, "holding"))"
            + (asOf.map { ", as of \(HubFormat.shortDate($0))" } ?? ", date not set")
    }

    static func tax(_ estimate: TaxEstimate?) -> String {
        guard let estimate else { return "Not set up yet" }
        if estimate.refundDue >= 0.5 { return "About \(HubFormat.fullRupees(estimate.refundDue.rounded())) due back to you" }
        guard estimate.leftToPay >= 0.5 else { return "Nothing left to pay" }
        let when = switch estimate.nextAction?.timing {
        case .overdue(let since): ", overdue since \(HubFormat.shortDate(since))"
        case .dueBy(let day): ", next by \(HubFormat.shortDate(day))"
        case .withReturn, nil: ", with your return"
        }
        return "About \(HubFormat.fullRupees(estimate.leftToPay.rounded())) left to pay" + when
    }

    static func held(_ settlements: [HeldMoneySettlement]) -> String {
        guard !settlements.isEmpty else { return "Nothing recorded" }
        let total = settlements.reduce(0) { $0 + $1.amountToPay }
        let people = settlements.count == 1 ? "" : " to \(settlements.count) people"
        return (settlements.contains(where: \.isEstimate) ? "About " : "") + "\(HubFormat.fullRupees(total)) owed today\(people)"
    }

    static func job(_ record: JobSwitchWorkspace?, today: String) -> String {
        guard let record, !record.leads.isEmpty else { return record == nil ? "Look for a higher-paying job" : "No leads yet" }
        let interview = record.leads.filter { $0.status == .interviewing }.compactMap(\.nextDate).filter { $0 >= today }.min()
        return HubFormat.count(record.leads.count, "lead") + (interview.map { ", interview \(HubFormat.shortDate($0))" } ?? "")
    }
}

// MARK: - The bank's sanction

/// One line of the recorded sanction as the Finance loan page shows it. Read from the Home loan record each
/// time and never copied into the payoff plan, so the two cannot drift into each other.
struct HomeLoanSanctionRow: Equatable {
    let title: String
    var detail: String? = nil
    let value: String

    @MainActor static func rows(_ loan: HomeLoanStatus, today: String) -> [HomeLoanSanctionRow] {
        func amount(_ value: Double) -> String { value > 0 ? HubFormat.fullRupees(value) : HubMetricValue.notSet }
        var rows = [
            HomeLoanSanctionRow(title: "Sanctioned amount", detail: "\(loan.lender) · \(HubFormat.date(loan.sanctionedOn))",
                                value: amount(loan.sanctionedAmount)),
            HomeLoanSanctionRow(title: "Interest rate now",
                                detail: loan.rateChange(on: today).map { "Since \(HubFormat.date($0.effectiveFrom))" } ?? "As sanctioned",
                                value: loan.rate(on: today) > 0 ? "\(loan.rate(on: today).formatted())% a year" : HubMetricValue.notSet),
            // A later rate may move the EMI or the term; the record has only the sanction's.
            HomeLoanSanctionRow(title: "EMI at sanction", value: amount(loan.emi)),
            HomeLoanSanctionRow(title: "Term", value: FinanceOverview.duration(loan.tenureMonths)),
            HomeLoanSanctionRow(title: "First EMI", value: HubFormat.date(loan.firstEMIDate)),
        ]
        if let account = loan.account {
            rows.append(HomeLoanSanctionRow(title: "Outstanding", detail: "Statement of \(HubFormat.date(account.asOf))",
                                            value: HubFormat.exactRupees(account.outstanding)))
        }
        return rows
    }
}
