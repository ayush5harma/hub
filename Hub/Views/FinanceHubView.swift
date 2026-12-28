import SwiftUI
import HubCore

/// What the Finance overview says. Balances are dated; every unknown stays unknown.
@MainActor struct FinanceOverview {
    struct Obligation: Identifiable {
        let id: String
        let date: String?
        let title: String
        let amount: Double?
        let note: String
    }

    let finance: FinanceWorkspace
    let inputs: PurchaseInputs
    let purchase: PurchaseResult?
    /// Dated today or later, or undated; past items are counted separately and never headlined as next.
    let obligations: [Obligation]
    let earlierCount: Int
    let holdings: [HoldingSnapshot]

    init(store: PlanStore) {
        finance = store.financeWorkspace
        inputs = store.data.inputs
        purchase = store.purchase
        holdings = store.data.holdings
        func dated(_ text: String?) -> String? { text.flatMap { HubFormat.parse($0) == nil ? nil : $0 } }
        var items: [Obligation] = []
        for card in finance.cards where card.outstanding != nil || dated(card.dueDate) != nil {
            items.append(Obligation(id: "card-\(card.id)", date: dated(card.dueDate), title: card.name, amount: card.outstanding, note: "Card due"))
        }
        if let loan = store.data.homeStatus?.loan, let first = dated(loan.firstEMIDate) {
            items.append(Obligation(id: "emi", date: first, title: "First EMI", amount: loan.emi > 0 ? loan.emi : nil,
                                    note: "Loan sanction"))
        }
        if let closing = dated(inputs.closingDate), let purchase {
            items.append(Obligation(id: "closing", date: closing,
                                    title: HubPurchaseFacts.costsIncomplete(purchase) ? "Closing · cash still needed, known minimum" : "Closing · cash still needed",
                                    amount: purchase.remainingCashRequired, note: "Purchase scenario"))
        }
        for payment in store.data.payments where !payment.paid {
            items.append(Obligation(id: "payment-\(payment.id)", date: dated(payment.date),
                                    title: payment.title.isEmpty ? "Planned payment" : payment.title,
                                    amount: payment.grossAmount > 0 ? payment.grossAmount : nil, note: "Planned milestone · gross"))
        }
        let today = HealthEngine.dateString(Date())
        let sorted = items.sorted { ($0.date ?? "9999-99-99") < ($1.date ?? "9999-99-99") }
        obligations = sorted.filter { $0.date.map { $0 >= today } ?? true }
        earlierCount = sorted.count - obligations.count
    }

    /// What the Finance card and the Summary pin both say about the money there is now: the total with the
    /// day it was true, or that it is not set.
    static func bankCashCard(_ finance: FinanceWorkspace) -> (status: String?, metric: HubMetricBody) {
        guard let cash = finance.bankCash else { return (nil, .notSet("Add your bank balance and its date.")) }
        let dated = HubFormat.parse(finance.asOf) == nil ? "Date not set" : "As of \(HubFormat.shortDate(finance.asOf))"
        return (dated, .value(.rupees(cash, caption: "In the bank")))
    }

    var snapshotDate: String { finance.asOf.isEmpty ? "date not set" : HubFormat.date(finance.asOf) }

    private static let reserveKeys = ["emergencyReserve", "operatingReserve", "taxReserve", "otherCommitted"]

    /// The reserve inputs still blank in the purchase tool; usable cash stays unknown until all four are entered.
    var missingReserves: [String] {
        (purchase?.missingInputs ?? []).filter { Self.reserveKeys.contains($0) }.map(decisionInputTitle)
    }

    var usableHeadline: String {
        if let spendable = purchase?.spendableCash {
            return "\(HubFormat.compactRupees(spendable)) usable after protected reserves"
        }
        if let cash = finance.bankCash {
            return "\(HubFormat.compactRupees(cash)) in bank on \(snapshotDate) · usable amount unknown"
        }
        return "Add a dated cash snapshot to see what is usable"
    }

