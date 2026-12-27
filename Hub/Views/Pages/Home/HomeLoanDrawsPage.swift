import SwiftUI
import HubCore

/// Loan & draws: how much of the sanction has been drawn against the
/// schedule, the sanction's terms, each draw with what the bank needs for it, and the moratorium
/// interest as the bank's schedule prints it, with Hub's estimate on the drawn amount beside it. The payoff chart stays in Finance > Home loan.
struct HomeLoanDrawsPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editing: HomeDrawEdit?
    @State private var addingDraw = false
    @State private var editingLoan = false
    @State private var selection: Date?
    @State private var checkingRate = false
    @State private var paying: HomeInterestEdit?
    @State private var showsSanction = false

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: the draws and the loan account on the left; interest, the sanction, payoff
        // and About on the right.
        HubCategoryPage(HomeCategory.loanDraws.title, area: .home) {
            if let loan = model.status?.loan {
                chartCard(loan, model: model)
                    .padding(.top, HubTheme.Space.inner)
                unpaidInterest(loan)
                glance(loan, model: model)
                draws(loan, model: model)
                if let account = loan.account {
                    HomeLoanAccountSection(account: account, model: model)
                } else {
                    HubPageSection("Loan account") { HomeLoanStatementUpload(loan: loan) }
                }
            } else {
                HubHeroCard("Home loan", value: HubMetricValue(value: nil),
                            verdict: "Say who lends how much, and when the first EMI is due.",
                            addTitle: "Add loan", add: .action { editingLoan = true })
                    .addButtonIdentifier("loan.setup")
                    .padding(.top, HubTheme.Space.inner)
            }
        } secondary: {
            if let loan = model.status?.loan {
                interest(loan, model: model)
                terms(loan, today: model.today)
                // With no rate entered there is nothing to check or change; "Edit" above adds it.
                if loan.statedRate != nil { HomeLoanRateSections(loan: loan, today: model.today) }
                HubPageSection("Payoff") {
                    HubRowGroup {
                        HubListRow("Home loan in Finance", subtitle: "When the loan ends, and prepayments", symbol: "banknote",
                                   area: .finance, hint: "Opens the home loan in Finance", identifier: "home.loan.finance",
                                   tap: .push { HomeLoanPage() })
                    }
                }
                HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.loanDraws), paragraphs: ["Drawn counts only draws you marked drawn. A draw whose day has passed without a bank message stays Not confirmed and is left out of the total until you confirm it.",
                                             "The loan account's balance is as on the statement date; update it from the next statement. Each month's interest row is your record: add it when the bank applies it and mark it paid when you pay it.",
                                             "Monthly interest leads with the bank's schedule, which counts the whole sanction as outstanding from the sanction date. The line under it is Hub's estimate on what has been drawn: the drawn total at today's rate, divided by twelve. The bank charges only on what it has released, from the day each draw landed, so while the loan is partly drawn it debits less than the schedule's figure.",
                                             "The rate is floating: the lender can move it when the central bank changes its repo rate. Rate shows the one in force today. Check it once a month under Loan rate: a connected Hub looks it up in one tap, or record it yourself. The EMI stays as sanctioned, so a rise makes the repayment table run longer and a cut makes it end sooner."],
                                sources: ["\(loan.lender), sanction of \(HomeText.date(loan.sanctionedOn))", "Plan as of \(HomeText.date(model.status?.asOf))"])
            }
        }
        .accessibilityIdentifier("home.loanDraws")
        .task { await LoanRateLookupModel.shared.appeared(store: store, today: model.today) }
        .sheet(item: $editing) { edit in
            NavigationStack { HomeDrawEditor(draw: edit.draw, markingDrawn: edit.markingDrawn) }
        }
        .sheet(isPresented: $addingDraw) {
            NavigationStack { HomeDrawEditor(draw: nil) }
        }
        .sheet(isPresented: $editingLoan) { HomeLoanForm(loan: store.data.homeStatus?.loan) }
        .sheet(item: $paying) { edit in
            NavigationStack { HomeInterestEntryEditor(entry: edit.entry, isNew: false, markingPaid: true) }
        }
    }

    /// Unpaid interest is added to what is owed, so it leads the page; the month rows sit far down it.
    @ViewBuilder private func unpaidInterest(_ loan: HomeLoanStatus) -> some View {
        if let unpaid = loan.account?.unpaidInterest, !unpaid.isEmpty {
            VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
                ForEach(unpaid) { month in
                    let name = HubFormat.monthYear(String(month.entry.appliedOn.prefix(7)))
                    VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                        Label {
                            // At accessibility sizes the amount takes a line of its own: broken over two,
                            // its digits read as two figures.
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(name) interest unpaid")
                                    Text(HubFormat.paise(month.owed)).lineLimit(1).minimumScaleFactor(0.5)
                                }
                                .font(HubType.cardTitle)
                            } else {
                                Text("\(name) interest \(HubFormat.paise(month.owed)) unpaid").font(HubType.cardTitle)
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HubTheme.cautionText).accessibilityHidden(true)
                        }
                        Text(month.owed < month.entry.amount ? "Part of \(HubFormat.paise(month.entry.amount)) is already covered by a payment."
                             : "Applied \(HubFormat.date(month.entry.appliedOn)). Unpaid interest is added to what you owe.")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                        Button { paying = HomeInterestEdit(entry: month.entry, isNew: false) } label: {
                            Text("Mark as paid").font(HubType.sectionAction)
                        }
                        .hubSecondary()
                        .accessibilityLabel("Mark \(name) interest as paid")
                        .accessibilityHint("Opens the month with today as the day paid")
                        .accessibilityIdentifier("home.loan.unpaid.\(month.id).markPaid")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .hubCardSurface()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.loan.unpaid.\(month.id)")
                }
            }
            .padding(.top, HubTheme.Space.inner)
        }
    }

    /// The figures an on-phone review found buried: the rate sat about three and a half screens down.
    /// The rate row opens the rate sheet; the rest open nothing, their sections below carry the detail.
    private func glance(_ loan: HomeLoanStatus, model: HomeAreaModel) -> some View {
        let today = model.today
        let drawn = model.summary?.drawnTotal
        return HubPageSection("Loan at a glance") {
            HubRowGroup {
                if loan.statedRate == nil {
                    HubListRow("Rate", subtitle: "Add it to see the interest", symbol: "percent", area: .home,
                               trailing: HubMetricValue.notSet, hint: "Opens the loan to add the rate",
                               identifier: "home.loan.glance.rate", tap: .action { editingLoan = true })
                } else {
                    HubListRow("Rate in force", subtitle: HomeText.rateSince(loan, today: today) ?? "As sanctioned", symbol: "percent",
                               area: .home, trailing: "\(HomeText.percent(loan.rate(on: today))) a year",
                               hint: "Opens the loan rate to record a check or a change", identifier: "home.loan.glance.rate",
                               tap: .action { checkingRate = true })
                }
                if let account = loan.account {
                    HomeInfoRow(label: "Outstanding", value: HubFormat.paise(account.outstanding),
                                detail: "As of \(HubFormat.date(account.asOf))")
                } else {
                    HomeInfoRow(label: "Drawn", value: HomeText.rupees(drawn),
                                detail: "Of \(HubFormat.compactRupees(loan.sanctionedAmount)) sanctioned")
                }
                // Nothing marked drawn means no estimate: the row read "Estimated on Not set drawn" with no
                // draws, and "₹0 on ₹0 drawn" with draws planned but none drawn (reviews, Dec 2026).
                if let drawn, drawn > 0, let interest = monthInterest(loan, today: today) {
                    HomeInfoRow(label: "Interest this month", value: HubFormat.fullRupees(interest.amount),
                                detail: interest.isBank ? "As the bank applied it"
                                    : interest.countsPlannedDraws ? "About, counting releases still planned"
                                    : "Estimated on \(HomeText.rupees(drawn)) drawn at \(HomeText.percent(loan.rate(on: today)))")
                }
                HomeInfoRow(label: "EMI", value: loan.statedEMI.map(HubFormat.paise) ?? HubMetricValue.notSet,
                            detail: "First EMI \(HomeText.date(loan.firstEMIDate))")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.loan.glance")
        }
        .sheet(isPresented: $checkingRate) { HomeLoanRateSheet(loan: loan, today: today) }
    }

    private func chartCard(_ loan: HomeLoanStatus, model: HomeAreaModel) -> some View {
        let drawn = HomeChartData.cumulative(loan.draws.filter { $0.status == .drawn }.map { ($0.drawnOn ?? $0.plannedDate, $0.amount) },
                                             from: loan.sanctionedOn)
        let scheduled = HomeChartData.cumulative(loan.draws.map { ($0.plannedDate, $0.amount) }, from: loan.sanctionedOn, planned: true)
        let series = [
            HubChartSeries(id: "drawn", name: "Drawn", mark: .area, stepped: true, points: .latest, values: drawn),
            HubChartSeries(id: "schedule", name: "Schedule", mark: .line, stroke: .dashed, emphasized: false, stepped: true, values: scheduled),
        ].filter { !$0.values.isEmpty }
        let total = model.summary?.drawnTotal
        let summary = "\(HomeText.rupees(total)) drawn of \(HubFormat.compactRupees(loan.sanctionedAmount)) sanctioned; the schedule reaches \(HubFormat.compactRupees(loan.draws.reduce(0) { $0 + $1.amount }))."
        let left = model.summary?.remainingToDraw.map { ", \(HomeText.rupees($0)) left" } ?? ""
        return HubHeroCard("Drawn", value: .rupees(total), freshness: model.asOfStatus,
                           verdict: "Of \(HubFormat.compactRupees(loan.sanctionedAmount)) sanctioned\(left).", chart: {
            if !series.isEmpty {
                HubChart(series: series, rules: [HubChartRule(label: "Sanctioned", value: loan.sanctionedAmount)], area: .home,
                         unit: .month, format: .rupees, domain: HomeChartData.domain(series),
                         title: "Loan drawn against the schedule", summary: summary, selection: $selection)
            }
        })
        .chartAtOwnHeight()
        .hubContainerIdentifier("home.loan.chart")
    }

    private func draws(_ loan: HomeLoanStatus, model: HomeAreaModel) -> some View {
        HubPageSection("Draws", action: "Add", hint: "Adds money the lender has released or will release",
                       identifier: "home.draw.add", tap: .action { addingDraw = true }) {
            HubRowGroup {
                if loan.draws.isEmpty { HomeEmptyRow(text: "No draws yet. Add each release as the lender pays it.") }
                let toMark = loan.drawsToMark(today: model.today)
                ForEach(Array(loan.draws.enumerated()), id: \.element.id) { index, draw in
                    let prominent = toMark.contains(draw.id)
                    HomeDrawRow(number: index + 1, draw: draw, model: model, prominent: prominent) {
                        editing = HomeDrawEdit(draw: draw, markingDrawn: prominent)
                    }
                }
            }
            if !loan.drawRequirements.isEmpty {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    Text("For each draw the bank needs")
                        .font(HubType.cardTitle)
                    ForEach(loan.drawRequirements, id: \.self) { requirement in
                        Label(requirement, systemImage: "doc.text")
                            .font(.body)
                            .labelStyle(HomeBulletLabelStyle())
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// This month's interest as every page gives it (LoanPlan), so this one cannot say a different figure.
    private func monthInterest(_ loan: HomeLoanStatus, today: String) -> LoanMonthInterest? {
        LoanPlan(loan: loan, finance: store.financeWorkspace, today: today).interestThisMonth
    }

    /// Leads with the lender's figure: the bank's schedule charges the full sanction from the sanction
    /// date, so its monthly interest is what its table prints. The drawn-amount estimate follows as a
    /// separate, labelled line, since the bank charges only on what it has released.
    private func interest(_ loan: HomeLoanStatus, model: HomeAreaModel) -> some View {
        // A rate not entered is stored as 0, which the table would print as an interest-free loan.
        let schedule = loan.statedRate == nil ? nil : try? HomeLoanSchedule(loan: loan)
        // With a moratorium the bank charges the full sanction each month at the rate in force then,
        // so the figure is this month's, at today's rate, worked as the table works its moratorium rows
        // (the table's last moratorium row is at that row's own, possibly later, rate). Without one,
        // the first EMI's interest at its row's rate. The drawn-amount estimate is at today's rate.
        let todayRate = loan.rate(on: model.today)
        let moratoriumMonthly = schedule == nil && loan.statedEMI != nil ? nil
            : HomeLoanSchedule.moratoriumInterest(loan, on: model.today)
        let firstEMIRow = schedule?.rows.first { $0.kind == .emi || $0.kind == .last }
        let bankMonthly = moratoriumMonthly ?? firstEMIRow?.interest
        let month = monthInterest(loan, today: model.today)
        let estimate = month?.amount
        let drawn = HomeText.rupees(model.summary?.drawnTotal)
        let monthLine = month.map { month in
            let amount = HubFormat.fullRupees(month.amount)
            if month.isBank { return "This month, on what is drawn so far: \(amount), applied by the bank" }
            if month.countsPlannedDraws { return "This month: about \(amount), counting releases still planned · Estimated" }
            return "On \(drawn) drawn so far: about \(amount) a month · Estimated"
        } ?? "On \(drawn) drawn so far: \(HubMetricValue.notSet)"
        let rate = HomeText.percent(moratoriumMonthly == nil ? firstEMIRow.map { loan.rate(on: $0.date) } ?? todayRate : todayRate)
        // Read on the phone as this month's bill; it is what the whole sanction would cost, so it says so.
        let caption = moratoriumMonthly != nil
            ? "If the full loan were drawn: \(HubFormat.compactRupees(loan.sanctionedAmount)) at \(rate)"
            : "Interest in the first EMI, at \(rate)"
        return HubPageSection(loan.moratoriumMonths > 0 ? "Interest while building" : "Interest") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Monthly interest", area: .home, symbol: "percent",
                              status: bankMonthly == nil ? "Estimated" : "Bank's schedule", showsChevron: false)
                if let bankMonthly {
                    HubMetricValueView(value: HubMetricValue(caption: caption, value: HubFormat.paise(bankMonthly)))
                    Text(monthLine)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.loan.interest.drawnEstimate")
                } else {
                    HubMetricValueView(value: .rupees(estimate, caption: month?.isBank == true ? "Applied by the bank this month"
                                                        : "Estimate on \(drawn) drawn at \(HomeText.percent(todayRate))"))
                }
                Text(Self.startLine(loan))
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .hubCardSurface()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.loan.interest")
            HubRowGroup {
                HubListRow("Bank's repayment schedule",
                           subtitle: schedule.map { "\($0.emiCount + 1) instalments of \(HubFormat.paise($0.emi)) (the last differs) · total interest \(HubFormat.compactRupees(NSDecimalNumber(decimal: $0.totalInterest).doubleValue))" }
                               ?? (loan.statedRate == nil ? "Add the rate to see it"
                                   : loan.statedEMI == nil ? "Add the EMI to see it" : "Not available for these terms"),
                           symbol: "tablecells", area: .home, hint: "Opens the bank's month-by-month table",
                           identifier: "home.loan.schedule", tap: .push { HomeLoanSchedulePage(loan: loan) })
            }
        }
    }

    /// Facts fixed at sanction, closed until asked for: open they added a screenful to the page. The
    /// rate in force, which does change, is in Loan at a glance.
    private func terms(_ loan: HomeLoanStatus, today: String) -> some View {
        HubPageSection("Sanction", action: "Edit", hint: "Edits the loan's lender, amount and terms",
                       identifier: "home.loan.edit", tap: .action { editingLoan = true }) {
            HubRowGroup {
                HomeDisclosureRow(title: "Sanction terms", subtitle: "\(loan.lender) · \(HubFormat.compactRupees(loan.sanctionedAmount))",
                                  identifier: "home.loan.sanction.toggle", isOpen: $showsSanction)
                if showsSanction {
                    termRows(loan, today: today)
                }
            }
        }
    }

    @ViewBuilder private func termRows(_ loan: HomeLoanStatus, today: String) -> some View {
        HomeInfoRow(label: "Lender", value: loan.lender, detail: loan.scheme)
        HomeInfoRow(label: "Sanctioned", value: HubFormat.compactRupees(loan.sanctionedAmount),
                    detail: "On \(HomeText.date(loan.sanctionedOn)) · \(HubFormat.fullRupees(loan.sanctionedAmount))")
        HomeInfoRow(label: "Rate", value: loan.statedRate == nil ? HubMetricValue.notSet : "\(HomeText.percent(loan.rate(on: today))) a year",
                    detail: Self.rateDetail(loan, today: today))
            .accessibilityIdentifier("home.loan.rate")
        if let apr = loan.apr { HomeInfoRow(label: "APR", value: "\(apr.formatted())%") }
        HomeInfoRow(label: "Tenure", value: tenure(loan.tenureMonths),
                    detail: loan.tenureWorkedOut == true ? "Worked out from the EMI" : nil)
        HomeInfoRow(label: "Moratorium", value: HubFormat.count(loan.moratoriumMonths, "month"))
        HomeInfoRow(label: "EMI", value: loan.statedEMI.map(HubFormat.fullRupees) ?? HubMetricValue.notSet,
                    detail: "From \(HomeText.date(loan.firstEMIDate))")
        if let valid = loan.sanctionValidUntil { HomeInfoRow(label: "Valid until", value: HomeText.date(valid)) }
        if let note = loan.prepaymentNote, !note.isEmpty { HomeInfoRow(label: "Prepayment", value: "", detail: note) }
    }

    /// "12 months before EMIs start; the first EMI of ₹75,000 is due 5 Oct 2027.", saying only what is known.
    static func startLine(_ loan: HomeLoanStatus) -> String {
        let first = "the first EMI" + (loan.statedEMI.map { " of \(HubFormat.compactRupees($0))" } ?? "")
            + " is due \(HomeText.date(loan.firstEMIDate))."
        guard loan.moratoriumMonths > 0 else { return first.prefix(1).uppercased() + first.dropFirst() }
        return "\(HubFormat.count(loan.moratoriumMonths, "month")) before EMIs start; " + first
    }

    /// The lender's terms under the rate in force; once a change is in force the sanction's rate
    /// leads them, so the sanction stays in sight.
    static func rateDetail(_ loan: HomeLoanStatus, today: String) -> String {
        [loan.rateChange(on: today) == nil ? "" : "Sanctioned at \(HomeText.percent(loan.annualRate))", loan.rateBasis]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func tenure(_ months: Int) -> String {
        months % 12 == 0 ? HubFormat.count(months / 12, "year") : HubFormat.count(months, "month")
    }
}

/// A bullet whose symbol is grey and baseline-aligned with wrapping text.
struct HomeBulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.foregroundStyle(HubTheme.secondaryText).accessibilityHidden(true)
            configuration.title
        }
    }
}

