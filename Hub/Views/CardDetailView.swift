import SwiftUI
import HubCore

/// Expected against credited rewards per statement month, for the card detail chart. Credited is
/// only drawn for cycles that can be checked: an unchecked cycle is a gap, never a zero.
struct CardRewardsChart {
    let window: ChartWindow
    let expected: [HubChartPoint]
    let credited: [HubChartPoint]
    let format: HubChartValueFormat
    let isPoints: Bool

    static func make(summary: CardSummary, workspace: CardsWorkspace, range: ChartRange, today: String) -> CardRewardsChart? {
        guard let rules = summary.ruleSet, !summary.profile.isDebit, let anchor = ChartBucketing.date(today),
              let window = ChartWindow.make(range, anchor: anchor, direction: .past, unit: .month) else { return nil }
        let cycles = RewardsEngine.cycleRewards(profile: summary.profile, ruleSet: rules, transactions: workspace.transactions,
                                                statements: workspace.statements, today: today)
        func points(_ value: (CardCycleRewards) -> Double?) -> [HubChartPoint] {
            let raw = cycles.compactMap { cycle in ChartBucketing.date(cycle.cycle.end).map { ChartPoint(date: $0, value: value(cycle)) } }
            return HubChartPoint.from(ChartBucketing.buckets(raw, in: window, aggregation: .sum))
        }
        let isPoints = rules.rewardCurrency == .points
        return CardRewardsChart(window: window, expected: points { $0.expectedOnStatement },
                                credited: points { $0.checkable ? $0.creditedOnStatement : nil },
                                format: isPoints ? .number(unit: "pts", fractionDigits: 0) : .rupees, isPoints: isPoints)
    }

    func value(_ amount: Double?) -> HubMetricValue {
        guard let amount else { return HubMetricValue(value: nil) }
        return isPoints ? HubMetricValue(value: CardText.number(amount), unit: "pts", spoken: "\(CardText.number(amount)) points") : .rupees(amount)
    }
}

/// One card: rewards expected against credited per statement month, then milestones the
/// owner can chase, statements, transactions with search, the rules with their sources, and the
/// provisional rows entered by hand.
struct CardDetailView: View {
    let cardId: String
    @Environment(CardsStore.self) private var store
    @State private var query = ""
    @State private var addingManual = false
    @State private var editing = false
    @Environment(\.dismiss) private var dismiss
    @State private var removing: CardTransaction?
    @State private var removingPayment: CardBillPayment?
    @State private var recording: CardBillToRecord?
    @State private var error: String?
    @State private var range: ChartRange = .sixMonths
    @State private var selection: Date?
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var titleInColumn: Bool { HubIPad.isWide(sizeClass) }

    var body: some View {
        if let profile = store.workspace.profile(id: cardId) {
            content(CardSummary(profile: profile, workspace: store.workspace, catalog: store.catalog, today: HealthEngine.dateString(Date())))
                // Removing the card from its own editor leaves the page with nothing to show.
                .onDisappear { if store.workspace.profile(id: cardId) == nil { dismiss() } }
        } else {
            HubCategoryPage("Card", area: .finance) {
                HubAboutSection("Card not found", paragraphs: ["It is no longer in cards.json."])
            }
        }
    }

