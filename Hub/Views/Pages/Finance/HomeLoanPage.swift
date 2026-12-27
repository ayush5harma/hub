import SwiftUI
import HubCore

/// Words for the debt-free goal against the plan. Colour never carries this: it is a sentence.
@MainActor enum LoanGoalWords {
    /// "4 mo before your goal": for a card's status line.
    static func badge(_ status: DebtFreeGoalStatus) -> String? {
        switch status {
        case .ahead(let months): "\(FinanceOverview.duration(months)) before your goal"
        case .onGoal: "On your goal"
        case .behind(let months): "\(FinanceOverview.duration(months)) after your goal"
        default: nil
        }
    }

    /// The verdict under the payoff month. `extra` is the monthly amount that would meet a missed goal.
    static func line(goal: String?, status: DebtFreeGoalStatus, extra: Double?) -> String {
        guard let goal, DebtFreeGoal.isValid(goal) else { return "Set a debt-free goal" }
        let head = "Goal \(HubFormat.monthYear(goal))"
        switch status {
        case .ahead(let months): return "\(head): on track, \(FinanceOverview.duration(months)) early"
        case .onGoal: return "\(head): on track, in that month"
        case .behind(let months):
            let gap = extra.map { "\n\(HubFormat.fullRupees($0)) more a month closes the gap" } ?? ""
            return "\(head): misses by \(FinanceOverview.duration(months))\(gap)"
        case .planUnknown(.notRepaidInSimulation): return "\(head): your plan does not repay the loan"
        case .notSet, .unreadable, .planUnknown(.loanIncomplete): return head
        }
    }
}

/// The home loan: when it is paid off on the owner's plan, what to pay this month and why, then the
/// other ways and the loan itself. Everything comes from the loan record and the roadmap (LoanPlan).
struct HomeLoanPage: View {
    @Environment(PlanStore.self) private var store
    @AppStorage(HubAreas.defaultsKey) private var hiddenAreas = ""
    @State private var sheet: HomeLoanSheet?
    @State private var paying: HomeInterestEdit?
    @State private var editing: RoadmapEvent?
    @State private var selection: Date?
    @State private var settingUp = false

    private var today: String { HealthEngine.dateString(Date()) }

