import Foundation
import XCTest
import HubCore
@testable import Hub

private let address = URL(string: "https://script.google.com/macros/s/EXAMPLE_id-1/exec")!

private func stubbedClient() -> LedgerClient {
    let configuration = LedgerClient.makeSession().configuration
    configuration.protocolClasses = [StubHubProtocol.self]
    return LedgerClient(session: URLSession(configuration: configuration))
}

final class LedgerClientTests: XCTestCase {
    private func answer(_ text: String, status: Int = 200) {
        StubHub.shared.reset { _, _ in (status, Data(text.utf8)) }
    }

    private func failure(of request: LedgerRequest, to url: URL = address) async -> LedgerError? {
        do { _ = try await stubbedClient().send(request, to: url); return nil } catch { return error as? LedgerError }
    }

    func testAPostWithAPlainTextJSONBodyIsSentAndTheAnswerRead() async throws {
        answer(#"{"ok":true,"version":1,"sheet":{"name":"Hub ledger"},"leads":[],"inbox":[]}"#)
        let read = try await stubbedClient().send(.sync(key: "secret", today: "2026-12-26"), to: address)
        XCTAssertEqual(read.sheet?.name, "Hub ledger")
        XCTAssertEqual(read.leads, [])
        let sent = try XCTUnwrap(StubHub.shared.requests.first)
        XCTAssertEqual(sent.method, "POST")
        XCTAssertEqual(sent.path, "/macros/s/EXAMPLE_id-1/exec")
        XCTAssertEqual(sent.headers["Content-Type"], "text/plain;charset=utf-8")
        XCTAssertNil(sent.headers["Authorization"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(sent.body)) as? [String: Any])
        XCTAssertEqual(body["op"] as? String, "sync")
        XCTAssertEqual(body["key"] as? String, "secret")
    }

    func testASignInPageIsNotASuccess() async {
        answer("<!DOCTYPE html><html><body>Sign in</body></html>")
        let error = await failure(of: .ping(key: "k"))
        XCTAssertEqual(error, .unexpectedAnswer)
        XCTAssertEqual(error?.errorDescription, "The ledger did not answer as expected. Check the deployment's access is set to Anyone.")
        answer("gone", status: 404)
        let missing = await failure(of: .ping(key: "k"))
        XCTAssertEqual(missing, .server(404))
    }

    func testEachErrorCodeIsItsOwnError() async {
        let cases: [(String, LedgerError)] = [
            ("unauthorized", .unauthorized), ("already_claimed", .alreadyClaimed), ("layout_changed", .layoutChanged("why")),
            ("too_large", .tooLarge("why")), ("bad_request", .refused("why")),
        ]
        for (code, expected) in cases {
            answer(#"{"ok":false,"error":"\#(code)","message":"why"}"#)
            let error = await failure(of: .claim)
            XCTAssertEqual(error, expected, code)
        }
    }

    func testATimeoutIsSaidAsSuch() async {
        StubHub.shared.reset(error: URLError(.timedOut)) { _, _ in (200, Data()) }
        let error = await failure(of: .claim)
        XCTAssertEqual(error, .unreachable("no answer within 30 seconds"))
    }

    func testAnyOtherAddressIsRefusedBeforeAnythingIsSent() async {
        answer(#"{"ok":true}"#)
        for other in ["https://evil.example/macros/s/a/exec", "http://script.google.com/macros/s/a/exec",
                      "https://script.google.com/macros/s/a/dev", "http://127.0.0.1:8787/exec"] {
            let error = await failure(of: .ping(key: "secret"), to: URL(string: other)!)
            XCTAssertEqual(error, .invalidAddress, other)
        }
        XCTAssertTrue(StubHub.shared.requests.isEmpty)
    }

    func testTheSessionKeepsNothing() {
        let configuration = LedgerClient.makeSession().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 30)
    }
}

/// The stub sheet, with a switch for being offline and a record of what was asked.
private final class FlakyLedger: LedgerTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let sheet = LedgerStub()
    private var failure: LedgerError?
    private var sent: [LedgerRequest] = []
    private var old = false
    /// A sheet whose script predates the Snapshot tab: it ignores the rows and reports no count.
    func useOldScript(_ on: Bool) { lock.withLock { old = on } }
    private var problem: String?
    /// A sheet whose Snapshot tab the script cannot use: no count, and the reason.
    func report(problem text: String?) { lock.withLock { problem = text } }
    var requests: [LedgerRequest] { lock.withLock { sent } }
    func fail(with error: LedgerError?) { lock.withLock { failure = error } }
    func forgetRequests() { lock.withLock { sent = [] } }

    func send(_ request: LedgerRequest, to url: URL) async throws -> LedgerAnswer {
        let error = lock.withLock { () -> LedgerError? in
            sent.append(request)
            return failure
        }
        if let error { throw error }
        var answer = try await sheet.send(request, to: url)
        if lock.withLock({ old }) { answer.wrote?.snapshotRows = nil }
        if request.snapshot != nil, let problem = lock.withLock({ problem }) {
            answer.wrote?.snapshotRows = nil
            answer.snapshotProblem = problem
        }
        return answer
    }
}

@MainActor final class LedgerModelTests: XCTestCase {
    private var folder: URL!
    private let secrets = LedgerMemorySecrets()
    private let ledger = FlakyLedger()

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString)")
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func model(_ store: PlanStore) throws -> LedgerModel {
        let cards = CardsStore(directory: folder.appendingPathComponent("cards"), seed: (try CardsSeed.bundledExample(), false))
        return LedgerModel(store: store, cards: cards, transport: ledger, secrets: secrets)
    }

