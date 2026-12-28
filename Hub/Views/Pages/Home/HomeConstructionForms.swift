import SwiftUI
import HubCore

/// Adds or edits the construction agreement: who builds, then what was agreed, then a summary.
struct HomeConstructionForm: View {
    @Environment(PlanStore.self) private var store
    private let existing: HomeConstruction?
    @State private var entry: HomeConstructionEntry
    @State private var step = 0

    init(construction: HomeConstruction?) {
        existing = construction
        _entry = State(initialValue: construction.map(HomeConstructionEntry.init(construction:)) ?? HomeConstructionEntry())
    }

    var body: some View {
        HomeSetupSheet(title: existing == nil ? "Add Agreement" : "Edit Agreement", id: "home.construction.form",
                       step: $step, steps: 3, check: check, save: save) {
            switch step {
            case 0: parties
            case 1: agreed
            default: summary
            }
        }
    }

    @ViewBuilder private var parties: some View {
        HomeSetupField(reason: "The builder or contractor.") {
            HubTextField(title: "Builder", text: $entry.builder, identifier: "home.construction.form.builder")
        }
        HomeSetupField(reason: "The date on the agreement. Payments are charted from here.") {
            HubDateField("Signed on", iso: $entry.agreementDate, identifier: "home.construction.form.signedOn")
        }
        HomeSetupField(reason: "Hub warns you until everyone has signed.") {
            Toggle("Signed by everyone", isOn: $entry.signedByAllParties)
                .accessibilityIdentifier("home.construction.form.signed")
        }
        if existing != nil {
            HomeSetupRemoveSection(title: "Remove agreement", message: "Its stages go with it. Payments stay in your plan.",
                                   identifier: "home.construction.form.remove") {
                try store.applyHomeSetup { try $0.removingConstruction(today: HealthEngine.dateString(Date())) }
            }
        }
    }

    @ViewBuilder private var agreed: some View {
        HomeSetupField(reason: "The price of the work. Leave empty if it is not fixed.") {
            OptionalAmountField(title: "Contract", value: $entry.contractAmount, identifier: "home.construction.form.amount")
        }
        HomeSetupField(reason: "When it should be finished, if that was agreed.") {
            HubDateField("Finish by", iso: $entry.targetDate, identifier: "home.construction.form.target", clearable: true)
        }
        HomeSetupField(reason: "The agreement's words on time, for example 12 months from plinth.") {
            HubTextField(title: "Time allowed", text: $entry.durationNote, identifier: "home.construction.form.duration")
        }
        HomeSetupField(reason: "The latest word from the site. A day is kept only with words; empty both to remove them.") {
            HubTextField(title: "Last progress", text: $entry.lastProgress, axis: .vertical,
                         identifier: "home.construction.form.progress")
            HubDateField("Reported on", iso: $entry.lastProgressDate, identifier: "home.construction.form.progressDate",
                         clearable: true)
        }
    }

    private var summary: some View {
        Section("Summary") {
            LabeledContent("Builder", value: entry.builder)
            LabeledContent("Signed on", value: HubFormat.date(entry.agreementDate))
            LabeledContent("Signed by everyone", value: entry.signedByAllParties ? "Yes" : "No")
            LabeledContent("Contract", value: entry.contractAmount.flatMap { $0 > 0 ? HubFormat.fullRupees($0) : nil }
                           ?? HubMetricValue.notSet)
            LabeledContent("Finish by", value: entry.targetDate.isEmpty ? HubMetricValue.notSet : HubFormat.date(entry.targetDate))
            LabeledContent("Last progress", value: entry.lastProgress.isEmpty ? HubMetricValue.notSet : entry.lastProgress)
        }
    }

    private func check(_ step: Int) throws {
        guard step == 0 else { return }
        if entry.builder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HomeSetupError.missing("builder") }
        if HealthEngine.date(entry.agreementDate) == nil { throw HomeSetupError.badDate("agreement date") }
    }

    private func save() throws {
        try store.applyHomeSetup { try $0.savingConstruction(entry, today: HealthEngine.dateString(Date())) }
    }
}

/// Adds, edits or deletes one stage of the agreement.
struct HomeStageForm: View {
    @Environment(PlanStore.self) private var store
    private let isNew: Bool
    @State private var stage: ConstructionStage
    @State private var amount: Double?

    init(stage: ConstructionStage?) {
        isNew = stage == nil
        let start = stage ?? ConstructionStage(id: PlanStore.newHomeID("stage"), title: "", amount: 0, condition: "")
        _stage = State(initialValue: start)
        _amount = State(initialValue: start.statedAmount)
    }

    var body: some View {
        HomeSetupSheet(title: isNew ? "Add Stage" : "Edit Stage", id: "home.stage.form", save: save) {
            HomeSetupField(reason: "The part of the work this payment is for.") {
                HubTextField(title: "Stage", text: $stage.title, identifier: "home.stage.form.title")
            }
            HomeSetupField(reason: "What is paid for it. Leave empty if not fixed.") {
                OptionalAmountField(title: "Amount", value: $amount, identifier: "home.stage.form.amount")
            }
            HomeSetupField(reason: "What must be done before it is paid.") {
                HubTextField(title: "Due when", text: $stage.condition, axis: .vertical, identifier: "home.stage.form.condition")
            }
            Section {
                Picker("Status", selection: $stage.status) {
                    ForEach(ConstructionStageStatus.allCases, id: \.self) { Text(HomeText.stageStatus($0)).tag($0) }
                }
                HubTextField(title: "Note", text: Binding(get: { stage.note ?? "" }, set: { stage.note = $0 }), axis: .vertical,
                             identifier: "home.stage.form.note")
            }
            if !isNew {
                HomeSetupRemoveSection(title: "Delete stage", message: "Payments stay in your plan.",
                                       identifier: "home.stage.form.delete") {
                    try store.applyHomeSetup { try $0.removingStage(id: stage.id, today: HealthEngine.dateString(Date())) }
                }
            }
        }
    }

    private func save() throws {
        var edited = stage
        edited.amount = amount ?? 0
        try store.applyHomeSetup { try $0.savingStage(edited, today: HealthEngine.dateString(Date())) }
    }
}
