import Foundation
import Observation
import PDFKit
import HubCore

/// One statement import, from the picked PDF to the saved rows. The PDF, its password and its
/// unmasked text exist only in this object's memory and are dropped when it finishes or is reset.
@MainActor @Observable
final class CardImportModel {
    enum Phase: Equatable { case pick, needsPassword, confirm, sending, review, saved }

    private(set) var phase: Phase = .pick
    var error: String?
    var password = ""
    var rememberPassword = false
    var cardId: String?
    private(set) var detectedIds: [String] = []
    private(set) var outgoing: StatementOutgoing?
    private(set) var progress: HubJobProgress?
    private(set) var result: CardImportResult?
    private(set) var rows: [CardTransaction] = []
    private(set) var savedSummary: String?
    /// Transaction rows the unmasked text prints (Core's date-token estimate), nil when no transaction
    /// table was found. Only this count is kept; it is never sent.
    private(set) var estimatedRows: Int?
    /// A second extraction of the same masked text is running while the first result stays on screen.
    private(set) var rerunning = false
    /// A job the hub was still working on at its deadline, left running until the owner keeps
    /// waiting or stops it.
    private(set) var waitingJob: String?
    private var waitingBridge: (any HubBridging)?
    let model = "sonnet"

    private var document: PDFDocument?
    private var text: String?
    private var unlockedWith: String?
    /// The card whose remembered password opened the PDF. One bank's password scheme can open every
    /// card a customer holds with it, so this only stands in when no card number is detected.
    private var passwordCardId: String?
    private var extraction: StatementExtraction?
    private var task: Task<Void, Never>?

    // MARK: open and unlock

    /// - Parameter savedPassword: the remembered statement password of a card id, if any; tests pass
    ///   their own because an unsigned simulator build has no keychain.
    func load(_ data: Data, store: CardsStore,
              savedPassword: (String) -> String? = { try? HubKeychain.statementPasswords.read($0) }) {
        reset()
        do {
            let document = try StatementPDF.open(data)
            self.document = document
            if document.isLocked {
                // A password the owner chose to remember opens it without asking.
                for profile in store.workspace.profiles where profile.hasStoredPassword {
                    if let saved = savedPassword(profile.id), document.unlock(withPassword: saved) {
                        passwordCardId = profile.id
                        try readText(store: store)
                        return
                    }
                }
                phase = .needsPassword
                return
            }
            try readText(store: store)
        } catch {
            fail(error)
        }
    }

    func unlock(store: CardsStore) {
        guard let document else { return }
        error = nil
        guard document.unlock(withPassword: password) else {
            error = StatementPDFError.wrongPassword.localizedDescription
            return
        }
        unlockedWith = password
        password = ""
        do { try readText(store: store) } catch { fail(error) }
    }

    private func readText(store: CardsStore) throws {
        guard let document else { return }
        let text = try StatementPDF.text(of: document)
        self.text = text
        // Counted on the unmasked text so masking can never change the estimate.
        estimatedRows = estimatedTransactionRows(in: text)
        let candidates = StatementCardDetector.candidates(in: text, profiles: store.workspace.profiles)
        detectedIds = candidates.map(\.id)
        cardId = candidates.first?.id ?? passwordCardId ?? cardId
        outgoing = StatementOutgoing.prepare(text, terms: store.workspace.maskTerms)
        phase = .confirm
    }

    // MARK: send

    /// Send must be confirmed as "Send anyway": no mask term matched, so the owner's name and address
    /// lines would leave the phone as printed (the terms may be missing, or spelt differently here).
    var needsSendAnyway: Bool { outgoing.map { $0.maskedTerms == 0 } ?? false }

    /// Why Send needs confirming, for the screen; nil when it does not.
    func sendWarning(store: CardsStore) -> String? {
        guard needsSendAnyway else { return nil }
        return store.workspace.maskTerms.isEmpty
            ? "No mask terms are set up, so your name and address lines would be sent as printed."
            : "None of your mask terms matched this statement, so your name and address lines may be sent as printed."
    }

