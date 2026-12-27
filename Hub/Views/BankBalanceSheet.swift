import SwiftUI
import HubCore

/// The one bank balance, changed where it is read: the amount and the day it was read. Every screen
/// takes it from here.
struct BankBalanceSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var day: String
    @State private var saved: (amount: Double?, day: String)

    init(finance: FinanceWorkspace) {
        let day = finance.bankCash == nil ? HealthEngine.dateString(Date()) : finance.asOf
        _saved = State(initialValue: (finance.bankCash, day))
        _amount = State(initialValue: finance.bankCash)
        _day = State(initialValue: day)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "In the bank", value: $amount, identifier: "balance.amount")
                    HubDateField("As of", iso: $day, identifier: "balance.date", clearable: false)
                } footer: {
                    Text("All your accounts together.")
                }
                Section {
                    NavigationLink("Accounts, card dues and notes") { FinanceSnapshotView() }
                        .accessibilityIdentifier("balance.more")
                }
            }
            // Back from the full page, where the balance may have changed; nothing typed here is lost.
            .onAppear {
                let finance = store.financeWorkspace
                guard amount == saved.amount, day == saved.day, finance.bankCash != saved.amount else { return }
                saved = (finance.bankCash, finance.asOf)
                (amount, day) = saved
            }
            // A new amount is today's; putting the old one back gives it its own day again, so an old
            // figure is never restamped.
            .onChange(of: amount) { _, typed in
                day = typed == saved.amount ? saved.day : HealthEngine.dateString(Date())
            }
            .navigationTitle("Bank balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(amount == nil)
                    .accessibilityIdentifier("balance.save")
                }
            }
        }
    }

    private func save() {
        var finance = store.financeWorkspace
        // Nothing typed and no new date: the record stays as it is, source and all.
        guard amount != saved.amount || day != saved.day else { return }
        finance.setBankBalance(amount, asOf: day, source: amount == saved.amount ? finance.balanceSource : "You entered")
        store.financeWorkspace = finance
    }
}
