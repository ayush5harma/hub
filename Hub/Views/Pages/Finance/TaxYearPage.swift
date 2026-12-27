import SwiftUI
import HubCore

/// What one of the page's sheets is for.
enum TaxSheet: Identifiable {
    case addFigure, addPayment
    case figure(TaxPageItem)
    case advance(TaxAdvanceOffer)
    case todo(String)

    var id: String {
        switch self {
        case .addFigure: "addFigure"
        case .addPayment: "addPayment"
        case .figure(let item): "figure.\(item)"
        case .advance(let offer): "advance.\(offer.eventID)"
        case .todo(let id): "todo.\(id)"
        }
    }
}

/// The tax year's page: what is left to pay and by when, the tax to-dos,
/// the papers on file, and, closed until asked for, every figure it is worked from. TaxEngine does the
/// estimate and TaxPage the rows; this page only shows them.
struct TaxYearPage: View {
    @Environment(PlanStore.self) private var store
    private let today: String
    @State private var sheet: TaxSheet?
    @State private var importing = false
    @State private var showsWorking = false
    /// Set once a save has moved the advance tax figure; the offer itself is read from the plan as it is.
    @State private var figureMoved = false
    /// Ticked on this visit, with what each was before, so a slip can be taken back with a second tap.
    @State private var ticked: [String: RoadmapStatus] = [:]

    init(today: String = HealthEngine.dateString(Date())) { self.today = today }

