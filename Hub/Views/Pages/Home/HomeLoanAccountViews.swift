import SwiftUI
import HubCore

/// The loan account as the bank's statement shows it: the outstanding balance on the statement's
/// date, how much of it is released money and how much unpaid interest, and one row per month's
/// interest with whether it is paid. The balance changes only with the next statement; the rows
/// are the owner's record.
struct HomeLoanAccountSection: View {
    let account: HomeLoanAccount
    let model: HomeAreaModel
    @State private var editing: HomeInterestEdit?

    var body: some View {
        HubPageSection("Loan account") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Outstanding", area: .home, symbol: "banknote.fill",
                              status: "As of \(HubFormat.shortDate(account.asOf))", showsChevron: false)
                HubMetricValueView(value: HubMetricValue(caption: "On the statement of \(HubFormat.date(account.asOf))",
                                                         value: HubFormat.paise(account.outstanding)))
                let split = HomeLoanAccountSplit(account: account, draws: model.status?.loan?.draws ?? [])
                if split.hasParts {
                    Text(Self.words(split))
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.loan.account.split")
                }
                if !split.addsUp {
                    HubCaution(text: "Your draws and interest up to \(HubFormat.date(account.asOf)) come to \(HubFormat.paise(split.total)), "
                               + "not the balance above. Check them against the statement.")
                }
                if let source = account.source, !source.isEmpty {
                    Label(source, systemImage: "doc.text")
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .hubCardSurface()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.loan.account")
            if let loan = model.status?.loan { HomeLoanStatementUpload(loan: loan) }
            HubRowGroup {
                let prepaid = HomeLoanPaymentAllocation(payments: account.payments ?? [], interest: account.interest)
                if prepaid.prepaidTotal > 0 {
                    HomeInfoRow(label: "Prepaid", value: HubFormat.paise(prepaid.prepaidTotal),
                                detail: "Paid beyond the interest, off what you owe")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.loan.account.prepaid")
                }
                ForEach(account.interest.reversed()) { entry in
                    HubListRow("\(HubFormat.monthYear(String(entry.appliedOn.prefix(7)))) interest",
                               subtitle: Self.paidState(entry, covered: prepaid.covered[entry.id] ?? 0),
                               symbol: entry.isPaid ? "checkmark.circle.fill" : "circle", area: entry.isPaid ? .home : nil,
                               trailing: HubFormat.paise(entry.amount), hint: "Opens the month's interest to mark it paid or edit it",
                               identifier: "home.loan.interestEntry.\(entry.id)", tap: .action { editing = HomeInterestEdit(entry: entry, isNew: false) })
                }
                HubListRow("Add a month's interest", symbol: "plus.circle.fill", area: .home,
                           hint: "Records the interest the bank applied for a month", identifier: "home.loan.interestEntry.add",
                           tap: .action { editing = HomeInterestEdit(entry: Self.newEntry(after: account.interest.last), isNew: true) })
            }
        }
        .sheet(item: $editing) { edit in
            NavigationStack { HomeInterestEntryEditor(entry: edit.entry, isNew: edit.isNew) }
        }
    }

    /// "₹40,00,000 released + ₹28,536.99 interest added and not yet paid on that date": the parts of the
    /// balance, with anything prepaid taken off. The interest stays last, where "of it paid since" reads.
    static func words(_ split: HomeLoanAccountSplit) -> String {
        var text = "\(HubFormat.paise(split.released)) released"
        if split.prepaid > 0 { text += " − \(HubFormat.paise(split.prepaid)) prepaid" }
        if split.charges > 0 { text += " + \(HubFormat.paise(split.charges)) charges not yet paid" }
        if split.unpaidAtStatement > 0 {
            text += " + \(HubFormat.paise(split.unpaidAtStatement)) interest added and not yet paid on that date"
        }
        if split.paidSince > 0 { text += "; \(HubFormat.paise(split.paidSince)) of it paid since" }
        return text
    }

    /// A part payment on a statement leaves its month unticked, so the row says how much of it is paid.
    static func paidState(_ entry: HomeLoanInterestEntry, covered: Double) -> String {
        if let paid = entry.paidOn { return "Paid on \(HubFormat.date(paid))" }
        if covered <= 0 { return "Not paid yet" }
        return covered >= entry.amount ? "Covered by a payment on the statement" : "Not paid yet · \(HubFormat.paise(covered)) of it paid"
    }

    /// The next month's end after the last entry, or this month's end: the bank applies it then.
    static func newEntry(after last: HomeLoanInterestEntry?, today: Date = Date()) -> HomeLoanInterestEntry {
        let calendar = HealthEngine.calendar
        let base = last.flatMap { HealthEngine.date($0.appliedOn) }.flatMap { calendar.date(byAdding: .month, value: 1, to: $0) } ?? today
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: base)) ?? base
        let end = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: start) ?? base
        return HomeLoanInterestEntry(id: "interest-" + UUID().uuidString.prefix(8).lowercased(), appliedOn: HealthEngine.dateString(end),
                                     amount: 0)
    }
}

struct HomeInterestEdit: Identifiable {
    let entry: HomeLoanInterestEntry
    let isNew: Bool
    var id: String { entry.id }
}

