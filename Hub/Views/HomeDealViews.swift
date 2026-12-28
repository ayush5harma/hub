import SwiftUI
import HubCore

/// The furniture and payment editors, opened from Handover and Construction & payments.
struct FurnitureEditor: View {
    @Binding var item: FurnitureItem

    static let dispositions = ["To confirm", "Retained", "Removed"]

    /// A plan can carry a word the picker does not list, such as "Included"; without its own entry
    /// the picker drew blank and looked as though nothing was recorded.
    static func choices(_ listed: [String], stored: String) -> [String] {
        listed.contains(stored) ? listed : listed + [stored]
    }

    var body: some View {
        Form {
            Section("Item") {
                HubTextField(title: "Name", text: $item.name)
                Picker("Disposition", selection: $item.disposition) {
                    ForEach(Self.choices(Self.dispositions, stored: item.disposition), id: \.self) { Text($0) }
                }
                HubTextField(title: "Condition", text: $item.condition)
                OptionalAmountField(title: "Agreed value", value: $item.agreedValue)
                Toggle("Confirmed with seller", isOn: $item.confirmed)
                HubTextField(title: "Notes", text: Binding(get: { item.notes ?? "" }, set: { item.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
            }
        }
        .hubReadableList()
        .navigationTitle(item.name)
    }
}

struct PaymentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var initial: PaymentMilestone
    /// May refuse with the reason, which the form then shows.
    let save: (PaymentMilestone) throws -> Void
    /// Set for a payment already in the plan, which can then be deleted.
    var remove: (() throws -> Void)? = nil
    /// Set while there is a construction agreement: whether the payment counts as paid against it.
    var counted: Binding<Bool>? = nil
    @State private var error: String?

    var body: some View {
        Form {
            Section("Milestone") {
                HubTextField(title: "Title", text: $initial.title, identifier: "payment.title")
                HubDateField("Date", iso: $initial.date, identifier: "payment.date")
                AmountField(title: "Gross amount", value: $initial.grossAmount)
                AmountField(title: "TDS withheld", value: $initial.tdsWithheld)
                MetricRow(label: "Net to seller", value: HubFormat.fullRupees(initial.grossAmount - initial.tdsWithheld))
                Toggle("Paid", isOn: $initial.paid)
                HubTextField(title: "Receipt reference", text: $initial.receipt)
                HubTextField(title: "Notes", text: $initial.note, axis: .vertical)
                if let counted {
                    Toggle("Counts against the builder's agreement", isOn: counted)
                        .accessibilityIdentifier("payment.counted")
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if let remove {
                HomeSetupRemoveSection(title: "Delete payment", message: "It leaves your payments and every total.",
                                       identifier: "payment.delete", remove: remove)
            }
        }
        .navigationTitle("Payment")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard initial.tdsWithheld <= initial.grossAmount else {
                        error = "Withholding cannot exceed the gross amount."
                        return
                    }
                    guard initial.grossAmount >= 0, initial.tdsWithheld >= 0 else {
                        error = "Amounts must be nonnegative."
                        return
                    }
                    guard validPlanDate(initial.date, optional: true) else {
                        error = "The date is not a real day: pick one or clear it."
                        return
                    }
                    do {
                        try save(initial)
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .accessibilityIdentifier("payment.save")
            }
        }
    }
}
