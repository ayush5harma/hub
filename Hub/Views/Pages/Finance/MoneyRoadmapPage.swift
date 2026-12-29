import SwiftUI
import HubCore

/// The money roadmap on one page: how low the bank balance gets and why, the chart of it against the
/// reserve floor, what to pay or do, then the months and the reference material. Everything comes from
/// the owner's dated entries; an unknown amount is never a zero.
struct MoneyRoadmapPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    /// Nil until a range is picked: the chart then opens on the one that holds the low.
    @State private var chosenRange: ChartRange?
    @State private var selection: Date?
    @State private var editing: RoadmapEvent?
    @State private var opened = OverdueSelection()
    @State private var done: HubDoneTick?
    @State private var openMonths: Set<String> = []
    @State private var showDone = false
    @State private var showAllOverdue = false
    @State private var showAllMonths = false
    @State private var openAssumptions: Set<String> = []
    @State private var editingAssumption: RoadmapAssumption?
    @State private var addingAssumption = false
    @State private var adding = false
    @State private var addingIncome = false
    @State private var showAlerts = false
    @State private var updatingBalance = false
    @State private var updatingWithAI = false
    @State private var updatingFloor = false
    @State private var settingUp = false

    private static let overdueShown = 5
    private static let monthsShown = 6
    /// Far enough that "Later" holds every dated money to-do.
    private static let todoDays = 3_660

    var body: some View {
        if let roadmap = store.financeWorkspace.roadmap {
            content(roadmap)
        } else {
            HubCategoryPage("Money roadmap", area: .finance) {
                HubPageSection(HubSectionTitle.notSetUp) {
                    HubRowGroup {
                        HubListRow("Set up", subtitle: "Start from what is in the bank today", symbol: "banknote", area: .finance,
                                   identifier: "roadmap.setup", tap: .action { settingUp = true })
                    }
                }
                HubAboutSection(paragraphs: ["The roadmap lists what you have to pay or do, month by month, and how low the bank balance gets."])
            }
            .sheet(isPresented: $settingUp) { RoadmapSetupSheet() }
        }
    }

    private func content(_ roadmap: FinanceRoadmap) -> some View {
        let overview = RoadmapOverview(roadmap: roadmap)
        let model = RoadmapCashModel(roadmap: roadmap, today: overview.today)
        return HubCategoryPage(roadmap.title, area: .finance) {
            hero(model)
                .padding(.top, HubTheme.Space.inner)
            chartCard(model)
            causes(model)
            todo(overview)
        } secondary: {
            months(overview)
            tools(overview)
            assumptions(roadmap)
            references(roadmap)
            about(roadmap, overview: overview)
        }
        .onChange(of: chosenRange) { _, _ in selection = nil }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if HubConnectionState.shared.isConnected {
                        Button("Update with AI", systemImage: "sparkles") { updatingWithAI = true }
                            .accessibilityIdentifier("roadmap.update.ai")
                    }
                    Button("Starting balance", systemImage: "banknote") { updatingBalance = true }
                        .accessibilityIdentifier("roadmap.update.balance")
                    Button("Amount to keep in the bank", systemImage: "shield.lefthalf.filled") { updatingFloor = true }
                        .accessibilityIdentifier("roadmap.update.floor")
                } label: {
                    Text("Update")
                }
                .accessibilityIdentifier("roadmap.update")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add something to do", systemImage: "plus") { adding = true }
                    .accessibilityIdentifier("roadmap.todo.add")
            }
        }
        .sheet(isPresented: $updatingBalance) { RoadmapBalanceSheet(balance: roadmap.openingBalance) }
        .sheet(isPresented: $updatingFloor) { RoadmapFloorSheet(floor: roadmap.reserveFloor) }
        .sheet(isPresented: $updatingWithAI) { UpdateWithAISheet(page: .moneyRoadmap) }
        .roadmapEventActions(editing: $editing)
        .overdueSelection($opened)
        .sheet(isPresented: $adding) { RoadmapEventEditor(event: nil) }
        .sheet(isPresented: $addingIncome) { RoadmapEventEditor(event: nil, direction: .inflow) }
        .sheet(isPresented: $showAlerts) { RoadmapRemindersSheet() }
        .sheet(item: $editingAssumption) { RoadmapAssumptionSheet(assumption: $0) }
        .sheet(isPresented: $addingAssumption) { RoadmapAssumptionSheet(assumption: nil) }
    }

    // MARK: The answer

    @ViewBuilder private func hero(_ model: RoadmapCashModel) -> some View {
        let roadmap = model.roadmap
        if let low = RoadmapEngine.lowestAhead(roadmap, today: model.today), let balance = roadmap.openingBalance {
            let freshness = "From the balance of \(HubFormat.shortDate(balance.asOf))"
            let verdict = Self.verdict(low, floor: roadmap.reserveFloor, today: model.today)
            let tone: HubVerdictTone = low.isBelowFloor ? .caution : .normal
            if let note = model.incomeStops {
                HubHeroCard("Lowest balance ahead", value: .rupees(low.balance), freshness: freshness, verdict: verdict,
                            tone: tone, identifier: "roadmap.lowest", rows: {
                    HubListRow(note, subtitle: "Add what you expect, to see how this changes", symbol: "plus.circle",
                               area: .finance, hint: "Opens a new item for money coming in", identifier: "roadmap.addIncome",
                               tap: .action { addingIncome = true })
                })
            } else {
                HubHeroCard("Lowest balance ahead", value: .rupees(low.balance), freshness: freshness, verdict: verdict,
                            tone: tone, identifier: "roadmap.lowest")
            }
        } else {
            HubHeroCard("Lowest balance ahead", value: .rupees(nil),
                        verdict: "Add what is in the bank and its date to work this out.", addTitle: "Add starting balance",
                        add: .action { updatingBalance = true }, identifier: "roadmap.lowest")
        }
    }

    /// "On 5 Jan 2029, ₹7.65 L below your ₹3 L floor."
    static func verdict(_ low: RoadmapTrough, floor: Double?, today: String) -> String {
        var text = "On \(HubFormat.shortDate(low.date))"
        if let floor {
            text += low.isBelowFloor
                ? ", \(HubFormat.compactRupees(floor - low.balance)) below your \(HubFormat.compactRupees(floor)) floor."
                : ", above your \(HubFormat.compactRupees(floor)) floor."
        } else {
            text += ". You have set no floor to keep it above."
        }
        if low.unknownAmountCount > 0 {
            text += " \(HubFormat.count(low.unknownAmountCount, "amount")) not set, so the real low may differ."
        }
        return HomeLoanPage.whole(text)
    }

    // MARK: The chart

    @ViewBuilder private func chartCard(_ model: RoadmapCashModel) -> some View {
        if model.hasOpening {
            let range = chosenRange ?? model.openingRange
            let chart = model.chart(range)
            // With nothing selected the range's lowest point is the one marked; dragging selects another.
            let lowest = chart?.lowest.flatMap { ChartBucketing.date($0.iso) }.flatMap { day in chart?.points.last { $0.date <= day }?.date }
            let picked = (selection ?? lowest).flatMap { date in chart?.points.first { $0.date == date } }
            HubChartCard(ranges: [.month, .sixMonths, .year, .all],
                         range: Binding(get: { range }, set: { chosenRange = $0 }), rangeIdentifier: "roadmap.range",
                         emptyText: chart?.points.isEmpty ?? true ? "No dated amounts fall in this range." : nil,
                         identifier: "roadmap.chart") {
                if let picked {
                    HubChartHeader(caption: selection == nil ? "Lowest in view" : "Selected",
                                   value: .rupees(picked.value ?? picked.lowerBound),
                                   span: HubFormat.date(ChartBucketing.isoString(picked.date))
                                       + (picked.value == nil ? " · at least, an amount is not set" : ""))
                }
            } chart: {
                if let chart {
                    HubChart(series: [HubChartSeries(id: "cash", name: "Cash", mark: .area, stepped: true, points: .latest, values: chart.points)],
                             rules: model.roadmap.reserveFloor.map { [HubChartRule(label: "Floor", value: $0)] } ?? [],
                             area: .finance, unit: chart.unit, format: .rupees, domain: chart.window.start...chart.window.end,
                             title: "Projected cash", summary: chartSummary(model.roadmap, chart),
                             selection: Binding(get: { selection ?? lowest }, set: { selection = $0 }))
                }
            }
        }
    }

    private func chartSummary(_ roadmap: FinanceRoadmap, _ chart: RoadmapCashModel.Chart) -> String {
        var parts: [String] = []
        if let low = chart.lowest { parts.append("Lowest \(HubFormat.fullRupees(low.balance)) on \(HubFormat.date(low.iso))") }
        if let floor = roadmap.reserveFloor { parts.append("reserve floor \(HubFormat.fullRupees(floor))") }
        if chart.unknownCount > 0 { parts.append("\(HubFormat.count(chart.unknownCount, "amount")) not set, drawn as hollow points") }
        return parts.isEmpty ? "No balance in this range." : parts.joined(separator: "; ") + "."
    }

    /// The few large payments between now and a low under the floor, each open to move or change.
    @ViewBuilder private func causes(_ model: RoadmapCashModel) -> some View {
        let causes = model.causes
        if !causes.isEmpty {
            HubPageSection("The largest payments before then") {
                HubRowGroup {
                    ForEach(causes) { event in
                        HubListRow(event.title, subtitle: HubFormat.shortDate(event.date),
                                   value: event.amount.map(HubFormat.fullRupees), hint: "Opens the item to move or change it",
                                   identifier: "roadmap.cause.\(event.id)", tap: .action { editing = event })
                    }
                }
            }
        }
    }

    // MARK: To do

    /// Rows of the one to-do list (TodoList), as on Today and Finance, so the three agree on what is
    /// overdue; then what was done or skipped on the roadmap.
    @ViewBuilder private func todo(_ overview: RoadmapOverview) -> some View {
        let today = overview.today
        let items = FinanceToDo.rows(HubTodo.items(store: store, cards: cards, today: today, days: Self.todoDays), today: today)
        let overdue = items.filter { $0.isLate(on: today) }
        let dated = items.filter { !$0.date.isEmpty && !$0.isLate(on: today) }
        let week = dated.filter { (DayWording.days(from: today, to: $0.date) ?? 0) <= RoadmapTodos.weekDays }
        let after = dated.filter { (DayWording.days(from: today, to: $0.date) ?? 0) > RoadmapTodos.weekDays }
        let month = after.filter { $0.date.prefix(7) == today.prefix(7) }
        let later = Dictionary(grouping: after.filter { $0.date.prefix(7) != today.prefix(7) }) { String($0.date.prefix(7)) }
        let chores = items.filter { $0.date.isEmpty }
        let closed = RoadmapTodos.groups(overview.roadmap, today: today).done
        if let last = done {
            HubRowGroup {
                HubUndoRow(last.title, identifier: "roadmap.todo.undo") {
                    last.undo()
                    done = nil
                }
            }
        }
        if items.isEmpty {
            HubPageSection("To do") {
                Text(closed.isEmpty ? "Nothing to do yet. Add something with the plus button." : "Nothing left to do.")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .hubCardSurface()
                    .accessibilityIdentifier("roadmap.todo.empty")
            }
        }
        if !overdue.isEmpty {
            HubPageSection("Overdue") {
                HubRowGroup {
                    rows(showAllOverdue ? overdue : Array(overdue.prefix(Self.overdueShown)), today: today, showsArea: true)
                    if overdue.count > Self.overdueShown {
                        moreRow(showAllOverdue ? "Show fewer" : "Show \(overdue.count - Self.overdueShown) more overdue",
                                identifier: "roadmap.todo.moreOverdue") { showAllOverdue.toggle() }
                    }
                }
            }
        }
        todoSection("This week", week, today: today)
        todoSection("This month", month, today: today)
        if !later.isEmpty {
            HubPageSection("Later") {
                ForEach(later.keys.sorted(), id: \.self) { key in
                    let entries = later[key] ?? []
                    collapsible("\(HubFormat.monthYear(key)) · \(entries.count)", open: openMonths.contains(key),
                                identifier: "roadmap.todo.month.\(key)") { openMonths.formSymmetricDifference([key]) }
                    if openMonths.contains(key) { HubRowGroup { rows(entries, today: today) } }
                }
            }
        }
        todoSection("Any time", chores, today: today)
        if !closed.isEmpty {
            HubPageSection("Done") {
                collapsible("Done or skipped · \(closed.count)", open: showDone, identifier: "roadmap.todo.done") { showDone.toggle() }
                if showDone { HubRowGroup { ForEach(closed) { closedRow($0, today: today) } } }
            }
        }
    }

    @ViewBuilder private func todoSection(_ title: String, _ items: [OverdueItem], today: String) -> some View {
        if !items.isEmpty {
            HubPageSection(title) { HubRowGroup { rows(items, today: today) } }
        }
    }

    /// The one to-do row. The tick is kept for the undo row above, which serves every section.
    private func rows(_ items: [OverdueItem], today: String, showsArea: Bool = false) -> some View {
        HubTodoRows(items: items, today: today, identifierPrefix: "roadmap.todo", showsArea: showsArea, selection: $opened,
                    done: Binding(get: { nil }, set: { done = $0 }))
    }

    /// A closed line: the circle opens it again.
    private func closedRow(_ event: RoadmapEvent, today: String) -> HubTodoRow {
        HubTodoRow(event.title, due: DueLine(day: event.date, today: today, done: true), amount: RoadmapTodoText.amount(event),
                   area: .finance, leading: .tick(done: true) { store.setRoadmapStatus(event.id, .planned) },
                   identifier: "roadmap.todo.closed.\(event.id)",
                   tap: event.action == nil ? .action { editing = event } : .push { RoadmapActionPage(eventID: event.id) })
    }

    private func moreRow(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(HubType.sectionAction)
                .foregroundStyle(HubTheme.actionText)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(identifier)
    }

    private func collapsible(_ title: String, open: Bool, identifier: String, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Text(title).font(.body).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(HubTheme.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 28)
            .hubCardSurface()
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityValue(open ? "Shown" : "Hidden")
        .accessibilityIdentifier(identifier)
    }

    // MARK: Months and reference

    /// From this month on, six rows; the rest, past ones included, behind one more.
    private func months(_ overview: RoadmapOverview) -> some View {
        let all = overview.months
        let current = String(overview.today.prefix(7))
        let ahead = all.filter { $0.month >= current }
        let first = ahead.isEmpty ? Array(all.suffix(Self.monthsShown)) : Array(ahead.prefix(Self.monthsShown))
        return HubPageSection("Month by month") {
            HubRowGroup {
                ForEach(showAllMonths ? all : first) { month in
                    let balance = month.lowBalance ?? month.endBalance
                    let below = balance.map { low in overview.roadmap.reserveFloor.map { low < $0 } ?? false } ?? false
                    let parts = [month.month == current ? "This month" : nil,
                                 "In \(HubFormat.compactRupees(month.inflow)), out \(HubFormat.compactRupees(month.outflow))",
                                 below ? "below floor" : nil,
                                 month.unknownAmountCount > 0 ? "\(HubFormat.count(month.unknownAmountCount, "amount")) not set" : nil]
                    HubListRow(HubFormat.monthYear(month.month), subtitle: parts.compactMap { $0 }.joined(separator: " · "),
                               symbol: below ? "arrow.down.to.line" : nil, area: .finance,
                               value: FinanceFigure.compact(month.endBalance), warns: below, hint: "Opens the items for this month",
                               identifier: "roadmap.month.\(month.month)", tap: .push { RoadmapMonthPage(month: month.month) })
                }
                if all.count > first.count {
                    moreRow(showAllMonths ? "Show fewer months" : "Show all \(all.count) months",
                            identifier: "roadmap.months.all") { showAllMonths.toggle() }
                }
            }
        }
    }

    private func tools(_ overview: RoadmapOverview) -> some View {
        // Once something was written or a line deleted, there may be a reminder left to complete.
        let enabled = overview.reminderCount > 0 || overview.roadmap.events.contains { $0.remind && !$0.status.isOpen }
            || overview.roadmap.deletedEventIDs?.isEmpty == false || !store.connections.lastReminderSync.isEmpty
        return HubPageSection(HubSectionTitle.tools) {
            HubRowGroup {
                HubListRow("Add alerts to Reminders",
                           subtitle: overview.reminderCount == 0
                               ? (enabled ? "No open item asks for one. Old reminders can be completed" : "No open item asks for an alert")
                               : "\(HubFormat.count(overview.reminderCount, "upcoming item")), previewed before anything is written",
                           symbol: "bell.badge", area: .finance, hint: "Opens a preview of the reminders", identifier: "roadmap.alerts",
                           tap: .action { showAlerts = true })
                    .disabled(!enabled)
                HubListRow("All dated items", subtitle: "Every line, month by month", symbol: "list.bullet", area: .finance,
                           identifier: "roadmap.options.allData", tap: .push { RoadmapAllEventsPage() })
            }
        }
    }

    private func assumptions(_ roadmap: FinanceRoadmap) -> some View {
        HubPageSection("Assumptions") {
            FinanceRowCard {
                ForEach(roadmap.assumptions) { assumption in
                    VStack(alignment: .leading, spacing: 0) {
                        assumptionRow(assumption)
                        // Beside the row rather than inside it: a button within a button cannot be tapped.
                        if openAssumptions.contains(assumption.id) {
                            Button("Edit") { editingAssumption = assumption }
                                .font(HubType.sectionAction)
                                .buttonStyle(.borderless)
                                .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget,
                                       alignment: .leading)
                                .padding(.horizontal, HubTheme.Space.cardPadding)
                                .accessibilityIdentifier("roadmap.assumption.\(assumption.id).edit")
                        }
                    }
                }
                Button { addingAssumption = true } label: {
                    Label("Add an assumption", systemImage: "plus")
                        .font(HubType.sectionAction)
                        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("roadmap.assumption.add")
            }
        }
    }

    private func assumptionRow(_ assumption: RoadmapAssumption) -> some View {
        let open = openAssumptions.contains(assumption.id)
        let title = assumption.title ?? assumption.text
        return Button { openAssumptions.formSymmetricDifference([assumption.id]) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title).font(.body).foregroundStyle(.primary)
                        .lineLimit(open ? nil : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(HubTheme.secondaryText)
                }
                if assumption.status == .toConfirm {
                    Text("To confirm").font(HubType.footnote.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
                }
                if open {
                    if assumption.title != nil { Text(assumption.text).font(HubType.supporting).foregroundStyle(.primary) }
                    if let source = assumption.source {
                        Text("From: \(source)").font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityValue(open ? "Shown" : "Hidden")
        .accessibilityIdentifier("roadmap.assumption.\(assumption.id)")
    }

    private func about(_ roadmap: FinanceRoadmap, overview: RoadmapOverview) -> some View {
        var paragraphs = [String]()
        if let note = roadmap.reserveNote, !note.isEmpty { paragraphs.append(note) }
        paragraphs.append(overview.provenance.joined(separator: " · ") + ".")
        paragraphs.append("An item without an amount is never added as zero.")
        return HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.roadmap), paragraphs: paragraphs)
    }

    @ViewBuilder private func references(_ roadmap: FinanceRoadmap) -> some View {
        if let references = store.financeWorkspace.referenceSections, !references.isEmpty {
            HubPageSection("References") {
                HubRowGroup {
                    ForEach(references) { section in
                        HubListRow(section.title, subtitle: "Master plan reference · historical", symbol: "text.book.closed", area: .finance, tap: .push {
                            ScrollView { Text(section.body).frame(maxWidth: .infinity, alignment: .leading).padding().textSelection(.enabled) }
                                .navigationTitle(section.title).navigationBarTitleDisplayMode(.inline)
                        })
                    }
                }
            }
        }
    }
}