    func testConnectingClaimsPingsAndSyncsAndTheKeyStaysOutOfThePlan() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: " \(address.absoluteString) ")
        XCTAssertNil(model.problem)
        XCTAssertTrue(model.isConnected)
        XCTAssertEqual(ledger.requests.map(\.op), ["claim", "ping", "sync", "sync"])
        XCTAssertEqual(store.jobLeads.map(\.company), ["Sheet Example Works"])
        XCTAssertEqual(store.data.ledger?.suggestions.map(\.title), ["Pay the sample water bill"])
        XCTAssertNil(ledger.requests.last?.agenda, "sharing is off until it is switched on")
        let saved = String(decoding: try Data(contentsOf: folder.appendingPathComponent("plan.json")), as: UTF8.self)
        XCTAssertFalse(saved.contains("stub-key"))
        XCTAssertFalse(saved.contains("script.google.com"))
    }

    func testANewConnectionDoesNotInheritAnOldOnesSharing() async throws {
        let store = PlanStore(directory: folder)
        store.startLedger()
        store.updateLedger { $0.setAgendaSharing(true) }
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        XCTAssertEqual(store.data.ledger?.shareAgenda, false)
        XCTAssertNil(ledger.requests.last?.agenda)
    }

    func testASheetAlreadyClaimedIsNotConnectedAndSaysWhatToDo() async throws {
        ledger.fail(with: .alreadyClaimed)
        let model = try model(PlanStore(directory: folder))
        await model.connect(to: address.absoluteString)
        XCTAssertFalse(model.isConnected)
        XCTAssertNil(secrets.address())
        XCTAssertEqual(model.problem?.contains("Reset connection"), true)
    }

    func testAChangeAndAnAnswerMadeOfflineSurviveARestartAndReachTheSheet() async throws {
        var store = PlanStore(directory: folder)
        var model = try model(store)
        await model.connect(to: address.absoluteString)
        ledger.fail(with: .unreachable("offline"))

        let lead = try XCTUnwrap(store.jobLeads.first)
        XCTAssertTrue(store.updateJobLead(id: lead.id, status: .applied, note: "Sent", nextDate: nil, today: "2026-12-26"))
        let suggestion = try XCTUnwrap(store.data.ledger?.suggestions.first)
        store.acceptSuggestion(suggestion.id)
        await model.sync()
        XCTAssertEqual(model.problem, "The ledger could not be reached: offline")

        store = PlanStore(directory: folder)
        model = try self.model(store)
        XCTAssertEqual(store.jobLeads.first?.status, .applied)
        XCTAssertEqual(store.data.ledger?.changes[lead.id], [.note, .status])
        XCTAssertEqual(store.data.ledger?.suggestions, [], "an answered row is not offered again while it waits")
        XCTAssertEqual(store.data.tasks.filter { $0.title == suggestion.title }.count, 1)

        ledger.fail(with: nil)
        ledger.forgetRequests()
        await model.sync()
        XCTAssertNil(model.problem)
        XCTAssertEqual(ledger.requests.first?.inboxHandled, [LedgerHandled(id: suggestion.id, status: .taken)])
        XCTAssertEqual(ledger.requests.last?.leads?.first?.status, "applied")
        XCTAssertEqual(store.data.ledger?.changes, [:])
        XCTAssertEqual(store.data.ledger?.decisions, [:])
    }

    func testAKeyTheSheetForgotOffersToReconnect() async throws {
        let model = try model(PlanStore(directory: folder))
        await model.connect(to: address.absoluteString)
        ledger.fail(with: .unauthorized)
        await model.sync()
        XCTAssertTrue(model.needsReconnect)
        ledger.fail(with: nil)
        await model.reconnect()
        XCTAssertFalse(model.needsReconnect)
        XCTAssertNil(model.problem)
    }

    func testTheAgendaIsSentWhileSharingAndClearedOnceAfter() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        store.updateLedger { $0.setAgendaSharing(true) }
        await model.sync()
        XCTAssertNotNil(ledger.requests.last?.agenda)
        store.updateLedger { $0.setAgendaSharing(false) }
        ledger.forgetRequests()
        await model.sync()
        XCTAssertEqual(ledger.requests.last?.agenda, [])
        ledger.forgetRequests()
        await model.sync()
        XCTAssertEqual(ledger.requests.compactMap(\.agenda), [])
    }

    func testTheSnapshotIsSentWhileSharingAndClearedOnceAfter() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        XCTAssertEqual(ledger.requests.compactMap(\.snapshot), [[]], "off, and a new connection empties the tab once")
        var finance = store.financeWorkspace
        finance.bankCash = 100_000
        finance.asOf = "2026-12-20"
        store.financeWorkspace = finance
        store.updateLedger { $0.setSnapshotSharing(true) }
        await model.sync()
        let rows = try XCTUnwrap(ledger.requests.last?.snapshot)
        XCTAssertEqual(rows.first { $0.item == "Bank balance" }?.value, "Rs 1,00,000")
        XCTAssertEqual(model.snapshotWritten, rows.count)
        XCTAssertFalse(model.scriptIsOld)
        store.updateLedger { $0.setSnapshotSharing(false) }
        ledger.forgetRequests()
        await model.sync()
        XCTAssertEqual(ledger.requests.last?.snapshot, [])
        XCTAssertEqual(model.snapshotWritten, 0)
        ledger.forgetRequests()
        await model.sync()
        XCTAssertEqual(ledger.requests.compactMap(\.snapshot), [])
    }

    func testAnOlderScriptIsSaidAndEverythingElseKeepsWorking() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        ledger.useOldScript(true)
        store.updateLedger { $0.setSnapshotSharing(true); $0.setAgendaSharing(true) }
        await model.sync()
        XCTAssertTrue(model.scriptIsOld)
        XCTAssertNil(model.problem)
        XCTAssertNotNil(ledger.requests.last?.agenda)
        XCTAssertNotNil(store.data.ledger?.lastSyncedAt)
        store.updateLedger { $0.setSnapshotSharing(false) }
        await model.sync()
        XCTAssertFalse(model.scriptIsOld)
        XCTAssertEqual(store.data.ledger?.snapshotNeedsClearing, true, "no script has confirmed the clear")
        ledger.useOldScript(false)
        await model.sync()
        XCTAssertEqual(store.data.ledger?.snapshotNeedsClearing, false)
    }

    private func importPlan(_ plan: PlanData, into store: PlanStore) throws {
        let url = folder.appendingPathComponent("import.json")
        try JSONEncoder().encode(plan).write(to: url)
        try store.importPlan(from: url)
    }

    private func sharingStore() -> PlanStore {
        let store = PlanStore(directory: folder)
        store.startLedger()
        store.updateLedger { $0.setSnapshotSharing(true); $0.setAgendaSharing(true) }
        return store
    }

    private func switches(_ plan: PlanData) -> [Bool?] { [plan.ledger?.shareAgenda, plan.ledger?.shareSnapshot] }

    func testAnImportedPlanCannotSwitchTheFiguresOn() throws {
        let store = PlanStore(directory: folder)
        var file = store.data
        file.ledger = LedgerState()
        file.ledger?.shareSnapshot = true
        file.ledger?.shareAgenda = true
        try importPlan(file, into: store)
        XCTAssertEqual(switches(store.data), [false, false])
        let on = sharingStore()
        file.ledger = nil
        try importPlan(file, into: on)
        XCTAssertEqual(switches(on.data), [true, true], "a file without a ledger takes nothing away")
    }

    func testAPlanUpdateCannotSwitchTheFiguresOn() throws {
        let store = PlanStore(directory: folder)
        store.startLedger()
        let cards = CardsStore(directory: folder.appendingPathComponent("cards"), seed: (try CardsSeed.bundledExample(), false))
        let importer = HubProfileImport(plan: store, cards: cards, resumeDirectory: folder.appendingPathComponent("Resume"),
                                        hubConnected: false, sheetConnected: true, today: "2026-12-28")
        let update = PlanUpdate(group: PlanPatchGroup(id: "g", summary: "", ops: [
            PlanPatchOp(op: "replace", path: "/ledger/shareSnapshot", value: .bool(true)),
            PlanPatchOp(op: "replace", path: "/ledger/shareAgenda", value: .bool(true))]))
        guard case .applied = try importer.apply(update) else { return XCTFail("not applied") }
        XCTAssertEqual(switches(store.data), [false, false])
    }

    func testAnUpdateCarriedByTheBuildCannotSwitchTheFiguresOn() {
        var seed = PlanData()
        seed.pendingPatches = [PlanPatchGroup(id: "g", summary: "", ops: [
            PlanPatchOp(op: "replace", path: "/ledger/shareSnapshot", value: .bool(true))])]
        var saved = PlanData()
        saved.ledger = LedgerState()
        let patched = PlanStore.applyingFactsPatches(to: saved, from: seed, seedIsPersonal: true, today: "2026-12-28")
        XCTAssertEqual(patched.decided.count, 1)
        XCTAssertEqual(patched.plan.ledger?.shareSnapshot, false)
    }

    func testResettingThePlanKeepsTheSwitches() throws {
        let store = sharingStore()
        try store.resetToBundledPlan()
        XCTAssertEqual(switches(store.data), [true, true])
        XCTAssertEqual(switches(PlanStore(directory: folder).data), [true, true], "and they are saved")
    }

    func testTheSampleIsNeverSynced() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        store.showSample(in: folder.appendingPathComponent("sample"))
        ledger.forgetRequests()
        await model.sync()
        XCTAssertEqual(ledger.requests.count, 0)
    }

    func testDisconnectingEmptiesTheSnapshotTabFirst() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        store.updateLedger { $0.setSnapshotSharing(true) }
        await model.sync()
        ledger.forgetRequests()
        await model.disconnect()
        XCTAssertEqual(ledger.requests.map(\.snapshot), [[]])
        XCTAssertNil(model.leftInSheet)
        XCTAssertNil(secrets.key())
        XCTAssertNil(store.data.ledger)
    }

    func testDisconnectingSaysWhenTheFiguresStayInTheSheet() async throws {
        for failure in ["offline", "older script", "tab problem"] {
            let store = PlanStore(directory: folder)
            let model = try model(store)
            await model.connect(to: address.absoluteString)
            store.updateLedger { $0.setSnapshotSharing(true) }
            await model.sync()
            if failure == "offline" { ledger.fail(with: .unreachable("offline")) }
            if failure == "older script" { ledger.useOldScript(true) }
            if failure == "tab problem" { ledger.report(problem: "No Value column.") }
            await model.disconnect()
            XCTAssertEqual(model.leftInSheet, LedgerSnapshot.leftBehindNotice, failure)
            XCTAssertFalse(model.isConnected, failure)
            XCTAssertNil(secrets.key(), failure)
            // The notice is read from the saved plan, so closing Hub does not lose it.
            let relaunched = try self.model(PlanStore(directory: folder))
            XCTAssertEqual(relaunched.leftInSheet, LedgerSnapshot.leftBehindNotice, "\(failure), after a relaunch")
            ledger.fail(with: nil); ledger.useOldScript(false); ledger.report(problem: nil)
            await model.connect(to: address.absoluteString)
            XCTAssertNil(model.leftInSheet)
            XCTAssertEqual(store.data.ledger?.snapshotNeedsClearing, false, "the new connection emptied the tab")
            XCTAssertEqual(store.data.ledger?.shareSnapshot, false)
            await model.disconnect()
        }
    }

    func testANewConnectionEmptiesWhatAnEarlierOneFilled() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        XCTAssertEqual(ledger.requests.compactMap(\.snapshot), [[]])
        ledger.forgetRequests()
        await model.disconnect()
        XCTAssertEqual(ledger.requests.count, 0, "nothing is shared, so nothing is sent")
        XCTAssertNil(model.leftInSheet)
    }

    func testASnapshotTabTheScriptCannotUseIsSaidAndTheClearStaysOwed() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        ledger.report(problem: "The Snapshot tab has no \"Value\" column.")
        store.updateLedger { $0.setSnapshotSharing(true) }
        await model.sync()
        XCTAssertEqual(model.snapshotProblem, "The Snapshot tab has no \"Value\" column.")
        XCTAssertFalse(model.scriptIsOld)
        XCTAssertNil(model.problem, "the rest of the sync went through")
        store.updateLedger { $0.setSnapshotSharing(false) }
        await model.sync()
        XCTAssertEqual(store.data.ledger?.snapshotNeedsClearing, true)
        ledger.report(problem: nil)
        await model.sync()
        XCTAssertNil(model.snapshotProblem)
        XCTAssertEqual(store.data.ledger?.snapshotNeedsClearing, false)
    }

    func testDisconnectingForgetsTheAddressKeyAndState() async throws {
        let store = PlanStore(directory: folder)
        let model = try model(store)
        await model.connect(to: address.absoluteString)
        await model.disconnect()
        XCTAssertFalse(model.isConnected)
        XCTAssertNil(secrets.key())
        XCTAssertNil(secrets.address())
        XCTAssertNil(store.data.ledger)
        XCTAssertEqual(store.jobLeads.count, 1, "the leads stay on the phone")
    }
}
