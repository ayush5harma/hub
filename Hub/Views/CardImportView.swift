import SwiftUI
import UniformTypeIdentifiers
import HubCore

/// Pick a statement PDF, unlock it, confirm the card, see what will be sent, send it to the hub,
/// review the rows and save. The PDF never leaves the phone; only masked text does.
struct CardImportView: View {
    @Environment(CardsStore.self) private var store
    @State private var model = CardImportModel()
    @State private var picking = false
    /// Set after the first time the masked text was read and sent from its own screen; until then Send shows it.
    @AppStorage("cards.statementTextShown") private var textShown = false
    @State private var showingText: StatementTextSheet.Purpose?
    private var hub: HubConnectionState { .shared }
    private let tint = HubTheme.Area.finance.tint

    var body: some View {
        @Bindable var model = model
        List {
            switch model.phase {
            case .pick where !hub.isConnected: needsHubSection
            case .pick: pickSection
            case .needsPassword: passwordSection
            case .confirm, .sending: confirmSections
            case .review: reviewSections
            case .saved: savedSection
            }
            if model.waitingJob != nil { waitingSection }
            if let error = model.error {
                Section("Could not complete") {
                    Text(error).foregroundStyle(.orange).accessibilityIdentifier("cards.import.error")
                }
            }
        }
        .hubReadableList()
        .navigationTitle("Import statement")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("cards.importView")
        .sheet(item: $showingText) { purpose in
            StatementTextSheet(text: model.outgoing?.maskedText ?? "", purpose: purpose) {
                textShown = true
                send(anyway: purpose == .sendAnyway)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure(let error): model.error = error.localizedDescription
            }
        }
        // Leaving the screen drops the PDF, its text and any typed password, and cancels a running job.
        .onDisappear { model.reset() }
    }

    // MARK: phases

    /// Only a hub can read a statement's rows, so without one the screen says so instead of offering a file.
    private var needsHubSection: some View {
        Section {
            Text("Reading a statement needs a connected hub: a small server of your own. Without one, add your cards by hand under Cards & rewards.")
                .font(.subheadline)
                .accessibilityIdentifier("cards.import.needsHub")
            NavigationLink("Connect a hub") { HubBridgeSettingsView() }
                .accessibilityIdentifier("cards.import.connect")
        }
    }

