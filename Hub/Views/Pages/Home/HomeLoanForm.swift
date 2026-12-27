import SwiftUI
import HubCore

/// Adds or edits the home loan: who lends how much, then the terms, then a summary. This form is the
/// one place the loan is edited; the other pages read it.
struct HomeLoanForm: View {
    @Environment(PlanStore.self) private var store
    private let existing: HomeLoanStatus?
    @State private var entry: HomeLoanEntry
    @State private var step = 0

    init(loan: HomeLoanStatus?) {
        existing = loan
        _entry = State(initialValue: loan.map(HomeLoanEntry.init(loan:)) ?? HomeLoanEntry())
    }

    var body: some View {
        HomeSetupSheet(title: existing == nil ? "Add Loan" : "Edit Loan", id: "home.loan.form", step: $step, steps: 3,
                       check: check, save: save) {
            switch step {
            case 0: lending
            case 1: terms
            default: summary
            }
        }
    }

    @ViewBuilder private var lending: some View {
        HomeSetupField(reason: "The bank or company lending.") {
            HubTextField(title: "Lender", text: $entry.lender, identifier: "home.loan.form.lender")
        }
        HomeSetupField(reason: "The most they agreed to lend, from the sanction letter.") {
            OptionalAmountField(title: "Sanctioned", value: $entry.amount, identifier: "home.loan.form.amount")
        }
        HomeSetupField(reason: "The date on the sanction letter. The repayment table starts here.") {
            HubDateField("Sanction date", iso: $entry.sanctionedOn, identifier: "home.loan.form.sanctioned")
        }
        if existing != nil {
            HomeSetupRemoveSection(title: "Remove loan", message: "Its draws, rate history and statement figures go with it.",
                                   identifier: "home.loan.form.remove") {
                try store.applyHomeSetup { try $0.removingLoan(today: HealthEngine.dateString(Date())) }
            }
        }
    }

    @ViewBuilder private var terms: some View {
        HomeSetupField(reason: existing?.rateChanges == nil ? "Percent a year. Leave empty if you do not know it yet."
                       : "The rate at sanction. Later changes are recorded under Loan rate.") {
            OptionalAmountField(title: "Rate", value: $entry.annualRate, unit: "%", identifier: "home.loan.form.rate")
        }
        HomeSetupField(reason: "Months in all, counting any before EMIs start. Leave empty to work it out from the EMI.") {
            // The word is in the title: as a unit it broke mid-word at the largest text.
            OptionalIntField(title: "Term in months", value: $entry.tenureMonths, identifier: "home.loan.form.term")
        }
        HomeSetupField(reason: "The monthly instalment. Leave empty if the lender has not fixed it.") {
            OptionalAmountField(title: "EMI", value: $entry.emi, identifier: "home.loan.form.emi")
        }
        HomeSetupField(reason: "The day the first instalment is due.") {
            HubDateField("First EMI", iso: $entry.firstEMIDate, identifier: "home.loan.form.firstEMI")
        }
        HomeSetupField(reason: "Months of interest only, usually while building. Leave empty if EMIs start straight away.") {
            OptionalIntField(title: "Months before EMIs", value: $entry.moratoriumMonths,
                             identifier: "home.loan.form.moratorium")
        }
    }

    @ViewBuilder private var summary: some View {
        switch Result(catching: { try entry.loan(keeping: existing) }) {
        case .failure(let error):
            Section { Label(error.localizedDescription, systemImage: "exclamationmark.triangle") }
        case .success(let loan):
            Section("Summary") {
                LabeledContent("Lender", value: loan.lender)
                LabeledContent("Sanctioned", value: HubFormat.fullRupees(loan.sanctionedAmount))
                LabeledContent("Sanction date", value: HubFormat.date(loan.sanctionedOn))
                LabeledContent("Rate", value: loan.statedRate.map { "\(HomeText.percent($0)) a year" } ?? HubMetricValue.notSet)
                LabeledContent("Term", value: HubFormat.count(loan.tenureMonths, "month")
                               + (loan.tenureWorkedOut == true ? ", worked out from the EMI" : ""))
                LabeledContent("EMI", value: loan.statedEMI.map(HubFormat.fullRupees) ?? HubMetricValue.notSet)
                LabeledContent("First EMI", value: HubFormat.date(loan.firstEMIDate))
                if loan.moratoriumMonths > 0 {
                    LabeledContent("Before EMIs", value: HubFormat.count(loan.moratoriumMonths, "month"))
                }
            }
            if loan.statedRate != nil, loan.statedEMI != nil, case .failure = HomeLoanSchedule.make(loan) {
                Section {
                    Label("The repayment table cannot be worked out from these figures. Check the dates, the term and the EMI. "
                          + "You can still save.", systemImage: "exclamationmark.triangle")
                        .accessibilityIdentifier("home.loan.form.noTable")
                }
            }
        }
    }

    private func check(_ step: Int) throws {
        if step == 0 {
            if entry.lender.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HomeSetupError.missing("lender") }
            if (entry.amount ?? 0) <= 0 { throw HomeSetupError.missing("amount") }
            if HealthEngine.date(entry.sanctionedOn) == nil { throw HomeSetupError.badDate("sanction date") }
        } else {
            _ = try entry.loan(keeping: existing)
        }
    }

    private func save() throws {
        try store.applyHomeSetup { try $0.savingLoan(entry, today: HealthEngine.dateString(Date())) }
    }
}
