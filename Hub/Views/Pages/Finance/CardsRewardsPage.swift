import SwiftUI
import HubCore

/// The reward figure of a card for the cycle in progress, in the card's own unit: points for a
/// points card, rupees for cashback. Nil value when the rules or the cycle are not known.
extension CardSummary {
    var cycleReward: HubMetricValue {
        // A cycle with no recorded spend has nothing to add up: the reward is not set, not zero.
        guard let rules = ruleSet, let current, current.eligibleSpendINR != 0 || current.excludedSpendINR != 0 else {
            return HubMetricValue(caption: "This cycle", value: nil)
        }
        if rules.rewardCurrency == .points {
            return HubMetricValue(caption: "This cycle", value: CardText.number(current.expectedPoints), unit: "pts",
                                  spoken: "\(CardText.number(current.expectedPoints)) points")
        }
        return .rupees(current.expectedCashINR, caption: "This cycle")
    }

    /// Provenance for the card's header: whether the cycle is a statement's or an estimate.
    var cycleStatus: String {
        guard let cycle = currentCycle else { return "Cycle not known" }
        return (cycle.estimated ? "Estimated · " : "") + "cycle to \(HubFormat.shortDate(cycle.end))"
    }
}

/// Cards and rewards: the next bill, one list of bills by due date with the amount beside
/// each, this cycle's rewards where they are known, and the tools: which card, import a statement,
/// rules, reminders.
struct CardsRewardsPage: View {
    @Environment(CardsStore.self) private var store
    @Environment(PlanStore.self) private var plan
    @State private var showReminders = false
    @State private var addingCard = false
    @State private var recording: CardBillToRecord?
    /// The payment just recorded, so a mistaken one can be taken back where it was made.
    @State private var recorded: (cardId: String, paymentId: String, name: String)?
    private var hub: HubConnectionState { .shared }