    var body: some View {
        let model = HomeLoanModel(store.financeWorkspace, loan: store.data.homeStatus?.loan, today: today)
        let plan = model.plan
        HubCategoryPage("Home loan", area: .finance) {
            if plan.gaps == [.record] {
                HubSuggestionCard("Add your home loan", message: Self.cannotSay(plan), symbol: "building.columns.fill",
                                  area: .finance, actionTitle: "Add loan", identifier: "loan.setup",
                                  tap: .action { settingUp = true })
                    .padding(.top, HubTheme.Space.inner)
            } else {
                hero(model)
                    .padding(.top, HubTheme.Space.inner)
                payThisMonth(plan)
            }
        } secondary: {
            if plan.onPlan != nil {
                ways(model)
                prepayments(plan)
            }
            if let loan = plan.loan { facts(loan, plan: plan) }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.homeLoan), paragraphs: [
                "The payoff keeps the EMI and shortens the loan; the bank's daily interest, fees and rate resets may move it a little.",
                "It works from the sanction, the draw schedule, your roadmap's prepayments and, once you upload one, the bank's statement.",
                "A prepayment is called affordable only when the roadmap's balance stays at or above your floor after it, up to the last money listed coming in.",
            ])
        }
        .toolbar {
            if plan.loan != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if HubConnectionState.shared.isConnected {
                            Button("Update with AI", systemImage: "sparkles") { sheet = .ai }
                                .accessibilityIdentifier("loan.update.ai")
                        }
                        Button("Upload loan statement", systemImage: "doc.badge.arrow.up") { sheet = .statement }
                    } label: {
                        Text("Update")
                    }
                    .accessibilityIdentifier("loan.update")
                }
            }
        }
        .accessibilityIdentifier("loan.page")
        .roadmapEventActions(editing: $editing)
        .sheet(item: $sheet) { which in
            switch which {
            case .goal: DebtFreeGoalSheet()
            case .add: AddPrepaymentSheet()
            case .extra: TryExtraSheet()
            case .statement: LoanStatementUpdateSheet()
            case .ai: UpdateWithAISheet(page: .homeLoan)
            }
        }
        .sheet(item: $paying) { edit in
            NavigationStack { HomeInterestEntryEditor(entry: edit.entry, isNew: false, markingPaid: true) }
        }
        .sheet(isPresented: $settingUp) { HomeLoanForm(loan: nil) }
    }

    // MARK: The answer

    @ViewBuilder private func hero(_ model: HomeLoanModel) -> some View {
        let plan = model.plan
        if let onPlan = plan.onPlan {
            HubHeroCard("Debt-free on your plan by", value: HubMetricValue(value: model.payoffText ?? "No end date"),
                        freshness: Self.freshness(plan.loan), verdict: Self.sooner(onPlan, than: plan.emiOnly),
                        identifier: "loan.headline", rows: {
                let goal = Self.goal(plan)
                HubListRow(goal.title, subtitle: goal.detail, symbol: "flag.checkered", area: .finance, warns: goal.warns,
                           hint: "Edits the goal", identifier: "loan.goal", tap: .action { sheet = .goal })
            })
        } else {
            HubHeroCard("Debt-free on your plan by", value: HubMetricValue(value: nil), verdict: Self.cannotSay(plan),
                        addTitle: "Open Loan & draws", add: .push { HomeLoanDrawsPage() }, identifier: "loan.cannotSay")
        }
    }

    /// The goal as a row: how far the plan is from it, what would close the gap and whether the bank
    /// balance can take that.
    static func goal(_ plan: LoanPlan) -> (title: String, detail: String?, warns: Bool) {
        guard let goal = plan.goal, DebtFreeGoal.isValid(goal) else { return ("Set a debt-free goal", nil, false) }
        let title = "Goal \(HubFormat.monthYear(goal))"
        switch plan.goalStatus {
        case .ahead(let months): return (title, whole("On track, \(FinanceOverview.duration(months)) early"), false)
        case .onGoal: return (title, "On track, in that month", false)
        case .behind(let months):
            var detail = "Your plan misses it by \(FinanceOverview.duration(months))."
            if let extra = plan.extraToMeetGoal {
                detail += " \(HubFormat.fullRupees(extra)) more a month closes the gap."
                if case let .checked(lowest, _, floor, _, _, _) = plan.reserveCheck(monthly: extra, oneOff: 0), lowest < floor {
                    detail += " Your balance cannot take that: it would fall to \(HubFormat.compactRupees(lowest))."
                }
            }
            return (title, whole(detail), true)
        case .planUnknown(.notRepaidInSimulation): return (title, "Your plan does not repay the loan", true)
        case .notSet, .unreadable, .planUnknown(.loanIncomplete): return (title, nil, false)
        }
    }

    static func cannotSay(_ plan: LoanPlan) -> String {
        if plan.problem == .emiBelowInterest { return "The EMI on record does not cover a month's interest." }
        if plan.problem != nil { return "A date on the loan record is not readable." }
        if plan.gaps == [.record] { return "Add your home loan to see when you will be debt-free." }
        return "Missing: " + plan.gaps.map(\.words).joined(separator: ", ") + "."
    }

    static func sooner(_ onPlan: LoanPayoff, than emiOnly: LoanPayoff?) -> String? {
        guard let emiOnly, let close = onPlan.closeMonth, let base = emiOnly.closeMonth,
              let months = DebtFreeGoal.months(from: close, to: base) else { return nil }
        let saved = emiOnly.totalInterest - onPlan.totalInterest
        guard months > 0 || saved >= 1 else { return "No prepayments planned yet, so this is the EMI alone." }
        return whole("\(FinanceOverview.duration(months)) sooner than the EMI alone, saving \(HubFormat.compactRupees(saved)) interest.")
    }

    static func freshness(_ loan: HomeLoanStatus?) -> String {
        if let asOf = loan?.account?.asOf { return "Statement of \(HubFormat.shortDate(asOf))" }
        return "No bank statement yet"
    }

    /// A date that wraps whole: "19 Nov 2027" split after the day in a heading (screenshot, 25 Dec 2026).
    static func unbroken(_ date: String) -> String {
        HubFormat.date(date).replacingOccurrences(of: " ", with: "\u{00a0}")
    }

    /// Keeps "₹32.42 L" and "4 yr" on one line; both split at the largest text size (screenshot, 25 Dec 2026).
    static func whole(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d) (L|Cr|yr|mo)\b"#, with: "$1\u{00a0}$2", options: .regularExpression)
    }

    // MARK: Pay this month

    /// Interest the bank applied and Hub has no payment for, this month's interest and EMI, then the
    /// prepayments due, each with whether the bank balance can take it.
    private func payThisMonth(_ plan: LoanPlan) -> some View {
        let unpaid = plan.loan?.account?.unpaidInterest ?? []
        let interest = plan.interestThisMonth
        let listed = interest.map { this in this.isBank && unpaid.contains { $0.entry.appliedOn.hasPrefix(this.month) } } ?? false
        // Overdue ones include those the bank statement has passed: still unticked, so still to settle.
        let overdue = plan.events.filter { $0.status.isOpen && $0.date < today }
        let prepayments = plan.onPlan == nil ? [] : overdue + plan.openPrepayments.filter { $0.date >= today }.prefix(1)
        return HubPageSection("Pay this month") {
            HubRowGroup {
                ForEach(unpaid) { month in
                    HubTodoRow("\(HubFormat.monthYear(String(month.entry.appliedOn.prefix(7)))) interest",
                               due: DueLine(day: month.entry.appliedOn, today: today, ifNotPaid: true),
                               amount: HubFormat.paise(month.owed), area: .finance,
                               leading: .tick(done: false) { paying = HomeInterestEdit(entry: month.entry, isNew: false) },
                               hint: "Opens the month with today as the day paid", identifier: "loan.interest.\(month.id)",
                               tap: .action { paying = HomeInterestEdit(entry: month.entry, isNew: false) })
                }
                if let interest, !listed {
                    HubValueRow(title: "Interest for \(HubFormat.monthYear(interest.month))",
                                subtitle: interest.isBank ? "As the bank applied it"
                                    : interest.countsPlannedDraws ? "About, counting releases still planned" : "About",
                                trailing: HubFormat.fullRupees(interest.amount))
                        .accessibilityIdentifier("loan.early.interest")
                }
                if !plan.isBeforeFirstEMI, let emi = plan.loan?.emi, emi > 0 {
                    HubValueRow(title: "EMI", subtitle: "Every month", trailing: HubFormat.fullRupees(emi))
                        .accessibilityIdentifier("loan.emi")
                }
                ForEach(prepayments) { event in prepayment(event, plan: plan) }
                HubListRow("Add a prepayment", symbol: "plus", area: .finance, identifier: "loan.add",
                           tap: .action { sheet = .add })
            }
            if let why = why(plan) { footnote(why).accessibilityIdentifier("loan.why") }
            if plan.unknownAmountCount > 0 {
                footnote("\(HubFormat.count(plan.unknownAmountCount, "prepayment")) without an amount is not counted.")
            }
        }
    }

    /// Why this month asks for what it asks.
    private func why(_ plan: LoanPlan) -> String? {
        guard let loan = plan.loan else { return nil }
        guard plan.isBeforeFirstEMI else { return "A prepayment now cuts interest from the next day." }
        let until = "Until the first EMI on \(Self.unbroken(loan.firstEMIDate))"
        return store.financeWorkspace.repayment.addsInterestBeforeEMI == true
            ? "\(until) the interest is added to the loan, so none has to be paid."
            : "\(until) only the interest is due. Unpaid, it is added to what you owe."
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
    }

    /// A planned prepayment, ticked off in one tap, with what paying it does to the bank balance.
    private func prepayment(_ event: RoadmapEvent, plan: LoanPlan) -> some View {
        let check = plan.check(event)
        let words = Self.words(check)
        return VStack(alignment: .leading, spacing: 0) {
            HubTodoRow(event.amount.map { "Prepay \(HubFormat.fullRupees($0))" } ?? "Prepay, amount not set",
                       due: DueLine(day: event.date, today: today), area: .finance,
                       leading: .tick(done: false) { store.setRoadmapStatus(event.id, .done) },
                       hint: "Choose done, skipped or planned", identifier: "loan.todo.\(event.id)",
                       tickIdentifier: "loan.todo.\(event.id).done", tap: .action { editing = event })
            Group {
                if check.isClear {
                    Text(words).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HubVerdictLine(text: words, tone: .caution)
                }
            }
            .padding(.leading, HubTodoRow.textInset)
            .padding(.trailing, HubTheme.Space.cardPadding)
            .padding(.bottom, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("loan.todo.\(event.id).why")
        }
    }

    static func words(_ check: PrepaymentCheck) -> String {
        func unknown(_ count: Int) -> String {
            count > 0 ? " \(HubFormat.count(count, "roadmap item")) with no amount could lower it." : ""
        }
        switch check {
        case let .clear(_, _, floor, through, unknownAmounts):
            return whole("Affordable: your balance stays above your \(HubFormat.compactRupees(floor)) floor, checked to \(unbroken(through)).")
                + unknown(unknownAmounts)
        case let .short(lowest, date, floor, _, unknownAmounts, withoutIt):
            var text = "Hold this one: with it your balance falls to \(HubFormat.compactRupees(lowest)) on \(unbroken(date)), "
                + "under your \(HubFormat.compactRupees(floor)) floor."
            if withoutIt { text += " It goes under without it too." }
            return whole(text) + unknown(unknownAmounts)
        case .noRoadmap: return "Not checked: there is no money roadmap to check it against."
        case .noOpeningBalance: return "Not checked: add your bank balance to the money roadmap."
        case .noFloor: return "Not checked: set the amount to keep in the bank in the money roadmap."
        case .noAmount: return "Not checked: it has no amount."
        case .noIncomeListed(let through):
            return "Not checked: no money coming in is listed after \(unbroken(through)), so your balance then is not known."
        }
    }

    // MARK: Ways to pay it off

    /// The balance chart with one row for each of its lines, and the cases with no line yet.
    private func ways(_ model: HomeLoanModel) -> some View {
        @Bindable var editable = store
        let plan = model.plan
        let showsJob = HubAreas(stored: hiddenAreas).shows(.jobSwitch)
        let switches = showsJob ? LoanPlan.PayLevel.allCases.map { (level: $0, result: plan.jobSwitch($0)) } : []
        let asksMonth = switches.contains { pair in
            switch pair.result {
            case .needs(.switchMonth), .ready: true
            default: false
            }
        }
        return HubPageSection("Ways to pay it off") {
            if let chart = model.chart() {
                HubChart(series: chart.series, rules: chart.goalRule.map { [$0] } ?? [], area: .finance, unit: chart.window.unit,
                         format: .rupees, domain: chart.window.start...chart.window.end, title: "What you still owe",
                         summary: chart.summary, selection: $selection)
                    // Larger than this the axis years and goal label overlapped (screenshot, 25 Dec 2026).
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .hubCardSurface()
            }
            HubRowGroup {
                if let onPlan = plan.onPlan { way("On your plan", payoff: onPlan, base: nil, identifier: "loan.way.plan") }
                if let emiOnly = plan.emiOnly { way("EMI only", payoff: emiOnly, base: plan.onPlan, identifier: "loan.way.emi") }
                if showsJob {
                    if plan.finance.jobSwitch == nil {
                        jobRow("After a job switch", note: "Add your job search figures to see this", identifier: "loan.way.job")
                    } else {
                        ForEach(switches, id: \.level) { pair in
                            switchRow(pair.level, pair.result, plan: plan)
                        }
                    }
                }
                HubListRow("Try an extra amount", symbol: "slider.horizontal.3", area: .finance, identifier: "loan.try",
                           tap: .action { sheet = .extra })
            }
            if asksMonth {
                FinanceRowCard {
                    HubFieldRow(title: "Job switch month") {
                        Picker("Job switch month", selection: $editable.financeWorkspace.repayment.jobSwitchMonth) {
                            Text("Pick a month").tag(String?.none)
                            ForEach(switchMonths, id: \.self) { Text(HubFormat.monthYear($0)).tag(String?.some($0)) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("loan.switchMonth")
                    }
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .padding(.vertical, 6)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    HubFieldRow(title: "Share of the raise to the loan") {
                        Picker("Share of the raise to the loan", selection: $editable.financeWorkspace.repayment.incrementAllocationPercent) {
                            ForEach(shares, id: \.self) { Text("\($0.formatted())%").tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("loan.share")
                    }
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .padding(.vertical, 6)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                }
            }
        }
    }

    private var shares: [Double] {
        Array(Set([25, 50, 75, 100, store.financeWorkspace.repayment.incrementAllocationPercent])).sorted()
    }

    /// The next three years of months, and the saved one if it is outside them.
    private var switchMonths: [String] {
        let start = String(today.prefix(7)) + "-01"
        var months = (0..<36).map { String(LoanPayoffEngine.addingMonths(start, $0).prefix(7)) }
        if let saved = store.financeWorkspace.repayment.jobSwitchMonth, DebtFreeGoal.isValid(saved), !months.contains(saved) {
            months.insert(saved, at: 0)
        }
        return months
    }

    /// One way of paying the loan off: the month it clears, the interest left, and how it differs from
    /// the owner's plan (`base`, nil for the plan itself).
    private func way(_ title: String, note: String? = nil, payoff: LoanPayoff, base: LoanPayoff?, identifier: String) -> some View {
        let interest = Self.whole("\(HubFormat.compactRupees(payoff.totalInterest)) interest still to pay")
        let parts = [note, interest, base.map { Self.whole(Self.difference(payoff, from: $0)) }].compactMap { $0 }
        let month = payoff.closeMonth.map(HubFormat.monthYear)
        return HubValueRow(title: title, subtitle: parts.joined(separator: ". "), trailing: month ?? "Never",
                           trailingSpoken: month.map { "Paid off \($0)" } ?? "Never paid off")
            .accessibilityIdentifier(identifier)
    }

    static func difference(_ payoff: LoanPayoff, from base: LoanPayoff) -> String {
        var parts: [String] = []
        if let a = base.closeMonth, let b = payoff.closeMonth, let months = DebtFreeGoal.months(from: a, to: b) {
            parts.append(months == 0 ? "Same month" : "\(FinanceOverview.duration(abs(months))) \(months > 0 ? "later" : "sooner")")
        }
        let interest = payoff.totalInterest - base.totalInterest
        if abs(interest) >= 1 {
            parts.append("\(HubFormat.compactRupees(abs(interest))) \(interest > 0 ? "more" : "less") interest")
        }
        return parts.isEmpty ? "Same as your plan" : parts.joined(separator: ", ") + " than your plan"
    }

    @ViewBuilder private func switchRow(_ level: LoanPlan.PayLevel, _ result: LoanPlan.SwitchCase, plan: LoanPlan) -> some View {
        let title = level == .floor ? "Job switch at your floor pay" : "Job switch at your target pay"
        let identifier = "loan.way.\(level.rawValue)"
        switch result {
        case .ready(let payoff, _, let extra):
            way(title, note: "\(HubFormat.fullRupees(extra)) more a month", payoff: payoff, base: plan.onPlan, identifier: identifier)
        case .noRaise:
            HubValueRow(title: title, subtitle: "No more in hand than today, so the same as your plan")
                .accessibilityIdentifier(identifier)
        case .needs(.switchMonth):
            HubValueRow(title: title, subtitle: "Pick the switch month below")
                .accessibilityIdentifier(identifier)
        case .needs(.pay(let missing)):
            jobRow(title, note: missing == .floor ? "Add your floor pay" : "Add your target pay", identifier: identifier)
        case .needs(.takeHomeNow):
            jobRow(title, note: "Add your current monthly take-home", identifier: identifier)
        case .needs(.jobRecord), .needs(.loan):
            jobRow(title, note: "Add your job search figures", identifier: identifier)
        }
    }

    private func jobRow(_ title: String, note: String, identifier: String) -> some View {
        HubListRow(title, subtitle: note, symbol: "briefcase", area: .finance, identifier: identifier,
                   tap: .push { JobSwitchPage(today: today) })
    }

    // MARK: Prepayments

    private func prepayments(_ plan: LoanPlan) -> some View {
        let open = plan.openPrepayments
        let before = plan.isBeforeFirstEMI ? plan.prepaymentsBeforeFirstEMI : []
        return HubPageSection("Planned prepayments") {
            if open.isEmpty {
                HubRowGroup { HomeEmptyRow(text: "None planned in your roadmap.") }
            } else {
                FinanceRowCard {
                    ForEach(open.prefix(3)) { event in RoadmapEventRow(event: event) { editing = $0 } }
                }
                HubRowGroup {
                    if !before.isEmpty {
                        HubValueRow(title: "Before the first EMI", subtitle: HubFormat.count(before.count, "payment"),
                                    trailing: HubFormat.fullRupees(before.compactMap(\.amount).reduce(0, +)))
                            .accessibilityIdentifier("loan.early.prepay")
                    }
                    if open.count > 3 {
                        HubListRow("All \(open.count) planned prepayments",
                                   subtitle: HomeLoanPage.whole("\(HubFormat.compactRupees(open.compactMap(\.amount).reduce(0, +))) in all"),
                                   symbol: "list.bullet", area: .finance, identifier: "loan.prepayments.all",
                                   tap: .push { LoanPrepaymentsPage() })
                    }
                }
            }
        }
    }

    // MARK: The loan

    private func facts(_ loan: HomeLoanStatus, plan: LoanPlan) -> some View {
        let undated = loan.sanctionedAmount - loan.draws.reduce(0) { $0 + $1.amount }
        return HubPageSection("Your loan") {
            HubRowGroup {
                HubListRow("Loan & draws", subtitle: "Draws, rate, statement and interest", symbol: "building.columns", area: .home,
                           identifier: "loan.draws", tap: .push { HomeLoanDrawsPage() })
                HubListRow("Bank's repayment schedule", subtitle: "\(loan.lender)'s table, month by month", symbol: "tablecells",
                           area: .finance, identifier: "finance.bankSchedule", tap: .push { HomeLoanSchedulePage(loan: loan) })
                if plan.onPlan != nil {
                    HubListRow("Your plan, month by month", subtitle: "Interest, EMI, prepayments and balance", symbol: "list.number",
                               area: .finance, identifier: "loan.months", tap: .push { LoanMonthsPage() })
                }
            }
            FinanceRowCard {
                if plan.isBeforeFirstEMI, let drawn = plan.drawnSoFar {
                    FinanceInfoRow(title: "Drawn so far",
                                   subtitle: Self.whole("of \(HubFormat.compactRupees(loan.sanctionedAmount)) sanctioned"),
                                   trailing: HubFormat.fullRupees(drawn))
                        .accessibilityIdentifier("loan.early.drawn")
                }
                ForEach(HomeLoanSanctionRow.rows(loan, today: today), id: \.title) { row in
                    FinanceInfoRow(title: row.title, subtitle: row.detail, trailing: row.value)
                        .accessibilityIdentifier("finance.loan.sanction.\(row.title)")
                }
                FinanceInfoRow(title: "Interest before the first EMI",
                               trailing: store.financeWorkspace.repayment.addsInterestBeforeEMI == true ? "Added to the loan" : "Paid monthly")
                if !loan.draws.isEmpty, undated >= 1 {
                    FinanceInfoRow(title: "Not in the draw schedule", subtitle: "Left out of the payoff",
                                   trailing: HubFormat.fullRupees(undated))
                }
            }
        }
    }
}

/// A month and year picker for the debt-free goal, stored as "YYYY-MM". Nil means no goal.
struct DebtFreeGoalField: View {
    @Binding var goal: String?
    private static let spanYears = 40

    var body: some View {
        Toggle("Debt-free goal", isOn: Binding(get: { goal != nil }, set: { goal = $0 ? (goal ?? Self.suggestion()) : nil }))
            .accessibilityIdentifier("finance.debtFreeGoal")
        if goal != nil {
            Picker("Month", selection: Binding(get: { parts.month }, set: { set(month: $0) })) {
                ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag($0) }
            }
            Picker("Year", selection: Binding(get: { parts.year }, set: { set(year: $0) })) {
                ForEach(years, id: \.self) { Text(String($0)).tag($0) }
            }
            if let goal, !DebtFreeGoal.isValid(goal) {
                Text("The saved goal is not a month. Choose one to replace it.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
            }
        }
    }

    private var parts: (year: Int, month: Int) {
        goal.flatMap(DebtFreeGoal.parse) ?? Self.parts(of: Self.suggestion())
    }

    private var years: [Int] {
        let start = Calendar.current.component(.year, from: Date())
        return Array(Set(Array(start...(start + Self.spanYears)) + [parts.year])).sorted()
    }

    private func set(month: Int) { goal = Self.text(year: parts.year, month: month) }
    private func set(year: Int) { goal = Self.text(year: year, month: parts.month) }

    static func text(year: Int, month: Int) -> String { String(format: "%04d-%02d", year, month) }

    /// The owner's own horizon when a goal is first switched on: this month, six years out.
    static func suggestion(from date: Date = Date()) -> String {
        let parts = ChartBucketing.calendar.dateComponents([.year, .month], from: date)
        return text(year: (parts.year ?? 2026) + 6, month: parts.month ?? 1)
    }

    private static func parts(of text: String) -> (year: Int, month: Int) { DebtFreeGoal.parse(text) ?? (2032, 1) }
}

/// The goal on its own, from the Home loan page.
struct DebtFreeGoalSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var editable = store
        NavigationStack {
            Form {
                Section {
                    DebtFreeGoalField(goal: $editable.financeWorkspace.repayment.debtFreeGoal)
                } footer: {
                    Text("The month you want the loan cleared by. It never changes a plan.")
                }
            }
            .navigationTitle("Debt-free goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
