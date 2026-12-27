import SwiftUI
import HubCore

/// The page's sheet for one purpose, read from the plan as it is now.
struct TaxSheetView: View {
    @Environment(PlanStore.self) private var store
    let sheet: TaxSheet
    let today: String

    var body: some View {
        if let record = store.financeWorkspace.taxYear {
            switch sheet {
            case .addFigure:
                TaxLineSheet(draft: TaxLineDraft(year: record.year, today: today), row: nil, today: today)
            case .addPayment:
                TaxPaymentSheet(draft: TaxPaymentDraft(year: record.year, today: today), row: nil, today: today)
            case .figure(let item):
                figure(item, record)
            case .advance(let offer):
                TaxAdvanceSheet(offer: offer)
            case .todo(let id):
                TaxTodoSheet(eventID: id)
            }
        } else if case .todo(let id) = sheet {
            // The roadmap's tax items are listed before a tax year is started.
            TaxTodoSheet(eventID: id)
        }
    }

    @ViewBuilder private func figure(_ item: TaxPageItem, _ record: TaxYearRecord) -> some View {
        let row = TaxPage.rows(record).first { $0.item == item }
        switch item {
        case .line(let id):
            if let line = record.lines.first(where: { $0.id == id }) {
                TaxLineSheet(draft: TaxLineDraft(line, year: record.year, today: today), row: row, today: today)
            }
        case .payment(let id):
            if let payment = record.payments.first(where: { $0.id == id }) {
                TaxPaymentSheet(draft: TaxPaymentDraft(payment), row: row, today: today)
            }
        case .payslip(let month):
            if let payslip = record.payslips.first(where: { $0.month == month }) {
                TaxPayslipSheet(draft: TaxPayslipDraft(payslip), row: row, today: today)
            }
        case .salary:
            TaxSalarySheet(draft: TaxSalaryDraft(record.salary, year: record.year, today: today), year: record.year, today: today)
        }
    }
}