    var body: some View {
        let overview = CardsOverview(store: store, settledThrough: plan.financeWorkspace.cardsSettledThrough)
        let credit = CardsOverview.byPaymentDate(overview.summaries.filter { !$0.profile.isDebit })
        let debit = overview.summaries.filter(\.profile.isDebit)
        // A wide iPad: the bills and rewards on the left; dates, set-up, tools and About on the right.
        HubCategoryPage("Cards & rewards", area: .finance) {
            alerts(overview)
            nextBill(credit, today: overview.today)
            bills(credit, today: overview.today)
            rewards(credit)
        } secondary: {
            notSetUp(overview)
            if !debit.isEmpty {
                HubPageSection("Debit cards") {
                    HubRowGroup {
                        ForEach(debit) { summary in
                            HubListRow(summary.profile.nickname, subtitle: "Listed for paying card bills only; no rewards are tracked",
                                       symbol: "creditcard.and.123", area: .finance, trailing: summary.profile.last4.map { "ending \($0)" },
                                       identifier: "cards.summary.\(summary.profile.id)", tap: .push { CardDetailView(cardId: summary.profile.id) })
                        }
                    }
                }
            }
            tools
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.cards), paragraphs: [
                "Rewards are what your rules and imported rows say a card should earn, not a bank balance. An amount or rate that is not known is shown as not known, never as zero.",
                overview.provenance.joined(separator: " · ") + ".",
            ])
        }
        .accessibilityIdentifier("cards.list")
        .sheet(isPresented: $showReminders) { CardRemindersSheet() }
        .sheet(isPresented: $addingCard) { CardEditorSheet(profile: nil) }
        .sheet(item: $recording) { item in
            CardPaymentSheet(item: item) { recorded = (item.bill.cardId, $0, item.bill.nickname) }
        }
    }

    // MARK: Bills

    /// The first bill that has something to pay: past its date, else the soonest.
    @ViewBuilder private func nextBill(_ credit: [CardSummary], today: String) -> some View {
        if let summary = credit.first(where: { ($0.payment?.amountINR ?? 1) > 0 && $0.payment != nil }), let bill = summary.payment {
            let due = DueLine(day: bill.date, today: today, estimated: bill.estimated, ifNotPaid: true)
            let amount = bill.amountINR.map(HubFormat.fullRupees) ?? "amount not known"
            HubHeroCard(due.isLate ? "Bill past its date" : "Next bill",
                        value: HubMetricValue(value: (bill.estimated ? "About " : "") + HubFormat.shortDate(bill.date)),
                        verdict: "\(summary.profile.nickname), \(amount)." + (due.isLate ? " \(due.text)." : ""),
                        tone: due.isLate ? .overdue : .normal, hint: "Opens the card", identifier: "cards.next",
                        tap: .push { CardDetailView(cardId: summary.profile.id) })
                .padding(.top, HubTheme.Space.inner)
        }
    }

    @ViewBuilder private func bills(_ credit: [CardSummary], today: String) -> some View {
        if !credit.isEmpty {
            HubPageSection("Bills by due date") {
                if let last = recorded {
                    HubRowGroup {
                        HubUndoRow("\(last.name) bill", identifier: "cards.undo") {
                            try? store.update { $0.removingPayment(id: last.paymentId, cardId: last.cardId) }
                            recorded = nil
                        }
                    }
                }
                HubRowGroup {
                    ForEach(credit) { summary in billRow(summary, today: today) }
                }
            }
        }
    }

    private func billRow(_ summary: CardSummary, today: String) -> HubTodoRow {
        let bill = summary.payment
        let amount: String = bill?.amountINR.map { $0 < 0 ? "\(HubFormat.fullRupees(-$0)) in credit" : HubFormat.fullRupees($0) }
            ?? "Amount not known"
        // A tick only where a bill has been raised: there is nothing to record before that.
        let leading: HubTodoRow.Leading = summary.payableBill.map { payable in
            .tick(done: false) { recording = CardBillToRecord(bill: payable) }
        } ?? .symbol("creditcard")
        return HubTodoRow(summary.profile.nickname,
                          due: DueLine(day: bill?.date, today: today, estimated: bill?.estimated ?? false, ifNotPaid: true),
                          amount: bill == nil ? nil : amount, area: .finance, leading: leading, hint: "Opens the card",
                          identifier: "cards.summary.\(summary.profile.id)", tickIdentifier: "cards.record.\(summary.profile.id)",
                          tap: .push { CardDetailView(cardId: summary.profile.id) })
    }

    /// Only cards with a figure for this cycle: a row per card saying "not set" told nothing.
    @ViewBuilder private func rewards(_ credit: [CardSummary]) -> some View {
        let known = credit.filter { $0.cycleReward.isKnown }
        if !known.isEmpty {
            HubPageSection("Rewards this cycle") {
                HubRowGroup {
                    ForEach(known) { summary in
                        let reward = summary.cycleReward
                        HubListRow(summary.profile.nickname, subtitle: summary.cycleStatus,
                                   value: [reward.value, reward.unit].compactMap { $0 }.joined(separator: " "),
                                   hint: "Opens the card", identifier: "cards.rewards.\(summary.profile.id)",
                                   tap: .push { CardDetailView(cardId: summary.profile.id) })
                    }
                }
            }
        }
    }

    // MARK: Sections

    @ViewBuilder private func alerts(_ overview: CardsOverview) -> some View {
        if let message = store.persistenceMessage {
            HubAlertCard("Cards were not saved", message: message, identifier: "cards.persistence")
        }
        if let first = overview.shortfalls.first, let cycle = first.shortfall {
            HubAlertCard("\(first.profile.nickname) credited less than expected",
                         message: "\(first.reward(-cycle.difference)) less than the rules say for the cycle to \(HubFormat.shortDate(cycle.cycle.end))."
                         + (overview.shortfalls.count > 1 ? " \(overview.shortfalls.count - 1) more card(s) are short too." : ""),
                         actionTitle: "Open \(first.profile.nickname)", hint: "Opens the card", identifier: "cards.shortfall",
                         tap: .push { CardDetailView(cardId: first.profile.id) })
        }
    }

    @ViewBuilder private func notSetUp(_ overview: CardsOverview) -> some View {
        let unruled = overview.summaries.filter { !$0.profile.isDebit && $0.ruleSet == nil }
        if overview.summaries.isEmpty || !unruled.isEmpty {
            HubPageSection(HubSectionTitle.notSetUp) {
                HubRowGroup {
                    if overview.summaries.isEmpty {
                        HubListRow("Add a card", subtitle: "No cards are set up on this \(HubDevice.phone)", symbol: "creditcard",
                                   trailing: HubMetricValue.notSet, identifier: "cards.add", tap: .action { addingCard = true })
                    }
                    ForEach(unruled) { summary in
                        HubListRow("Rules for \(summary.profile.nickname)", subtitle: "No rule set for this card yet: its rewards are not known",
                                   symbol: "checkmark.seal", trailing: HubMetricValue.notSet, tap: .push { CardRulesView() })
                    }
                }
            }
        }
    }

    private var tools: some View {
        HubPageSection("Manage cards") {
            HubRowGroup {
                HubListRow("Which card", subtitle: "The best card for each kind of spend", symbol: "questionmark.circle", area: .finance,
                           identifier: "cards.advisor", tap: .push { CardAdvisorView() })
                // With no cards the row under Not set up adds one, and two rows would share its identifier.
                if !store.workspace.profiles.isEmpty {
                    HubListRow("Add a card", subtitle: "Type in its name and dates", symbol: "plus.rectangle", area: .finance,
                               identifier: "cards.add", tap: .action { addingCard = true })
                }
                if hub.isConnected {
                    HubListRow("Import statement", subtitle: "Read a statement PDF on this \(HubDevice.phone)", symbol: "doc.badge.plus", area: .finance,
                               identifier: "cards.import", tap: .push { CardImportView() })
                }
                HubListRow("Card rules", subtitle: hub.isConnected ? "Status per card, refresh from the issuer's terms" : "Status per card", symbol: "checkmark.seal", area: .finance,
                           identifier: "cards.rules", tap: .push { CardRulesView() })
                HubListRow("Dates to Reminders", subtitle: "Statement and due dates, preview before apply", symbol: "bell", area: .finance,
                           identifier: "cards.reminders", tap: .action { showReminders = true })
                HubListRow("Hub connection", subtitle: "Optional: reads statements and card terms", symbol: "network", area: .finance,
                           tap: .push { HubBridgeSettingsView() })
            }
        }
    }
}

