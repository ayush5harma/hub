import SwiftUI
import HubCore

extension HomeText {
    /// "8.4%", in the format the loan pages already used for the sanction's rate.
    static func percent(_ rate: Double) -> String { "\(rate.formatted())%" }

    /// "Since 5 Dec 2026" while a recorded change is in force on `today`; nil at the sanction's rate.
    static func rateSince(_ loan: HomeLoanStatus, today: String) -> String? {
        loan.rateChange(on: today).map { "Since \(HubFormat.date($0.effectiveFrom))" }
    }
}

/// The floating rate on Loan & draws: when it was last checked (a warning row once a check is due,
/// HomeLoanStatus.rateCheckIsDue), the one-tap lookup through a connected hub, the row that opens the
/// rate sheet, and the history from the sanction's rate through each change. The rate in force itself
/// shows in the Sanction section.
struct HomeLoanRateSections: View {
    @Environment(PlanStore.self) private var store
    let loan: HomeLoanStatus
    let today: String
    @State private var checking = false
    private let lookup = LoanRateLookupModel.shared

    var body: some View {
        HubPageSection("Loan rate") {
            HubRowGroup {
                HomeInfoRow(label: "Rate in force", value: "\(HomeText.percent(loan.rate(on: today))) a year",
                            detail: HomeText.rateSince(loan, today: today) ?? "Sanctioned")
                    .accessibilityIdentifier("home.loan.rate.inForce")
                HomeLoanRateCheckRow(loan: loan, today: today, refresh: refresh)
                if lookup.canLookUp(loan) {
                    HubListRow("Check the rate", subtitle: "Read the central bank and lender pages", symbol: "arrow.clockwise",
                               area: .home, hint: "Looks the rate up through your Hub", identifier: "home.loan.rate.lookup",
                               tap: .action { start() })
                    lookupResult
                    manualRow("Enter it yourself")
                } else {
                    manualRow("Check the rate")
                    captionRow
                }
            }
        }
        .sheet(isPresented: $checking) { HomeLoanRateSheet(loan: loan, today: today) }
        if !loan.sortedRateChanges.isEmpty {
            // The page's rows sit in a card stack, not a List, so they cannot swipe; Edit opens the
            // sheet, whose history rows can.
            HubPageSection("Rate history", action: "Edit", hint: "Opens the loan rate, where a change recorded by mistake can be deleted",
                           identifier: "home.loan.rateHistory.edit", tap: .action { checking = true }) {
                HubRowGroup {
                    HomeInfoRow(label: HubFormat.date(loan.sanctionedOn), value: HomeText.percent(loan.annualRate), detail: "Sanction")
                        .accessibilityIdentifier("home.loan.rateHistory.sanction")
                    ForEach(loan.sortedRateChanges) { change in
                        HomeInfoRow(label: HubFormat.date(change.effectiveFrom), value: HomeText.percent(change.annualRate),
                                    detail: change.effectiveFrom > today ? ["Not in force yet", change.note].compactMap { $0 }.joined(separator: " · ")
                                        : change.note)
                            .accessibilityIdentifier("home.loan.rateHistory.\(change.id)")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.loan.rateHistory")
            }
        }
    }

    /// Opens the rate sheet: the whole of "Check the rate" without a lookup, the way round it with one.
    private func manualRow(_ title: String) -> some View {
        HubListRow(title, subtitle: "Record a change, or that it has not changed", symbol: "percent", area: .home,
                   hint: "Opens the loan rate to record a check or a change", identifier: "home.loan.rate.open",
                   tap: .action { checking = true })
    }

    @ViewBuilder private var captionRow: some View {
        if let caption {
            Text(caption)
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("home.loan.rate.lookup.unavailable")
        }
    }

    /// The due row's own "Refresh", only where the rate can be looked up.
    private var refresh: (() -> Void)? {
        guard lookup.canLookUp(loan) else { return nil }
        return { start() }
    }

    /// The progress row while the hub reads the pages, then what it found.
    @ViewBuilder private var lookupResult: some View {
        if lookup.running {
            HomeLoanRateProgress(lender: loan.lender)
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .padding(.vertical, 11)
                .accessibilityIdentifier("home.loan.rate.lookup.progress")
        } else if let outcome = LoanRateOutcome(lookup: lookup, loan: loan, today: today) {
            VStack(alignment: .leading, spacing: 8) {
                Text(outcome.line)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(outcome.isProblem ? "home.loan.rate.lookup.problem" : "home.loan.rate.lookup.line")
                if let detail = outcome.detail {
                    Text(detail)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.loan.rate.lookup.detail")
                }
                if outcome.offersUpdate {
                    Button("Update rate") { lookup.apply(store: store, today: today) }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(HubTheme.prominentFill)
                        .controlSize(.large)
                        .accessibilityHint("Records the new rate on the loan from its date")
                        .accessibilityIdentifier("home.loan.rate.lookup.apply")
                }
                ForEach(Array(lookup.links(for: loan, today: today).enumerated()), id: \.element) { index, url in
                    Link(destination: url) {
                        Label(LoanRateCheckResponse.host(url), systemImage: "arrow.up.right.square")
                            .font(HubType.sectionAction)
                            .foregroundStyle(HubTheme.actionText)
                            .frame(minHeight: HubTheme.Size.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("home.loan.rate.lookup.source.\(index)")
                }
            }
            .padding(HubTheme.Space.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.loan.rate.lookup.result")
        }
    }

    /// Why there is no lookup, once that is known; nothing while the hub is still being asked.
    private var caption: String? {
        if loan.rateLink == nil { return "With the lender's rate pages in the plan, a connected Hub can look the rate up." }
        return lookup.hubAvailable == false ? "A connected Hub can look the rate up for you." : nil
    }

    private func start() { lookup.start(store: store, today: today) }
}

extension LoanRateLookupModel {
    /// The loan says how its rate is set, and the hub answered that it runs rate checks.
    func canLookUp(_ loan: HomeLoanStatus) -> Bool { hubAvailable == true && LoanRateCheckRequest(loan: loan) != nil }
}

/// A lookup's answer in words, the same on Loan & draws and on Summary.
struct LoanRateOutcome: Equatable {
    var line: String
    var detail: String?
    /// Nothing could be concluded or recorded.
    var isProblem = false
    /// A new rate that "Update rate" would record.
    var offersUpdate = false

    @MainActor init?(lookup: LoanRateLookupModel, loan: HomeLoanStatus, today: String) {
        func percent(_ rate: Double) -> String { HomeText.percent(rate) }
        if let applied = lookup.appliedRate(for: loan, today: today) {
            let from = loan.sortedRateChanges.last.map { " from \(HubFormat.date($0.effectiveFrom))" } ?? ""
            line = "Rate updated to \(percent(applied))\(from)."
            return
        }
        if let failure = lookup.failure(for: loan, today: today) {
            line = "\(failure) Nothing was saved."
            isProblem = true
            return
        }
        guard let finding = lookup.finding(for: loan, today: today), let link = loan.rateLink else { return nil }
        /// "EBLR 9% from 14 Nov 2026 (bank.example)."
        func published(_ quote: LoanRateCheckResponse.Quote) -> String {
            let level = quote.percent.map { " \(percent($0))" } ?? ""
            let from = quote.effectiveFrom.flatMap { HubISODate.date($0) == nil ? nil : " from \(HubFormat.date($0))" } ?? ""
            let host = quote.sourceUrl.flatMap(URL.init(string:)).map { " (\(LoanRateCheckResponse.host($0)))" } ?? ""
            return "\(link.benchmark)\(level)\(from)\(host)."
        }
        switch finding {
        case .unchanged(let rate, let repo, let benchmark):
            if loan.rate(on: today) == rate {
                line = "No change: your rate stays \(percent(rate)) a year."
            } else {
                // Announced ahead and already recorded: it matches, but is not yet the rate in force.
                let from = loan.sortedRateChanges.last.map { " from \(HubFormat.date($0.effectiveFrom))" } ?? ""
                line = "No change: the \(percent(rate)) recorded\(from) still matches."
            }
            let spread = "\(link.spreadOverRepo < 0 ? "minus" : "plus") \(abs(link.spreadOverRepo).formatted()) points"
            detail = ["Repo \(percent(repo)) \(spread).", benchmark.map(published)]
                .compactMap { $0 }.joined(separator: " ")
        case .changed(let rate, let from, let repo, let benchmark, _):
            line = "Repo is now \(percent(repo)). Your rate becomes \(percent(rate)) from \(HubFormat.date(from))."
            detail = "\(published(benchmark)) The EMI stays; the repayment table's end date moves."
            offersUpdate = true
        case .awaitingLender(let wouldBe, let repo):
            line = "Repo is now \(percent(repo)), but \(loan.lender) has not published its revised rate yet. Check again in a few days."
            detail = "Your rate would become \(percent(wouldBe)). Nothing was saved."
            isProblem = true
        case .unverified(let reason):
            line = "\(reason) Nothing was saved."
            isProblem = true
        }
    }
}

/// The hub is reading the two pages: up to a couple of minutes.
struct HomeLoanRateProgress: View {
    let lender: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Reading the central bank and \(lender) pages")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}


/// "Rate checked 6 Dec 2026", or "Rate check due" with a warning symbol beside the words once more
/// than a month has passed, so the state never rests on colour alone. `refresh`, when the rate can be
/// looked up, puts that one tap under the warning.
struct HomeLoanRateCheckRow: View {
    let loan: HomeLoanStatus
    let today: String
    var refresh: (() -> Void)? = nil

    var body: some View {
        let due = loan.rateCheckIsDue(asOf: today)
        let checked = loan.rateCheckedOn.map { "Last checked \(HubFormat.date($0))" } ?? "Not checked yet"
        if due {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(HubTheme.cautionText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rate check due").font(.body.weight(.semibold))
                        Text("\(checked). \(refresh == nil ? "Ask the lender" : "Refresh to see") whether the rate has moved.")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, HubTheme.Space.cardPadding)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Caution. Rate check due. \(checked).")
                // On the text only: on the whole stack it overrode the button's own identifier.
                .accessibilityIdentifier("home.loan.rateChecked")
                if let refresh {
                    Button("Refresh", action: refresh)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(HubTheme.actionText)
                        .controlSize(.large)
                        .padding([.horizontal, .bottom], HubTheme.Space.cardPadding)
                        .accessibilityHint("Looks the rate up through your Hub")
                        .accessibilityIdentifier("home.loan.rate.due.refresh")
                }
            }
        } else {
            HomeInfoRow(label: "Rate checked", value: HomeText.date(loan.rateCheckedOn))
                .accessibilityIdentifier("home.loan.rateChecked")
        }
    }
}

/// Records the monthly check of a floating rate: "No change" stamps today, or a new rate from the day
/// it applies. Saves through PlanStore, which refuses a day before the sanction or a rate outside 0
/// to 100 percent; the form says why Save is off rather than leaving a dead button. A change recorded
/// by mistake is swiped off its history row, after a confirmation.
struct HomeLoanRateSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let loan: HomeLoanStatus
    /// The page model's day (HomeAreaModel.today), so the sheet, the check row and the history read
    /// one day as today, and a test can hand the page a fixed one.
    private let today: String
    @State private var effectiveFrom: String
    @State private var rate: Double?
    @State private var note = ""
    @State private var deleting: HomeLoanRateChange?

    init(loan: HomeLoanStatus, today: String) {
        self.loan = loan
        self.today = today
        _effectiveFrom = State(initialValue: today)
    }

    var body: some View {
        // The loan as saved now rather than the copy the page handed over, so a deletion shows here
        // at once; the copy covers a plan that loses its loan while the sheet is open.
        let loan = store.data.homeStatus?.loan ?? self.loan
        let current = loan.rate(on: today)
        let since = loan.rateChange(on: today)?.effectiveFrom ?? loan.sanctionedOn
        NavigationStack {
            Form {
                Section {
                    LabeledContent("In force", value: "\(HomeText.percent(current)) a year")
                        .accessibilityIdentifier("home.loan.rate.current")
                    LabeledContent("Since", value: HubFormat.date(since))
                    LabeledContent("Last checked", value: HomeText.date(loan.rateCheckedOn))
                    Button {
                        store.markLoanRateChecked(on: today)
                        dismiss()
                    } label: {
                        Label("No change", systemImage: "checkmark.circle.fill")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityHint("Records today as the day you checked the rate with the lender")
                    .accessibilityIdentifier("home.loan.rate.noChange")
                } header: {
                    Text("Rate in force")
                } footer: {
                    Text("Check the rate with the lender once a month. No change records today, \(HubFormat.date(today)), as checked.")
                }
                Section {
                    HubDateField("From", iso: $effectiveFrom, identifier: "home.loan.rate.date", clearable: false)
                    OptionalAmountField(title: "New rate", value: $rate, unit: "%", identifier: "home.loan.rate.value")
                    HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "home.loan.rate.note")
                    if let problem {
                        HubCaution(text: problem)
                            .accessibilityIdentifier("home.loan.rate.problem")
                    } else {
                        // A lender often announces a change ahead of its day, so a future date is
                        // allowed; the line only makes sure it is the date the owner meant.
                        if effectiveFrom > today {
                            HubCaution(text: "This date is in the future: the new rate applies from then.", symbol: "calendar")
                                .accessibilityIdentifier("home.loan.rate.future")
                        }
                        if let replaced = loan.sortedRateChanges.first(where: { $0.effectiveFrom == effectiveFrom }) {
                            Text("Replaces the \(HomeText.percent(replaced.annualRate)) recorded from this day.")
                                .font(HubType.supporting)
                                .foregroundStyle(HubTheme.secondaryText)
                        }
                    }
                } header: {
                    Text("Record a change")
                } footer: {
                    Text("The EMI stays as sanctioned: the repayment table runs longer after a rise and ends sooner after a cut.")
                }
                if !loan.sortedRateChanges.isEmpty {
                    Section {
                        ForEach(loan.sortedRateChanges) { change in
                            LabeledContent {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(HomeText.percent(change.annualRate))
                                    if let note = change.note {
                                        Text(note).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                                    }
                                }
                            } label: {
                                Text(HubFormat.date(change.effectiveFrom))
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("home.loan.rate.history.\(change.id)")
                            // Not role .destructive: that role takes the row out before the
                            // confirmation is answered, so Cancel would leave it looking deleted.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button { deleting = change } label: { Label("Delete", systemImage: "trash") }
                                    .tint(.red)
                                    .accessibilityIdentifier("home.loan.rateHistory.delete")
                            }
                        }
                    } header: {
                        Text("Rate history")
                    } footer: {
                        Text("Swipe left on a change recorded by mistake to delete it. The sanction's \(HomeText.percent(loan.annualRate)) stays.")
                    }
                }
            }
            .confirmationDialog("Delete this rate change?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { change in
                Button("Delete", role: .destructive) {
                    store.removeLoanRate(id: change.id)
                    deleting = nil
                }
                .accessibilityIdentifier("home.loan.rateHistory.confirmDelete")
            } message: { change in
                Text(Self.deleteMessage(change, in: loan))
            }
            .navigationTitle("Loan rate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("home.loan.rate.save")
                }
            }
        }
        .tint(HubTheme.Area.home.tint)
    }

    private func save() {
        guard let rate, problem == nil else { return }
        store.recordLoanRate(effectiveFrom: effectiveFrom, annualRate: rate, note: note, checkedOn: today)
        dismiss()
    }

    /// Why a change cannot be saved yet; nil once it can.
    private var problem: String? { Self.problem(effectiveFrom: effectiveFrom, rate: rate, sanctionedOn: loan.sanctionedOn) }

    /// What deleting `change` does: the rate before it (the previous change's, else the sanction's)
    /// takes its place from its day.
    static func deleteMessage(_ change: HomeLoanRateChange, in loan: HomeLoanStatus) -> String {
        let before = loan.sortedRateChanges.last { $0.effectiveFrom < change.effectiveFrom }?.annualRate ?? loan.annualRate
        return "The \(HomeText.percent(change.annualRate)) from \(HubFormat.date(change.effectiveFrom)) comes off the loan, "
            + "and the \(HomeText.percent(before)) before it applies in its place. Delete only a change recorded by mistake."
    }

    /// The same bounds the store and plan validation apply, in words.
    static func problem(effectiveFrom: String, rate: Double?, sanctionedOn: String) -> String? {
        guard HubISODate.date(effectiveFrom) != nil else { return "Pick the day the new rate applies from." }
        if effectiveFrom < sanctionedOn {
            return "The new rate cannot start before the sanction on \(HubFormat.date(sanctionedOn))."
        }
        guard let rate else { return "Enter the new rate to save a change." }
        guard rate.isFinite, (0...100).contains(rate) else { return "Enter a rate from 0 to 100 percent." }
        return nil
    }
}
