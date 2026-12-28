import SwiftUI
import HubCore

/// Add a move-in item, or edit one: name (required), category (an existing one or a new one),
/// budget and price (optional, saved as typed), what it must fit and a note. A new item is
/// researched as soon as it is saved; an edit changes only what was typed.
struct HomeMoveInAddItemSheet: View {
    /// nil adds a new item.
    let editing: MoveInItem?
    var onSaved: (String) -> Void = { _ in }

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category = Self.newCategory
    @State private var newCategory = ""
    @State private var budget: Double?
    @State private var price: Double?
    @State private var needs = ""
    @State private var note = ""
    @State private var loaded = false
    @State private var error: String?

    /// The picker's tag for "type a new one"; no real category can be the empty string after trimming.
    static let newCategory = ""

    private var categories: [String] { store.data.moveIn?.groups.map(\.category).filter { !$0.isEmpty } ?? [] }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var chosenCategory: String { category == Self.newCategory ? newCategory : category }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, for example Bedside lamp", text: $name)
                        .textInputAutocapitalization(.sentences)
                        .accessibilityLabel("Name")
                        .accessibilityIdentifier("home.moveIn.add.name")
                } header: {
                    Text("Item")
                }
                Section {
                    Picker("Category", selection: $category) {
                        Text("New category").tag(Self.newCategory)
                        ForEach(categories, id: \.self) { Text($0).tag($0) }
                    }
                    .accessibilityIdentifier("home.moveIn.add.category")
                    if category == Self.newCategory {
                        TextField("New category, for example Lighting", text: $newCategory)
                            .textInputAutocapitalization(.sentences)
                            .accessibilityLabel("New category")
                            .accessibilityIdentifier("home.moveIn.add.newCategory")
                    }
                } footer: {
                    Text("Left empty, the item goes under \(MoveInPlan.otherCategory).")
                }
                Section {
                    OptionalAmountField(title: "Budget", value: $budget, identifier: "home.moveIn.add.budget")
                } footer: {
                    Text("Optional. Leave it empty when you have no budget yet; it is never counted as zero.")
                }
                Section {
                    OptionalAmountField(title: "Price", value: $price, identifier: "home.moveIn.add.price")
                } footer: {
                    Text("Optional. What you were quoted or paid. It counts as chosen, in place of a chosen option's price.")
                }
                Section {
                    TextField("Size, capacity, room…", text: $needs, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityLabel("What it must fit")
                        .accessibilityIdentifier("home.moveIn.add.needs")
                } header: {
                    Text("What it must fit")
                } footer: {
                    if editing == nil {
                        Text("After you save, Hub researches it: with Claude via your Hub when it is connected, otherwise with Apple Intelligence, whose suggestions carry no live prices.")
                    }
                }
                Section {
                    TextField("Anything to remember", text: $note, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityLabel("Note")
                        .accessibilityIdentifier("home.moveIn.add.note")
                } header: {
                    Text("Note")
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .accessibilityIdentifier("home.moveIn.add.error")
                    }
                }
            }
            .navigationTitle(editing == nil ? "Add Item" : "Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("home.moveIn.add.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmedName.isEmpty)
                        .accessibilityIdentifier("home.moveIn.add.save")
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let editing else { return }
        name = editing.title
        let key = MoveInPlan.categoryKey(editing.category)
        if let existing = categories.first(where: { MoveInPlan.categoryKey($0) == key }) {
            category = existing
        } else {
            newCategory = editing.category
        }
        budget = editing.budgetINR
        price = editing.priceINR
        needs = editing.needs ?? ""
        note = editing.note ?? ""
    }

    private func save() {
        if let budget, !(budget.isFinite && budget >= 0) {
            error = "The budget must be zero or more."
            return
        }
        if let price, !(price.isFinite && price >= 0) {
            error = "The price must be zero or more."
            return
        }
        if let editing {
            let before = store.data.moveIn?.item(editing.id)
            store.updateMoveInItem(editing.id, name: name, category: chosenCategory, budgetINR: budget, needs: needs)
            store.setMoveInPriceAndNote(editing.id, priceINR: price, note: note)
            // A new name or category: research (and a run under way) was about the old one.
            if let before { MoveInResearchModel.shared.itemEdited(editing.id, before: before, store: store) }
            onSaved(editing.id)
            dismiss()
            return
        }
        guard let id = store.addMoveInItem(name: name, category: chosenCategory, budgetINR: budget, needs: needs) else {
            error = store.data.moveIn == nil ? "There is no move-in list to add to." : "Give the item a name."
            return
        }
        store.setMoveInPriceAndNote(id, priceINR: price, note: note)
        MoveInResearchModel.shared.research(itemID: id, store: store)
        onSaved(id)
        dismiss()
    }
}

/// Which option the form opens on; nil is a new one.
struct HomeMoveInOptionEdit: Identifiable {
    let option: MoveInOption?
    var id: String { option?.id ?? "" }
}

/// An option found by the owner, such as a price seen in a shop: name, price and seller. It can be
/// changed or deleted later; options research found are not edited by hand.
struct HomeMoveInOptionSheet: View {
    let itemID: String
    private let isNew: Bool
    @Environment(PlanStore.self) private var store
    @State private var option: MoveInOption

    init(itemID: String, option: MoveInOption?) {
        self.itemID = itemID
        isNew = option == nil
        _option = State(initialValue: option ?? MoveInOption(id: PlanStore.newHomeID("option"), name: ""))
    }

    var body: some View {
        HomeSetupSheet(title: isNew ? "Add Option" : "Edit Option", id: "home.moveIn.option.form", save: save) {
            HomeSetupField(reason: "The model or thing you found.") {
                HubTextField(title: "Name", text: $option.name, identifier: "home.moveIn.option.form.name")
            }
            HomeSetupField(reason: "Optional. Leave it empty when you do not know it; it is never counted as zero.") {
                OptionalAmountField(title: "Price", value: $option.priceINR, identifier: "home.moveIn.option.form.price")
            }
            HomeSetupField(reason: "Optional. The shop or site.") {
                HubTextField(title: "Seller", text: Binding(get: { option.seller ?? "" }, set: { option.seller = $0 }),
                             identifier: "home.moveIn.option.form.seller")
            }
            if !isNew {
                HomeSetupRemoveSection(title: "Delete option", message: "If it was your choice, the item has no choice again.",
                                       identifier: "home.moveIn.option.form.delete") {
                    store.removeMoveInOption(itemID, optionID: option.id)
                }
            }
        }
    }

    private func save() throws {
        if option.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HomeSetupError.missing("name") }
        if let price = option.priceINR, !(AmountLimit.holds(price) && price >= 0) { throw HomeSetupError.badAmount("price") }
        var edited = option
        // The day this price was typed or last changed; an untouched option keeps its own.
        if edited != store.data.moveIn?.item(itemID)?.options.first(where: { $0.id == option.id }) {
            edited.checkedOn = HealthEngine.dateString(Date())
        }
        store.saveMoveInOption(itemID, option: edited)
    }
}