// MARK: - Months and items

/// One month's items, opened from the month rows or the Next and This month cards.
struct RoadmapMonthPage: View {
    let month: String
    @Environment(PlanStore.self) private var store
    @State private var editing: RoadmapEvent?

    var body: some View {
        let data = store.financeWorkspace.roadmap.flatMap { roadmap in RoadmapEngine.months(roadmap).first { $0.month == month } }
        HubCategoryPage(HubFormat.monthYear(month), area: .finance) {
            if let data {
                HubPageSection("Cash") {
                    FinanceRowCard {
                        FinanceInfoRow(title: "In", trailing: FinanceFigure.compact(data.inflow), trailingSpoken: FinanceFigure.full(data.inflow))
                        FinanceInfoRow(title: "Out", trailing: FinanceFigure.compact(data.outflow), trailingSpoken: FinanceFigure.full(data.outflow))
                        FinanceInfoRow(title: "End balance",
                                       subtitle: data.unknownAmountCount > 0 ? "\(HubFormat.count(data.unknownAmountCount, "amount")) not set, so this is an estimate" : nil,
                                       trailing: FinanceFigure.compact(data.endBalance), trailingSpoken: FinanceFigure.full(data.endBalance))
                    }
                }
            } else {
                HubAboutSection("Nothing dated", paragraphs: ["No item is dated in this month."])
            }
        } secondary: {
            if let data {
                HubPageSection("Items") {
                    FinanceRowCard {
                        ForEach(data.events) { event in RoadmapEventRow(event: event) { editing = $0 } }
                    }
                }
            }
        }
        .columnsOnPadOnly()
        .roadmapEventActions(editing: $editing)
    }
}

