import SwiftUI
import HubCore

/// The offset calculator as a page of its own, opened by the Home loan page and the tool catalogue.
struct OffsetCalculatorPage: View {
    var body: some View {
        Form { Section("Offset illustration") { OffsetCalculatorView() } }
            .hubReadableList()
            .navigationTitle("Offset calculator")
    }
}

struct OffsetCalculatorView: View {
    @Environment(PlanStore.self) private var store
    @State private var result: OffsetResult?
    @State private var error: String?
    /// The fields a 0 was typed into since the page opened.
    @State private var typedZeros: Set<String> = []

    /// The plan stores these four as plain numbers that start at 0, so it has no "not set" for them: a 0
    /// reads as not typed yet. A typed 0 shows while the page is open; next time it is asked for again.
    static func shown(_ value: Double, typedZero: Bool) -> Double? { value == 0 && !typedZero ? nil : value }

    private func typed(_ title: String, _ value: Binding<Double>, unit: String = "₹") -> OptionalAmountField {
        OptionalAmountField(title: title, value: Binding(
            get: { Self.shown(value.wrappedValue, typedZero: typedZeros.contains(title)) },
            set: { new in
                if new == 0 { typedZeros.insert(title) } else { typedZeros.remove(title) }
                value.wrappedValue = new ?? 0
            }), unit: unit)
    }

    private var waitingForFigures: Bool {
        let inputs = store.data.inputs
        return [("Parked balance", inputs.offsetBalance), ("Offset annual rate", inputs.offsetRate),
                ("Alternative after-tax yield", inputs.alternativeAfterTaxYield),
                ("Annual offset fees", inputs.annualOffsetFees)]
            .contains { Self.shown($0.1, typedZero: typedZeros.contains($0.0)) == nil }
    }

    var body: some View {
        @Bindable var editable = store
        typed("Parked balance", $editable.data.inputs.offsetBalance)
        typed("Offset annual rate", $editable.data.inputs.offsetRate, unit: "%")
        typed("Alternative after-tax yield", $editable.data.inputs.alternativeAfterTaxYield, unit: "%")
        typed("Annual offset fees", $editable.data.inputs.annualOffsetFees)
        if waitingForFigures {
            NoteBox(text: "Enter the parked balance, the offset rate, the other yield and the fees to calculate. Type 0 where there is none.")
        }
        Button("Calculate offset") {
            do {
                let inputs = store.data.inputs
                result = try FinanceEngine.offset(principal: store.purchase?.purchaseLoan ?? inputs.requestedLoan,
                    standardRate: inputs.annualRate, offsetRate: inputs.offsetRate,
                    parkedBalance: inputs.offsetBalance, alternativeAfterTaxYield: inputs.alternativeAfterTaxYield,
                    annualFees: inputs.annualOffsetFees)
                error = nil
            } catch { result = nil; self.error = error.localizedDescription }
        }
        .disabled(waitingForFigures)
        .accessibilityIdentifier("money.calculateOffset")
        if let result {
            MetricRow(label: "Annual interest saving", value: HubFormat.fullRupees(result.annualInterestSaving))
            MetricRow(label: "Annual net benefit", value: HubFormat.fullRupees(result.annualNetBenefit))
            MetricRow(label: "Break-even balance", value: amount(result.breakEvenBalance))
            MetricRow(label: "Effective parked balance", value: HubFormat.fullRupees(result.effectiveParkedBalance))
            ForEach(result.warnings, id: \.self) { NoteBox(text: $0) }
        }
        if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        NoteBox(text: "Parked money remains a deposit; the calculation does not reduce loan principal. Confirm offset product rules and deposit access with the bank.")
        .onChange(of: store.data.inputs) { _, _ in result = nil; error = nil }
    }
}
