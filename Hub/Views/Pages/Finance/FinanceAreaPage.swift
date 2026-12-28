import SwiftUI
import HubCore

/// Everything the Finance page needs, read once per render from the plan and the cards store.
@MainActor struct FinanceAreaSummary {
    let today: String
    let finance: FinanceOverview
    let roadmap: FinanceRoadmap?
    /// The lowest balance still ahead; nil without a roadmap or its starting balance.
    let low: RoadmapTrough?
    let loan: HomeLoanModel
    /// The Home loan record's sanction: shown where the plan has no loan of its own, never copied into it.
    let sanction: HomeLoanStatus?
    let cards: CardsOverview
    /// Each person's money held in the owner's accounts, worked out to pay today.
    let held: [HeldMoneySettlement]
    /// The tax year's record and its estimate; nil until there is something to work one from.
    let tax: (record: TaxYearRecord, estimate: TaxEstimate)?
    /// The year of a record Hub has no rules for, so the row says that instead of "Not set up yet".
    let taxYearWithoutRules: String?
    /// Today's payments and the ones past their date, oldest first.
    struct Shortfall { let cardId: String; let title: String; let note: String }
    let shortfall: Shortfall?

    init(store: PlanStore, cards cardsStore: CardsStore, today: String = HealthEngine.dateString(Date())) {
        self.today = today
        finance = FinanceOverview(store: store)
        roadmap = store.financeWorkspace.roadmap
        low = roadmap.flatMap { RoadmapEngine.lowestAhead($0, today: today) }
        sanction = store.data.homeStatus?.loan
        loan = HomeLoanModel(store.financeWorkspace, loan: sanction, today: today)
        cards = CardsOverview(store: cardsStore, today: today, settledThrough: store.financeWorkspace.cardsSettledThrough)
        held = (store.financeWorkspace.heldMoney ?? []).map { HeldMoneyEngine.settlement($0, payOn: today) }
        let record = store.financeWorkspace.taxYear.flatMap { TaxPage.isEmpty($0) ? nil : $0 }
        tax = record.flatMap { record in TaxEngine.estimate(record, today: today).map { (record, $0) } }
        taxYearWithoutRules = tax == nil ? record?.year : nil
        // A card that credited less than its rules say needs a look: a row here rather than a banner.
        shortfall = cards.shortfalls.first.flatMap { first in
            first.shortfall.map { cycle in
                Shortfall(cardId: first.profile.id, title: "Check \(first.profile.nickname) rewards",
                          note: "Cycle to \(HubFormat.shortDate(cycle.cycle.end)) · credited \(first.reward(-cycle.difference)) less than expected")
            }
        }
    }

    var holdingsTotal: Double? {
        finance.holdings.isEmpty ? nil : finance.holdings.reduce(0) { $0 + $1.value }
    }

    var holdingsAsOf: String? { finance.holdings.map(\.asOf).filter { !$0.isEmpty }.max() }

    /// The roadmap's balance day by day, for the hero's line down to the low it names.
    var trend: [HubTrendPoint] {
        guard let roadmap else { return [] }
        let model = RoadmapCashModel(roadmap: roadmap, today: today)
        return (model.chart(model.openingRange)?.points ?? []).map {
            HubTrendPoint(date: ChartBucketing.isoString($0.date), value: $0.value)
        }
    }
}

/// The Finance page: what is in the bank and how low it gets, what to pay or do next, then one row per
/// part of the owner's money with what it holds now. A part switched off in Areas has no row, no to-do
/// and no menu item here. Shown as the body of FinanceHubView, and fit to be the root of its own tab.
struct FinanceAreaPage: View {
    private enum Update: String, Identifiable {
        case balance, cardStatement, taxPapers
        var id: String { rawValue }
    }

    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cardsStore
    @AppStorage(HubAreas.defaultsKey) private var hiddenAreas = ""
    @State private var addingHeld = false
    @State private var showingAllDue = false
    @State private var update: Update?
    @State private var updatingWithAI = false
    @State private var asking = false
    @State private var editingBalance = false
    @State private var opened = OverdueSelection()
    @State private var done: HubDoneTick?

    /// Today's card shows this many; the rest are one tap away.
    private static let shownToDo = 5

    private var areas: HubAreas { HubAreas(stored: hiddenAreas) }