    func send(store: CardsStore, bridge: any HubBridging, keychain: HubKeychain = .statementPasswords, anyway: Bool = false) {
        guard let outgoing, let cardId, let profile = store.workspace.profile(id: cardId) else {
            error = "Choose the card this statement is for."
            return
        }
        guard !outgoing.isTooLong else {
            error = "The statement text is longer than the hub accepts (200,000 characters)."
            return
        }
        if let warning = sendWarning(store: store), !anyway {
            error = warning + " Check the masked text and your mask terms (Cards › Hub connection), or choose Send anyway."
            return
        }
        guard waitingJob == nil else {
            error = "The hub is still working on the last send. Keep waiting, or stop it first."
            return
        }
        error = nil
        if rememberPassword, let unlockedWith {
            do {
                try keychain.write(unlockedWith, account: cardId)
                try store.setStoredPassword(true, cardId: cardId)
            } catch {
                self.error = "The password could not be remembered: \(error.localizedDescription)"
            }
        }
        let input = jobInput(outgoing, profile: profile, store: store)
        run(bridge, store: store, again: false) { try await bridge.extractStatement(input, progress: $0) }
    }

    /// Sends the same masked text again and replaces the pending result, keeping the owner's edits
    /// to rows the new extraction also has. For a result that looks short: model runs differ, and a
    /// second run has returned the rows a first one dropped.
    func runAgain(store: CardsStore, bridge: any HubBridging) {
        guard phase == .review, !rerunning, waitingJob == nil, let outgoing, let cardId,
              let profile = store.workspace.profile(id: cardId) else { return }
        error = nil
        let input = jobInput(outgoing, profile: profile, store: store)
        run(bridge, store: store, again: true) { try await bridge.extractStatement(input, progress: $0) }
    }

    /// Waits again for the job that was still running at its deadline.
    func keepWaiting(store: CardsStore) {
        guard let jobId = waitingJob, let bridge = waitingBridge else { return }
        waitingJob = nil
        error = nil
        run(bridge, store: store, again: phase == .review) { try await bridge.resumeStatement(jobId: jobId, progress: $0) }
    }

    /// Stops and deletes the job that was still running at its deadline.
    func stopWaiting() {
        guard let jobId = waitingJob, let bridge = waitingBridge else { return }
        waitingJob = nil
        waitingBridge = nil
        error = nil
        Task { await bridge.discardJob(jobId) }
    }

    /// Runs a statement job, first or again. Strong captures are fine: the job ends by its deadline,
    /// and reset() (also run when the screen goes away) cancels it.
    private func run(_ bridge: any HubBridging, store: CardsStore, again: Bool,
                     _ job: @escaping @Sendable (@escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction) {
        progress = nil
        if again { rerunning = true } else { phase = .sending }
        task = Task {
            defer { if again { rerunning = false } }
            do {
                let extraction = try await job { update in Task { @MainActor in self.progress = update } }
                // A job cancelled by reset() may still answer; its result belongs to nothing on screen.
                guard !Task.isCancelled else { return }
                received(extraction, store: store)
            } catch is CancellationError {
                if !again && phase == .sending { phase = .confirm }
            } catch {
                var stillRunning = false
                if case HubBridgeError.stillRunning(let jobId, _) = error {
                    waitingJob = jobId
                    waitingBridge = bridge
                    stillRunning = true
                }
                if !again { phase = .confirm }
                self.error = again && !stillRunning
                    ? "The extraction could not be run again; the first result is still shown. \(error.localizedDescription)"
                    : error.localizedDescription
            }
        }
    }

    private func jobInput(_ outgoing: StatementOutgoing, profile: CardProfile, store: CardsStore) -> StatementJobInput {
        let rules = store.ruleSet(for: profile)
        return StatementJobInput(text: outgoing.maskedText,
                                 hint: .init(issuer: profile.issuer.isEmpty ? nil : profile.issuer,
                                             product: rules?.product ?? profile.nickname, last4: profile.last4),
                                 model: model)
    }

    func cancelSending() {
        task?.cancel()
        task = nil
    }

    private func received(_ extraction: StatementExtraction, store: CardsStore) {
        let edits = Dictionary(rows.filter(\.ownerEdited).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        do {
            let result = try CardImporter.importStatement(extraction, into: store.workspace, cardId: cardId,
                                                          importedAt: ISO8601DateFormatter().string(from: Date()), model: model,
                                                          estimatedRows: estimatedRows)
            self.extraction = extraction
            self.result = result
            rows = result.added.map { edits[$0.id] ?? $0 }
            // The unmasked text and the unlocked PDF are not needed once the hub has answered.
            document = nil
            text = nil
            phase = .review
        } catch {
            // A failed second run leaves the first result to review; a failed first run goes back.
            if phase != .review { phase = .confirm }
            self.error = error.localizedDescription
        }
    }

    // MARK: review and save

    /// The extraction's row count against the statement text's; nil when the text had no table to count.
    var rowCheck: CardRowCheck? { result?.rowCheck }

    /// What Save must be confirmed past, as "Save anyway": an extraction with fewer rows than the text
    /// prints, or a statement printing another card's last 4 than the card it is saved under. Empty
    /// when a plain Save is enough.
    var saveWarnings: [String] {
        var warnings: [String] = []
        if rowCheck?.looksShort == true { warnings.append("the extraction looks short") }
        if let printed = printedLast4Mismatch { warnings.append("the statement prints a card ending \(printed), not the card chosen") }
        return warnings
    }

    var needsSaveAnyway: Bool { !saveWarnings.isEmpty }

    /// The printed totals Core read as a credit balance to make the statement balance (statements
    /// print one unsigned with "Cr", and extractions have dropped the "Cr"); empty when none.
    var signCorrectedFields: [String] {
        guard let r = result?.statement.reconciliation, r.signsCorrected, let totals = extraction?.totals else { return [] }
        return [r.openingINR != totals.openingBalance ? "opening balance" : nil,
                r.printedINR != totals.totalDue ? "total due" : nil].compactMap { $0 }
    }

    /// The statement's printed last 4 when it differs from the card the owner chose.
    var printedLast4Mismatch: String? {
        guard let printed = extraction?.cardLast4, let cardId, let chosen = result?.workspace.profile(id: cardId)?.last4,
              printed != chosen else { return nil }
        return printed
    }

    func setCategory(_ category: CardCategory, for id: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i].category != category else { return }
        rows[i].category = category
        rows[i].ownerEdited = true
    }

    /// How the bill or order was paid; a utility bill paid in Airtel Thanks prints like the telecom
    /// one, so the owner may need to correct the route as well as the category.
    func setPaidVia(_ paidVia: CardPaidVia?, for id: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i].paidVia != paidVia else { return }
        rows[i].paidVia = paidVia
        rows[i].ownerEdited = true
    }

