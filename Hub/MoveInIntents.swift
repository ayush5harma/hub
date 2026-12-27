import AppIntents
import HubCore

/// "Add <item> to my move-in list": adds the item the way the Add item form does and starts its
/// research (the hub when connected, else Apple Intelligence). The app opens on Move-in shopping,
/// because the research runs in the app and its result belongs on that page.
struct AddMoveInItemIntent: AppIntent {
    static var title: LocalizedStringResource { "Add move-in item" }
    static var description: IntentDescription {
        "Add an item to your move-in shopping list in Hub and research it: with Claude via your Hub when it is connected, otherwise with Apple Intelligence, whose suggestions carry no live prices."
    }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Item", requestValueDialog: "What do you want to add to your move-in list?") var name: String
    @Parameter(title: "Category") var category: String?
    @Parameter(title: "Budget in rupees", inclusiveRange: (0, 100_000_000)) var budget: Double?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = PlanStore.shared
        guard store.data.moveIn != nil else {
            return .result(dialog: "Hub has no move-in list yet, so nothing was added.")
        }
        guard let id = store.addMoveInItem(name: name, category: category ?? "", budgetINR: budget, needs: nil),
              let item = store.data.moveIn?.item(id) else {
            return .result(dialog: "Give the item a name, and a budget of zero or more.")
        }
        MoveInResearchModel.shared.start(store: store)
        MoveInResearchModel.shared.research(itemID: id, store: store)
        HubRouter.shared.go(.tab(.home, [.category(.moveIn)]))
        return .result(dialog: IntentDialog(stringLiteral: "Added \(item.title) under \(item.category). Hub is researching it now."))
    }
}
