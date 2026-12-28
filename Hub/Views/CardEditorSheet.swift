import SwiftUI
import HubCore

/// Adding, changing or removing a card by hand. A card chosen from the built-in rules earns rewards as
/// those rules say; any other card keeps its dates and limit and its rewards read as not known.
struct CardEditorSheet: View {
    @Environment(CardsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let existing: CardProfile?
    @State private var draft: CardProfile
    @State private var last4: String
    @State private var issuer: String
    @State private var error: String?
    @State private var confirmingRemove = false

    init(profile: CardProfile?) {
        existing = profile
        let id = profile?.id ?? "card-" + UUID().uuidString.lowercased()
        let draft = profile ?? CardProfile(id: id, productKey: "custom-" + id, nickname: "")
        _draft = State(initialValue: draft)
        _last4 = State(initialValue: draft.last4 ?? "")
        _issuer = State(initialValue: draft.issuer)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Name on screen", text: $draft.nickname, identifier: "cards.editor.name")
                    Picker("Which card", selection: productChoice) {
                        Text("Another card").tag(customKey)
                        ForEach(store.catalog.ruleSets, id: \.productKey) { Text($0.product).tag($0.productKey) }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("cards.editor.product")
                    if draft.productKey == customKey {
                        HubTextField(title: "Bank", text: $issuer, identifier: "cards.editor.issuer")
                    }
                    HubTextField(title: "Last 4 digits", text: $last4, identifier: "cards.editor.last4")
                        .keyboardType(.numberPad)
                    Toggle("Debit card", isOn: $draft.isDebit)
                        .accessibilityIdentifier("cards.editor.debit")
                } footer: {
                    Text("Reward rules are built in for \(HubFormat.count(store.catalog.ruleSets.count, "Indian card")). For any other, rewards read as not known.")
                }
                if !draft.isDebit {
                    Section {
                        OptionalAmountField(title: "Credit limit", value: $draft.creditLimitINR, identifier: "cards.editor.limit")
                        OptionalIntField(title: "Statement day", value: $draft.statementDay, identifier: "cards.editor.statementDay")
                        OptionalIntField(title: "Last day of cycle", value: $draft.cycleEndDay, identifier: "cards.editor.cycleDay")
                        OptionalIntField(title: "Days to pay", value: $draft.dueOffsetDays, identifier: "cards.editor.dueDays")
                        Toggle("These days are a guess", isOn: $draft.datesEstimated)
                    } footer: {
                        Text("Days of the month, from your statement. Left empty, the cycle ends on the statement day, and due dates are not shown without days to pay.")
                    }
                }
                if let error {
                    Section { HubCaution(text: error).accessibilityIdentifier("cards.editor.error") }
                }
                if existing != nil {
                    Section {
                        Button("Remove this card", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("cards.editor.remove")
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add a card" : "Edit card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(draft.nickname.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("cards.editor.save")
                }
            }
            .confirmationDialog("Remove \(existing?.nickname ?? "this card")?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove card", role: .destructive) { remove() }
                    .accessibilityIdentifier("cards.editor.confirmRemove")
            } message: {
                Text("Its statements and charges on this \(HubDevice.phone) go with it. Reminders already made stay in Reminders.")
            }
        }
    }

    private var customKey: String { "custom-" + draft.id }

    /// Choosing from the list fills in the bank and network the rules are written for. "Another card" keeps
    /// the key a card already had when the built-in rules never covered it.
    private var productChoice: Binding<String> {
        Binding(get: { store.catalog.ruleSet(for: draft.productKey) == nil ? customKey : draft.productKey },
                set: { key in
                    guard let rules = store.catalog.ruleSet(for: key) else {
                        let own = existing.map(\.productKey).flatMap { store.catalog.ruleSet(for: $0) == nil ? $0 : nil }
                        draft.productKey = own ?? customKey
                        draft.network = .unknown
                        return
                    }
                    draft.productKey = key
                    draft.network = rules.network
                    draft.isDebit = key.hasSuffix("-debit")
                    issuer = rules.issuer
                    if draft.nickname.isEmpty { draft.nickname = rules.product }
                })
    }

    private func save() {
        var card = draft
        card.last4 = last4
        card.issuer = store.catalog.ruleSet(for: card.productKey)?.issuer ?? issuer.trimmingCharacters(in: .whitespaces)
        if card.cycleEndDay == nil { card.cycleEndDay = card.statementDay }
        do {
            try store.saveProfile(card)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try store.removeProfile(id: draft.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