    private var pickSection: some View {
        Section {
            Text("Choose the statement PDF. Hub unlocks and reads it on this \(HubDevice.phone), masks \(MaskedStatement.coverage), and sends only that text to your hub. The PDF is never sent or copied.")
                .font(.subheadline)
            Button("Choose a PDF", systemImage: "doc") { picking = true }
                .accessibilityIdentifier("cards.import.pick")
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-HubCardsTestStatement") {
                Button("Use the synthetic test statement", systemImage: "testtube.2") {
                    model.load(StatementFixture.pdfData(), store: store)
                }
                .accessibilityIdentifier("cards.import.fixture")
            }
            #endif
        }
    }

    private var passwordSection: some View {
        @Bindable var model = model
        return Section {
            Text("This statement is locked. Type its password; it is used only on this \(HubDevice.phone).").font(.subheadline)
            // No password content type: iOS would offer to save a statement password to the Passwords
            // app, outside this app's own keychain where Remember keeps it.
            HubFieldRow(title: "Password") {
                // Leading-aligned: a tap anywhere right of the dots puts the cursor at the end, so a retyped
                // password replaces the wrong one instead of being typed in front of it.
                SecureField("Statement password", text: $model.password, prompt: Text(HubFieldText.notSet))
                    .accessibilityIdentifier("cards.import.password")
                    .onSubmit { model.unlock(store: store) }
            }
            Toggle("Remember for this card", isOn: $model.rememberPassword)
                .accessibilityIdentifier("cards.import.remember")
            Button("Unlock", systemImage: "lock.open") { model.unlock(store: store) }
                .disabled(model.password.isEmpty)
                .accessibilityIdentifier("cards.import.unlock")
        } footer: {
            Text("Remembered passwords stay in this app's keychain on this \(HubDevice.phone), under the card you confirm next.")
        }
    }

    @ViewBuilder private var confirmSections: some View {
        @Bindable var model = model
        let credit = store.workspace.profiles.filter { !$0.isDebit }
        Section {
            Picker("Card", selection: $model.cardId) {
                Text("Choose a card").tag(String?.none)
                ForEach(credit) { profile in
                    Text(profile.nickname + (profile.last4.map { " · \($0)" } ?? "")).tag(Optional(profile.id))
                }
            }
            .accessibilityIdentifier("cards.import.card")
            Text(detectionNote).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("cards.import.detected")
        } header: {
            Text("Which card")
        }
        if let outgoing = model.outgoing {
            Section {
                LabeledContent("Characters", value: outgoing.characterCount.formatted())
                LabeledContent("Masked items", value: "\(outgoing.maskedItems)")
                Text("\(outgoing.masked.summary). Anything else in the statement is sent as printed. Statement passwords, the PDF and your full card number are never sent.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Show the masked text", systemImage: "doc.plaintext") { showingText = .read }
                    .accessibilityIdentifier("cards.import.showText")
                if outgoing.isTooLong { Text("Longer than the hub accepts (200,000 characters).").foregroundStyle(.orange) }
            } header: {
                Text("What will be sent")
            }
        }
        Section {
            if model.phase == .sending {
                ProgressView(progressLabel)
                Button("Cancel", role: .cancel) { model.cancelSending() }.accessibilityIdentifier("cards.import.cancel")
            } else if let warning = model.sendWarning(store: store) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(.orange)
                    .accessibilityIdentifier("cards.import.unmasked")
                Text("Check the masked text above. Add the missing name or address lines under Cards › Hub connection, then choose this PDF again.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Send anyway", systemImage: "exclamationmark.triangle") { requestSend(anyway: true) }
                    .foregroundStyle(.orange)
                    .disabled(model.cardId == nil || model.outgoing?.isTooLong != false || model.waitingJob != nil)
                    .accessibilityIdentifier("cards.import.sendAnyway")
                Button("Choose another PDF") { model.reset() }
            } else {
                Button("Send to the hub", systemImage: "paperplane") { requestSend() }
                    .disabled(model.cardId == nil || model.outgoing?.isTooLong != false || model.waitingJob != nil)
                    .accessibilityIdentifier("cards.import.send")
                Button("Choose another PDF") { model.reset() }
            }
        } footer: {
            if !hub.isConnected {
                Text("Set up the hub connection first (Cards › Hub connection).")
            }
        }
    }

    @ViewBuilder private var reviewSections: some View {
        if let result = model.result {
            if let check = model.rowCheck, check.looksShort {
                shortExtractionSection(check)
            }
            Section {
                reconciliation(result.statement.reconciliation)
                rowCountLine
                if let printed = model.printedLast4Mismatch {
                    Text("The statement prints a card ending \(printed), not the card you chose. Saving puts its rows and rewards on the chosen card; Discard and import it again to pick another.")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("cards.import.cardMismatch")
                }
                LabeledContent("New rows", value: "\(result.added.count)")
                if result.replacedStatement { Text("Replaces the earlier import of this statement; your category edits are kept.").font(.footnote) }
                if result.skippedDuplicates > 0 { LabeledContent("Already imported", value: "\(result.skippedDuplicates)") }
                if !result.supersededManual.isEmpty {
                    LabeledContent("Provisional rows replaced", value: "\(result.supersededManual.count)")
                    ForEach(result.supersededManual) { Text("\($0.description) · \(HubFormat.exactRupees($0.amountINR))").font(.caption).foregroundStyle(.secondary) }
                }
                if result.skippedCoveredByMonthly > 0 { LabeledContent("Annual rows a monthly statement covers", value: "\(result.skippedCoveredByMonthly)") }
                if result.removedAnnualRows > 0 { LabeledContent("Annual rows replaced by this monthly", value: "\(result.removedAnnualRows)") }
            } header: {
                Text(statementTitle(result.statement))
            }
            Section("Rows · set a category or route if the hub guessed wrong") {
                ForEach(model.rows) { row in reviewRow(row) }
            }
            let provisional = result.workspace.transactions.filter { $0.cardId == result.statement.cardId && $0.isProvisional }
            if !provisional.isEmpty {
                Section("Still provisional on this card") {
                    ForEach(provisional) { TransactionRow(transaction: $0) }
                }
            }
            Section {
                if model.needsSaveAnyway {
                    Button("Save anyway", systemImage: "exclamationmark.triangle") { model.save(store: store, anyway: true) }
                        .foregroundStyle(.orange)
                        .disabled(model.rerunning)
                        .accessibilityIdentifier("cards.import.saveAnyway")
                } else {
                    Button("Save", systemImage: "checkmark.circle") { model.save(store: store) }
                        .disabled(model.rerunning)
                        .accessibilityIdentifier("cards.import.save")
                }
                Button("Discard", role: .destructive) { model.reset() }
            } footer: {
                Text(saveFooter)
            }
        }
    }

    /// Shown above everything else: a short extraction would quietly understate spend and rewards.
    private func shortExtractionSection(_ check: CardRowCheck) -> some View {
        Section {
            Label("The hub returned \(check.extracted) of about \(check.estimated) rows", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
                .accessibilityIdentifier("cards.import.short")
            Text("The statement prints about \(check.estimated) transaction dates, so some rows are probably missing. Running the extraction again sends the same masked text; a second run often returns them.")
                .font(.footnote).foregroundStyle(.secondary)
            if model.rerunning {
                HStack {
                    ProgressView(progressLabel)
                    Spacer()
                    Button("Cancel", role: .cancel) { model.cancelSending() }.buttonStyle(.borderless)
                }
            } else {
                Button("Run extraction again", systemImage: "arrow.clockwise") { runAgain() }
                    .disabled(model.waitingJob != nil)
                    .accessibilityIdentifier("cards.import.runAgain")
            }
        } header: {
            Text("Rows may be missing")
        }
    }

    /// The row check when there is one; "about" because the estimate counts printed dates.
    @ViewBuilder private var rowCountLine: some View {
        if let check = model.rowCheck {
            if !check.looksShort {
                LabeledContent("Rows extracted", value: "\(check.extracted) · about \(check.estimated) printed")
                    .accessibilityIdentifier("cards.import.rowCount")
            }
        } else {
            Text("Row count not checked: no transaction table was found in the statement text.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// A job past its deadline is not deleted behind the owner's back: the hub may be about to finish.
    private var waitingSection: some View {
        Section {
            Text("The hub has not finished yet. It may still be reading the statement, or be busy with other jobs.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Keep waiting", systemImage: "hourglass") { model.keepWaiting(store: store) }
                .accessibilityIdentifier("cards.import.keepWaiting")
            Button("Stop the job", role: .destructive) { model.stopWaiting() }
                .accessibilityIdentifier("cards.import.stopWaiting")
        } header: {
            Text("Still running on the hub")
        }
    }

    private var savedSection: some View {
        Section {
            Label(model.savedSummary ?? "Saved.", systemImage: "checkmark.circle").accessibilityIdentifier("cards.import.saved")
            Button("Import another statement") { model.reset() }
        }
    }

    // MARK: pieces

    private func reviewRow(_ row: CardTransaction) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.description).font(.subheadline).lineLimit(2)
                Spacer()
                Text((row.direction == .credit ? "+" : "") + HubFormat.exactRupees(row.amountINR)).font(.subheadline.monospacedDigit())
            }
            Text("\(HubFormat.shortDate(row.date)) · \(CardText.words(row.kind.rawValue))").font(.caption).foregroundStyle(.secondary)
            if row.ownerEdited { HubPill(text: "Edited", tone: .tint(tint)) }
            // Labelled rows: the audit found two bare tinted menus side by side with nothing saying which
            // was the category and which the route (cards-after-01).
            HubFieldRow(title: "Category", alignment: .center) {
                Picker("Category", selection: Binding(get: { row.category }, set: { model.setCategory($0, for: row.id) })) {
                    ForEach(CardCategory.allCases, id: \.self) { Text(CardText.category($0)).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("cards.import.category")
            }
            .font(.subheadline)
            // Payments, fees and the like have no route that changes a reward.
            if [.purchase, .refund, .reversal].contains(row.kind) || row.paidVia != nil {
                HubFieldRow(title: "Paid via", alignment: .center) {
                    RoutePicker(selection: Binding(get: { row.paidVia }, set: { model.setPaidVia($0, for: row.id) }))
                        .labelsHidden()
                        .accessibilityIdentifier("cards.import.paidVia")
                }
                .font(.subheadline)
            }
        }
        .accessibilityIdentifier("cards.import.row")
    }

    @ViewBuilder private func reconciliation(_ r: CardReconciliation) -> some View {
        switch r.status {
        case .ok where r.signsCorrected:
            Label("Reconciles with the printed total due (signs corrected)", systemImage: "checkmark.seal").foregroundStyle(.green)
                .accessibilityIdentifier("cards.import.signsCorrected")
            Text(signsNote).font(.footnote).foregroundStyle(.secondary)
        case .ok:
            Label("Reconciles with the printed total due", systemImage: "checkmark.seal").foregroundStyle(.green)
        case .mismatch:
            Label("Off by \(HubAmount.full(r.differenceINR.map(abs), unknown: "?")) against the printed total: a row may be missing or misread",
                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .notApplicable:
            Label("Not checked: the opening balance or total due is not printed", systemImage: "minus.circle").foregroundStyle(.secondary)
        }
    }

    private var signsNote: String {
        let fields = model.signCorrectedFields
        let named = fields.isEmpty ? "printed balances" : fields.joined(separator: " and ")
        return "It balances only with the \(named) read as a credit balance: the statement prints \(fields.count == 1 ? "it" : "them") with \"Cr\", which the extraction left out. Saved with that sign."
    }

    private func statementTitle(_ s: CardStatement) -> String {
        let card = store.workspace.profile(id: s.cardId)?.nickname ?? s.cardId
        if let start = s.periodStart, let end = s.periodEnd { return "\(card) · \(HubFormat.shortDate(start)) to \(HubFormat.date(end))" }
        return card
    }

    private var detectionNote: String {
        let names = model.detectedIds.compactMap { store.workspace.profile(id: $0)?.nickname }
        switch names.count {
        case 0: return "No card number matched one of your cards. Choose the card."
        case 1: return "Detected from the card number: \(names[0]). Change it if that is wrong."
        default: return "Several of your cards appear: \(names.joined(separator: ", ")). Check the card."
        }
    }

    private var progressLabel: String {
        guard let p = model.progress else { return "Sending…" }
        switch p.status {
        case "queued": return "Waiting for the hub…"
        case "running": return "The hub is reading the statement…"
        default: return "Finishing…"
        }
    }

    private var saveFooter: String {
        guard model.needsSaveAnyway else { return "Nothing is saved until you tap Save." }
        var lines: [String] = []
        if model.rowCheck?.looksShort == true {
            lines.append("Save anyway keeps only the rows above; rewards and milestones will miss the rest until this statement is imported again.")
        }
        if model.printedLast4Mismatch != nil { lines.append("Save anyway files this statement under the card you chose.") }
        return lines.joined(separator: " ")
    }

    private func requestSend(anyway: Bool = false) {
        if textShown { send(anyway: anyway) } else { showingText = anyway ? .sendAnyway : .send }
    }

    private func send(anyway: Bool = false) {
        do { model.send(store: store, bridge: try HubBridgeSettings.makeClient(), anyway: anyway) } catch { model.error = error.localizedDescription }
    }

    private func runAgain() {
        do { model.runAgain(store: store, bridge: try HubBridgeSettings.makeClient()) } catch { model.error = error.localizedDescription }
    }

    /// Reads the picked file into memory only; nothing is copied into the app's storage.
    private func open(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= StatementPDF.maximumBytes else { throw StatementPDFError.tooLarge }
            model.load(try Data(contentsOf: url), store: store)
        } catch {
            model.error = error.localizedDescription
        }
    }
}

/// The whole text that goes to the hub, one line per row so that a long statement stays quick to draw.
private struct StatementTextSheet: View {
    enum Purpose: String, Identifiable {
        case read, send, sendAnyway
        var id: String { rawValue }
    }

    let text: String
    let purpose: Purpose
    let send: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text("This is exactly what goes to your hub. Hub masks \(MaskedStatement.coverage); read it for anything else you would rather keep.")
                        .font(.subheadline)
                        .padding(.bottom, 8)
                    ForEach(Array(text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .accessibilityIdentifier("cards.import.text")
            .navigationTitle("Text to be sent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(purpose == .read ? "Done" : "Cancel") { dismiss() } }
                if purpose != .read {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { dismiss(); send() }
                            .accessibilityIdentifier("cards.import.confirmSend")
                    }
                }
            }
        }
    }
}