/// A billed card bill about to be recorded as paid.
struct CardBillToRecord: Identifiable {
    let bill: CardScheduleItem
    var id: String { bill.cardId + bill.date }
}

/// "Record it as paid": the amount and the day, both editable. It writes to cards.json alone; nothing
/// is sent to the bank.
struct CardPaymentSheet: View {
    let item: CardBillToRecord
    var recorded: (String) -> Void = { _ in }

    @Environment(CardsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var paidOn = HealthEngine.dateString(Date())
    @State private var error: String?

    init(item: CardBillToRecord, recorded: @escaping (String) -> Void = { _ in }) {
        self.item = item
        self.recorded = recorded
        _amount = State(initialValue: item.bill.amountINR)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "cards.pay.amount")
                    HubDateField("Paid on", iso: $paidOn, identifier: "cards.pay.date", clearable: false)
                } footer: {
                    Text("\(item.bill.nickname), due \(HubFormat.date(item.bill.date)). It leaves your to-do list. Nothing is sent to the bank.")
                }
                if let error {
                    Text(error).accessibilityIdentifier("cards.pay.error")
                }
            }
            .navigationTitle("Record it as paid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Record") { save() }.accessibilityIdentifier("cards.pay.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let id = UUID().uuidString.lowercased()
        do {
            try store.update { try $0.recordingPayment(of: item.bill, paidOn: paidOn, amountINR: amount, id: id) }
            recorded(id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
