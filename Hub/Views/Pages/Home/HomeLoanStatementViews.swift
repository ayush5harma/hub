import SwiftUI
import UniformTypeIdentifiers
import HubCore

/// "Upload statement (.xlsx)" under the loan account: picks the bank's loan statement, reads it on the
/// phone and shows what it would change. Nothing is saved until the owner confirms in that preview.
struct HomeLoanStatementUpload: View {
    let loan: HomeLoanStatus
    @State private var picking = false
    @State private var reading = false
    @State private var failure: String?
    @State private var preview: HomeLoanStatementPreview?

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            HubRowGroup {
                HubListRow("Upload statement (.xlsx)",
                           subtitle: reading ? "Reading the statement"
                               : "Download it from internet banking; Hub reads it on this \(HubDevice.phone) and keeps only the figures.",
                           symbol: "tablecells", area: .home, hint: "Reads the loan account statement and shows what it changes",
                           identifier: "home.loan.statement.import", tap: .action(start))
            }
            if let failure {
                HubCaution(text: failure)
                    .hubCardSurface()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("home.loan.statement.error")
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { picked in
            switch picked {
            case .success(let url): read { Self.load(url) }
            case .failure(let error): failure = error.localizedDescription
            }
        }
        .sheet(item: $preview) { found in
            NavigationStack { HomeLoanStatementSheet(preview: found) }
        }
    }

    private func start() {
        guard !reading else { return }
        failure = nil
        #if DEBUG
        // A UI test cannot drive the file picker, so it hands the workbook over in the launch environment.
        if let encoded = ProcessInfo.processInfo.environment["HubTestLoanStatementBase64"], let bytes = Data(base64Encoded: encoded) {
            read { Result { try LoanStatementParser.parse(bytes) } }
            return
        }
        #endif
        picking = true
    }

    /// The reading is off the main actor, as a workbook up to the reader's caps would freeze the page on it;
    /// the comparison with the plan is made back on it.
    private func read(_ load: @escaping @Sendable () -> Result<LoanStatement, any Error>) {
        reading = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated, operation: load).value
            reading = false
            do {
                let statement = try loaded.get()
                preview = HomeLoanStatementPreview(statement: statement,
                                                   review: try LoanStatementReview.make(loan: loan, statement: statement))
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    /// The picked file read and parsed, on whatever thread calls it.
    nonisolated static func load(_ url: URL) -> Result<LoanStatement, any Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return Result {
            // Refused before reading, so a wrong pick of a large file never loads into memory.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= XLSXReader.Limits.standard.fileBytes else { throw XLSXError.fileTooLarge }
            return try LoanStatementParser.parse(Data(contentsOf: url))
        }
    }
}

struct HomeLoanStatementPreview: Identifiable {
    let id = UUID()
    let statement: LoanStatement
    let review: LoanStatementReview
}

/// What an uploaded statement would change, in words, before any of it is saved.
struct HomeLoanStatementSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let preview: HomeLoanStatementPreview
    @State private var failure: String?

    var body: some View {
        let statement = preview.statement
        let review = preview.review
        Form {
            Section {
                LabeledContent("Balance", value: HubFormat.paise(max(statement.outstanding, 0)))
                LabeledContent("As of", value: HubFormat.date(min(statement.statementDate, statement.periodTo)))
                LabeledContent("Period", value: "\(HubFormat.date(statement.periodFrom)) to \(HubFormat.date(statement.periodTo))")
                LabeledContent("Account", value: statement.accountLast4.map { "Ending \($0)" } ?? "No account number found")
            } header: {
                Text("Found")
            } footer: {
                Text("Every balance followed from the one before. Only the figures, their dates and the account's last four digits are kept.")
            }
            if !review.olderThanHub {
                Section("Changes") {
                    if review.changes.isEmpty {
                        Text(review.hasSomethingToSave ? "No figure changes; the statement is newer than what Hub has."
                             : "Nothing new: Hub already has everything on this statement.")
                            .accessibilityIdentifier("home.loan.statement.nothing")
                    }
                    ForEach(Array(review.changes.enumerated()), id: \.offset) { index, change in
                        Text(change.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("home.loan.statement.change.\(index)")
                    }
                    LabeledContent("Already in Hub", value: "\(review.alreadyRecorded)")
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.loan.statement.recorded")
                }
            }
            if !review.notices.isEmpty {
                Section("Check") {
                    ForEach(Array(review.notices.enumerated()), id: \.offset) { index, notice in
                        HubCaution(text: notice)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("home.loan.statement.notice.\(index)")
                    }
                }
            }
            if let failure {
                Section { HubCaution(text: failure) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.loan.statement.preview")
        .navigationTitle("Loan statement")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(review.hasSomethingToSave ? "Cancel" : "Close") { dismiss() }
                    .hubMinimumTarget { dismiss() }
            }
            if review.hasSomethingToSave {
                ToolbarItem(placement: .confirmationAction) {
                    Button(review.isNewerDateOnly ? "Save the new date" : "Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .accessibilityIdentifier("home.loan.statement.save")
                }
            }
        }
        .tint(HubTheme.Area.home.tint)
    }

    private func save() {
        do {
            try store.importLoanStatement(preview.statement)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