    /// Re-runs the import against the store as it is now (it may have changed since the job was sent),
    /// then applies the owner's edits by row id. A short extraction saves only with `anyway`, so rows
    /// cannot go missing from the rewards without the owner having seen the warning.
    func save(store: CardsStore, anyway: Bool = false) {
        guard let extraction, let cardId, !rerunning else { return }
        if needsSaveAnyway && !anyway {
            error = "Check before saving: " + saveWarnings.joined(separator: "; ") + ". Run the extraction again or import it for the right card, or choose Save anyway."
            return
        }
        do {
            let fresh = try CardImporter.importStatement(extraction, into: store.workspace, cardId: cardId,
                                                         importedAt: ISO8601DateFormatter().string(from: Date()), model: model,
                                                         estimatedRows: estimatedRows)
            let edits = Dictionary(rows.filter(\.ownerEdited).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var workspace = fresh.workspace
            for i in workspace.transactions.indices {
                if let edited = edits[workspace.transactions[i].id] { workspace.transactions[i] = edited }
            }
            try store.replace(with: workspace)
            savedSummary = "Saved \(HubFormat.count(fresh.added.count, "row")) from the statement" +
                (fresh.supersededManual.isEmpty ? "." : "; \(HubFormat.count(fresh.supersededManual.count, "provisional row")) replaced.")
            dropSensitive()
            phase = .saved
        } catch {
            self.error = error.localizedDescription
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        // Leaving the import, or starting another, abandons a job left running at its deadline.
        stopWaiting()
        dropSensitive()
        phase = .pick
        error = nil
        cardId = nil
        detectedIds = []
        outgoing = nil
        progress = nil
        result = nil
        rows = []
        extraction = nil
        savedSummary = nil
        rememberPassword = false
        passwordCardId = nil
        estimatedRows = nil
        rerunning = false
    }

    private func dropSensitive() {
        document = nil
        text = nil
        unlockedWith = nil
        password = ""
        outgoing = nil
    }

    private func fail(_ error: Error) {
        dropSensitive()
        phase = .pick
        self.error = error.localizedDescription
    }
}
