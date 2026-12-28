import SwiftUI
import UniformTypeIdentifiers
import HubCore

/// "Add or replace papers": pick the files, see what each would change, and
/// only then Apply. Files are read on the phone and held in memory while this is open. The page behind
/// watches the saved record, so what is applied shows there and the advance tax reminder is offered.
struct TaxImportDestination: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let today: String
    @State private var model: TaxImportModel
    @State private var picking = false
    @State private var failure: String?
    /// The plan as it was when Apply was tapped, so the closing sheet does not redraw as "nothing new".
    @State private var applied: FinanceWorkspace?

    init(year: String, today: String) {
        self.today = today
        _model = State(initialValue: TaxImportModel(year: year))
    }

    var body: some View {
        let busy = model.isBusy
        let workspace = applied ?? store.financeWorkspace
        // The preview waits for every file: the order of the batch decides what each one says.
        let review = TaxImportReview(files: busy ? [] : model.files.documents, importedOn: today,
                                     workspace: workspace, choices: model.choices)
        let applies = !review.cards.isEmpty
        // An error counts as a change, so that Apply can be tapped and say what it is.
        let changes = applies && (try? review.applied(to: workspace)) != workspace
        NavigationStack {
            Form {
                pick
                reading
                refused
                if applies {
                    if review.isNothingNew { nothingNew(changes) }
                    ForEach(review.cards) { TaxImportCardSection(card: $0, model: model) }
                    if let offer = review.bankCash { TaxImportBankCashSection(offer: offer, model: model) }
                    summary(review, workspace)
                }
                if let failure {
                    Section {
                        HubCaution(text: failure).accessibilityIdentifier("tax.import.failure")
                    }
                }
            }
            .navigationTitle("Add or replace papers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changes ? "Cancel" : "Close") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("tax.import.close")
                }
                if applies {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") { apply(review) }
                            .hubMinimumTarget { if changes { apply(review) } }
                            .disabled(!changes)
                            .accessibilityIdentifier("tax.import.apply")
                    }
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, UTType(filenameExtension: "xlsx") ?? .spreadsheet],
                      allowsMultipleSelection: true) { picked in
            switch picked {
            case .success(let urls): model.pick(urls)
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .onDisappear { model.cancel() }
    }

    // MARK: Picking

    private var pick: some View {
        Section {
            if model.files.all.isEmpty, !model.isBusy {
                Text("No files picked yet. Pick payslips, your employer's tax statement, the tax department's annual statement (AIS), bank statements and broker reports. You can pick several at once.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tax.import.empty")
            }
            Button(model.files.all.isEmpty ? "Choose files" : "Add more files", systemImage: "doc.badge.plus", action: start)
                .accessibilityIdentifier("tax.import.pick")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Files are read on this \(HubDevice.phone). Hub keeps the figures, not the files. PDF and Excel (.xlsx) files can be read.")
                Text(Self.supported)
                    .accessibilityIdentifier("tax.import.supported")
            }
        }
    }

    static let supported = "India only. Read so far: savings statements from SBI, IDFC FIRST and IndusInd, the capital gains statement from Groww, the tax report from INDmoney, the AIS, one payslip layout and one employer tax statement layout. A file that does not match is refused and nothing is saved from it."

    private func start() {
        failure = nil
        #if DEBUG
        // A UI test cannot drive the file picker, so it hands files over in the launch environment.
        if let files = TaxImportPicked.fromTestEnvironment() {
            model.add(files)
            return
        }
        #endif
        picking = true
    }

    // MARK: Reading

    @ViewBuilder private var reading: some View {
        let pending = model.files.all.filter { $0.state == .waiting || $0.state == .reading || $0.state == .locked }
        if !pending.isEmpty || (model.isBusy && model.files.all.isEmpty) {
            Section(pending.contains { $0.state != .locked } || pending.isEmpty ? "Reading" : "Needs a password") {
                if pending.isEmpty { ProgressView("Opening your files") }
                ForEach(pending) { file in
                    if file.state == .locked {
                        TaxImportPasswordRow(file: file) { model.unlock(file.id, password: $0) }
                    } else {
                        HStack(spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name)
                                Text(file.state == .reading ? "Reading" : "Waiting")
                                    .font(HubType.footnote)
                                    .foregroundStyle(HubTheme.secondaryText)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("tax.import.reading.\(file.id)")
                    }
                }
            }
        }
    }

    // MARK: Files not used

    @ViewBuilder private var refused: some View {
        let files = model.files.all
        ForEach(files) { file in
            if case .refused(let why) = file.state {
                Section("Not used") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.name).font(.headline)
                        HubCaution(text: why)
                        Text(TaxText.importUnused)
                            .font(HubType.footnote)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("tax.import.refused.\(file.id)")
                }
            }
        }
        if !files.isEmpty, files.allSatisfy({ if case .refused = $0.state { true } else { false } }), !model.isBusy {
            Section {
                Text("None of these files could be used. Nothing was changed.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tax.import.none")
            }
        }
    }

    // MARK: What it comes to

    private func nothingNew(_ changes: Bool) -> some View {
        Section {
            Text(changes ? "No figures change. Apply still saves what these files add."
                 : "Nothing new: Hub already has everything in these files.")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tax.import.nothing")
        }
    }

    @ViewBuilder private func summary(_ review: TaxImportReview, _ workspace: FinanceWorkspace) -> some View {
        if let standing = review.standing(workspace, today: today) {
            Section {
                standingRow("\(standing.before.title) now", standing.before.amount, "tax.import.before")
                standingRow("\(standing.after.title) after Apply", standing.after.amount, "tax.import.after")
            } header: {
                Text("What it comes to")
            } footer: {
                Text("Nothing is saved until you tap Apply.")
            }
        }
    }

    private func standingRow(_ title: String, _ amount: Double, _ identifier: String) -> some View {
        FinanceInfoRow(title: title, trailing: TaxYearPage.rupees(amount), trailingSpoken: TaxText.spoken(amount))
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier(identifier)
    }

    private func apply(_ review: TaxImportReview) {
        do {
            let before = store.financeWorkspace
            try store.applyTaxImport(review)
            applied = before
            dismiss()
        } catch is FinanceError {
            failure = "These figures could not be saved, so nothing was changed."
        } catch {
            failure = "Nothing was saved. \(error.localizedDescription)"
        }
    }
}

