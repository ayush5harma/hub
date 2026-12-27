import Foundation
import Synchronization
import XCTest
import HubCore
@testable import Hub

/// A hub that answers statement jobs from a script, one answer per call (the last one repeats), and
/// records the text each call sent.
final class ScriptedHub: HubBridging {
    private let answers: Mutex<[Result<StatementExtraction, HubBridgeError>]>
    let sent = Mutex<[String]>([])

    init(_ answers: [Result<StatementExtraction, HubBridgeError>]) { self.answers = Mutex(answers) }

    func health() async throws -> HubBridgeHealth {
        HubBridgeHealth(ok: true, types: nil, defaultModel: nil, running: nil, queued: nil)
    }

    func extractStatement(_ input: StatementJobInput,
                          progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        sent.withLock { $0.append(input.text) }
        return try answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }.get()
    }

    func extractTerms(_ input: TermsJobInput,
                      progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult { TermsResult() }

    let resumed = Mutex<[String]>([])
    let discarded = Mutex<[String]>([])

    func resumeStatement(jobId: String, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        resumed.withLock { $0.append(jobId) }
        return try answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }.get()
    }

    func discardJob(_ jobId: String) async { discarded.withLock { $0.append(jobId) } }
}

/// The on-phone half of an import: the synthetic PDF, card detection on unmasked text, masking, and
/// what actually goes over the wire. Every value is fake (StatementFixture, CardsExample.json).
@MainActor final class CardImportFlowTests: XCTestCase {
    private func store() throws -> CardsStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return CardsStore(directory: url, seed: (try CardsSeed.bundledExample(), false))
    }

    func testTheFixtureIsALockedPDFWhoseTextReadsBackAfterUnlocking() throws {
        let document = try StatementPDF.open(StatementFixture.pdfData())
        XCTAssertTrue(document.isLocked)
        XCTAssertFalse(document.unlock(withPassword: "wrong"))
        XCTAssertTrue(document.unlock(withPassword: StatementFixture.password))
        let text = try StatementPDF.text(of: document)
        XCTAssertTrue(text.contains("AMAZON PAY INDIA"))
        XCTAssertTrue(text.contains("5555 XXXX XXXX 0001"))
    }

    func testCardIsDetectedFromCardNumbersNotFromAmounts() throws {
        let profiles = try CardsSeed.bundledExample().profiles
        XCTAssertEqual(StatementCardDetector.candidates(in: StatementFixture.lines.joined(separator: "\n"), profiles: profiles).map(\.id), ["axis-airtel"])
        XCTAssertEqual(StatementCardDetector.printedLast4s(in: "Card 4111-XXXX-XXXX-0004 and XX0004"), ["0004"])
        XCTAssertEqual(StatementCardDetector.printedLast4s(in: "Card no 411111XXXXXX0002 Rs 1,234.00"), ["0002"])
        XCTAssertEqual(StatementCardDetector.printedLast4s(in: "4111 1111 1111 0003 5000"), ["0003"], "a following amount is cut off")
        XCTAssertEqual(StatementCardDetector.printedLast4s(in: "Total 0001 PIN 000001 due 12340001 on 2026-11-12"), [],
                       "bare digit runs are amounts, PIN codes or dates, never a card")
        XCTAssertEqual(StatementCardDetector.candidates(in: "XXXX XXXX XXXX 9999", profiles: profiles), [])
    }

    func testMaskingCountsWhatThisPassMasked() throws {
        let text = StatementFixture.lines.joined(separator: "\n")
        let outgoing = StatementOutgoing.prepare(text, terms: try CardsSeed.bundledExample().maskTerms)
        XCTAssertEqual(outgoing.maskedTerms, 2, "the example name and address line")
        XCTAssertEqual(outgoing.maskedCardNumbers, 1)
        XCTAssertFalse(outgoing.maskedText.contains("Example Cardholder"))
        XCTAssertFalse(outgoing.maskedText.contains("1 Sample Street"))
        XCTAssertFalse(outgoing.maskedText.contains("5555"))
        XCTAssertTrue(outgoing.maskedText.contains("XXXX XXXX XXXX 0001"))
        XCTAssertEqual(outgoing.characterCount, outgoing.maskedText.count)
        XCTAssertFalse(outgoing.isTooLong)
    }

    /// The whole phone-side flow through the real HTTP client: only masked text is in the request.
    func testOnlyMaskedTextGoesOverTheWireAndTheReviewSaves() async throws {
        let store = try store()
        let extraction = String(decoding: try JSONEncoder().encode(StatementFixture.extraction), as: UTF8.self)
        StubHub.shared.reset { method, _ in
            switch method {
            case "POST": (202, Data(#"{"jobId":"job-import"}"#.utf8))
            case "GET": (200, Data((#"{"status":"done","progress":{"done":1,"total":1},"result":"# + extraction + "}").utf8))
            default: (200, Data("{}".utf8))
            }
        }
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(), store: store)
        XCTAssertEqual(model.phase, .needsPassword)
        model.password = "wrong"
        model.unlock(store: store)
        XCTAssertEqual(model.phase, .needsPassword)
        XCTAssertNotNil(model.error)
        model.password = StatementFixture.password
        model.unlock(store: store)
        XCTAssertEqual(model.phase, .confirm)
        XCTAssertEqual(model.cardId, "axis-airtel", "detected from the unmasked card number")
        XCTAssertEqual(model.password, "", "the typed password is not kept in the field")
        XCTAssertEqual(model.outgoing?.maskedItems, 3)

        model.send(store: store, bridge: HubBridgeClientTests.client())
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")

        let post = try XCTUnwrap(StubHub.shared.requests.first { $0.method == "POST" })
        let wire = String(decoding: try XCTUnwrap(post.body), as: UTF8.self)
        for secret in ["Example Cardholder", "1 Sample Street", "5555", StatementFixture.password] {
            XCTAssertFalse(wire.contains(secret), "\(secret) must not leave the phone")
        }
        XCTAssertTrue(wire.contains("XXXX XXXX XXXX 0001"))
        XCTAssertTrue(wire.contains("AMAZON PAY INDIA"))
        XCTAssertTrue(StubHub.shared.requests.contains { $0.method == "DELETE" }, "the job is deleted after reading")

        let result = try XCTUnwrap(model.result)
        XCTAssertEqual(result.statement.reconciliation.status, .ok)
        XCTAssertEqual(model.rows.count, 6)
        let grocery = try XCTUnwrap(model.rows.first { $0.description == "EXAMPLE GROCERY STORE" })
        model.setCategory(.dining, for: grocery.id)
        XCTAssertTrue(model.rows.first { $0.id == grocery.id }?.ownerEdited == true)
        XCTAssertTrue(store.workspace.statements.isEmpty, "nothing is saved before Save")

        model.save(store: store)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.statements.count, 1)
        XCTAssertEqual(store.workspace.transactions.first { $0.id == grocery.id }?.category, .dining)
        XCTAssertTrue(store.workspace.transactions.contains { $0.id == "manual-example-0001" }, "other cards' provisional rows stay")
        XCTAssertEqual(store.workspace.profile(id: "axis-airtel")?.hasStoredPassword, false, "remember was off")
    }

    func testAMismatchedPrintedCardIsFlagged() async throws {
        let store = try store()
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(password: nil), store: store)
        XCTAssertEqual(model.phase, .confirm, "an unlocked PDF goes straight to confirm")
        model.cardId = "kiwi-neon"
        model.send(store: store, bridge: HubBridgeStub(delay: .milliseconds(1)))
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.printedLast4Mismatch, "0001")
        XCTAssertEqual(model.result?.statement.cardId, "kiwi-neon", "the owner's choice wins")
        XCTAssertTrue(model.needsSaveAnyway, "but only once the owner confirms it")
        model.reset()
        XCTAssertNil(model.outgoing)
        XCTAssertEqual(model.phase, .pick)
    }

    /// One bank's password scheme can open every card a customer holds with it, so a remembered
    /// password must not decide the card when the statement prints a card number.
    func testTheDetectedCardWinsOverTheCardWhosePasswordOpenedThePDF() async throws {
        let store = try store()
        try store.setStoredPassword(true, cardId: "kiwi-neon")
        let saved: (String) -> String? = { $0 == "kiwi-neon" ? StatementFixture.password : nil }
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(), store: store, savedPassword: saved)
        XCTAssertEqual(model.phase, .confirm, "the remembered password opened it")
        XCTAssertEqual(model.cardId, "axis-airtel", "the printed card number decides, not the password")

        // With no card number of the owner's printed, the password's card stands in, and Save needs confirming.
        try store.update { ws in
            var copy = ws
            copy.profiles = copy.profiles.map { var p = $0; if p.id == "axis-airtel" { p.last4 = "9999" }; return p }
            return copy
        }
        model.load(StatementFixture.pdfData(), store: store, savedPassword: saved)
        XCTAssertEqual(model.cardId, "kiwi-neon")
        model.send(store: store, bridge: ScriptedHub([.success(StatementFixture.extraction)]))
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")
        XCTAssertEqual(model.printedLast4Mismatch, "0001")
        XCTAssertTrue(model.saveWarnings.contains { $0.contains("0001") }, "\(model.saveWarnings)")
        model.save(store: store)
        XCTAssertEqual(model.phase, .review, "a plain Save does not file it under a card the statement does not name")
        XCTAssertTrue(store.workspace.statements.isEmpty)
        model.save(store: store, anyway: true)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.statements.first?.cardId, "kiwi-neon")
    }

    /// No mask term matched: the owner's name and address would leave as printed, so Send needs confirming.
    func testSendingWithNoMaskTermMatchedNeedsSendAnyway() async throws {
        let store = try store()
        try store.setMaskTerms(["Nobody Of This Name"])
        let hub = ScriptedHub([.success(StatementFixture.extraction)])
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(password: nil), store: store)
        XCTAssertEqual(model.phase, .confirm)
        XCTAssertEqual(model.outgoing?.maskedTerms, 0)
        XCTAssertTrue(model.needsSendAnyway)
        XCTAssertTrue(model.sendWarning(store: store)?.contains("None of your mask terms matched") == true)

        model.send(store: store, bridge: hub)
        XCTAssertEqual(model.phase, .confirm, "a plain Send does not go")
        XCTAssertNotNil(model.error)
        XCTAssertTrue(hub.sent.withLock { $0.isEmpty }, "nothing left the phone")

        model.send(store: store, bridge: hub, anyway: true)
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")
        XCTAssertEqual(hub.sent.withLock { $0.count }, 1)

        try store.setMaskTerms([])
        model.load(StatementFixture.pdfData(password: nil), store: store)
        XCTAssertTrue(model.sendWarning(store: store)?.contains("No mask terms are set up") == true)
        try store.setMaskTerms(try CardsSeed.bundledExample().maskTerms)
        model.load(StatementFixture.pdfData(password: nil), store: store)
        XCTAssertFalse(model.needsSendAnyway, "the example terms match the statement")
    }

    func testAJobStillRunningAtItsDeadlineWaitsForTheOwner() async throws {
        let store = try store()
        let hub = ScriptedHub([.failure(.stillRunning(jobId: "job-slow", minutes: 6)), .success(StatementFixture.extraction)])
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(password: nil), store: store)
        model.send(store: store, bridge: hub)
        for _ in 0..<300 where model.waitingJob == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.waitingJob, "job-slow")
        XCTAssertEqual(model.phase, .confirm)
        XCTAssertTrue(model.error?.contains("still working") == true, model.error ?? "")
        XCTAssertTrue(hub.discarded.withLock { $0.isEmpty }, "the job is not stopped without the owner")
        model.send(store: store, bridge: hub)
        XCTAssertEqual(hub.sent.withLock { $0.count }, 1, "no second job while the first may still finish")

        model.keepWaiting(store: store)
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")
        XCTAssertEqual(hub.resumed.withLock { $0 }, ["job-slow"])
        XCTAssertNil(model.waitingJob)

        let stopped = ScriptedHub([.failure(.stillRunning(jobId: "job-stop", minutes: 6))])
        model.load(StatementFixture.pdfData(password: nil), store: store)
        model.send(store: store, bridge: stopped)
        for _ in 0..<300 where model.waitingJob == nil { try await Task.sleep(for: .milliseconds(10)) }
        model.stopWaiting()
        for _ in 0..<300 where stopped.discarded.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(stopped.discarded.withLock { $0 }, ["job-stop"], "Stop deletes it on the hub")
        XCTAssertNil(model.waitingJob)
    }

    private func reviewing(_ hub: ScriptedHub, store: CardsStore) async throws -> CardImportModel {
        let model = CardImportModel()
        model.load(StatementFixture.pdfData(password: nil), store: store)
        XCTAssertEqual(model.phase, .confirm)
        model.send(store: store, bridge: hub)
        for _ in 0..<300 where model.phase != .review { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.phase, .review, model.error ?? "")
        return model
    }

    private func finishRerun(_ model: CardImportModel) async throws {
        for _ in 0..<300 where model.rerunning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.rerunning)
    }

    func testTheRowEstimateIsTakenFromTheUnmaskedTextAndAFullExtractionPasses() async throws {
        XCTAssertEqual(estimatedTransactionRows(in: StatementFixture.lines.joined(separator: "\n")), StatementFixture.printedRows)
        let store = try store()
        let hub = ScriptedHub([.success(StatementFixture.extraction)])
        let model = try await reviewing(hub, store: store)
        XCTAssertEqual(model.estimatedRows, StatementFixture.printedRows, "read from the PDF's own text")
        XCTAssertEqual(model.rowCheck, CardRowCheck(extracted: 6, estimated: 6))
        XCTAssertFalse(model.needsSaveAnyway)
        let wire = try XCTUnwrap(hub.sent.withLock { $0.first })
        XCTAssertFalse(wire.contains("Example Cardholder"), "the estimate needs the unmasked text, but only masked text is sent")
        model.save(store: store)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
    }

    func testAShortExtractionIsNotSavedWithoutSaveAnyway() async throws {
        let store = try store()
        let model = try await reviewing(ScriptedHub([.success(StatementFixture.shortExtraction)]), store: store)
        let check = try XCTUnwrap(model.rowCheck)
        XCTAssertEqual(check.extracted, 4)
        XCTAssertEqual(check.estimated, 6)
        XCTAssertTrue(check.looksShort)
        XCTAssertTrue(model.needsSaveAnyway)

        model.save(store: store)
        XCTAssertEqual(model.phase, .review, "a plain Save does not get past a short extraction")
        XCTAssertNotNil(model.error)
        XCTAssertTrue(store.workspace.statements.isEmpty)

        model.save(store: store, anyway: true)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.statements.count, 1)
        XCTAssertEqual(store.workspace.transactions.filter { $0.statementId == store.workspace.statements[0].id }.count, 4)
    }

    func testRunAgainResendsTheSameMaskedTextAndReplacesThePendingResultKeepingEdits() async throws {
        let store = try store()
        let hub = ScriptedHub([.success(StatementFixture.shortExtraction), .success(StatementFixture.extraction)])
        let model = try await reviewing(hub, store: store)
        XCTAssertTrue(model.needsSaveAnyway)
        let grocery = try XCTUnwrap(model.rows.first { $0.description == "EXAMPLE GROCERY STORE" })
        model.setCategory(.dining, for: grocery.id)

        model.runAgain(store: store, bridge: hub)
        XCTAssertTrue(model.rerunning)
        model.save(store: store, anyway: true)
        XCTAssertNotEqual(model.phase, .saved, "nothing saves while the second run is out")
        try await finishRerun(model)

        let sent = hub.sent.withLock { $0 }
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0], sent[1], "the same masked text goes again")
        XCTAssertEqual(model.rowCheck, CardRowCheck(extracted: 6, estimated: 6))
        XCTAssertFalse(model.needsSaveAnyway)
        XCTAssertEqual(model.rows.count, 6, "the second result replaced the first")
        XCTAssertEqual(model.rows.first { $0.id == grocery.id }?.category, .dining, "an edit to a row both runs returned is kept")
        XCTAssertTrue(store.workspace.statements.isEmpty, "running again saves nothing")

        model.save(store: store)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.transactions.first { $0.id == grocery.id }?.category, .dining)
    }

    func testAFailedRunAgainKeepsTheFirstResultAndItsWarning() async throws {
        let store = try store()
        let hub = ScriptedHub([.success(StatementFixture.shortExtraction), .failure(.busy)])
        let model = try await reviewing(hub, store: store)
        model.runAgain(store: store, bridge: hub)
        try await finishRerun(model)
        XCTAssertEqual(model.phase, .review)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.rows.count, 4)
        XCTAssertTrue(model.needsSaveAnyway, "the warning stays with the result it describes")
    }

    func testACreditBalanceStatementReconcilesWithSignsCorrectedAndSaysWhich() async throws {
        let store = try store()
        let model = try await reviewing(ScriptedHub([.success(StatementFixture.creditBalanceExtraction)]), store: store)
        let reconciliation = try XCTUnwrap(model.result?.statement.reconciliation)
        XCTAssertEqual(reconciliation.status, .ok)
        XCTAssertTrue(reconciliation.signsCorrected)
        XCTAssertEqual(reconciliation.summary, "balanced (signs corrected)")
        XCTAssertEqual(model.signCorrectedFields, ["opening balance", "total due"])
        model.save(store: store)
        XCTAssertEqual(model.phase, .saved, model.error ?? "")
        XCTAssertEqual(store.workspace.statements.first?.totals.totalDue, -1_100.50, "saved as the credit balance it is")
        XCTAssertTrue(store.workspace.statements.first?.reconciliation.signsCorrected == true)
    }

    /// A utility bill paid in Airtel Thanks prints like the telecom one, so the owner sets the route
    /// and category; both must survive importing the same statement again, from the review or from
    /// the card's rows.
    func testRouteAndCategoryEditsSurviveAReimportOfTheSameStatement() async throws {
        let store = try store()
        let first = try await reviewing(ScriptedHub([.success(StatementFixture.extraction)]), store: store)
        let airtel = try XCTUnwrap(first.rows.first { $0.description == "AIRTEL THANKS APP" })
        XCTAssertEqual(airtel.paidVia, .airtelThanks, "Core infers the route from the description")
        let amazon = try XCTUnwrap(first.rows.first { $0.description == "AMAZON PAY INDIA" })
        XCTAssertNil(amazon.paidVia)
        first.setCategory(.utilities, for: airtel.id)
        first.setPaidVia(.amazonPay, for: amazon.id)
        XCTAssertTrue(first.rows.first { $0.id == amazon.id }?.ownerEdited == true)
        first.save(store: store)
        XCTAssertEqual(first.phase, .saved, first.error ?? "")
        XCTAssertEqual(store.workspace.transactions.first { $0.id == amazon.id }?.paidVia, .amazonPay)

        let grocery = try XCTUnwrap(store.workspace.transactions.first { $0.description == "EXAMPLE GROCERY STORE" })
        try store.editTransaction(id: grocery.id, category: .groceries, paidVia: .upi)
        XCTAssertTrue(store.workspace.transactions.first { $0.id == grocery.id }?.ownerEdited == true)

        let again = try await reviewing(ScriptedHub([.success(StatementFixture.extraction)]), store: store)
        XCTAssertTrue(again.result?.replacedStatement == true)
        XCTAssertEqual(again.rows.first { $0.id == amazon.id }?.paidVia, .amazonPay, "a review edit is kept on re-import")
        XCTAssertEqual(again.rows.first { $0.id == airtel.id }?.category, .utilities)
        XCTAssertEqual(again.rows.first { $0.id == airtel.id }?.paidVia, .airtelThanks)
        XCTAssertEqual(again.rows.first { $0.id == grocery.id }?.paidVia, .upi, "an edit made on the card's rows is kept too")
        again.save(store: store)
        XCTAssertEqual(again.phase, .saved, again.error ?? "")
        let saved = store.workspace.transactions
        XCTAssertEqual(saved.filter { $0.cardId == "axis-airtel" && $0.statementId != nil }.count, 6, "replaced, not doubled")
        XCTAssertEqual(saved.first { $0.id == amazon.id }?.paidVia, .amazonPay)
        XCTAssertEqual(saved.first { $0.id == grocery.id }?.paidVia, .upi)
        XCTAssertEqual(saved.first { $0.id == airtel.id }?.category, .utilities)
    }

    func testAnUnchangedRouteIsNotAnEdit() async throws {
        let store = try store()
        let model = try await reviewing(ScriptedHub([.success(StatementFixture.extraction)]), store: store)
        let airtel = try XCTUnwrap(model.rows.first { $0.description == "AIRTEL THANKS APP" })
        model.setPaidVia(.airtelThanks, for: airtel.id)
        XCTAssertFalse(model.rows.first { $0.id == airtel.id }?.ownerEdited == true)
        model.setPaidVia(nil, for: airtel.id)
        XCTAssertNil(model.rows.first { $0.id == airtel.id }?.paidVia, "the owner can clear an inferred route")
        XCTAssertTrue(model.rows.first { $0.id == airtel.id }?.ownerEdited == true)
    }

    func testANonPDFIsRefused() throws {
        let store = try store()
        let model = CardImportModel()
        model.load(Data("not a pdf".utf8), store: store)
        XCTAssertEqual(model.phase, .pick)
        XCTAssertEqual(model.error, StatementPDFError.unreadable.localizedDescription)
    }
}
