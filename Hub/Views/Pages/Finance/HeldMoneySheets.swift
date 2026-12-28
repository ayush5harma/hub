import SwiftUI
import HubCore

/// The edit form's working copy. Amounts and rates stay optional while typed, so an empty field reads Not set
/// rather than zero, and `problem` says in words why Save is off.
struct HeldMoneyDraft: Equatable {
    struct Slab: Equatable, Identifiable {
        var id = UUID()
        var upTo: Double?
        var rate: Double?
    }

    struct Table: Equatable, Identifiable {
        var id = UUID()
        var from: String
        var slabs: [Slab]
    }

    var person = ""
    var accountLabel = ""
    var last4 = ""
    var principal: Double?
    var heldFrom: String
    var tax: Double?
    var note = ""
    /// Empty until a day to give it back is agreed; the money then shows among the to-dos.
    var returnBy = ""
    var tables: [Table]

    init(_ entry: HeldMoney?, today: String) {
        guard let entry else {
            heldFrom = today
            tax = HeldMoneyText.taxPresets[0]
            accountLabel = "Savings"
            tables = [Table(from: today, slabs: [Slab()])]
            return
        }
        person = entry.person
        accountLabel = entry.accountLabel
        last4 = entry.accountLast4 ?? ""
        principal = entry.principal
        heldFrom = entry.heldFrom
        tax = entry.taxRatePercent
        note = entry.note ?? ""
        returnBy = entry.returnBy ?? ""
        tables = entry.rateTables.map { Table(from: $0.effectiveFrom, slabs: $0.slabs.map { Slab(upTo: $0.upTo, rate: $0.ratePercent) }) }
    }

    /// The same bounds HeldMoneyEngine.validate applies on load, in words; nil once the entry can be saved.
    var problem: String? {
        if person.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the person's name." }
        if accountLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Name the account, such as Savings." }
        guard let principal, principal.isFinite, principal > 0 else { return "Enter the amount held." }
        if HubISODate.date(heldFrom) == nil { return "Pick the day the money came in." }
        if !last4.isEmpty, !(last4.count == 4 && last4.allSatisfy { $0.isASCII && $0.isNumber }) {
            return "Enter the account's last four digits, or leave them empty."
        }
        guard let tax, tax.isFinite, (0...100).contains(tax) else { return "Enter a tax rate from 0 to 100 percent." }
        if tables.contains(where: { HubISODate.date($0.from) == nil }) { return "Pick the day each rate table applies from." }
        if Set(tables.map(\.from)).count != tables.count { return "Two rate tables start on the same day." }
        for table in tables {
            if table.slabs.isEmpty { return "Each rate table needs at least one slab." }
            if table.slabs.contains(where: { slab in slab.rate.map { !$0.isFinite || !(0...100).contains($0) } ?? true }) {
                return "Enter each slab's rate, from 0 to 100 percent."
            }
            if table.slabs.filter({ $0.upTo == nil }).count != 1 {
                return "Leave exactly one slab's upper limit empty: it covers everything above the others."
            }
            let limits = table.slabs.compactMap(\.upTo).sorted()
            if limits.contains(where: { !$0.isFinite || $0 <= 0 }) || Set(limits).count != limits.count {
                return "Give each slab a different upper limit above zero."
            }
        }
        return nil
    }

    /// The entry to save, keeping what this form does not edit (payments, the kept statement); nil while
    /// `problem` has something to say. Tables and slabs are put in order here, so the form need not be.
    func entry(id: String, base: HeldMoney?) -> HeldMoney? {
        guard problem == nil, let principal, let tax else { return nil }
        let rateTables = tables.sorted { $0.from < $1.from }.map { table in
            HeldMoneyRateTable(effectiveFrom: table.from, slabs: table.slabs
                .sorted { ($0.upTo ?? .infinity) < ($1.upTo ?? .infinity) }
                .map { HeldMoneySlab(upTo: $0.upTo, ratePercent: $0.rate ?? 0) })
        }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return HeldMoney(id: id, person: person.trimmingCharacters(in: .whitespacesAndNewlines),
                         accountLabel: accountLabel.trimmingCharacters(in: .whitespacesAndNewlines),
                         accountLast4: last4.isEmpty ? nil : last4, principal: principal, heldFrom: heldFrom, taxRatePercent: tax,
                         rateTables: rateTables, payments: base?.payments ?? [], statement: base?.statement,
                         note: trimmedNote.isEmpty ? nil : trimmedNote, returnBy: returnBy.isEmpty ? nil : returnBy)
    }
}

