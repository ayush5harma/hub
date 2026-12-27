import SwiftUI
import HubCore

/// "Add to-do": what to do, the step it belongs to, and a day if there is one.
struct HomeTodoForm: View {
    @Environment(PlanStore.self) private var store
    @State private var title = ""
    @State private var detail = ""
    @State private var due = ""
    @State private var stage: PurchaseStage

    init(stage: PurchaseStage) { _stage = State(initialValue: stage) }

    var body: some View {
        HomeSetupSheet(title: "Add To-do", id: "todos.add.form", save: save) {
            HomeSetupField(reason: "One thing to do.") {
                HubTextField(title: "To-do", text: $title, identifier: "todos.add.form.title")
            }
            HomeSetupField(reason: "To-dos are grouped by the step they belong to.") {
                Picker("Step", selection: $stage) {
                    // "18 October discussion" is one plan's own meeting, not a step anyone else has.
                    ForEach(PurchaseStage.allCases.filter { $0 != .meeting }, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("todos.add.form.stage")
            }
            HomeSetupField(reason: "Hub lists it as due, and overdue after that day.") {
                HubDateField("Due", iso: $due, identifier: "todos.add.form.due", clearable: true)
            }
            HomeSetupField(reason: "Anything you will want beside it.") {
                HubTextField(title: "Details", text: $detail, axis: .vertical, identifier: "todos.add.form.detail")
            }
        }
    }

    private func save() throws {
        try store.applyHomeSetup {
            try $0.addingTask(id: PlanStore.newHomeID("todo"), title: title, detail: detail, stage: stage, dueDate: due)
        }
    }

    /// The step a new to-do most likely belongs to, from where the home stands.
    static func stage(for status: HomeStatus?) -> PurchaseStage {
        switch status?.phases.first(where: { $0.status != .done })?.id {
        case "purchase": .agreement
        case "loan": .sanction
        case "construction": .funds
        case "handover": .handover
        case "repayment": .aftercare
        default: .diligence
        }
    }
}

/// "Start a shopping list": the month of the move, which the list's prices are asked for.
struct HomeShoppingStartForm: View {
    @Environment(PlanStore.self) private var store
    @State private var month = ""
    @State private var city = ""

    var body: some View {
        HomeSetupSheet(title: "Shopping List", id: "movein.start.form", save: save) {
            HomeSetupField(reason: "When you expect to move in. Prices are compared for that month.") {
                Picker("Move-in month", selection: $month) {
                    Text(HubMetricValue.notSet).tag("")
                    ForEach(Self.months(from: Date()), id: \.self) { Text(HubFormat.monthYear($0)).tag($0) }
                }
                .accessibilityIdentifier("movein.start.form.month")
            }
            HomeSetupField(reason: "Optional. Where you will be buying.") {
                HubTextField(title: "City", text: $city, identifier: "movein.start.form.city")
            }
        }
    }

    /// This month and the three years after it, as "YYYY-MM".
    static func months(from today: Date) -> [String] {
        let calendar = HealthEngine.calendar
        return (0...36).compactMap { calendar.date(byAdding: .month, value: $0, to: today) }
            .map { String(HealthEngine.dateString($0).prefix(7)) }
    }

    private func save() throws {
        if month.isEmpty { throw HomeSetupError.badDate("move-in month") }
        try store.applyHomeSetup { try $0.startingShoppingList(month: month, city: city) }
    }
}