    private func content(_ summary: CardSummary) -> some View {
        let today = HealthEngine.dateString(Date())
        let chart = CardRewardsChart.make(summary: summary, workspace: store.workspace, range: range, today: today)
        let ranges: [ChartRange] = [.sixMonths, .year]
        // What is owed comes first, so the range picker moves below it, next to the chart it changes.
        return HubDetailPage(summary.profile.nickname, ranges: summary.profile.isDebit && !titleInColumn ? ranges : [], range: $range,
                             rangeIdentifier: "cards.range") {
            if titleInColumn { HubColumnTitle(summary.profile.nickname) }
            if !summary.profile.isDebit {
                payment(summary, today: today)
                FinanceRangePicker(ranges: ranges, range: $range, identifier: "cards.range")
            } else if titleInColumn {
                FinanceRangePicker(ranges: ranges, range: $range, identifier: "cards.range")
            }
            header(summary, chart: chart)
        } chart: {
            chartBody(summary, chart: chart)
        } content: {
            if let error {
                HubAlertCard("That did not work", message: error, identifier: "cards.error")
            }
            payments(summary)
            milestones(summary)
            statements(summary)
            transactions(summary)
        } secondary: {
            // A wide iPad: the card's history on the left; its rules, password and About on the
            // right.
            CardRulesSummary(summary: summary)
            password(summary)
            about(summary)
        }
        .accessibilityIdentifier("cards.detail")
        // On iPad the card's name leads the column: in the middle of the bar it took a second row.
        .hubColumnTitle(summary.profile.nickname, inColumn: titleInColumn, otherwise: .inline)
        .onChange(of: range) { _, _ in selection = nil }
        .searchable(text: $query, prompt: "Search transactions")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }.accessibilityIdentifier("cards.edit")
            }
            if !summary.profile.isDebit {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add a charge", systemImage: "plus") { addingManual = true }.accessibilityIdentifier("cards.addManual")
                }
            }
        }
        .sheet(isPresented: $editing) { CardEditorSheet(profile: summary.profile) }
        .sheet(item: $recording) { CardPaymentSheet(item: $0) }
        .confirmationDialog("Remove this payment record?",
                            isPresented: Binding(get: { removingPayment != nil }, set: { if !$0 { removingPayment = nil } }),
                            titleVisibility: .visible, presenting: removingPayment) { payment in
            Button("Remove", role: .destructive) {
                attempt { try store.update { $0.removingPayment(id: payment.id, cardId: cardId) } }
                removingPayment = nil
            }
            .accessibilityIdentifier("cards.payment.confirmRemove")
        } message: { _ in
            Text("The bill goes back on your to-do list.")
        }
        .sheet(isPresented: $addingManual) { ManualTransactionSheet(cardId: cardId) }
        .confirmationDialog("Remove this provisional row?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { row in
            Button("Remove", role: .destructive) {
                attempt { try store.removeManualTransaction(id: row.id) }
                removing = nil
            }
            .accessibilityIdentifier("finance.card.confirmRemoveRow")
        } message: { row in
            Text("\(row.description), \(HubFormat.exactRupees(row.amountINR)) on \(HubFormat.date(row.date)), was typed by hand and will not come back with an import.")
        }
    }

    // MARK: Payment

    /// What to pay and by when, above anything about rewards: it is why the page is opened from a due row.
    private func payment(_ summary: CardSummary, today: String) -> some View {
        FinanceRowCard {
            if let due = summary.payment {
                let credit = (due.amountINR ?? 0) < 0
                FinanceInfoRow(title: "\(due.date < today ? "Payment was due" : "Payment due") \(HubFormat.date(due.date))",
                               subtitle: [CardText.dueTiming(due.date, today: today), due.estimated ? "Estimated" : nil]
                                   .compactMap { $0 }.joined(separator: " · "),
                               trailing: due.amountINR.map { credit ? "\(HubFormat.fullRupees(-$0)) in credit" : HubFormat.fullRupees($0) }
                                   ?? HubMetricValue.notSet)
                    .accessibilityIdentifier("finance.cardDue")
                if let payable = summary.payableBill {
                    HubListRow("Record it as paid", subtitle: "The amount and the day, both yours to change",
                               symbol: "checkmark.circle", area: .finance, identifier: "finance.cardDue.markPaid",
                               tap: .action { recording = CardBillToRecord(bill: payable) })
                }
            } else {
                FinanceInfoRow(title: "Payment due", subtitle: "No statement or cycle day gives a date", trailing: HubMetricValue.notSet)
                    .accessibilityIdentifier("finance.cardDue")
            }
        }
    }

    @ViewBuilder private func payments(_ summary: CardSummary) -> some View {
        let recorded = (summary.profile.billPayments ?? []).sorted { ($0.paidOn, $0.id) > ($1.paidOn, $1.id) }
        if !recorded.isEmpty {
            HubPageSection("Payments you recorded") {
                HubRowGroup {
                    ForEach(recorded.prefix(6)) { payment in
                        HubListRow("Paid \(HubFormat.date(payment.paidOn))", subtitle: "Bill due \(HubFormat.date(payment.dueDate))",
                                   value: payment.amountINR.map(HubFormat.fullRupees) ?? "Amount not known",
                                   hint: "Removes this record", identifier: "cards.payment.\(payment.id)",
                                   tap: .action { removingPayment = payment })
                    }
                }
            }
        }
    }

    // MARK: Header and chart

    private func header(_ summary: CardSummary, chart: CardRewardsChart?) -> some View {
        if let chart, let selection, let point = chart.expected.first(where: { $0.date == selection }) {
            let credited = chart.credited.first { $0.date == selection }?.value
            let creditText = credited.map { "credited \(chart.value($0).spokenValue)" } ?? "credit not checked yet"
            return HubChartHeader(caption: "Expected", value: chart.value(point.value ?? point.lowerBound),
                                  span: HubFormat.monthYear(String(ChartBucketing.isoString(selection).prefix(7))) + " · " + creditText)
        }
        let reward = summary.cycleReward
        let span = summary.currentCycle.map { "\(HubFormat.shortDate($0.start)) – \(HubFormat.shortDate($0.end))" + ($0.estimated ? " · estimated" : "") } ?? "Cycle not known"
        return HubChartHeader(caption: "Expected this cycle", value: HubMetricValue(value: reward.value, unit: reward.unit, spoken: reward.spoken), span: span)
    }

    @ViewBuilder private func chartBody(_ summary: CardSummary, chart: CardRewardsChart?) -> some View {
        if summary.profile.isDebit {
            note("Debit card: listed for paying card bills only; no rewards are tracked.")
        } else if summary.ruleSet == nil {
            note("No rules for this card yet: its rewards are not known, so nothing is drawn.")
        } else if let chart, !chart.expected.isEmpty || !chart.credited.isEmpty {
            HubChart(series: [HubChartSeries(id: "expected", name: "Expected", mark: .bar, values: chart.expected),
                              HubChartSeries(id: "credited", name: "Credited", mark: .bar, emphasized: false, values: chart.credited)],
                     area: .finance, unit: .month, format: chart.format, domain: chart.window.start...chart.window.end,
                     title: "Rewards by statement month",
                     summary: "Expected and credited rewards for each statement month; a month not yet checked has no credited bar.",
                     selection: $selection)
        } else {
            note("No spend is recorded in this range.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, HubTheme.Space.inner)
    }

    // MARK: Sections

    @ViewBuilder private func milestones(_ summary: CardSummary) -> some View {
        if !summary.milestones.isEmpty {
            HubPageSection("Milestones") {
                FinanceRowCard {
                    ForEach(summary.milestones) { progress in
                        MilestoneProgressRow(progress: progress, tint: HubTheme.Area.finance.tint) {
                            attempt { try store.setChasing(progress.milestoneId, chasing: !progress.chasing, cardId: cardId) }
                        }
                        .padding(HubTheme.Space.cardPadding)
                    }
                }
                Text("Chasing a milestone adds its value to Which card. Spend comes from your rows, not the bank's count.")
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText).padding(.horizontal, HubTheme.Space.cardPadding)
            }
        }
    }

    private func statements(_ summary: CardSummary) -> some View {
        HubPageSection("Statements") {
            if summary.statements.isEmpty {
                FinanceRowCard { FinanceInfoRow(title: "No statements yet", subtitle: "Import a statement PDF from Cards & rewards") }
            } else {
                FinanceRowCard {
                    ForEach(summary.statements) { statement in
                        FinanceInfoRow(title: period(statement), subtitle: statementDetail(statement))
                    }
                }
            }
        }
    }

    private func statementDetail(_ statement: CardStatement) -> String {
        var lines = [[totalDue(statement.totals.totalDue),
                      (statement.totals.totalDue ?? 0) < 0 ? "nothing to pay" : statement.dueDate.map { "due \(HubFormat.date($0))" } ?? "due date not known",
                      statement.kind == .annual ? "annual statement" : nil].compactMap { $0 }.joined(separator: " · "),
                     reconciliation(statement.reconciliation)]
        if statement.reconciliation.signsCorrected {
            lines.append("Signs corrected: a balance printed with \"Cr\" was read as a credit to reconcile.")
        }
        if !statement.rewardLines.isEmpty {
            lines.append(statement.rewardLines.map { "\($0.label) (\(CardText.number($0.amount)) \($0.unit == .points ? "pts" : "₹"))" }.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }

    /// Words, not colour: how the statement's own totals compare with its rows.
    private func reconciliation(_ r: CardReconciliation) -> String {
        switch r.status {
        case .ok: r.signsCorrected ? "Reconciles (signs corrected)" : "Reconciles"
        case .mismatch: "Off by \(HubAmount.full(r.differenceINR.map(abs), unknown: "an amount that is not known"))"
        case .notApplicable: "Not checked"
        }
    }

    /// A negative total due is a credit balance (signs corrected on import, or printed negative).
    private func totalDue(_ value: Double?) -> String {
        guard let value else { return "Total due not known" }
        return value < 0 ? "Credit balance \(HubFormat.exactRupees(-value))" : "Total due \(HubFormat.fullRupees(value))"
    }

    private func period(_ s: CardStatement) -> String {
        if let start = s.periodStart, let end = s.periodEnd { return "\(HubFormat.shortDate(start)) to \(HubFormat.date(end))" }
        return (s.statementDate ?? s.periodEnd).map { "Statement \(HubFormat.date($0))" } ?? "Undated statement"
    }

    private func transactions(_ summary: CardSummary) -> some View {
        let all = store.workspace.transactions.filter { $0.cardId == cardId }.sorted { $0.date > $1.date }
        let shown = query.isEmpty ? all : all.filter {
            [$0.description, $0.merchantKey ?? "", CardText.category($0.category), $0.date].joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        return HubPageSection("Transactions") {
            if shown.isEmpty {
                FinanceRowCard { FinanceInfoRow(title: all.isEmpty ? "No transactions yet" : "No transactions match") }
            } else {
                FinanceRowCard {
                    ForEach(shown.prefix(200)) { t in
                        TransactionRow(transaction: t)
                            .padding(.horizontal, HubTheme.Space.cardPadding)
                            .padding(.vertical, 10)
                            .contextMenu {
                                Picker("Category", selection: Binding(get: { t.category }, set: { category in
                                    attempt { try store.editTransaction(id: t.id, category: category, paidVia: t.paidVia) }
                                })) {
                                    ForEach(CardCategory.allCases, id: \.self) { Text(CardText.category($0)).tag($0) }
                                }
                                .pickerStyle(.menu)
                                RoutePicker(selection: Binding(get: { t.paidVia }, set: { route in
                                    attempt { try store.editTransaction(id: t.id, category: t.category, paidVia: route) }
                                }))
                                .pickerStyle(.menu)
                                if t.isProvisional {
                                    Button("Remove this provisional row", role: .destructive) { removing = t }
                                }
                            }
                    }
                }
            }
            if shown.count > 200 {
                Text("Showing the latest 200; search to narrow.").font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
            }
            if !all.isEmpty {
                Text("Touch and hold a row to change its category or how it was paid. Your edits are kept when the statement is imported again.")
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText).padding(.horizontal, HubTheme.Space.cardPadding)
            }
        }
    }

    @ViewBuilder private func password(_ summary: CardSummary) -> some View {
        if summary.profile.hasStoredPassword {
            HubPageSection("Statement password") {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    Text("A statement password is remembered for this card in this \(HubDevice.phone)'s keychain. It is never sent anywhere.")
                        .font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    Button("Forget the password", role: .destructive) {
                        attempt {
                            try HubKeychain.statementPasswords.delete(cardId)
                            try store.setStoredPassword(false, cardId: cardId)
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
                .hubCardSurface()
            }
        }
    }

    private func about(_ summary: CardSummary) -> some View {
        HubAboutSection(paragraphs: [
            "Expected rewards come from this card's rules and your imported rows; credited rewards come from statements that can be checked. A month whose credit is not yet checkable has no credited bar.",
            "A provisional row is a charge you entered before its statement; the statement replaces it when it arrives.",
        ])
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = error.localizedDescription }
    }
}

/// The card's rule set: status, what earns what, exclusions, sources and where the figures come from.
struct CardRulesSummary: View {
    let summary: CardSummary

    var body: some View {
        HubPageSection("Rules") {
            if let rules = summary.ruleSet {
                FinanceRowCard {
                    FinanceInfoRow(title: rules.product, subtitle: "Rules \(CardText.status(rules.status).lowercased())")
                    ForEach(rules.earn.sorted { $0.priority > $1.priority }) { rule in
                        FinanceInfoRow(title: CardText.rupeeSign(rule.label), trailing: Self.rate(rule), trailingSpoken: Self.rate(rule) + (rule.stacks ? ", on top of base" : ""))
                    }
                    if !rules.exclusions.isEmpty {
                        FinanceInfoRow(title: "Earns nothing on", subtitle: rules.exclusions.map(CardText.category).joined(separator: ", "))
                    }
                    ForEach(rules.sources, id: \.url) { source in
                        if let url = URL(string: source.url), url.scheme == "https" {
                            Link(destination: url) {
                                Label(source.title ?? url.host() ?? source.url, systemImage: "arrow.up.right.square")
                                    .font(HubType.supporting)
                                    .foregroundStyle(HubTheme.actionText)
                                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                                    .padding(.horizontal, HubTheme.Space.cardPadding)
                            }
                        }
                    }
                }
                Text([rules.effectiveFrom.map { "Effective \(HubFormat.date($0))" } ?? "Effective date not known",
                      rules.verifiedOn.map { "checked \(HubFormat.date($0))" } ?? "never checked",
                      rules.pointValue?.cashINR.map { "1 point = ₹\(CardText.number($0))" } ?? (rules.rewardCurrency == .points ? "point value not known" : "")]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText).padding(.horizontal, HubTheme.Space.cardPadding)
            } else {
                FinanceRowCard {
                    FinanceInfoRow(title: "No rules for this card", subtitle: "The catalog has no rule set for \(summary.profile.productKey).")
                }
            }
        }
    }

    /// "10% back" or "2 pts per ₹100"; "rate not known" when the rule does not say.
    static func rate(_ rule: CardEarnRule) -> String {
        if let rate = rule.rate { return rate == 0 ? "earns nothing" : "\(CardText.number(rate * 100))% back" }
        if let points = rule.pointsPer, let per = rule.perINR { return "\(CardText.number(points)) pts per ₹\(CardText.number(per))" }
        return "rate not known"
    }

    /// "Zomato, Blinkit 10% value back: 10% back, on top of base": a stacking rule earns in addition
    /// to the card's other rule for the same spend, which the rate alone does not say.
    static func line(_ rule: CardEarnRule) -> String {
        "\(CardText.rupeeSign(rule.label)): \(rate(rule))" + (rule.stacks ? ", on top of base" : "")
    }
}

/// A charge entered by hand before its statement arrives. It counts as provisional until a
/// statement brings the same charge, which then replaces it.
struct ManualTransactionSheet: View {
    let cardId: String
    @Environment(CardsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var description = ""
    @State private var amount = ""
    @State private var category: CardCategory = .shopping
    @State private var channel: CardChannel = .online
    @State private var paidVia: CardPaidVia?
    @State private var isRefund = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Description", text: $description).accessibilityIdentifier("manual.description")
                    TextField("Amount (₹)", text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("manual.amount")
                    Toggle("Refund", isOn: $isRefund)
                }
                Section {
                    Picker("Category", selection: $category) { ForEach(CardCategory.allCases, id: \.self) { Text(CardText.category($0)).tag($0) } }
                    Picker("How it was paid", selection: $channel) { ForEach(CardChannel.allCases, id: \.self) { Text(CardText.words($0.rawValue)).tag($0) } }
                    RoutePicker(selection: $paidVia)
                } footer: {
                    Text("Provisional: it counts toward rewards and milestones until a statement brings the same charge and replaces it.")
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
            }
            .navigationTitle("Add a charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("manual.save") }
            }
        }
    }

    private func save() {
        guard let value = Double(amount.replacingOccurrences(of: ",", with: "")), value.isFinite, value > 0 else {
            error = "Enter an amount above zero."; return
        }
        let row = CardImporter.manualTransaction(cardId: cardId, date: HealthEngine.dateString(date),
                                                 description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 category: category, channel: channel, paidVia: paidVia, amountINR: value,
                                                 direction: isRefund ? .credit : .debit, kind: isRefund ? .refund : .purchase)
        do { try store.addManualTransaction(row); dismiss() } catch { self.error = error.localizedDescription }
    }
}