/// Adds an entry (from the Finance page's menu) or edits one (from its page): the person, the amount and
/// the day it came in, the account, the holder's tax rate and the bank's slab rates. Deleting is here too,
/// after a confirmation.
struct HeldMoneyEditSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: HeldMoney?
    private let today: String
    @State private var draft: HeldMoneyDraft
    @State private var deleting = false
    @State private var refused = false

    init(entry: HeldMoney?, today: String) {
        self.entry = entry
        self.today = today
        _draft = State(initialValue: HeldMoneyDraft(entry, today: today))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Person", text: $draft.person, identifier: "held.edit.person")
                    OptionalAmountField(title: "Amount held", value: $draft.principal, identifier: "held.edit.amount")
                    HubDateField("Held from", iso: $draft.heldFrom, identifier: "held.edit.heldFrom", clearable: false)
                    HubDateField("Return by", iso: $draft.returnBy, identifier: "held.edit.returnBy")
                    HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "held.edit.note")
                } header: {
                    Text("Their money")
                } footer: {
                    Text("The amount they put in and the day it reached the account. With a day to return it by, it shows among your to-dos.")
                }
                Section {
                    HubTextField(title: "Account", text: $draft.accountLabel, identifier: "held.edit.account")
                    HubTextField(title: "Last four digits", text: $draft.last4, identifier: "held.edit.last4")
                        .keyboardType(.numberPad)
                } header: {
                    Text("Account")
                } footer: {
                    Text("Only the last four digits are kept. An import warns when a statement is for another account.")
                }
                Section {
                    OptionalAmountField(title: "Tax rate", value: $draft.tax, unit: "%", identifier: "held.edit.tax")
                    HStack(spacing: 12) {
                        ForEach(HeldMoneyText.taxPresets, id: \.self) { preset in
                            Button(HeldMoneyText.percent(preset)) { draft.tax = preset }
                                .buttonStyle(.bordered)
                                .hubMinimumTarget { draft.tax = preset }
                                .accessibilityLabel("Use \(HeldMoneyText.percent(preset))")
                                .accessibilityIdentifier("held.edit.tax.\(HeldMoneyText.percent(preset))")
                        }
                    }
                } header: {
                    Text("Tax on their interest")
                } footer: {
                    Text("The holder pays tax on all of the account's interest. In India, 31.2% is the 30% slab with 4% cess; 34.32% adds the 10% surcharge.")
                }
                ForEach(draft.tables) { table in rateSection(table) }
                Section {
                    Button("Add a rate table", systemImage: "plus") {
                        let last = draft.tables.last?.slabs.map { HeldMoneyDraft.Slab(upTo: $0.upTo, rate: $0.rate) } ?? [HeldMoneyDraft.Slab()]
                        draft.tables.append(HeldMoneyDraft.Table(from: today, slabs: last))
                    }
                    .accessibilityIdentifier("held.edit.addTable")
                } footer: {
                    Text("When the bank changes its savings rates, add a table from the day the new rates apply.")
                }
                if let problem = draft.problem ?? (refused ? "This entry could not be saved." : nil) {
                    Section {
                        HubCaution(text: problem).accessibilityIdentifier("held.edit.problem")
                    }
                }
                if let entry {
                    Section {
                        Button("Delete this entry", role: .destructive) { deleting = true }
                            .accessibilityIdentifier("held.edit.delete")
                    }
                    .confirmationDialog("Delete the held money for \(entry.person)?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            store.deleteHeldMoney(id: entry.id)
                            dismiss()
                        }
                        .accessibilityIdentifier("held.edit.confirmDelete")
                    } message: {
                        Text("The entry, its payments and its kept statement come off this \(HubDevice.phone).")
                    }
                }
            }
            .navigationTitle(entry == nil ? "Add held money" : "Edit held money")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(draft.problem != nil)
                        .accessibilityIdentifier("held.edit.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func rateSection(_ table: HeldMoneyDraft.Table) -> some View {
        Section {
            HubDateField("From", iso: tableBinding(table.id).from, identifier: "held.edit.table.from", clearable: false)
            ForEach(table.slabs) { slab in
                VStack(spacing: 8) {
                    OptionalAmountField(title: "Up to", value: slabBinding(table.id, slab.id).upTo, identifier: "held.edit.slab.upTo")
                    OptionalAmountField(title: "Rate", value: slabBinding(table.id, slab.id).rate, unit: "%", identifier: "held.edit.slab.rate")
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if table.slabs.count > 1 {
                        Button { removeSlab(slab.id, from: table.id) } label: { Label("Delete", systemImage: "trash") }
                            .tint(.red)
                    }
                }
            }
            Button("Add a slab", systemImage: "plus") {
                tableBinding(table.id).wrappedValue.slabs.append(HeldMoneyDraft.Slab())
            }
            .accessibilityIdentifier("held.edit.addSlab")
            if draft.tables.count > 1 {
                Button("Remove this rate table", role: .destructive) { draft.tables.removeAll { $0.id == table.id } }
            }
        } header: {
            Text(HubISODate.date(table.from) == nil ? "Interest rates" : "Interest rates from \(HubFormat.date(table.from))")
        } footer: {
            Text("Each slab's rate applies to the part of the balance up to its limit. Leave the last limit empty for everything above. Swipe left on a slab to delete it.")
        }
    }

    // Bindings by id rather than index, so deleting a slab or a table never leaves a row reading past the end.
    private func tableBinding(_ id: UUID) -> Binding<HeldMoneyDraft.Table> {
        Binding(get: { draft.tables.first { $0.id == id } ?? HeldMoneyDraft.Table(from: "", slabs: []) },
                set: { new in if let index = draft.tables.firstIndex(where: { $0.id == id }) { draft.tables[index] = new } })
    }

    private func slabBinding(_ tableID: UUID, _ slabID: UUID) -> Binding<HeldMoneyDraft.Slab> {
        Binding(get: { draft.tables.first { $0.id == tableID }?.slabs.first { $0.id == slabID } ?? HeldMoneyDraft.Slab() },
                set: { new in
                    guard let t = draft.tables.firstIndex(where: { $0.id == tableID }),
                          let s = draft.tables[t].slabs.firstIndex(where: { $0.id == slabID }) else { return }
                    draft.tables[t].slabs[s] = new
                })
    }

    private func removeSlab(_ slabID: UUID, from tableID: UUID) {
        guard let t = draft.tables.firstIndex(where: { $0.id == tableID }) else { return }
        draft.tables[t].slabs.removeAll { $0.id == slabID }
    }

    private func save() {
        let id = entry?.id ?? HeldMoney.newID(existing: store.financeWorkspace.heldMoney?.map(\.id) ?? [])
        guard let next = draft.entry(id: id, base: entry) else { return }
        if next == entry || store.saveHeldMoney(next) { dismiss() } else { refused = true }
    }
}