/// A protected file's password. What is typed is handed on once and cleared.
private struct TaxImportPasswordRow: View {
    let file: TaxImportFile
    let open: (String) -> Void
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(file.name).font(.headline)
            Text("This file is protected. Type its password.")
                .fixedSize(horizontal: false, vertical: true)
            if file.wrongTries > 0 {
                HubCaution(text: TaxText.importTries(file.triesLeft))
                    .accessibilityIdentifier("tax.import.wrong.\(file.id)")
            }
            Text(file.kind.passwordHint)
                .font(HubType.footnote)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tax.import.hint.\(file.id)")
        }
        // No password content type: iOS would offer to save a statement's password to the Passwords app.
        SecureField("Password", text: $password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit(submit)
            .accessibilityLabel("Password for \(file.name)")
            .accessibilityIdentifier("tax.import.password.\(file.id)")
        Button("Open file", systemImage: "lock.open", action: submit)
            .disabled(password.isEmpty)
            .accessibilityIdentifier("tax.import.unlock.\(file.id)")
    }

    private func submit() {
        let typed = password
        password = ""
        open(typed)
    }
}

#if DEBUG
extension TaxImportPicked {
    /// Fictional files a UI test hands over: a JSON list of names and base64 bytes in `HubTestTaxImportFiles`.
    static func fromTestEnvironment() -> [TaxImportPicked]? {
        struct Entry: Decodable { let name: String; let base64: Data }
        guard let text = ProcessInfo.processInfo.environment["HubTestTaxImportFiles"],
              let entries = try? JSONDecoder().decode([Entry].self, from: Data(text.utf8)) else { return nil }
        return entries.map { TaxImportPicked(name: $0.name, data: .success($0.base64)) }
    }
}
#endif