/// One draw: amount, status word with its symbol, the planned and drawn days, the note, and one
/// button: "Mark as Drawn" for a draw still open, "Edit" for one already drawn.
struct HomeDrawRow: View {
    let number: Int
    let draw: HomeDraw
    let model: HomeAreaModel
    /// A capsule "Mark as Drawn" for the draws HomeLoanStatus.drawsToMark names; a text "Edit" for the rest.
    let prominent: Bool
    let edit: () -> Void

    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: overdue ? "exclamationmark.triangle.fill" : HomeText.drawSymbol(draw.status))
                .font(.body.weight(.semibold))
                .foregroundStyle(symbolStyle)
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Draw \(number) · \(HubFormat.compactRupees(draw.amount))").font(.body.weight(.semibold))
                    if overdue { Text("Overdue").font(HubType.supporting.weight(.semibold)) }
                    Text(dates).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    if let note = draw.note, !note.isEmpty {
                        Text(note).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Draw \(number), \(HubFormat.fullRupees(draw.amount)), \(overdue ? "Overdue, " : "")\(dates)\(draw.note.map { ", \($0)" } ?? "")")
                // On the text only: on the whole row it overrode the button's own identifier.
                .accessibilityIdentifier("home.draw.\(draw.id)")
                Button(action: edit) {
                    Text(prominent ? "Mark as Drawn" : "Edit")
                        .font(HubType.sectionAction)
                        .foregroundStyle(HubTheme.actionText)
                        .frame(minHeight: prominent ? nil : HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                }
                .modifier(HomeDrawButtonStyle(prominent: prominent))
                .accessibilityHint(draw.status == .drawn ? "Changes the draw's status or day" : "Records the day the bank released it")
                .accessibilityIdentifier("home.draw.\(draw.id).edit")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 12)
    }

    private var overdue: Bool { draw.isOverdue(today: model.today) }

    private var symbolStyle: AnyShapeStyle {
        if overdue { return AnyShapeStyle(HubTheme.overdueText) }
        return switch draw.status {
        case .drawn: AnyShapeStyle(HubTheme.Area.home.tint)
        case .planned: AnyShapeStyle(HubTheme.secondaryText)
        case .unconfirmed: AnyShapeStyle(HubTheme.cautionText)
        }
    }

    private var dates: String {
        let planned = HomeText.due(draw.plannedDate, today: model.today)
        switch draw.status {
        case .drawn:
            return "Drawn \(HomeText.day(draw.drawnOn ?? draw.plannedDate, today: model.today)) · planned \(HomeText.day(draw.plannedDate, today: model.today))"
        case .planned:
            return (overdue ? "Was due " : "Planned ") + planned
        case .unconfirmed:
            return "Not confirmed · \(overdue ? "was due" : "planned") \(planned)"
        }
    }
}

