import SwiftUI
import HubCore

struct TaxCalculatorView: View {
    @Environment(PlanStore.self) private var store
    @State private var editingLot: TaxLot?
    @State private var instrument = ""
    @State private var folio = ""
    @State private var units: Double?
    @State private var nav: Double?
    @State private var saleDate = ""
    @State private var allowance: Double?
    @State private var surcharge: Double?
    @State private var slabRate: Double?
    @State private var result: RedemptionResult?
    @State private var ratesLabel = ""
    @State private var error: String?

    var body: some View {
        if store.data.lots.isEmpty {
            Label("Tax lot data required before a redemption estimate", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(.orange)
        }
        ForEach(store.data.lots) { lot in
            Button {
                editingLot = lot
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lot.instrument).font(.headline)
                    Text("\(lot.folio.isEmpty ? "No folio" : lot.folio) · \(lot.units.formatted()) units · acquired \(HubFormat.date(lot.acquiredOn))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
        }
        .onDelete { store.data.lots.remove(atOffsets: $0); result = nil }
        Button("Add tax lot", systemImage: "plus") {
            editingLot = TaxLot(instrument: "", acquiredOn: "", units: 0, unitCost: 0)
        }
        .accessibilityIdentifier("money.addTaxLot")
        HubTextField(title: "Instrument · exact holding name", text: $instrument)
        HubTextField(title: "Folio · exact match", text: $folio)
        OptionalAmountField(title: "Units to sell", value: $units, unit: "units")
        OptionalAmountField(title: "Sale NAV", value: $nav)
        HubDateField("Sale date", iso: $saleDate, identifier: "money.saleDate")
        OptionalAmountField(title: "Remaining annual LTCG allowance", value: $allowance)
        OptionalAmountField(title: "Surcharge", value: $surcharge, unit: "%")
        OptionalAmountField(title: "Slab rate", value: $slabRate, unit: "%")
        Button("Estimate net redemption") { calculate() }
            .disabled(store.data.lots.isEmpty)
            .accessibilityIdentifier("money.estimateRedemption")
        if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
        if let result {
            MetricRow(label: "Gross proceeds", value: HubFormat.fullRupees(result.grossProceeds))
            MetricRow(label: "Cost, oldest bought first", value: HubFormat.fullRupees(result.costBasis))
            MetricRow(label: "Short-term gain", value: HubFormat.fullRupees(result.shortTermGain))
            MetricRow(label: "Long-term gain", value: HubFormat.fullRupees(result.longTermGain))
            MetricRow(label: "Exit load", value: HubFormat.fullRupees(result.exitLoad))
            MetricRow(label: "STT", value: HubFormat.fullRupees(result.stt))
            MetricRow(label: "Tax before cess", value: HubFormat.fullRupees(result.taxBeforeCess))
            MetricRow(label: "Cess", value: HubFormat.fullRupees(result.cess))
            MetricRow(label: "Tax estimate", value: HubFormat.fullRupees(result.taxEstimate))
            MetricRow(label: "Estimated net proceeds", value: HubFormat.fullRupees(result.netProceeds))
            Text("Rates: \(ratesLabel).").font(.caption).foregroundStyle(.secondary)
            Text("Lots consumed: \(result.consumedLots.joined(separator: ", "))")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(result.warnings, id: \.self) { NoteBox(text: $0) }
        }
        NoteBox(text: "Enter confirmed acquisition lots. Tax estimates need annual income reconciliation, loss set-offs and marginal relief review; do not book the proceeds as confirmed cash until redemption completes.")
        .sheet(item: $editingLot) { lot in
            NavigationStack {
                TaxLotEditor(initial: lot) { saved in
                    if let index = store.data.lots.firstIndex(where: { $0.id == saved.id }) {
                        store.data.lots[index] = saved
                    } else { store.data.lots.append(saved) }
                    result = nil
                    editingLot = nil
                }
            }
        }
        .onChange(of: store.data.lots) { _, _ in result = nil }
        .onChange(of: instrument) { _, _ in result = nil }
        .onChange(of: folio) { _, _ in result = nil }
        .onChange(of: units) { _, _ in result = nil }
        .onChange(of: nav) { _, _ in result = nil }
        .onChange(of: saleDate) { _, _ in result = nil }
        .onChange(of: allowance) { _, _ in result = nil }
        .onChange(of: surcharge) { _, _ in result = nil }
        .onChange(of: slabRate) { _, _ in result = nil }
    }

    private func calculate() {
        guard let units, let nav, let allowance, let surcharge, let slabRate,
              !instrument.trimmingCharacters(in: .whitespaces).isEmpty,
              !saleDate.isEmpty else {
            result = nil
            error = "Set the instrument, sale details, allowance and tax rates. Enter verified zeroes explicitly."
            return
        }
        let year = TaxPage.taxYear(containing: saleDate) ?? saleDate
        guard let rules = TaxRules.published(year) else {
            result = nil
            error = TaxRules.missing(year) + ". Hub does not estimate the tax on this sale."
            return
        }
        do {
            result = try FinanceEngine.fifo(lots: store.data.lots, instrument: instrument,
                folio: folio, unitsToSell: units, saleNAV: nav, saleDate: saleDate,
                remainingLTCGAllowance: allowance, surchargePercent: surcharge, slabRatePercent: slabRate, rules: rules)
            ratesLabel = rules.label
            error = nil
        } catch { result = nil; self.error = error.localizedDescription }
    }
}

/// The sheet that adds or changes one acquisition lot.
struct TaxLotEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var initial: TaxLot
    let save: (TaxLot) -> Void
    @State private var error: String?
    /// Nil until typed: a new lot arrives with zeros, which would read as figures and, for the cost, save as one.
    @State private var units: Double?
    @State private var unitCost: Double?
    @State private var exitLoad: Double?

    /// What the fields start with. A saved lot always has units, so its cost and exit load are shown even at 0.
    static func figures(_ lot: TaxLot) -> (units: Double?, unitCost: Double?, exitLoad: Double?) {
        lot.units > 0 ? (lot.units, lot.unitCost, lot.exitLoadPercent) : (nil, nil, nil)
    }

    init(initial: TaxLot, save: @escaping (TaxLot) -> Void) {
        self.save = save
        _initial = State(initialValue: initial)
        let figures = Self.figures(initial)
        _units = State(initialValue: figures.units)
        _unitCost = State(initialValue: figures.unitCost)
        _exitLoad = State(initialValue: figures.exitLoad)
    }

    var body: some View {
        Form {
            Section("Acquisition lot") {
                HubTextField(title: "Instrument", text: $initial.instrument)
                HubTextField(title: "Folio", text: $initial.folio)
                HubDateField("Acquired", iso: $initial.acquiredOn, identifier: "money.taxLot.acquired")
                OptionalAmountField(title: "Units", value: $units, unit: "units")
                OptionalAmountField(title: "Unit cost", value: $unitCost)
                Picker("Tax classification", selection: $initial.taxClass) {
                    ForEach(TaxClass.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                OptionalAmountField(title: "Verified STT rate", value: $initial.sttPercent, unit: "%")
                NoteBox(text: "Confirm tax classification and STT eligibility from the instrument and transaction. As examples only, an eligible equity fund redemption may use 0.001%, while a listed equity delivery sale may use 0.1%; verify current rules before entering either rate. Leave blank until confirmed.")
                OptionalAmountField(title: "Exit load", value: $exitLoad, unit: "%")
                Stepper("Exit load through · \(initial.exitLoadDays) elapsed days", value: $initial.exitLoadDays, in: 0...3650)
                NoteBox(text: "Use the verified allotment date and current scheme terms. A one-month window must be converted to the actual calendar-day difference for this lot; it is not always 30 days.")
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        }
        .navigationTitle("Tax lot")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let units, let unitCost, let exitLoad else { return }
                    initial.exitLoadPercent = exitLoad
                    initial.units = units
                    initial.unitCost = unitCost
                    guard !initial.instrument.trimmingCharacters(in: .whitespaces).isEmpty,
                          initial.units > 0, initial.unitCost >= 0, initial.exitLoadPercent >= 0,
                          initial.exitLoadPercent <= 100, initial.taxClass != .unverified else {
                        error = "Enter a named lot with positive units, verified cost and tax class."
                        return
                    }
                    guard initial.sttPercent == nil || (initial.sttPercent!.isFinite && initial.sttPercent! >= 0 && initial.sttPercent! <= 100) else {
                        error = "Enter a verified STT rate between 0% and 100%."
                        return
                    }
                    if initial.taxClass == .equityOriented && initial.sttPercent == nil {
                        error = "Confirm the applicable STT rate for this equity lot, including a verified 0% if exempt."
                        return
                    }
                    guard validPlanDate(initial.acquiredOn) else { error = "Pick the acquisition date."; return }
                    save(initial)
                }
                .disabled(units == nil || unitCost == nil || exitLoad == nil)
                .accessibilityIdentifier("money.saveTaxLot")
            }
        }
    }
}