/// One month's interest, in the pattern of the draw editor: what the bank applied and when, and the
/// day it was paid. "Mark as paid" starts on today; nothing is saved until Save.
struct HomeInterestEntryEditor: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: HomeLoanInterestEntry
    let isNew: Bool
    @State private var amount: Double?
    @State private var applied: Date
    @State private var paid: Bool
    @State private var paidOn: Date
    @State private var note: String
    @State private var confirmingDelete = false

    /// `markingPaid` opens with today as the day paid; nothing is saved until Save.
    init(entry: HomeLoanInterestEntry, isNew: Bool, markingPaid: Bool = false) {
        self.entry = entry
        self.isNew = isNew
        _amount = State(initialValue: isNew ? nil : entry.amount)
        let appliedDay = HealthEngine.date(entry.appliedOn) ?? Date()
        _applied = State(initialValue: appliedDay)
        _paid = State(initialValue: entry.isPaid || markingPaid)
        _paidOn = State(initialValue: entry.paidOn.flatMap(HealthEngine.date) ?? max(Date(), appliedDay))
        _note = State(initialValue: entry.note ?? "")
    }

    private var canSave: Bool {
        guard let amount, amount.isFinite, amount >= 0 else { return false }
        return !paid || HealthEngine.dateString(paidOn) >= HealthEngine.dateString(applied)
    }

    var body: some View {
        Form {
            Section {
                // Parsed as typed: a value-bound TextField commits only on Return or on leaving the field, and the
                // decimal pad has no Return, so Save could have stored the amount from before the edit.
                OptionalAmountField(title: "Amount", value: $amount, identifier: "home.interestEditor.amount")
                // The same zone as the saved YYYY-MM-DD, so the picked day is the day stored.
                DatePicker("Applied on", selection: $applied, displayedComponents: .date)
                    .environment(\.timeZone, HealthEngine.calendar.timeZone)
                    .environment(\.calendar, HealthEngine.calendar)
                    .accessibilityIdentifier("home.interestEditor.applied")
            } footer: {
                Text("The interest and day as the bank's statement shows them, usually the last day of the month.")
            }
            Section {
                Toggle("Paid", isOn: $paid)
                    .accessibilityIdentifier("home.interestEditor.paid")
                if paid {
                    DatePicker("Paid on", selection: $paidOn, in: applied..., displayedComponents: .date)
                        .environment(\.timeZone, HealthEngine.calendar.timeZone)
                        .environment(\.calendar, HealthEngine.calendar)
                        .accessibilityIdentifier("home.interestEditor.paidOn")
                } else {
                    Button("Mark as paid today") {
                        paidOn = max(Date(), applied)
                        paid = true
                    }
                    .accessibilityIdentifier("home.interestEditor.markPaid")
                }
                TextField("Note", text: $note, axis: .vertical)
            } footer: {
                Text("Paying each month's interest keeps it from being added to what you owe.")
            }
            if !isNew {
                Section {
                    Button("Delete this month", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("home.interestEditor.delete")
                        .confirmationDialog("Delete this month's interest?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                store.removeInterestEntry(entry.id)
                                dismiss()
                            }
                            .accessibilityIdentifier("home.interestEditor.confirmDelete")
                        } message: {
                            Text("It is your record of what the bank applied and whether you paid it.")
                        }
                }
            }
        }
        .navigationTitle(isNew ? "Add interest" : "\(HubFormat.monthYear(String(entry.appliedOn.prefix(7)))) interest")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard let amount else { return }
                    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.saveInterestEntry(HomeLoanInterestEntry(
                        id: entry.id, appliedOn: HealthEngine.dateString(applied), amount: (amount * 100).rounded() / 100,
                        paidOn: paid ? HealthEngine.dateString(paidOn) : nil, note: trimmed.isEmpty ? nil : trimmed))
                    dismiss()
                }
                .disabled(!canSave)
                .accessibilityIdentifier("home.interestEditor.save")
            }
        }
    }
}

/// The statement's balance taken apart as on the statement's own date: draws released by then, charges
/// and interest still unpaid then, less what had been prepaid. Later draws or months, and payments made
/// after the statement, never enter it, so the parts add up to the balance the card shows.
struct HomeLoanAccountSplit: Equatable {
    let released: Double
    let unpaidAtStatement: Double
    let paidSince: Double
    let prepaid: Double
    let charges: Double
    /// What the parts come to.
    let total: Double
    let addsUp: Bool

    var hasParts: Bool { unpaidAtStatement > 0 || prepaid > 0 || charges > 0 }

    init(account: HomeLoanAccount, draws: [HomeDraw]) {
        func paise(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let asOf = account.asOf
        released = paise(draws.filter { $0.status == .drawn && ($0.drawnOn ?? $0.plannedDate) <= asOf }.reduce(0) { $0 + $1.amount })
        let applied = account.interest.filter { $0.appliedOn <= asOf }
        let allocation = HomeLoanPaymentAllocation(payments: (account.payments ?? []).filter { $0.paidOn <= asOf }, interest: applied)
        func owed(_ entry: HomeLoanInterestEntry) -> Double { max(entry.amount - (allocation.covered[entry.id] ?? 0), 0) }
        let unpaidThen = applied.filter { ($0.paidOn ?? "9999-12-31") > asOf }
        unpaidAtStatement = paise(unpaidThen.reduce(0) { $0 + owed($1) })
        paidSince = paise(unpaidThen.filter(\.isPaid).reduce(0) { $0 + owed($1) })
        prepaid = allocation.prepaidTotal
        charges = account.charges ?? 0
        total = paise(released + charges + unpaidAtStatement - prepaid)
        addsUp = abs(total - account.outstanding) < 0.005
    }
}