/// The capsule for the draw that is due; plain text for the others, so the list is not a column
/// of identical buttons.
private struct HomeDrawButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(HubTheme.actionText)
                .padding(.vertical, 4)
        } else {
            content.buttonStyle(.borderless)
        }
    }
}

/// Which draw the editor opens on, and whether it came from "Mark as Drawn".
struct HomeDrawEdit: Identifiable {
    let draw: HomeDraw
    let markingDrawn: Bool
    var id: String { draw.id }
}

/// Adds a draw or edits one: its amount and days, whether the lender has released it, and a note.
struct HomeDrawEditor: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let existing: HomeDraw?
    private let id: String
    @State private var amount: Double?
    @State private var planned: String
    @State private var note: String
    @State private var status: HomeDrawStatus
    @State private var day: Date
    @State private var failure: String?

    /// Only "Mark as Drawn" starts on Drawn; "Edit" starts on the recorded status, so saving an
    /// untouched planned draw cannot record it as released today.
    init(draw: HomeDraw?, markingDrawn: Bool = false) {
        existing = draw
        id = draw?.id ?? PlanStore.newHomeID("draw")
        _amount = State(initialValue: draw?.amount)
        _planned = State(initialValue: draw?.plannedDate ?? "")
        _note = State(initialValue: draw?.note ?? "")
        _status = State(initialValue: draw.map { Self.initialStatus(for: $0, markingDrawn: markingDrawn) } ?? .planned)
        let initial = draw?.drawnOn.flatMap(HealthEngine.date) ?? min(draw.flatMap { HealthEngine.date($0.plannedDate) } ?? Date(), Date())
        _day = State(initialValue: initial)
    }

    static func initialStatus(for draw: HomeDraw, markingDrawn: Bool) -> HomeDrawStatus {
        markingDrawn ? .drawn : draw.status
    }

    var body: some View {
        Form {
            Section {
                OptionalAmountField(title: "Amount", value: $amount, identifier: "home.drawEditor.amount")
                HubDateField("Planned", iso: $planned, identifier: "home.drawEditor.planned")
                if let existing { LabeledContent("Recorded as", value: HomeText.drawStatus(existing.status)) }
            } footer: {
                if let over = overSanction { Text(over) }
            }
            Section {
                Picker("Status", selection: $status) {
                    ForEach(HomeDrawStatus.allCases, id: \.self) { Text(HomeText.drawStatus($0)).tag($0) }
                }
                .accessibilityIdentifier("home.drawEditor.status")
                if status == .drawn {
                    // The same zone as the saved YYYY-MM-DD, so the picked day is the day stored.
                    DatePicker("Drawn on", selection: $day, in: ...Date(), displayedComponents: .date)
                        .environment(\.timeZone, HealthEngine.calendar.timeZone)
                        .environment(\.calendar, HealthEngine.calendar)
                        .accessibilityIdentifier("home.drawEditor.date")
                }
            } footer: {
                Text("Mark a draw drawn once the bank's message or statement shows the release.")
            }
            Section {
                HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "home.drawEditor.note")
            }
            if existing != nil {
                HomeSetupRemoveSection(title: "Delete draw", message: "The loan and its other draws stay.",
                                       identifier: "home.drawEditor.delete") {
                    try store.applyHomeSetup { try $0.removingDraw(id: id, today: HealthEngine.dateString(Date())) }
                }
            }
        }
        .navigationTitle(existing == nil ? "Add Draw" : "Draw of \(HubFormat.compactRupees(existing?.amount ?? 0))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .accessibilityIdentifier("home.drawEditor.save")
            }
        }
        .alert("Not saved yet", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    /// A caution, not a refusal: a lender can release more than it first sanctioned.
    private var overSanction: String? {
        guard let loan = store.data.homeStatus?.loan, let amount else { return nil }
        let total = loan.draws.filter { $0.id != id }.reduce(amount) { $0 + $1.amount }
        guard total > loan.sanctionedAmount else { return nil }
        return "All draws would come to \(HubFormat.fullRupees(total)), more than the \(HubFormat.fullRupees(loan.sanctionedAmount)) sanctioned."
    }

    private func save() {
        let draw = HomeDraw(id: id, plannedDate: planned, amount: amount ?? 0, status: status,
                            drawnOn: status == .drawn ? HealthEngine.dateString(day) : nil, note: note)
        do {
            try store.applyHomeSetup { try $0.savingDraw(draw, today: HealthEngine.dateString(Date())) }
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
