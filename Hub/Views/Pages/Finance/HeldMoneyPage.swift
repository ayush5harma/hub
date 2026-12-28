import SwiftUI
import UniformTypeIdentifiers
import HubCore

/// One person's money held in the owner's savings account: what to pay them on a
/// chosen day and how it is made up, the months behind it, payments, and what makes any of it an estimate.
/// HeldMoneyEngine does the working; this page only chooses the day and shows it.
struct HeldMoneyPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: String
    /// The page's one day for "today", so a test can hand it a fixed one.
    private let today: String
    @State private var payOn: String
    @State private var editing = false
    @State private var recording = false
    @State private var picking = false
    @State private var preview: HeldMoneyImportPreview?
    @State private var importError: String?
    @State private var reading = false

    init(id: String, today: String = HealthEngine.dateString(Date())) {
        self.id = id
        self.today = today
        _payOn = State(initialValue: today)
    }

    var body: some View {
        let entry = store.financeWorkspace.heldMoney?.first { $0.id == id }
        Group {
            if let entry {
                content(entry, HeldMoneyEngine.settlement(entry, payOn: payOn))
            } else {
                HubCategoryPage("Held money", area: .finance) {
                    HubAboutSection("Not on this \(HubDevice.phone)", paragraphs: ["This entry has been deleted."])
                }
            }
        }
        .accessibilityIdentifier("held.page")
        // Deleting from the edit sheet leaves nothing to show here.
        .onChange(of: entry == nil) { _, gone in if gone { dismiss() } }
    }

    private func content(_ entry: HeldMoney, _ result: HeldMoneySettlement) -> some View {
        HubCategoryPage("Held money", area: .finance) {
            toPay(entry, result)
            statement(entry)
            split(entry, result)
            warnings(result)
            months(result)
            payments(entry)
        } secondary: {
            changes(entry, result)
            tools(entry)
            HubAboutSection("How this is worked out", paragraphs: HeldMoneyText.howItWorks)
                .accessibilityIdentifier("held.how")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: HeldMoneyText.shareText(result), subject: Text("What to pay \(entry.person)"),
                          preview: SharePreview("What to pay \(entry.person)")) {
                    Label("Share the working", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("held.share")
            }
        }
        .sheet(isPresented: $editing) { HeldMoneyEditSheet(entry: entry, today: today) }
        .sheet(isPresented: $recording) { HeldMoneyPaymentSheet(entry: entry, today: today) }
        .sheet(item: $preview) { preview in HeldMoneyImportSheet(entry: entry, preview: preview) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { picked in
            switch picked {
            case .success(let url): read(url, for: entry)
            case .failure(let error): importError = error.localizedDescription
            }
        }
    }

    // MARK: Sections

    /// The exact rupees, not a rounded figure: this is the amount to transfer.
    private func toPay(_ entry: HeldMoney, _ result: HeldMoneySettlement) -> some View {
        HubHeroCard("To pay \(entry.person)",
                    value: HubMetricValue(value: HubFormat.fullRupees(result.amountToPay)),
                    freshness: "On \(HubFormat.date(payOn))", verdict: Self.account(entry), identifier: "held.toPay", rows: {
            VStack(spacing: 0) {
                HubDateField("Pay on", iso: $payOn, identifier: "held.payOn", clearable: false)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                // A day at a time without the calendar: the per-day change is the question these answer.
                // A minimum height on the row grew the layout, not the buttons' hit areas (review, Dec 2026).
                // Stacked when the two do not fit side by side: at the largest text size the row widened the whole page.
                ViewThatFits(in: .horizontal) {
                    HStack { earlier; Spacer(minLength: 12); later }
                    VStack(alignment: .leading, spacing: 0) { earlier; later }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .padding(.horizontal, HubTheme.Space.cardPadding)
            }
        })
        .padding(.top, HubTheme.Space.inner)
    }

    private var earlier: some View {
        Button { shift(-1) } label: { Label("A day earlier", systemImage: "chevron.left") }
            .hubMinimumTarget { shift(-1) }
            .accessibilityIdentifier("held.payOn.earlier")
    }

    private var later: some View {
        Button { shift(1) } label: {
            HStack(spacing: 4) { Text("A day later"); Image(systemName: "chevron.right").accessibilityHidden(true) }
        }
        .hubMinimumTarget { shift(1) }
        .accessibilityIdentifier("held.payOn.later")
    }

    private func split(_ entry: HeldMoney, _ result: HeldMoneySettlement) -> some View {
        let days = result.months.reduce(0) { $0 + $1.daysHeld }
        return HubPageSection("How it is made up") {
            FinanceRowCard {
                FinanceInfoRow(title: "Amount held", subtitle: "Since \(HubFormat.date(entry.heldFrom))",
                               trailing: HubFormat.fullRupees(entry.principal))
                    .accessibilityIdentifier("held.split.principal")
                FinanceInfoRow(title: "Their interest", subtitle: "Before tax, \(HubFormat.count(days, "day"))",
                               trailing: HubFormat.fullRupees(result.interestGross))
                    .accessibilityIdentifier("held.split.interest")
                FinanceInfoRow(title: "Tax taken off", subtitle: "At \(HeldMoneyText.percent(entry.taxRatePercent)), the holder's rate",
                               trailing: "−" + HubFormat.fullRupees(result.tax), trailingSpoken: "less " + HubFormat.fullRupees(result.tax))
                    .accessibilityIdentifier("held.split.tax")
                if result.alreadyPaid > 0 {
                    FinanceInfoRow(title: "Already paid",
                                   subtitle: "\(HubFormat.fullRupees(result.interestPaid)) of interest, then \(HubFormat.fullRupees(result.alreadyPaid - result.interestPaid)) of the amount held",
                                   trailing: "−" + HubFormat.fullRupees(result.alreadyPaid), trailingSpoken: "less " + HubFormat.fullRupees(result.alreadyPaid))
                        .accessibilityIdentifier("held.split.paid")
                }
                if let day = entry.returnBy {
                    FinanceInfoRow(title: "Return by", subtitle: "Listed among your to-dos", trailing: HubFormat.date(day))
                        .accessibilityIdentifier("held.split.returnBy")
                }
                FinanceInfoRow(title: "To pay", subtitle: "Rounded to the rupee once", trailing: HubFormat.fullRupees(result.amountToPay))
                    .accessibilityIdentifier("held.split.toPay")
            }
        }
    }

    @ViewBuilder private func warnings(_ result: HeldMoneySettlement) -> some View {
        if !result.warnings.isEmpty {
            HubPageSection("Check") {
                FinanceRowCard {
                    ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
                        HubCaution(text: HeldMoneyText.warning(warning))
                            .padding(.horizontal, HubTheme.Space.cardPadding)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("held.warnings")
            }
        }
    }

    @ViewBuilder private func months(_ result: HeldMoneySettlement) -> some View {
        if !result.months.isEmpty {
            HubPageSection("Month by month") {
                FinanceRowCard {
                    ForEach(result.months) { month in
                        FinanceInfoRow(title: HeldMoneyText.month(month.month), subtitle: Self.detail(month),
                                       trailing: HubFormat.fullRupees(month.herNet))
                            .accessibilityIdentifier("held.month.\(month.month)")
                    }
                }
            }
        }
    }

    private func payments(_ entry: HeldMoney) -> some View {
        HubPageSection("Payments", action: "Record", hint: "Records a payment to them", identifier: "held.payment.open",
                       tap: .action { recording = true }) {
            FinanceRowCard {
                if entry.payments.isEmpty {
                    FinanceInfoRow(title: "No payments yet", subtitle: "A payment settles their interest first, then the amount held")
                }
                ForEach(entry.payments) { payment in
                    FinanceInfoRow(title: HubFormat.date(payment.date), subtitle: payment.note, trailing: HubFormat.exactRupees(payment.amount))
                        .accessibilityIdentifier("held.payment.\(payment.id)")
                }
            }
        }
    }

    private func changes(_ entry: HeldMoney, _ result: HeldMoneySettlement) -> some View {
        HubPageSection("If it changes") {
            FinanceRowCard {
                FinanceInfoRow(title: "Each further day adds", subtitle: "Their interest after tax, at the latest balance",
                               trailing: "about " + HubFormat.exactRupees((result.perDayNet * 100).rounded() / 100))
                    .accessibilityIdentifier("held.perDay")
                ForEach(HeldMoneyText.otherPresets(than: entry.taxRatePercent), id: \.self) { preset in
                    FinanceInfoRow(title: "At \(HeldMoneyText.percent(preset)) tax", subtitle: Self.presetName(preset),
                                   trailing: HubFormat.fullRupees(result.taxAt(preset).amountToPay))
                        .accessibilityIdentifier("held.otherTax")
                }
            }
        }
    }

    /// The upload sits straight under the amount: the figure is only as current as the statement, and the
    /// owner asked to reach it without scrolling to Tools (25 Dec 2026).
    private func statement(_ entry: HeldMoney) -> some View {
        HubPageSection("Bank statement") {
            HubRowGroup {
                HubListRow("Upload statement", subtitle: reading ? "Reading the statement" : Self.statementLine(entry), symbol: "tablecells",
                           area: .finance, hint: "Opens Files to pick the bank's statement as an Excel workbook", identifier: "held.import",
                           tap: .action { if !reading { importError = nil; picking = true } })
            }
            Text("Reads the IDFC FIRST savings statement (Excel) only.")
                .font(HubType.footnote)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("held.import.supported")
            if reading {
                FinanceRowCard {
                    ProgressView("Reading the statement")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .padding(.vertical, 12)
                }
                .accessibilityIdentifier("held.import.reading")
            }
            if let importError {
                FinanceRowCard {
                    HubCaution(text: importError)
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .padding(.vertical, 12)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("held.import.error")
            }
        }
    }

    private func tools(_ entry: HeldMoney) -> some View {
        HubPageSection(HubSectionTitle.tools) {
            HubRowGroup {
                HubListRow("Edit", subtitle: "Person, amount, dates, account, tax rate and interest rates", symbol: "pencil", area: .finance,
                           hint: "Opens the entry to edit or delete it", identifier: "held.edit", tap: .action { editing = true })
            }
        }
    }

    // MARK: Actions

    private func shift(_ days: Int) {
        payOn = HubAssistantDigest.addingDays(days, to: payOn)
    }

    /// Reads and checks the picked workbook on the phone; only the kept window reaches the confirmation, and
    /// nothing is saved until the owner confirms there. The reading is off the main actor, as a workbook up to
    /// the caps (10 MB packed, 50 MB unpacked) inflated and parsed on it would freeze the page (review, Dec
    /// 2026); the result is applied back on the main actor.
    private func read(_ url: URL, for entry: HeldMoney) {
        importError = nil
        reading = true
        let heldFrom = entry.heldFrom, importedOn = today
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.load(url, heldFrom: heldFrom, importedOn: importedOn)
            }.value
            reading = false
            switch loaded {
            case .success(let found): preview = HeldMoneyImportPreview(statement: found.statement, kept: found.kept)
            case .failure(let error): importError = error.localizedDescription
            }
        }
    }

    /// The picked file read, parsed and cut to the entry's window, on whatever thread calls it.
    nonisolated static func load(_ url: URL, heldFrom: String, importedOn: String)
        -> Result<(statement: SavingsStatement, kept: HeldMoneyStatement), any Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return Result {
            // Refused before reading, so a wrong pick of a large file never loads into memory.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= XLSXReader.Limits.standard.fileBytes else { throw XLSXError.fileTooLarge }
            let statement = try SavingsStatementParser.parse(Data(contentsOf: url))
            return (statement, try statement.kept(heldFrom: heldFrom, importedOn: importedOn))
        }
    }

    // MARK: Words

    static func account(_ entry: HeldMoney) -> String {
        entry.accountLabel + (entry.accountLast4.map { " ending \($0)" } ?? "")
    }

    static func presetName(_ preset: Double) -> String {
        preset == 34.32 ? "With the 10% surcharge" : preset == 31.2 ? "30% with 4% cess" : "Another preset"
    }

    static func statementLine(_ entry: HeldMoney) -> String {
        guard let statement = entry.statement else { return "No statement yet: the working assumes the account held only their money" }
        return "Read up to \(HubFormat.date(statement.periodTo)). Upload a newer one to bring the amount up to date."
    }

    static func detail(_ month: HeldMoneyMonth) -> String {
        var parts = [HubFormat.count(month.daysHeld, "day"), HeldMoneyText.source(month.source)]
        if month.source == .credited { parts.append("the bank paid \(HubFormat.fullRupees(month.accountInterest))") }
        if month.shortfallDays > 0 { parts.append("\(HubFormat.count(month.shortfallDays, "day")) below their money") }
        return parts.joined(separator: " · ")
    }
}

/// What an import found, shown before anything is saved.
struct HeldMoneyImportPreview: Identifiable {
    let id = UUID()
    let statement: SavingsStatement
    let kept: HeldMoneyStatement
}

/// Several people's held money: one row each, opening its page.
struct HeldMoneyListPage: View {
    @Environment(PlanStore.self) private var store
    let today: String

    var body: some View {
        HubCategoryPage("Held for others", area: .finance) {
            HubPageSection(HubSectionTitle.now) {
                HubRowGroup {
                    if (store.financeWorkspace.heldMoney ?? []).isEmpty { HomeEmptyRow(text: "Nothing held for anyone else.") }
                    ForEach(store.financeWorkspace.heldMoney ?? []) { entry in
                        HubListRow(entry.person, subtitle: HeldMoneyPage.account(entry), symbol: "person.crop.circle", area: .finance,
                                   trailing: HubFormat.fullRupees(HeldMoneyEngine.settlement(entry, payOn: today).amountToPay),
                                   hint: "Opens what to pay and how it is made up", identifier: "held.list.\(entry.id)",
                                   tap: .push { HeldMoneyPage(id: entry.id, today: today) })
                    }
                }
            }
        }
    }
}
