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

/// Adds an open question, or changes or deletes one. Whether it is answered is the circle on the page.
struct HomeQuestionForm: View {
    @Environment(PlanStore.self) private var store
    private let isNew: Bool
    @State private var question: HomeQuestion

    init(question: HomeQuestion?) {
        isNew = question == nil
        _question = State(initialValue: question ?? HomeQuestion(id: PlanStore.newHomeID("question"), title: ""))
    }

    var body: some View {
        HomeSetupSheet(title: isNew ? "Add Question" : "Edit Question", id: "home.question.form", save: save) {
            HomeSetupField(reason: "What is still to settle, with a person or a paper.") {
                HubTextField(title: "Question", text: $question.title, axis: .vertical, identifier: "home.question.form.title")
            }
            HomeSetupField(reason: "Anything you will want beside it.") {
                HubTextField(title: "Details", text: $question.detail, axis: .vertical, identifier: "home.question.form.detail")
            }
            HomeSetupField(reason: "Optional. Hub lists it as due, and overdue after that day.") {
                HubDateField("Due", iso: $question.dueDate, identifier: "home.question.form.due", clearable: true)
            }
            if !isNew {
                HomeSetupRemoveSection(title: "Delete question", message: "It leaves the plan and every list, and cannot be brought back.",
                                       identifier: "home.question.form.delete") {
                    try store.applyHomeSetup { try $0.removingQuestion(id: question.id, today: HealthEngine.dateString(Date())) }
                }
            }
        }
    }

    private func save() throws {
        var edited = question
        // The tick may have been set on the page behind while the form was open.
        if let now = store.data.homeStatus?.questions.first(where: { $0.id == question.id }) { edited.resolved = now.resolved }
        try store.applyHomeSetup { try $0.savingQuestion(edited, today: HealthEngine.dateString(Date())) }
    }
}

/// "Start a shopping list", and later the same two answers changed: the month of the move, which the
/// list's prices are asked for, and the city.
struct HomeShoppingStartForm: View {
    @Environment(PlanStore.self) private var store
    private let existing: MoveInPlan?
    @State private var month: String
    @State private var city: String

    init(existing: MoveInPlan? = nil) {
        self.existing = existing
        _month = State(initialValue: existing?.month ?? "")
        _city = State(initialValue: existing?.city ?? "")
    }

    /// A list whose month has passed still shows it: without its own entry the picker drew blank.
    private var choices: [String] {
        let ahead = Self.months(from: Date())
        guard let set = existing?.month, !set.isEmpty, !ahead.contains(set) else { return ahead }
        return [set] + ahead
    }

    var body: some View {
        HomeSetupSheet(title: existing == nil ? "Shopping List" : "Month and City", id: "movein.start.form", save: save) {
            HomeSetupField(reason: "When you expect to move in. Prices are compared for that month.") {
                Picker("Move-in month", selection: $month) {
                    Text(HubMetricValue.notSet).tag("")
                    ForEach(choices, id: \.self) { Text(HubFormat.monthYear($0)).tag($0) }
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
        try store.applyHomeSetup {
            try existing == nil ? $0.startingShoppingList(month: month, city: city) : $0.changingShoppingList(month: month, city: city)
        }
    }
}