/// Every item by month, for "Show All Data".
struct RoadmapAllEventsPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editing: RoadmapEvent?

    var body: some View {
        let months = store.financeWorkspace.roadmap.map { RoadmapEngine.months($0) } ?? []
        let left = HubPageColumnsLayout.leftCount(months.map { $0.events.count + 1 })
        HubCategoryPage("All items", area: .finance) {
            ForEach(months.prefix(left)) { section($0) }
        } secondary: {
            ForEach(months.dropFirst(left)) { section($0) }
        }
        .columnsOnPadOnly()
        .roadmapEventActions(editing: $editing)
    }

    private func section(_ month: RoadmapMonth) -> some View {
        HubPageSection(HubFormat.monthYear(month.month)) {
            FinanceRowCard {
                ForEach(month.events) { event in RoadmapEventRow(event: event) { editing = $0 } }
            }
        }
    }
}

/// A dated item: date, title, status words and the amount with its sign. One control; choosing it
/// offers done, skipped or planned.
struct RoadmapEventRow: View {
    let event: RoadmapEvent
    let onSelect: (RoadmapEvent) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var dateWidth: CGFloat = 58

    var body: some View {
        Button { onSelect(event) } label: {
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(HubFormat.shortDate(event.date)).font(.subheadline.weight(.semibold))
                    Text(HubFormat.weekday(event.date)).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                }
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : dateWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.body)
                        .foregroundStyle(event.status == .skipped ? HubTheme.secondaryText : Color.primary)
                        .strikethrough(event.status == .skipped)
                    if let line = statusLine {
                        Text(line).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                    if let note = event.note {
                        Text(note).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let amount = amountText {
                    Text(amount)
                        .font(.body.monospacedDigit().weight(.semibold))
                        .foregroundStyle(event.amount == nil ? HubTheme.secondaryText : Color.primary)
                }
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.spoken(event)))
        .accessibilityHint("Choose done, skipped or planned")
        .accessibilityIdentifier("roadmap.event.\(event.id)")
    }

    private var statusLine: String? {
        let parts = [Self.statusName(event.status).map { $0.prefix(1).uppercased() + $0.dropFirst() },
                     event.time.map(HubFormat.time),
                     event.remind ? "Alert on" : nil]
        let line = parts.compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    private var amountText: String? {
        if event.direction == .neutral && event.amount == nil { return nil }
        let sign = event.direction == .inflow ? "+" : (event.direction == .outflow ? "−" : "")
        return event.amount.map { sign + HubFormat.compactRupees($0) } ?? HubMetricValue.notSet
    }

    /// Nil for a planned item, which needs no word.
    static func statusName(_ status: RoadmapStatus) -> String? {
        switch status {
        case .planned: nil
        case .toConfirm: "to confirm"
        case .done: "done"
        case .skipped: "skipped"
        }
    }

    static func spoken(_ event: RoadmapEvent) -> String {
        var parts = [HubFormat.weekdayDate(event.date)]
        if let time = event.time { parts.append(HubFormat.time(time)) }
        parts.append(event.title)
        switch event.direction {
        case .inflow: parts.append("money in " + HubAmount.full(event.amount, unknown: "amount not set"))
        case .outflow: parts.append("money out " + HubAmount.full(event.amount, unknown: "amount not set"))
        case .neutral: if let amount = event.amount { parts.append(HubFormat.fullRupees(amount)) }
        }
        parts.append(statusName(event.status) ?? "planned")
        if event.remind { parts.append("alert on") }
        if let note = event.note { parts.append(note) }
        return parts.joined(separator: ", ")
    }
}