    var body: some View {
        let record = store.financeWorkspace.taxYear
        Group {
            if let record {
                content(record, TaxEngine.estimate(record, today: today))
            } else {
                start
            }
        }
        .accessibilityIdentifier("tax.page")
        .toolbar {
            // Files merge into a tax year, so there is nothing to update before one is started.
            if record != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Update") { importing = true }
                        .hubMinimumTarget { importing = true }
                        .accessibilityHint("Adds or replaces papers")
                        .accessibilityIdentifier("tax.import")
                }
            }
        }
        .onChange(of: record) { old, new in
            guard let new else { return }
            if TaxPage.advanceFigureChanged(from: old ?? TaxYearRecord(year: new.year), to: new,
                                            roadmap: store.financeWorkspace.roadmap, today: today) {
                figureMoved = true
            }
        }
        .sheet(item: $sheet) { TaxSheetView(sheet: $0, today: today) }
        .sheet(isPresented: $importing) {
            TaxImportDestination(year: record?.year ?? "", today: today)
        }
    }

    private func title(_ year: String?) -> String {
        (year ?? TaxPage.taxYear(containing: today)).map { "Tax \($0)" } ?? "Tax"
    }

    private func content(_ record: TaxYearRecord, _ estimate: TaxEstimate?) -> some View {
        HubCategoryPage(title(record.year), area: .finance) {
            if let estimate {
                headline(record, estimate)
            } else {
                noRules(record.year)
            }
            todo(record)
        } secondary: {
            papers(record)
            if let estimate { working(record, estimate) }
        }
    }

    /// Figures worked out on another year's rates would read as this year's, so none are shown.
    private func noRules(_ year: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(TaxRules.missing(year)).font(.title2.weight(.bold))
            Text("Hub has the rules for India's new regime, tax year 2026-27, only. Your papers and figures are kept.")
                .font(.body)
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tax.noRules")
    }

    // MARK: Not set up

    private var start: some View {
        HubCategoryPage(title(nil), area: .finance) {
            if let year = TaxPage.taxYear(containing: today) {
                HubRowGroup {
                    HubListRow("Start the tax year \(year)",
                           subtitle: TaxRules.published(year) == nil ? "Keeps your papers. Hub has no rules for this year yet"
                                                                     : "Then add your papers to see what is left to pay",
                               symbol: "plus.circle", area: .finance, identifier: "tax.start",
                               tap: .action { store.saveTaxYear(TaxYearRecord(year: year)) })
                }
            }
            todo(nil)
        }
    }

    // MARK: Headline

    @ViewBuilder private func headline(_ record: TaxYearRecord, _ estimate: TaxEstimate) -> some View {
        let figures = TaxPage.headline(record, estimate)
        let refund = figures.refundDue >= 0.5
        let amount = refund ? figures.refundDue : figures.leftToPay
        let verdict = figures.leftToPay == nil ? "Add your employer's tax statement, or type your salary figures."
            : refund ? "It comes after you file your tax return." : TaxText.nextAction(estimate.nextAction)
        // Red is for overdue, said once: the to-do row carries it when there is one.
        let overdue: Bool = if figures.leftToPay != nil, case .overdue = estimate.nextAction?.timing { true } else { false }
        let alreadyRed = TaxPage.todos(store.financeWorkspace.roadmap).contains { $0.date < today }
        let freshness = TaxPage.oldestAsOf(record).map { "From papers up to \(HubFormat.date($0))" }
            ?? (TaxPage.isEmpty(record) ? "No papers added yet" : "From figures you typed")
        let shown = amount.map { amount in
            let short = HubMetricValue.rupees(amount)
            return HubMetricValue(value: short.value, unit: short.unit, spoken: TaxText.spoken(amount))
        } ?? .rupees(nil)
        HubHeroCard(refund ? "Tax to come back as a refund" : "Tax left to pay", value: shown, freshness: freshness,
                    verdict: verdict, tone: overdue && !alreadyRed ? .overdue : .normal, identifier: "tax.left", rows: {
            line("total", "Total tax for the year", nil, figures.totalTax, unknown: "Not known yet")
            line("salary", "Taken from salary by March", salaryDetail(figures), figures.fromSalary, unknown: "Not known yet")
            line("paid", figures.paidByOthersToo ? "Paid by you or cut by others" : "Already paid by you",
                 estimate.interestSoFar >= 0.5 ? "About \(Self.rupees(estimate.interestSoFar)) interest so far for paying late" : nil,
                 figures.paidBesides, unknown: "None recorded")
        })
        if let rules = TaxRules.published(record.year) {
            help(rules.label).accessibilityIdentifier("tax.rules")
        }
        if !estimate.warnings.isEmpty, !TaxPage.isEmpty(record) {
            help("\(HubFormat.count(estimate.warnings.count, "note")) on this figure under How it is worked out.")
                .accessibilityIdentifier("tax.notes")
        }
    }

    private func salaryDetail(_ figures: TaxHeadline) -> String? {
        guard let cut = figures.salaryCutSoFar, let month = figures.salaryAsOfMonth else { return nil }
        return "\(Self.rupees(cut)) taken so far, to \(HeldMoneyText.month(month))"
    }

    private func line(_ id: String, _ title: String, _ detail: String?, _ amount: Double?, unknown: String) -> some View {
        HubValueRow(title: title, subtitle: detail, trailing: amount.map(Self.rupees) ?? unknown,
                    trailingSpoken: amount.map(TaxText.spoken))
            .accessibilityIdentifier("tax.line.\(id)")
    }

    // MARK: To do

    private func todo(_ record: TaxYearRecord?) -> some View {
        let events = TaxPage.todos(store.financeWorkspace.roadmap, alsoShowing: Set(ticked.keys))
        return HubPageSection("To do") {
            HubRowGroup {
                if events.isEmpty {
                    FinanceInfoRow(title: "Nothing to do", subtitle: "No tax item is open on the money roadmap")
                        .accessibilityIdentifier("tax.todo.none")
                }
                ForEach(events) { event in
                    HubTodoRow(event.title, due: DueLine(day: event.date, today: today, done: event.status == .done),
                               amount: event.amount.map(HubFormat.fullRupees), area: .finance,
                               leading: .tick(done: event.status == .done) { tick(event) }, identifier: "tax.todo.\(event.id)",
                               tickIdentifier: "tax.todo.tick.\(event.id)", tap: .action { sheet = .todo(event.id) })
                }
            }
            if let record { offer(record) }
        }
    }

    private func tick(_ event: RoadmapEvent) {
        if event.status == .done {
            store.setRoadmapStatus(event.id, ticked[event.id] ?? .planned)
        } else {
            ticked[event.id] = event.status
            store.setRoadmapStatus(event.id, .done)
        }
    }

    /// Offered, never done: the sheet shows the change and writes it only on Apply.
    @ViewBuilder private func offer(_ record: TaxYearRecord) -> some View {
        if figureMoved, let offer = TaxPage.advanceOffer(record, roadmap: store.financeWorkspace.roadmap, today: today) {
            let title = "Update the advance tax reminder to \(Self.rupees(offer.amount))"
            let detail = "\(offer.title), \(HubFormat.date(offer.date)). You see the change before it is made."
            HubRowGroup {
                HubListRow(title, subtitle: detail, symbol: "bell.badge", area: .finance, identifier: "tax.advance.offer",
                           tap: .action { sheet = .advance(offer) })
                    .accessibilityLabel("Update the advance tax reminder to \(TaxText.spoken(offer.amount)), \(detail)")
            }
        }
    }

    // MARK: Papers

    private func papers(_ record: TaxYearRecord) -> some View {
        HubPageSection("Papers on file") {
            help("To add or replace one, tap Update: PDF or Excel (.xlsx).")
            FinanceRowCard {
                ForEach(TaxPage.papers(record, today: today)) { paper in
                    FinanceInfoRow(title: paper.title ?? paper.type.title, subtitle: Self.detail(paper))
                        .accessibilityIdentifier("tax.paper.\(paper.id)")
                }
            }
        }
    }

    static func detail(_ paper: TaxPaper) -> String {
        guard let added = paper.addedOn else { return "Not added" }
        let covers = paper.coversTo.map { "Covers up to \(HubFormat.date($0))" } ?? "Period not stated"
        let age = paper.isOld ? "\nOlder than 45 days" : ""
        return "\(paper.type.title)\n\(covers) · added \(HubFormat.date(added))\(age)"
    }

    private func help(_ text: String) -> some View {
        Text(text)
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
    }

    // MARK: How it is worked out

    @ViewBuilder private func working(_ record: TaxYearRecord, _ estimate: TaxEstimate) -> some View {
        Button { showsWorking.toggle() } label: {
            HStack(spacing: 12) {
                Text("How it is worked out").font(.body)
                Spacer(minLength: 0)
                Image(systemName: showsWorking ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
            .hubCardSurface()
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityValue(showsWorking ? "Open" : "Closed")
        .accessibilityIdentifier("tax.how")
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)

        if showsWorking {
            if !estimate.warnings.isEmpty, !TaxPage.isEmpty(record) { warnings(estimate) }
            if !TaxPage.isEmpty(record) {
                split(record, estimate)
                instalments(estimate)
            }
            salary(record)
            figures(record)
            help(TaxText.estimateNote)
                .accessibilityIdentifier("tax.about")
        }
    }

    private func warnings(_ estimate: TaxEstimate) -> some View {
        FinanceRowCard {
            ForEach(Array(estimate.warnings.enumerated()), id: \.offset) { _, warning in
                Text(TaxText.warning(warning))
                    .font(HubType.supporting)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(HubTheme.Space.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tax.warnings")
    }

    private func split(_ record: TaxYearRecord, _ estimate: TaxEstimate) -> some View {
        HubPageSection("Your tax, step by step") {
            FinanceRowCard {
                ForEach(TaxPage.splitRows(record, estimate)) { row in
                    FinanceInfoRow(title: row.title, subtitle: row.detail,
                                   trailing: (row.less ? "−" : "") + Self.rupees(row.amount),
                                   trailingSpoken: (row.less ? "less " : "") + TaxText.spoken(row.amount))
                        .accessibilityIdentifier("tax.split.\(row.id)")
                }
            }
        }
    }

    private func instalments(_ estimate: TaxEstimate) -> some View {
        HubPageSection("Advance tax dates") {
            help("Advance tax is what your employer and others do not cut, paid in parts through the year.")
            FinanceRowCard {
                if estimate.instalments.allSatisfy({ $0.amountDue < 1 }) {
                    FinanceInfoRow(title: "No advance tax is due this year")
                        .accessibilityIdentifier("tax.instalment.none")
                } else {
                    ForEach(estimate.instalments) { instalment in
                        let share = HeldMoneyText.percent(instalment.cumulativeShare * 100)
                        FinanceInfoRow(title: "By \(HubFormat.date(instalment.dueDate))",
                                       subtitle: "\(share) of it. Paid by then: \(Self.rupees(instalment.paidByThen))",
                                       trailing: Self.rupees(instalment.amountDue),
                                       trailingSpoken: TaxText.spoken(instalment.amountDue))
                            .accessibilityIdentifier("tax.instalment.\(instalment.dueDate)")
                    }
                }
            }
        }
    }

    private func figures(_ record: TaxYearRecord) -> some View {
        let rows = TaxPage.rows(record)
        return HubPageSection("Income and payments") {
            if !rows.isEmpty { help("Tap a figure to change it by hand.") }
            FinanceRowCard {
                if rows.isEmpty {
                    FinanceInfoRow(title: "No figures yet", subtitle: "Add one here, or tap Update to add papers")
                }
                ForEach(rows) { row in
                    TaxFigureRow(title: row.title, detail: row.detail, trailing: Self.rupees(row.amount), spoken: row.spoken,
                                 identifier: "tax.row.\(row.id)") { sheet = .figure(row.item) }
                }
            }
            HubRowGroup {
                HubListRow("Add a figure", subtitle: "Income no paper carries, such as a savings certificate",
                           symbol: "plus.circle", area: .finance, identifier: "tax.add", tap: .action { sheet = .addFigure })
                HubListRow("Add a tax payment", subtitle: "Advance tax you paid, with its date",
                           symbol: "indianrupeesign.circle", area: .finance, identifier: "tax.addPayment",
                           tap: .action { sheet = .addPayment })
            }
        }
    }

    private func salary(_ record: TaxYearRecord) -> some View {
        HubPageSection("Your salary") {
            if let salary = record.salary {
                let origin = TaxPage.salaryOrigin(record) ?? ""
                FinanceRowCard {
                    salaryRow("Taxable income", origin, Self.rupees(salary.taxableIncome), TaxText.spoken(salary.taxableIncome), "taxable")
                    salaryRow("Tax for the year", "What your employer will cut by March · \(origin)",
                              Self.rupees(salary.taxForYear), TaxText.spoken(salary.taxForYear), "tax")
                    salaryRow("Tax cut so far", origin, Self.rupees(salary.taxCutToDate), TaxText.spoken(salary.taxCutToDate), "cut")
                    salaryRow("As of", origin, HeldMoneyText.month(salary.asOfMonth), HeldMoneyText.month(salary.asOfMonth), "asOf")
                }
            } else {
                HubRowGroup {
                    HubListRow("Add salary figures", subtitle: "Taxable income and the tax your employer cuts",
                               symbol: "briefcase", area: .finance, identifier: "tax.salary.add",
                               tap: .action { sheet = .figure(.salary) })
                }
            }
        }
    }

    private func salaryRow(_ title: String, _ detail: String, _ value: String, _ spoken: String, _ key: String) -> some View {
        TaxFigureRow(title: title, detail: detail, trailing: value, spoken: "\(title), \(detail), \(spoken)",
                     identifier: "tax.salary.\(key)") { sheet = .figure(.salary) }
    }

    static func rupees(_ value: Double) -> String { HubFormat.fullRupees(value.rounded()) }
}

/// A stored figure: drawn as a read row, opened by a tap. One control for VoiceOver.
struct TaxFigureRow: View {
    let title: String
    let detail: String
    let trailing: String
    let spoken: String
    let identifier: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            FinanceInfoRow(title: title, subtitle: detail, trailing: trailing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(spoken)
        .accessibilityHint("Opens it to change by hand")
        .accessibilityAction(.default, open)
        .accessibilityIdentifier(identifier)
    }
}