/// Records a payment to them, from the day it was paid; the payments recorded so far are listed, and one
/// recorded by mistake is swiped off after a confirmation.
struct HeldMoneyPaymentSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: HeldMoney
    private let today: String
    @State private var date: String
    @State private var amount: Double?
    @State private var note = ""
    @State private var deleting: HeldMoneyPayment?
    @State private var editing: HeldMoneyPayment?

    init(entry: HeldMoney, today: String) {
        self.entry = entry
        self.today = today
        _date = State(initialValue: today)
    }

    var body: some View {
        // The entry as saved now, so a deletion shows at once.
        let entry = store.financeWorkspace.heldMoney?.first { $0.id == self.entry.id } ?? self.entry
        NavigationStack {
            Form {
                Section {
                    HubDateField("Paid on", iso: $date, identifier: "held.payment.date", clearable: false)
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "held.payment.amount")
                    HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "held.payment.note")
                    if let problem = Self.problem(date: date, amount: amount, heldFrom: entry.heldFrom) {
                        HubCaution(text: problem).accessibilityIdentifier("held.payment.problem")
                    }
                } header: {
                    Text("Record a payment")
                } footer: {
                    Text("A payment settles their interest first, then the amount held, and lowers their money from its day.")
                }
                if !entry.payments.isEmpty {
                    Section {
                        ForEach(entry.payments) { payment in
                            Button { editing = payment } label: {
                                LabeledContent {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(HubFormat.exactRupees(payment.amount))
                                        if let note = payment.note {
                                            Text(note).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                                        }
                                    }
                                } label: {
                                    Text(HubFormat.date(payment.date))
                                }
                                .contentShape(Rectangle())
                            }
                            .foregroundStyle(.primary)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Opens the payment to change it")
                            .accessibilityIdentifier("held.payment.row.\(payment.id)")
                            // Not role .destructive: that role takes the row out before the confirmation is
                            // answered (the same choice as the loan rate history).
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button { deleting = payment } label: { Label("Delete", systemImage: "trash") }
                                    .tint(.red)
                                    .accessibilityIdentifier("held.payment.delete")
                            }
                        }
                    } header: {
                        Text("Payments")
                    } footer: {
                        Text("Tap a payment to change it. Swipe left on one recorded by mistake to delete it.")
                    }
                }
            }
            .confirmationDialog("Delete this payment?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { payment in
                Button("Delete", role: .destructive) {
                    store.removeHeldPayment(id: payment.id, entryID: entry.id)
                    deleting = nil
                }
            } message: { payment in
                Text("The \(HubFormat.exactRupees(payment.amount)) paid on \(HubFormat.date(payment.date)) comes off, and what is owed goes back up by it.")
            }
            .sheet(item: $editing) { HeldMoneyPaymentEditSheet(entry: entry, payment: $0) }
            .navigationTitle("Payments to \(entry.person)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("held.payment.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(entry) }
                        .hubMinimumTarget { save(entry) }
                        .disabled(Self.problem(date: date, amount: amount, heldFrom: entry.heldFrom) != nil)
                        .accessibilityIdentifier("held.payment.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save(_ entry: HeldMoney) {
        guard let amount, Self.problem(date: date, amount: amount, heldFrom: entry.heldFrom) == nil else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let payment = HeldMoneyPayment(id: entry.newPaymentID(on: date), date: date, amount: amount, note: trimmed.isEmpty ? nil : trimmed)
        if store.recordHeldPayment(payment, entryID: entry.id) { dismiss() }
    }

    static func problem(date: String, amount: Double?, heldFrom: String) -> String? {
        guard HubISODate.date(date) != nil else { return "Pick the day it was paid." }
        if date < heldFrom { return "A payment cannot be before the money came in on \(HubFormat.date(heldFrom))." }
        guard let amount else { return "Enter the amount paid." }
        guard amount.isFinite, amount > 0 else { return "Enter an amount above zero." }
        return nil
    }
}