/// The done / skipped / planned choice for a tapped item, and the way to its details.
private struct RoadmapEventActions: ViewModifier {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @Binding var editing: RoadmapEvent?
    @State private var detail: RoadmapEvent?
    @State private var deleting: RoadmapEvent?

    func body(content: Content) -> some View {
        content.sheet(item: $detail) { event in
            NavigationStack {
                RoadmapActionPage(eventID: event.id)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { detail = nil } } }
            }
        }
        .confirmationDialog(editing?.title ?? "", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
                                   titleVisibility: .visible) {
            if let event = editing {
                if event.status != .done { Button("Mark done") { store.setRoadmapStatus(event.id, .done) } }
                if event.status != .skipped { Button("Skip") { store.setRoadmapStatus(event.id, .skipped) } }
                if event.status != .planned { Button("Back to planned") { store.setRoadmapStatus(event.id, .planned) } }
                Button("Details and edit") { detail = event }
                Button("Delete", role: .destructive) { deleting = event }
                Button("Cancel", role: .cancel) {}
            }
        } message: {
            if let event = editing { Text("\(HubFormat.weekdayDate(event.date)) · now \(RoadmapEventRow.statusName(event.status) ?? "planned")") }
        }
        .alert(RoadmapDeletion.title, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { event in
            Button("Delete", role: .destructive) { store.updateRoadmap { $0.removingEvent(id: event.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { event in
            Text(RoadmapDeletion.message(event, plan: store.data, cards: cards.workspace))
        }
    }
}

extension View {
    func roadmapEventActions(editing: Binding<RoadmapEvent?>) -> some View {
        modifier(RoadmapEventActions(editing: editing))
    }
}