    var usableNote: String? {
        guard purchase?.spendableCash == nil else { return nil }
        if missingReserves.isEmpty { return purchase == nil ? "The purchase inputs need correction before usable cash can be shown." : nil }
        return "Usable cash needs every reserve entered in the purchase tool. Still blank: " + missingReserves.joined(separator: ", ").lowercased() + ". Enter a verified zero where none applies."
    }

    /// Entered reserves only. Nil when none is recorded, so a missing reserve never reads as zero.
    var knownReserves: Double? {
        let parts = [inputs.emergencyReserve, inputs.operatingReserve, inputs.taxReserve, inputs.otherCommitted].compactMap { $0 }
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }

    static func duration(_ months: Int) -> String {
        let years = months / 12, rest = months % 12
        if years == 0 { return "\(rest) mo" }
        return rest == 0 ? "\(years) yr" : "\(years) yr \(rest) mo"
    }
}

/// The Finance tab: the redesigned page, with the tools sheet still reachable until navigation lands.
struct FinanceHubView: View {
    var body: some View {
        FinanceAreaPage()
            .accessibilityIdentifier("tab.finance")
    }
}

struct FinanceSnapshotView: View {
    @Environment(PlanStore.self) private var store
    var body: some View {
        @Bindable var editable = store
        Form {
            Section("Money snapshot") {
                OptionalAmountField(title: "Bank cash", value: bankCash)
                OptionalAmountField(title: "Total card dues", value: $editable.financeWorkspace.cardDues)
                HubDateField("As of", iso: $editable.financeWorkspace.asOf, identifier: "finance.balances.asOf")
                HubTextField(title: "Source / notes", text: $editable.financeWorkspace.sourceNote, axis: .vertical)
                NoteBox(text: "These are dated balances. Card details below explain the total; they are not added to it. Purchase cash and reserves remain in the purchase tool.")
            }
            if let accounts = store.financeWorkspace.accounts, !accounts.isEmpty {
                // What the total above is made of; an imported statement keeps each one current.
                Section("Accounts") {
                    ForEach(accounts) { account in
                        LabeledContent {
                            Text(HubFormat.exactRupees(account.balance)).lineLimit(1).minimumScaleFactor(0.7)
                        } label: {
                            Text([account.bank, account.last4.map { "ending \($0)" }].compactMap { $0 }.joined(separator: " "))
                            Text("\(account.fromStatement ? "From the statement of" : "Typed, as of") \(HubFormat.date(account.asOf))")
                        }
                        .accessibilityIdentifier("finance.balances.account.\(account.id)")
                    }
                }
            }
            Section("Cards") {
                ForEach(store.financeWorkspace.cards.indices, id: \.self) { index in
                    DisclosureGroup(store.financeWorkspace.cards[index].name) {
                        HubTextField(title: "Card name", text: $editable.financeWorkspace.cards[index].name)
                        OptionalAmountField(title: "Outstanding", value: $editable.financeWorkspace.cards[index].outstanding)
                        HubDateField("Due", iso: $editable.financeWorkspace.cards[index].dueDate,
                                     identifier: "finance.balances.card\(index).due")
                        HubTextField(title: "Notes", text: $editable.financeWorkspace.cards[index].note, axis: .vertical)
                    }
                }
                .onDelete { offsets in
                    var next = store.financeWorkspace
                    next.cards.remove(atOffsets: offsets)
                    store.financeWorkspace = next
                }
                Button("Add card", systemImage: "plus") {
                    var next = store.financeWorkspace
                    next.cards.append(FinanceCard(name: "New card"))
                    store.financeWorkspace = next
                }
                NoteBox(text: "Leave unknown balances and due dates blank. No bank connection or payment is made.")
            }
        }
        .hubReadableList()
        .navigationTitle("Bank balance")
    }

    /// A new amount is today's balance; the card dues keep the day they were read.
    private var bankCash: Binding<Double?> {
        Binding(get: { store.financeWorkspace.bankCash }, set: { typed in
            guard typed != store.financeWorkspace.bankCash else { return }
            var finance = store.financeWorkspace
            finance.setBankBalance(typed, asOf: HealthEngine.dateString(Date()))
            store.financeWorkspace = finance
        })
    }
}
