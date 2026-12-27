import Foundation
import Synchronization
import Testing
import HubCore
@testable import Hub

// The "Update with AI" sheet's model: what is sent, that nothing is saved before Apply, what Apply and
// Undo write, and what is said when the hub cannot take the request. The hub is a fake; every value is
// invented.

private let today = "2026-12-26"
private let now = HubAssistantMoment("2026-12-26T10:00")!.date

final class UpdateHub: HubBridging, @unchecked Sendable {
    let types: [String]
    let reply: HubAssistantReply
    let healthError: HubBridgeError?
    let error: HubBridgeError?
    let sent = Mutex<[HubAssistantRequest]>([])

    init(types: [String] = ["assistant"], reply: HubAssistantReply = HubAssistantReply(answer: "From the hub."),
         healthError: HubBridgeError? = nil, error: HubBridgeError? = nil) {
        self.types = types; self.reply = reply; self.healthError = healthError; self.error = error
    }

    func health() async throws -> HubBridgeHealth {
        if let healthError { throw healthError }
        return HubBridgeHealth(ok: true, types: types, defaultModel: "sonnet", running: 0, queued: 0)
    }
    func extractStatement(_ input: StatementJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        throw HubBridgeError.rejected("not in this test")
    }
    func extractTerms(_ input: TermsJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
        throw HubBridgeError.rejected("not in this test")
    }
    func assistant(_ input: HubAssistantRequest, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> HubAssistantReply {
        sent.withLock { $0.append(input) }
        if let error { throw error }
        return reply
    }
}

private let moneyReply = HubAssistantReply(answer: "Two changes.", actions: [
    HubProposedAction(kind: "rescheduleRoadmapItem", why: "Said so", due: "2027-01-12", itemID: "rm-premium"),
    HubProposedAction(kind: "setBankBalance", why: "The message", amountINR: 312_000, asOf: "2026-12-26")
])

@MainActor
private func makeStore() throws -> PlanStore {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("update-ai-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = PlanStore(directory: folder)
    var plan = PlanData()
    var finance = FinanceWorkspace()
    finance.bankCash = 300_000
    finance.asOf = "2026-12-01"
    finance.roadmap = FinanceRoadmap(asOf: "2026-12-01", events: [
        RoadmapEvent(id: "rm-premium", date: "2027-01-05", title: "Insurance premium", direction: .outflow, amount: 12_000)
    ])
    plan.financeWorkspace = finance
    store.data = plan
    return store
}

@MainActor
private func makeModel(_ hub: UpdateHub?, store: PlanStore, page: HubUpdatePage = .finance) -> HubUpdateModel {
    let service = HubAssistantService(store: store, cards: nil, reminders: { LinkedReminderTable() },
                                      makeBridge: { if let hub { return hub }; throw HubBridgeError.notConfigured },
                                      now: { now })
    return HubUpdateModel(page: page, service: service, store: store)
}

@MainActor
private func sent(_ model: HubUpdateModel, _ text: String = "Premium moved to 12 Jan. Balance 3,12,000.") async {
    model.pasted = text
    model.send()
    for _ in 0..<500 where model.isAsking { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor private func premiumDate(_ store: PlanStore) -> String? {
    store.data.financeWorkspace?.roadmap?.events.first { $0.id == "rm-premium" }?.date
}

@Suite("Update with AI model", .serialized) @MainActor
struct HubUpdateModelTests {
    @Test("Send carries the page's question and kinds, the pasted text and the ids; nothing is saved")
    func sends() async throws {
        let store = try makeStore()
        let hub = UpdateHub(reply: moneyReply)
        let model = makeModel(hub, store: store, page: .moneyRoadmap)
        await sent(model)
        let request = try #require(hub.sent.withLock { $0.first })
        #expect(request.section == .finance)
        #expect(request.question == "Update my money records from what I pasted: roadmap items done, moved or changed, new items, and my bank balance only if what I pasted gives the total across all my accounts.")
        #expect(request.actions == HubUpdatePage.moneyRoadmap.actions)
        #expect(request.pasted == "Premium moved to 12 Jan. Balance 3,12,000.")
        #expect(request.context.contains("itemID rm-premium"))
        #expect(model.changes.map(\.preview) == ["Insurance premium: 5 Jan 2027 → 12 Jan 2027",
                                                 "Bank balance: ₹3,00,000 (1 Dec) → ₹3,12,000 (26 Dec)"])
        // The bank balance waits for the owner's own tick: a bank message shows one account, not the total.
        #expect(model.ticked == [0])
        #expect(model.applyTitle == "Apply 1 change")
        #expect(premiumDate(store) == "2027-01-05")
        #expect(store.data.financeWorkspace?.bankCash == 300_000)
    }

    @Test("Apply writes only the ticked changes and says which; Undo puts them back")
    func applyAndUndo() async throws {
        let store = try makeStore()
        let model = makeModel(UpdateHub(reply: moneyReply), store: store)
        await sent(model)
        model.apply()
        #expect(premiumDate(store) == "2027-01-12")
        #expect(store.data.financeWorkspace?.bankCash == 300_000)
        #expect(model.doneLine == "Saved 1 change: Insurance premium.")
        #expect(model.canUndo)
        model.undo()
        #expect(premiumDate(store) == "2027-01-05")
        #expect(model.doneLine == "Undone. Your plan is as it was.")
        #expect(!model.canUndo)
    }

    @Test("The bank balance is saved once it is ticked")
    func tickedBalance() async throws {
        let store = try makeStore()
        let model = makeModel(UpdateHub(reply: moneyReply), store: store)
        await sent(model)
        model.toggle(1)
        #expect(model.applyTitle == "Apply 2 changes")
        model.apply()
        #expect(store.data.financeWorkspace?.bankCash == 312_000)
        #expect(model.doneLine == "Saved 2 changes: Insurance premium and bank balance.")
    }

    @Test("Nothing ticked applies nothing")
    func nothingTicked() async throws {
        let store = try makeStore()
        let model = makeModel(UpdateHub(reply: moneyReply), store: store)
        await sent(model)
        model.toggle(0)
        #expect(!model.canApply)
        model.apply()
        #expect(model.doneLine == nil)
        #expect(premiumDate(store) == "2027-01-05")
    }

    @Test("A record gone before Apply saves nothing and says so")
    func gone() async throws {
        let store = try makeStore()
        let model = makeModel(UpdateHub(reply: moneyReply), store: store)
        await sent(model)
        model.toggle(1)
        store.data.financeWorkspace?.roadmap?.events = []
        model.apply()
        #expect(model.problem?.message == "Something these changes refer to is no longer in your plan. Nothing was saved.")
        #expect(store.data.financeWorkspace?.bankCash == 300_000)
    }

    @Test("Undo is refused once the money records have changed again")
    func undoAfterAnotherEdit() async throws {
        let store = try makeStore()
        let model = makeModel(UpdateHub(reply: moneyReply), store: store)
        await sent(model)
        model.apply()
        #expect(store.data.financeWorkspace?.bankCash == 300_000)
        store.data.financeWorkspace?.bankCash = 1
        model.undo()
        #expect(store.data.financeWorkspace?.bankCash == 1)
        #expect(model.doneLine == "Not undone: your money records have changed since.")
    }

    @Test("No hub set up points at Settings")
    func notConnected() async throws {
        let model = makeModel(nil, store: try makeStore())
        await sent(model)
        #expect(model.problem == .notConnected)
        #expect(model.problem?.message == "Connect your hub in Settings.")
        #expect(model.problem?.opensSettings == true)
    }

    @Test("A hub from before this feature reads as needing an update, never as a raw error", arguments: [
        UpdateHub(error: .rejected("input.pasted is not a field of assistant")),
        UpdateHub(error: .rejected("input.actions[0] is not an action kind: use createReminder")),
        UpdateHub(types: ["statement-extract"]),
        UpdateHub(healthError: .appEndpointsMissing)
    ])
    func oldHub(hub: UpdateHub) async throws {
        let model = makeModel(hub, store: try makeStore())
        await sent(model)
        #expect(model.problem == .needsUpdate)
        #expect(model.problem?.message == "Your hub needs updating.")
    }

    @Test("Other failures are said in plain words", arguments: zip(
        [HubBridgeError.unreachable("NSURLErrorDomain -1004"), .unauthorized, .busy, .jobFailed("stack trace"),
         .rejected("input.context is longer than 12000 characters")],
        ["Your hub could not be reached. Check the connection and try again.",
         "Your hub did not accept this app's token. Check it in Settings.",
         "Your hub is busy. Try again in a minute.",
         "Your hub could not finish this. Try again.",
         "Your hub could not take this. Try again."]))
    func failures(error: HubBridgeError, message: String) async throws {
        let model = makeModel(UpdateHub(error: error), store: try makeStore())
        await sent(model)
        #expect(model.problem?.message == message)
    }

    @Test("The visible note appears past 8,000 characters")
    func cutNote() throws {
        let model = makeModel(UpdateHub(), store: try makeStore())
        model.pasted = String(repeating: "a", count: 8_000)
        #expect(!model.isCut)
        model.pasted += "a"
        #expect(model.isCut)
    }

    @Test("The stub hub's canned update is offered on the pages it fits")
    func stub() async throws {
        let store = try makeStore()
        let bridge = HubBridgeStub(delay: .zero)
        let request = try HubAssistantRequest.update(.finance, pasted: "x", today: today, context: "")
        let reply = try await bridge.assistant(request) { _ in }
        #expect(Set(reply.actions.map(\.kind)).isSubset(of: ["rescheduleRoadmapItem", "completeRoadmapItem", "setBankBalance"]))
        #expect(reply.actions.contains { $0.kind == "setBankBalance" })
    }
}
