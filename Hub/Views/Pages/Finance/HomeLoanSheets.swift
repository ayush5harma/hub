import SwiftUI
import HubCore

enum HomeLoanSheet: String, Identifiable {
    case goal, add, extra, statement, ai
    var id: String { rawValue }
}

extension PlanStore {
    /// New roadmap items, starting a roadmap when there is none: the loan page's prepayments live there.
    func addRoadmapEvents(_ events: [RoadmapEvent]) {
        var finance = financeWorkspace
        var roadmap = finance.roadmap ?? FinanceRoadmap()
        roadmap.events += events
        finance.roadmap = roadmap
        financeWorkspace = finance
    }
}

struct AddPrepaymentSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?
    @State private var date = HealthEngine.dateString(Date())

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Amount", value: $amount, identifier: "loan.add.amount")
                    HubDateField("Date", iso: $date, identifier: "loan.add.date", clearable: false)
                } footer: {
                    Text("It goes on your money roadmap as planned.")
                }
            }
            .navigationTitle("Add a prepayment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let amount, amount > 0 else { return }
                        store.addRoadmapEvents([LoanPlan.event(date: date, amount: amount,
                                                               id: "loan-prepay-\(date)-\(UUID().uuidString.prefix(8).lowercased())")])
                        dismiss()
                    }
                    .disabled(!((amount ?? 0) > 0))
                    .accessibilityIdentifier("loan.add.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// What paying more would change. Nothing is saved until "Add to my plan".
struct TryExtraSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var monthly: Double?
    @State private var oneOff: Double?

    var body: some View {
        let plan = HomeLoanModel(store.financeWorkspace, loan: store.data.homeStatus?.loan,
                                 today: HealthEngine.dateString(Date())).plan
        let extra = monthly ?? 0, once = oneOff ?? 0
        let tried = extra > 0 || once > 0 ? plan.projection(monthly: extra, oneOff: once) : nil
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Extra each month", value: $monthly, identifier: "loan.try.monthly")
                    OptionalAmountField(title: "Once, today", value: $oneOff, identifier: "loan.try.oneOff")
                    if case .behind = plan.goalStatus, let gap = plan.extraToMeetGoal {
                        Button("Try \(HubFormat.fullRupees(gap)) a month, which meets your goal") { monthly = gap }
                            .accessibilityIdentifier("loan.try.goal")
                    }
                }
                if let tried, let onPlan = plan.onPlan {
                    Section("With this") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tried.closeMonth.map { "Paid off \(HubFormat.monthYear($0))" } ?? "Never paid off")
                                .font(.title3.bold())
                            Text(HomeLoanPage.whole(Self.change(tried, from: onPlan)))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("loan.try.result")
                        Text(HomeLoanPage.whole(Self.cash(plan.reserveCheck(monthly: extra, oneOff: once))))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("loan.try.cash")
                    }
                    Section {
                        Button("Add to my plan") {
                            store.addRoadmapEvents(plan.prepaymentEvents(monthly: extra, oneOff: once))
                            dismiss()
                        }
                        .accessibilityIdentifier("loan.try.add")
                    } footer: {
                        Text("Adds \(HubFormat.count(plan.prepaymentEvents(monthly: extra, oneOff: once).count, "prepayment")) to your money roadmap.")
                    }
                }
            }
            // A floating button above the keyboard covered the result (screenshot, 25 Dec 2026).
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Try an extra amount")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    static func change(_ tried: LoanPayoff, from plan: LoanPayoff) -> String {
        guard let before = plan.closeMonth, let after = tried.closeMonth,
              let months = DebtFreeGoal.months(from: after, to: before) else { return "" }
        let saved = plan.totalInterest - tried.totalInterest
        return "\(FinanceOverview.duration(months)) sooner than your plan, \(HubFormat.compactRupees(saved)) less interest."
    }

    static func cash(_ check: LoanPlan.ReserveCheck) -> String {
        switch check {
        case .noRoadmap: return "There is no money roadmap, so your cash cannot be checked."
        case .noOpeningBalance: return "Add an opening balance to the money roadmap to check your cash."
        case .noFloor: return "Set a reserve floor in the money roadmap to check your cash."
        case let .checked(lowest, date, floor, through, unknown, belowWithout):
            let verdict = lowest >= floor ? "above" : "below"
            var text = "Your cash would get down to \(HubFormat.compactRupees(lowest)) on \(HomeLoanPage.unbroken(date)), "
                + "\(verdict) your \(HubFormat.compactRupees(floor)) reserve floor."
            if belowWithout { text += " It goes below without this too." }
            text += " Checked to \(HomeLoanPage.unbroken(through))."
            if unknown > 0 { text += " \(HubFormat.count(unknown, "roadmap item")) with no amount could lower it." }
            return text
        }
    }
}

/// "Update": the bank's statement, read by the importer Loan & draws uses.
struct LoanStatementUpdateSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let loan = store.data.homeStatus?.loan {
                    VStack(alignment: .leading, spacing: 8) {
                        HomeLoanStatementUpload(loan: loan)
                        Text("Reads one Indian lender's Excel statement layout so far. A file that does not match is refused.")
                            .font(HubType.footnote)
                            .foregroundStyle(HubTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("loan.statement.supported")
                    }
                    .padding(HubTheme.Space.margin)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Upload loan statement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Every planned prepayment; each opens its roadmap item.
struct LoanPrepaymentsPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editing: RoadmapEvent?

    var body: some View {
        let plan = LoanPlan(loan: store.data.homeStatus?.loan, finance: store.financeWorkspace,
                            today: HealthEngine.dateString(Date()))
        ScrollView {
            FinanceRowCard {
                ForEach(plan.openPrepayments) { event in RoadmapEventRow(event: event) { editing = $0 } }
            }
            .padding(HubTheme.Space.margin)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Planned prepayments")
        .navigationBarTitleDisplayMode(.inline)
        .roadmapEventActions(editing: $editing)
    }
}

/// The plan's loan balance month by month.
struct LoanMonthsPage: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        let plan = LoanPlan(loan: store.data.homeStatus?.loan, finance: store.financeWorkspace,
                            today: HealthEngine.dateString(Date()))
        List(plan.onPlan?.rows ?? []) { row in
            VStack(alignment: .leading, spacing: 6) {
                Text(HubFormat.monthYear(row.month)).font(.headline)
                if row.drawn > 0 { MetricRow(label: "Released", value: HubFormat.fullRupees(row.drawn)) }
                MetricRow(label: "Interest", value: HubFormat.fullRupees(row.interest))
                if row.emi > 0 { MetricRow(label: "EMI", value: HubFormat.fullRupees(row.emi)) }
                if row.prepaid > 0 { MetricRow(label: "Prepaid", value: HubFormat.fullRupees(row.prepaid)) }
                MetricRow(label: "Still owed", value: HubFormat.fullRupees(row.balance))
            }
            .padding(.vertical, 4)
        }
        .hubReadableList()
        .navigationTitle("Month by month")
    }
}