/// The form around a figure: Cancel and Save, why Save is off, and taking the figure away.
private struct TaxFigureForm<Fields: View>: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: String
    let problem: String?
    /// The record with the sheet's figure in it.
    let change: (TaxYearRecord) -> TaxYearRecord
    /// The figure to take away, with whether it was typed (deleted) or corrected (back to the file's).
    var removal: (item: TaxPageItem, canDelete: Bool, canUseFileFigure: Bool)?
    @ViewBuilder let fields: Fields
    @State private var deleting = false
    @State private var reverting = false
    @State private var refused = false

    var body: some View {
        NavigationStack {
            Form {
                fields
                if let problem = problem ?? (refused ? "This figure could not be saved." : nil) {
                    Section {
                        HubCaution(text: problem).accessibilityIdentifier("tax.edit.problem")
                    }
                }
                if let removal, removal.canUseFileFigure {
                    Section {
                        Button("Use the file's figure again") { reverting = true }
                            .accessibilityIdentifier("tax.edit.useFile")
                    }
                    .confirmationDialog("Remove your figure?", isPresented: $reverting, titleVisibility: .visible) {
                        Button("Remove my figure", role: .destructive) { remove(removal.item) }
                            .accessibilityIdentifier("tax.edit.confirmUseFile")
                    } message: {
                        Text("Hub keeps no copy of the file's figure, so nothing is counted for this until you update from that file again.")
                    }
                }
                if let removal, removal.canDelete {
                    Section {
                        Button("Delete this figure", role: .destructive) { deleting = true }
                            .accessibilityIdentifier("tax.edit.delete")
                    }
                    .confirmationDialog("Delete this figure?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { remove(removal.item) }
                            .accessibilityIdentifier("tax.edit.confirmDelete")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("tax.edit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("tax.edit.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        guard problem == nil, let record = store.financeWorkspace.taxYear else { return }
        let next = change(record)
        if next == record || store.saveTaxYear(next) { dismiss() } else { refused = true }
    }

    private func remove(_ item: TaxPageItem) {
        if store.changeTaxYear({ $0.removingFigure(item) }) { dismiss() } else { refused = true }
    }
}

private struct TaxLineSheet: View {
    @Environment(PlanStore.self) private var store
    @State var draft: TaxLineDraft
    let row: TaxPageRow?
    let today: String
    /// Kept so that clearing the field does not take it off the form.
    private let expects: Bool

    init(draft: TaxLineDraft, row: TaxPageRow?, today: String) {
        _draft = State(initialValue: draft)
        self.row = row
        self.today = today
        expects = draft.expectedMore != nil
    }

    var body: some View {
        let year = store.financeWorkspace.taxYear?.year ?? ""
        TaxFigureForm(title: row == nil ? "Add a figure" : "Change a figure", problem: draft.problem(year: year),
                      change: { draft.applied(to: $0, today: today) },
                      removal: row.map { ($0.item, $0.canDelete, $0.canUseFileFigure) }) {
            Section {
                if draft.isTyped {
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(TaxPage.lineKinds, id: \.self) { Text(TaxText.kind($0)).tag($0) }
                    }
                    .accessibilityIdentifier("tax.edit.kind")
                    HubTextField(title: "Who paid it", text: $draft.label, identifier: "tax.edit.label")
                } else {
                    LabeledContent(TaxText.kind(draft.kind), value: draft.label)
                }
                OptionalAmountField(title: "Amount", value: $draft.amount, identifier: "tax.edit.amount")
                if TaxLineDraft.canBeLoss(draft.kind) {
                    Toggle("This is a loss", isOn: $draft.isLoss).accessibilityIdentifier("tax.edit.loss")
                }
                HubDateField("Date", iso: $draft.date, identifier: "tax.edit.date", clearable: false)
                if expects {
                    OptionalAmountField(title: "Still expected by March", value: $draft.expectedMore, identifier: "tax.edit.expected")
                }
                HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "tax.edit.note")
            } footer: {
                Text(draft.id == nil ? "A figure you add stays when you update from files."
                     : "Saving a change makes this your figure: updating from files will not replace it.")
            }
        }
    }
}

private struct TaxPaymentSheet: View {
    @Environment(PlanStore.self) private var store
    @State var draft: TaxPaymentDraft
    let row: TaxPageRow?
    let today: String

    var body: some View {
        let year = store.financeWorkspace.taxYear?.year ?? ""
        TaxFigureForm(title: row == nil ? "Add a tax payment" : "Change a tax payment", problem: draft.problem(year: year),
                      change: { draft.applied(to: $0, today: today) },
                      removal: row.map { ($0.item, $0.canDelete, $0.canUseFileFigure) }) {
            Section {
                if draft.isTyped {
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(TaxPage.paymentKinds, id: \.self) { Text(TaxText.paymentKind($0)).tag($0) }
                    }
                    .accessibilityIdentifier("tax.edit.kind")
                } else {
                    LabeledContent("Kind", value: TaxText.paymentKind(draft.kind))
                }
                OptionalAmountField(title: "Amount", value: $draft.amount, identifier: "tax.edit.amount")
                HubDateField("Paid on", iso: $draft.date, identifier: "tax.edit.date", clearable: false)
                HubTextField(title: "Note", text: $draft.note, axis: .vertical, identifier: "tax.edit.note")
            } footer: {
                Text(draft.isTyped ? "Salary tax your employer cuts is not entered here."
                     : "If you update from that file again after changing this, its payment is listed beside yours. Use the file's figure again to count it once.")
            }
        }
    }
}

private struct TaxPayslipSheet: View {
    @State var draft: TaxPayslipDraft
    let row: TaxPageRow?
    let today: String

    var body: some View {
        TaxFigureForm(title: "Payslip, \(HeldMoneyText.month(draft.month))", problem: draft.problem,
                      change: { draft.applied(to: $0, today: today) },
                      removal: row.map { ($0.item, $0.canDelete, $0.canUseFileFigure) }) {
            Section {
                OptionalAmountField(title: "Net pay", value: $draft.netPay, identifier: "tax.edit.netPay")
                OptionalAmountField(title: "Tax cut", value: $draft.incomeTax, identifier: "tax.edit.amount")
            } footer: {
                Text("Saving a change makes this your figure: updating from files will not replace it.")
            }
        }
    }
}

private struct TaxSalarySheet: View {
    @Environment(PlanStore.self) private var store
    @State var draft: TaxSalaryDraft
    let year: String
    let today: String

    var body: some View {
        let canUseFile = store.financeWorkspace.taxYear.map(TaxPage.salaryCanUseFileFigure) ?? false
        TaxFigureForm(title: "Salary", problem: draft.problem(year: year), change: { draft.applied(to: $0, today: today) },
                      removal: (.salary, false, canUseFile)) {
            Section {
                OptionalAmountField(title: "Taxable income", value: $draft.taxableIncome, identifier: "tax.edit.taxable")
                OptionalAmountField(title: "Tax for the year", value: $draft.taxForYear, identifier: "tax.edit.yearTax")
                OptionalAmountField(title: "Tax cut so far", value: $draft.taxCutToDate, identifier: "tax.edit.cut")
                Picker("As of", selection: $draft.asOfMonth) {
                    ForEach(TaxPage.months(of: year), id: \.self) { Text(HeldMoneyText.month($0)).tag($0) }
                }
                .accessibilityIdentifier("tax.edit.month")
            } footer: {
                Text("Your employer's tax statement shows these. Taxable income is after the standard deduction.")
            }
        }
    }
}

/// A roadmap tax item as it is stored, with done, skipped or planned.
private struct TaxTodoSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let eventID: String

    var body: some View {
        NavigationStack {
            Form {
                if let event = store.financeWorkspace.roadmap?.events.first(where: { $0.id == eventID }) {
                    Section {
                        Text(event.title).font(.headline).accessibilityIdentifier("tax.todo.title")
                        LabeledContent("Date", value: HubFormat.date(event.date))
                        if event.amount != nil || event.direction != .neutral {
                            LabeledContent("Amount", value: event.amount.map(HubFormat.fullRupees) ?? HubMetricValue.notSet)
                        }
                        LabeledContent("Status", value: RoadmapEventRow.statusName(event.status) ?? "planned")
                        if let source = event.source, !source.isEmpty { LabeledContent("Source", value: source) }
                        if let note = event.note, !note.isEmpty { Text(note) }
                    }
                    Section {
                        choice("Mark done", .done, event)
                        choice("Skip", .skipped, event)
                        choice("Back to planned", .planned, event)
                    }
                }
            }
            .navigationTitle("Tax to-do")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("tax.todo.close")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    @ViewBuilder private func choice(_ title: String, _ status: RoadmapStatus, _ event: RoadmapEvent) -> some View {
        if event.status != status {
            Button(title) {
                store.setRoadmapStatus(event.id, status)
                dismiss()
            }
        }
    }
}

/// The preview before a roadmap reminder changes, then the way to the reminder's own alert, which has its
/// own preview and Apply.
struct TaxAdvanceSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let offer: TaxAdvanceOffer
    @State private var applied = false
    @State private var failed = false
    @State private var showsAlerts = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Reminder", value: offer.title)
                    LabeledContent("Date", value: HubFormat.date(offer.date))
                    LabeledContent("Amount before", value: offer.current.map(TaxYearPage.rupees) ?? HubMetricValue.notSet)
                        .accessibilityIdentifier("tax.advance.before")
                    LabeledContent("New amount", value: TaxYearPage.rupees(offer.amount))
                        .accessibilityIdentifier("tax.advance.after")
                } header: {
                    Text(applied ? "Updated" : "Preview")
                } footer: {
                    Text(applied ? "The money roadmap now has the new amount."
                         : "Nothing changes until you tap Apply. Only this amount changes on the money roadmap.")
                }
                if applied {
                    Section {
                        Button("Preview the alert", systemImage: "bell.badge") { showsAlerts = true }
                            .accessibilityIdentifier("tax.advance.alerts")
                    } footer: {
                        Text("An alert already in Reminders keeps the old amount until you apply it there.")
                    }
                }
                if failed {
                    Section { HubCaution(text: "The reminder could not be updated.") }
                }
            }
            .navigationTitle("Advance tax reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if applied {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .hubMinimumTarget { dismiss() }
                            .accessibilityIdentifier("tax.advance.done")
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .hubMinimumTarget { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply", action: apply)
                            .hubMinimumTarget(perform: apply)
                            .accessibilityIdentifier("tax.advance.apply")
                    }
                }
            }
            .sheet(isPresented: $showsAlerts) { RoadmapRemindersSheet() }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func apply() {
        guard store.applyAdvanceOffer(offer) else { failed = true; return }
        let asksForAlert = store.financeWorkspace.roadmap?.events.first { $0.id == offer.eventID }?.remind ?? false
        if asksForAlert { applied = true } else { dismiss() }
    }
}