    var body: some View {
        let summary = FinanceAreaSummary(store: store, cards: cardsStore)
        HubCategoryPage("Finance", area: .finance) {
            hero(summary)
                .padding(.top, HubTheme.Space.inner)
            toDo(summary)
        } secondary: {
            destinations(summary)
            about(summary)
            HubTourReplayRow(area: .finance)
        }
        .toolbar {
            // One control for both assistants, each under its own name, and for the updates by hand.
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Ask Hub", systemImage: "bubble.left.and.text.bubble.right") { asking = true }
                        .accessibilityIdentifier("askHub.open.finance")
                    if HubConnectionState.shared.isConnected {
                        Button("Update with AI", systemImage: "sparkles") { updatingWithAI = true }
                            .accessibilityIdentifier("finance.menu.ai")
                    }
                    // A rule rather than a titled Section: items inside a Section lose their identifiers.
                    Divider()
                    Button("Bank balance and card dues", systemImage: "banknote") { update = .balance }
                        .accessibilityIdentifier("finance.menu.balance")
                    if areas.shows(.cards) && HubConnectionState.shared.isConnected {
                        Button("Upload a card statement", systemImage: "doc.badge.plus") { update = .cardStatement }
                            .accessibilityIdentifier("finance.menu.cardStatement")
                    }
                    if areas.shows(.tax) {
                        Button("Upload tax papers", systemImage: "percent") { update = .taxPapers }
                            .accessibilityIdentifier("finance.menu.taxPapers")
                    }
                    if areas.shows(.heldMoney) {
                        Button("Add held money", systemImage: "person.badge.plus") { addingHeld = true }
                            .accessibilityIdentifier("finance.menu.addHeld")
                    }
                    HubAddPaperButton(identifier: "finance.menu.addPaper")
                } label: {
                    Text("Ask or update")
                }
                .accessibilityIdentifier("finance.menu")
            }
        }
        .navigationDestination(item: $update) { choice in
            switch choice {
            case .balance: FinanceSnapshotView()
            case .cardStatement: CardImportView()
            case .taxPapers: TaxYearPage(today: summary.today)
            }
        }
        .sheet(isPresented: $addingHeld) { HeldMoneyEditSheet(entry: nil, today: summary.today) }
        .sheet(isPresented: $updatingWithAI) { UpdateWithAISheet(page: .finance) }
        .sheet(isPresented: $asking) { AskHubSheet(section: .finance) }
        .sheet(isPresented: $editingBalance) { BankBalanceSheet(finance: store.financeWorkspace) }
        .overdueSelection($opened)
    }

    // MARK: Headline

    /// Cash now, with its date, then how low it gets. The second is a projection and says so in its own
    /// words, never as the first.
    @ViewBuilder private func hero(_ summary: FinanceAreaSummary) -> some View {
        let finance = summary.finance.finance
        let dated = HubFormat.parse(finance.asOf) == nil ? "date not set" : "as of \(HubFormat.shortDate(finance.asOf))"
        // The one balance is changed where it is read.
        let snapshot = HubTap.action { editingBalance = true }
        let trend = summary.trend
        let floor = summary.roadmap?.reserveFloor
        // A chart takes room even when there is nothing to draw, so it is only asked for with a trend.
        if HubTrend(trend, floor: floor, today: summary.today) != nil {
            HubHeroCard("In the bank", value: .rupees(finance.bankCash), freshness: finance.bankCash == nil ? nil : dated,
                        addTitle: "Add bank balance", add: snapshot, hint: "Changes the balance and its date",
                        identifier: "finance.card.bankCash", tap: snapshot) {
                HubMiniChart.trend(trend, floor: floor, today: summary.today, area: .finance)
            } rows: {
                lowestRow(summary)
            }
        } else {
            HubHeroCard("In the bank", value: .rupees(finance.bankCash), freshness: finance.bankCash == nil ? nil : dated,
                        addTitle: "Add bank balance", add: snapshot, hint: "Changes the balance and its date",
                        identifier: "finance.card.bankCash", tap: snapshot, rows: {
                lowestRow(summary)
            })
        }
    }

    private func lowestRow(_ summary: FinanceAreaSummary) -> some View {
        let lowest = Self.lowest(summary)
        return HubListRow(lowest.title, subtitle: lowest.detail, symbol: "chart.line.downtrend.xyaxis", area: .finance,
                          value: lowest.figure, warns: lowest.warns, hint: "Opens the money roadmap", identifier: "finance.card.cash",
                          tap: .push { MoneyRoadmapPage().hubCategoryStyle(.roadmap) })
            .hubTourAnchor(HubTourAnchorID.financeCash)
    }

    static func lowest(_ summary: FinanceAreaSummary) -> (title: String, figure: String?, detail: String, warns: Bool) {
        guard let roadmap = summary.roadmap else {
            return ("Lowest balance ahead", nil, "A money roadmap would show how low the balance gets. None is on this \(HubDevice.phone).", false)
        }
        guard let low = summary.low else {
            return ("Lowest balance ahead", nil, "Add a starting balance to the roadmap to see how low it gets.", false)
        }
        var detail = "On \(HubFormat.shortDate(low.date))"
        if let floor = roadmap.reserveFloor {
            detail += ", \(low.isBelowFloor ? "below" : "above") your \(HubFormat.compactRupees(floor)) floor"
        }
        if low.unknownAmountCount > 0 { detail += ". Some amounts are not set" }
        // The figure is the row's value, which shrinks rather than break: in the title it split mid-number at the largest text size.
        return ("Lowest ahead", HubFormat.fullRupees(low.balance), detail, low.isBelowFloor)
    }

    // MARK: To do

    /// Rows of the one to-do list (TodoList), so what is overdue here is what Today and the roadmap say is
    /// overdue.
    private func toDo(_ summary: FinanceAreaSummary) -> some View {
        let all = moneyTodos(summary.today)
        let shown = showingAllDue ? all : Array(all.prefix(Self.shownToDo))
        let hidden = all.count - shown.count
        let shortfall = areas.shows(.cards) ? summary.shortfall : nil
        return HubPageSection("To do", action: summary.roadmap == nil ? nil : "See all", hint: "Opens everything to do",
                              identifier: "finance.next.seeAll", tap: .category(.roadmap)) {
            HubRowGroup {
                if all.isEmpty && shortfall == nil && done == nil {
                    Text("Nothing due, and nothing coming up to do.")
                        .font(.body)
                        .padding(HubTheme.Space.cardPadding)
                        .accessibilityIdentifier("finance.next.empty")
                }
                HubTodoRows(items: shown, today: summary.today, identifierPrefix: "finance.next", showsArea: true, selection: $opened, done: $done)
                if hidden > 0 {
                    Button { showingAllDue = true } label: {
                        Text("Show \(hidden) more")
                            .font(HubType.sectionAction)
                            .foregroundStyle(HubTheme.actionText)
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("finance.next.showAll")
                }
                // Not a to-do with a day, so it is not in the list or its count: a card that needs a look.
                if let shortfall {
                    HubListRow(shortfall.title, subtitle: shortfall.note, symbol: "creditcard", area: .finance,
                               identifier: "finance.next.shortfall", tap: .push { CardDetailView(cardId: shortfall.cardId) })
                }
            }
        }
    }

    private func moneyTodos(_ today: String) -> [OverdueItem] {
        FinanceToDo.rows(HubTodo.items(store: store, cards: cardsStore, today: today, days: LedgerAgenda.days), today: today)
    }

    // MARK: Destinations

    private func destinations(_ summary: FinanceAreaSummary) -> some View {
        HubPageSection("Your money") {
            HubRowGroup {
                HubListRow("Money roadmap", subtitle: FinanceRowStatus.roadmap(summary.roadmap, todos: moneyTodos(summary.today),
                                                                                 today: summary.today),
                           symbol: "chart.line.uptrend.xyaxis", area: .finance, hint: "Opens the money roadmap", identifier: "roadmap.card",
                           tap: .category(.roadmap))
                if areas.shows(.homeLoan) {
                    HubListRow("Home loan", subtitle: FinanceRowStatus.loan(summary.loan, sanction: summary.sanction), symbol: "building.columns",
                               area: .finance, hint: "Opens the home loan", identifier: "finance.repayment", tap: .category(.homeLoan))
                }
                if areas.shows(.cards) {
                    HubListRow("Cards & rewards", subtitle: FinanceRowStatus.cards(summary.cards.nextDue, hasCards: !summary.cards.summaries.isEmpty),
                               symbol: "creditcard", area: .finance, hint: "Opens cards and rewards", identifier: "cards.card", tap: .category(.cards))
                }
                if areas.shows(.investments) {
                    HubListRow("Investments", subtitle: FinanceRowStatus.investments(total: summary.holdingsTotal, count: summary.finance.holdings.count,
                                                                                    asOf: summary.holdingsAsOf),
                               symbol: "chart.pie", area: .finance, hint: "Opens holdings and tax", identifier: "finance.holdings", tap: .category(.holdings))
                }
                if areas.shows(.tax) {
                    HubListRow("Tax this year", subtitle: summary.taxYearWithoutRules.map(TaxRules.missing) ?? FinanceRowStatus.tax(summary.tax?.estimate), symbol: "percent", area: .finance,
                               hint: "Opens the working", identifier: "finance.card.tax", tap: .push { TaxYearPage(today: summary.today) })
                }
                if areas.shows(.heldMoney) {
                    HubListRow("Held for others", subtitle: FinanceRowStatus.held(summary.held), symbol: "person.2", area: .finance,
                               hint: "Opens what to pay and how it is made up", identifier: "finance.card.held",
                               tap: heldTap(summary))
                }
                if areas.shows(.jobSwitch) {
                    HubListRow("Job switch", subtitle: FinanceRowStatus.job(store.financeWorkspace.jobSwitch, today: summary.today),
                               symbol: "briefcase", area: .finance, hint: "Opens the job search", identifier: "finance.jobSwitch.row",
                               tap: .push { JobSwitchPage(today: summary.today) })
                }
            }
        }
    }

    private func heldTap(_ summary: FinanceAreaSummary) -> HubTap {
        let today = summary.today
        if summary.held.count == 1, let id = summary.held.first?.entry.id { return .push { HeldMoneyPage(id: id, today: today) } }
        return .push { HeldMoneyListPage(today: today) }
    }

    private func about(_ summary: FinanceAreaSummary) -> some View {
        HubAboutSection(howTo: HubPageHelp.lines(for: HubTheme.Area.finance),
                        paragraphs: ["Balances are what you entered or uploaded; nothing here moves money."],
                        sources: summary.finance.finance.sourceNote.isEmpty ? [] : [summary.finance.finance.sourceNote])
    }
}

