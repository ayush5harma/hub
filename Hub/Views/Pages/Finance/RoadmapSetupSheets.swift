import SwiftUI
import HubCore

/// The first money roadmap: what is in the bank, on which day, and what should stay there. Nothing else
/// is filled in; items are added from the roadmap itself.
struct RoadmapSetupSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var balance: Double?
    @State private var date = HealthEngine.dateString(Date())
    @State private var floor: Double?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "In the bank", value: $balance, identifier: "roadmap.setup.amount")
                    HubDateField("On", iso: $date, identifier: "roadmap.setup.date", clearable: false)
                } footer: {
                    Text("The cash flow starts here.")
                }
                Section {
                    OptionalAmountField(title: "Keep at least", value: $floor, identifier: "roadmap.setup.floor")
                } footer: {
                    Text("Hub says when the balance ahead would fall below this. Leave it empty for no such limit.")
                }
                if let error {
                    Section { HubCaution(text: error) }
                }
            }
            .navigationTitle("Money roadmap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(balance == nil)
                        .accessibilityIdentifier("roadmap.setup.save")
                }
            }
        }
    }

    private func save() {
        guard let balance else { return }
        do {
            store.financeWorkspace = try store.financeWorkspace.creatingRoadmap(balance: balance, on: date, reserveFloor: floor)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The amount to keep in the bank, apart from the starting balance so that changing it does not re-date that.
struct RoadmapFloorSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var floor: Double?
    @State private var error: String?

    init(floor: Double?) { _floor = State(initialValue: floor) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Keep at least", value: $floor, identifier: "roadmap.floor.amount")
                } footer: {
                    Text("Hub says when the balance ahead would fall below this. Empty it for no such limit.")
                }
                if let error {
                    Section { HubCaution(text: error) }
                }
            }
            .navigationTitle("Amount to keep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            store.financeWorkspace = try store.financeWorkspace.settingReserveFloor(floor)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .accessibilityIdentifier("roadmap.floor.save")
                }
            }
        }
    }
}