/// Changes the day, amount or note of a payment already recorded.
private struct HeldMoneyPaymentEditSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: HeldMoney
    let payment: HeldMoneyPayment
    @State private var date: String
    @State private var amount: Double?
    @State private var note: String

    init(entry: HeldMoney, payment: HeldMoneyPayment) {
        self.entry = entry
        self.payment = payment
        _date = State(initialValue: payment.date)
        _amount = State(initialValue: payment.amount)
        _note = State(initialValue: payment.note ?? "")
    }

    var body: some View {
        let problem = HeldMoneyPaymentSheet.problem(date: date, amount: amount, heldFrom: entry.heldFrom)
        NavigationStack {
            Form {
                Section {
                    HubDateField("Paid on", iso: $date, identifier: "held.payment.edit.date", clearable: false)
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "held.payment.edit.amount")
                    HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "held.payment.edit.note")
                    if let problem { HubCaution(text: problem).accessibilityIdentifier("held.payment.edit.problem") }
                }
            }
            .navigationTitle("Edit payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("held.payment.edit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("held.payment.edit.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        guard let amount, HeldMoneyPaymentSheet.problem(date: date, amount: amount, heldFrom: entry.heldFrom) == nil else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        // The same id, so it replaces the row rather than adding one.
        let changed = HeldMoneyPayment(id: payment.id, date: date, amount: amount, note: trimmed.isEmpty ? nil : trimmed)
        if changed == payment || store.recordHeldPayment(changed, entryID: entry.id) { dismiss() }
    }
}

/// What a picked statement holds, before it is kept: its period, how many transactions and interest
/// credits it has, and the account it is for, with a warning when that is not the entry's account.
struct HeldMoneyImportSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: HeldMoney
    let preview: HeldMoneyImportPreview
    @State private var failure: String?

    var body: some View {
        let statement = preview.statement
        let joined = Result { try entry.importing(preview.kept) }
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Period", value: "\(HubFormat.date(statement.periodFrom)) to \(HubFormat.date(statement.periodTo))")
                    LabeledContent("Transactions", value: "\(statement.transactionCount)")
                        .accessibilityIdentifier("held.import.rows")
                    LabeledContent("Interest credits", value: "\(statement.interestCredits.count)")
                    LabeledContent("Account", value: statement.accountLast4.map { "Ending \($0)" } ?? "No account number found")
                    if let expected = entry.accountLast4, let found = statement.accountLast4, expected != found {
                        HubCaution(text: "This statement is for the account ending \(found), not \(expected) as entered. Save only if it is the right account.")
                            .accessibilityIdentifier("held.import.otherAccount")
                    }
                } header: {
                    Text("Found")
                } footer: {
                    Text("Every balance followed from the one before, and the totals added up.")
                }
                Section {
                    switch joined {
                    case .success(let next):
                        if let kept = next.statement {
                            Text("The record will run from \(HubFormat.date(kept.periodFrom)) to \(HubFormat.date(kept.periodTo)).")
                        }
                    case .failure(let error):
                        HubCaution(text: error.localizedDescription).accessibilityIdentifier("held.import.problem")
                    }
                    if let failure { HubCaution(text: failure) }
                } header: {
                    Text("What is kept")
                } footer: {
                    Text("Only the dated balances and interest credits from \(HubFormat.date(preview.kept.periodFrom)) are kept. Particulars, payees and the full account number are not.")
                }
            }
            .navigationTitle("Import statement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled((try? joined.get()) == nil)
                        .accessibilityIdentifier("held.import.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        do {
            let current = store.financeWorkspace.heldMoney?.first { $0.id == entry.id }
            // The same statement again changes nothing, which is not a failure.
            if let current, try current.importing(preview.kept) == current { dismiss(); return }
            if try store.importHeldStatement(preview.kept, entryID: entry.id) { dismiss() } else { failure = "The statement could not be saved." }
        } catch {
            failure = error.localizedDescription
        }
    }
}
