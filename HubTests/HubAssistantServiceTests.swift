import Foundation
import Synchronization
import Testing
import HubCore
@testable import Hub

// Ask Hub in the app: which provider answers, what each is sent, how replies are checked, and
// what Apply changes. No real model or hub is called: the hub is a fake HubBridging and Apple's
// models a fake HubAppleAssistant. Every value is invented.

private let today = "2026-11-26"
/// 26 Nov 2026, 10:00 India time.
private let now = HubAssistantMoment("2026-11-26T10:00")!.date

/// A hub that answers health with `types` and every assistant job with `reply` (or `error`).
private final class FakeHub: HubBridging, @unchecked Sendable {
    let types: [String]
    let reply: HubAssistantReply
    let error: HubBridgeError?
    let sent = Mutex<[HubAssistantRequest]>([])
    let discarded = Mutex<[String]>([])

    init(types: [String] = ["assistant"], reply: HubAssistantReply = HubAssistantReply(answer: "From the hub."),
         error: HubBridgeError? = nil) {
        self.types = types; self.reply = reply; self.error = error
    }

    func health() async throws -> HubBridgeHealth {
        HubBridgeHealth(ok: true, types: types, defaultModel: "sonnet", running: 0, queued: 0)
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
    func discardJob(_ jobId: String) async { discarded.withLock { $0.append(jobId) } }
}

/// Apple's models as a test sees them: which one would answer, and a canned reply.
private final class FakeApple: HubAppleAssistant, @unchecked Sendable {
    let available: HubAIProvider?
    let reply: HubAssistantReply
    let prompts = Mutex<[String]>([])
    init(_ available: HubAIProvider?, reply: HubAssistantReply = HubAssistantReply(answer: "From Apple.")) {
        self.available = available; self.reply = reply
    }
    func provider() -> HubAIProvider? { available }
    func unavailableReason() -> String { "Turn on Apple Intelligence (test)." }
    func answer(instructions: String, prompt: String) async throws -> (HubAssistantReply, HubAIProvider) {
        prompts.withLock { $0.append(prompt) }
        guard let available else { throw HubAIError.noProvider("none") }
        return (reply, available)
    }
}

@MainActor
private func makeStore() throws -> PlanStore {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ask-hub-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = PlanStore(directory: folder)
    var plan = PlanData()
    plan.tasks = [
        JourneyTask(id: "todo-insure", stage: .handover, title: "Insure the example house", detail: "", dueDate: "2026-12-10"),
        JourneyTask(id: "todo-call", stage: .handover, title: "Call the example builder", detail: "", dueDate: "2026-11-30")
    ]
    plan.homeStatus = HomeStatus(
        asOf: "2026-11-20", headline: "Example house",
        loan: HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-10-01", sanctionedAmount: 1_000_000,
                             annualRate: 7.5, rateBasis: "Example", tenureMonths: 240, moratoriumMonths: 12, emi: 9_000,
                             firstEMIDate: "2027-11-10",
                             account: HomeLoanAccount(asOf: "2026-10-31", outstanding: 500_000, interest: [
                                HomeLoanInterestEntry(id: "int-oct", appliedOn: "2026-10-31", amount: 3_000)
                             ])))
    plan.moveIn = MoveInPlan(month: "2027-02", items: [MoveInItem(id: "mi-1", category: "Kitchen", title: "Example kettle")])
    store.data = plan
    return store
}

/// The hub counts as set up only through HubBridgeSettings; a DEBUG build reads this default.
@MainActor
private func withHubConfigured<T>(_ configured: Bool, _ body: () async throws -> T) async rethrows -> T {
    let key = "HubBridgeToken"
    let saved = UserDefaults.standard.string(forKey: key)
    if configured { UserDefaults.standard.set("test-token", forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    defer {
        if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
    return try await body()
}

@MainActor
private func service(_ store: PlanStore, hub: FakeHub?, apple: FakeApple) -> HubAssistantService {
    HubAssistantService(store: store, cards: nil, reminders: { LinkedReminderTable(hasAccess: false) },
                        makeBridge: { if let hub { return hub } else { throw HubBridgeError.notConfigured } },
                        apple: apple, now: { now })
}

@Suite("Ask Hub service", .serialized)
@MainActor
struct HubAssistantServiceTests {
    @Test("A set-up hub that runs assistant answers, with the hub's budget and the section's actions")
    func hubAnswers() async throws {
        let store = try makeStore()
        let hub = FakeHub(reply: HubAssistantReply(answer: "Two to-dos are open.", actions: [
            HubProposedAction(kind: "rescheduleTodo", why: "Asked", due: "2026-12-04", todoID: "todo-insure"),
            HubProposedAction(kind: "completeTodo", todoID: "todo-missing")
        ]))
        let apple = FakeApple(.privateCloud)
        let outcome = try await withHubConfigured(true) {
            try await service(store, hub: hub, apple: apple).ask(section: .home, question: "What is due?")
        }
        #expect(outcome.provider == .hub)
        #expect(outcome.result.answer == "Two to-dos are open.")
        #expect(outcome.result.actions.map(\.change) == [.rescheduleTodo(todoID: "todo-insure", due: "2026-12-04")])
        #expect(outcome.result.dropped == ["completeTodo: no to-do has that id."])
        let request = try #require(hub.sent.withLock { $0.first })
        #expect(request.today == today)
        #expect(request.section == .home)
        #expect(request.actions == HubAssistantSection.home.allowedActions)
        #expect(request.context.contains("todoID todo-insure"))
        #expect(request.context.count <= HubAssistantDigest.hubBudget)
        #expect(apple.prompts.withLock { $0.isEmpty })
    }

    @Test("A hub that does not run assistant leaves the question to Apple, with Apple's budget")
    func hubWithoutJob() async throws {
        let store = try makeStore()
        let hub = FakeHub(types: ["shopping-refresh"])
        let apple = FakeApple(.onDevice)
        let outcome = try await withHubConfigured(true) {
            try await service(store, hub: hub, apple: apple).ask(section: .finance, question: "Interest due?")
        }
        #expect(outcome.provider == .onDevice)
        #expect(outcome.note == nil)
        #expect(hub.sent.withLock { $0.isEmpty })
        let prompt = try #require(apple.prompts.withLock { $0.first })
        #expect(prompt.hasSuffix("Question: Interest due?"))
        #expect(prompt.count <= HubAssistantDigest.onDeviceBudget + 200)
    }

    @Test("Without a hub, Private Cloud Compute answers")
    func noHub() async throws {
        let store = try makeStore()
        let apple = FakeApple(.privateCloud)
        let outcome = try await withHubConfigured(false) {
            try await service(store, hub: FakeHub(), apple: apple).ask(section: .moveIn, question: "What is left?")
        }
        #expect(outcome.provider == .privateCloud)
        #expect(apple.prompts.withLock { $0.first?.contains("Example kettle") } == true)
    }

    @Test("A hub that fails falls back to Apple and says so; a slow job is stopped")
    func hubFails() async throws {
        let store = try makeStore()
        let hub = FakeHub(error: .stillRunning(jobId: "job-1", minutes: 2))
        let outcome = try await withHubConfigured(true) {
            try await service(store, hub: hub, apple: FakeApple(.privateCloud)).ask(section: .home, question: "Hi")
        }
        #expect(outcome.provider == .privateCloud)
        #expect(outcome.note == "Your Hub did not answer within 2 minutes. Apple Intelligence · Private Cloud Compute answered instead.")
        #expect(hub.discarded.withLock { $0 } == ["job-1"])
    }

    @Test("When nothing can answer, the reason names what to do")
    func nothingAnswers() async throws {
        let store = try makeStore()
        await #expect(throws: HubAIError.noProvider("Turn on Apple Intelligence (test).")) {
            try await withHubConfigured(false) {
                try await service(store, hub: nil, apple: FakeApple(nil)).ask(section: .health, question: "Plan?")
            }
        }
    }

    @Test("Siri's ask offers no actions and shows none")
    func answerOnly() async throws {
        let store = try makeStore()
        let hub = FakeHub(reply: HubAssistantReply(answer: "Done.", actions: [HubProposedAction(kind: "addTodo", title: "Example")]))
        let outcome = try await withHubConfigured(true) {
            try await service(store, hub: hub, apple: FakeApple(nil)).ask(section: .home, question: "Hi", allowActions: false)
        }
        #expect(outcome.result.actions.isEmpty)
        #expect(hub.sent.withLock { $0.first?.actions } == [])
    }

    @Test("An empty question is refused before anything is asked")
    func emptyQuestion() async throws {
        let store = try makeStore()
        let hub = FakeHub()
        await #expect(throws: HubAssistantError.emptyQuestion) {
            try await withHubConfigured(true) {
                try await service(store, hub: hub, apple: FakeApple(.onDevice)).ask(section: .home, question: "  ")
            }
        }
        #expect(hub.sent.withLock { $0.isEmpty })
    }
}

@Suite("Ask Hub actions", .serialized)
@MainActor
struct HubActionRunnerTests {
    private func action(_ change: HubActionChange) -> HubAssistantAction {
        HubAssistantAction(id: 0, why: "", change: change, target: "", before: nil, after: "")
    }

    @Test("Applying a to-do move changes the plan's date and says so")
    func rescheduleTodo() async throws {
        let store = try makeStore()
        let outcome = await HubActionRunner.apply(action(.rescheduleTodo(todoID: "todo-insure", due: "2026-12-04")), store: store)
        #expect(outcome == .done("Moved ‘Insure the example house’ to Fri 4 Dec 2026."))
        #expect(store.data.tasks.first { $0.id == "todo-insure" }?.dueDate == "2026-12-04")
    }

    @Test("Completing, adding and marking interest paid change only what the card said")
    func planEdits() async throws {
        let store = try makeStore()
        #expect(await HubActionRunner.apply(action(.completeTodo(todoID: "todo-call")), store: store)
                == .done("Marked ‘Call the example builder’ done."))
        #expect(store.data.tasks.first { $0.id == "todo-call" }?.complete == true)
        _ = await HubActionRunner.apply(action(.addTodo(title: "Example new to-do", due: "2026-12-01", notes: nil)), store: store)
        #expect(store.data.tasks.contains { $0.title == "Example new to-do" && $0.dueDate == "2026-12-01" })
        _ = await HubActionRunner.apply(action(.markInterestPaid(interestID: "int-oct", paidOn: "2026-11-05")), store: store)
        #expect(store.data.homeStatus?.loan?.account?.interest.first?.paidOn == "2026-11-05")
        _ = await HubActionRunner.apply(action(.addMoveInItem(itemName: "Example toaster", category: "Kitchen", budgetINR: 2_000,
                                                              needs: nil)), store: store)
        #expect(store.data.moveIn?.items.contains { $0.title == "Example toaster" && $0.budgetINR == 2_000 } == true)
    }

    @Test("A failure is reported, never skipped")
    func failure() async throws {
        let store = try makeStore()
        let outcome = await HubActionRunner.apply(action(.completeTodo(todoID: "todo-gone")), store: store)
        #expect(outcome == .failed("That to-do is no longer in Hub."))
    }

    /// A plan whose one checkpoint is linked to a reminder and a calendar event, counted from the start.
    private func storeWithCheckpoint() throws -> PlanStore {
        let store = try makeStore()
        store.healthWorkspace = HealthWorkspace(startDate: "2026-11-26", durationDays: 100, milestones: [
            HealthMilestone(id: "m-1", title: "Example check-in", dayOffset: 6, time: "09:00",
                            reminderID: "REM-HEALTH-1", calendarEventID: "EVT-HEALTH-1")
        ])
        return store
    }

    @Test("Moving a checkpoint's reminder or event moves the checkpoint in the plan to the same day and time")
    func checkpointFollows() throws {
        let store = try storeWithCheckpoint()
        let line = HubActionRunner.movingCheckpoint(linkedTo: "REM-HEALTH-1", .reminder,
                                                    to: try #require(HubAssistantMoment("2026-12-05T07:30")), store: store)
        #expect(line == " The checkpoint ‘Example check-in’ in Hub moved with it.")
        let moved = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: moved, in: store.healthWorkspace) == "2026-12-05")
        #expect(moved.time == "07:30")
        #expect(store.persistenceMessage == nil, "the plan saved")

        _ = HubActionRunner.movingCheckpoint(linkedTo: "EVT-HEALTH-1", .event,
                                             to: try #require(HubAssistantMoment("2026-12-08T08:00")), store: store)
        let again = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: again, in: store.healthWorkspace) == "2026-12-08")
        #expect(again.time == "08:00")
    }

    @Test("A reminder or event no checkpoint links to leaves the plan alone")
    func unlinkedLeavesThePlan() throws {
        let store = try storeWithCheckpoint()
        let before = store.healthWorkspace
        #expect(HubActionRunner.movingCheckpoint(linkedTo: "REM-OTHER", .reminder,
                                                 to: try #require(HubAssistantMoment("2026-12-05")), store: store) == "")
        #expect(store.healthWorkspace == before)
    }

    @Test("The card for a checkpoint's reminder says the checkpoint moves too; a time already past today is dropped")
    func checkpointCardAndTimes() async throws {
        let store = try storeWithCheckpoint()
        let hub = FakeHub(reply: HubAssistantReply(answer: "Moving it.", actions: [
            HubProposedAction(kind: "rescheduleReminder", due: "2026-12-05T07:30", reminderID: "REM-HEALTH-1"),
            HubProposedAction(kind: "createReminder", title: "Example earlier today", due: "2026-11-26T09:30")
        ]))
        let outcome = try await withHubConfigured(true) {
            try await service(store, hub: hub, apple: FakeApple(nil)).ask(section: .health, question: "Move the check-in")
        }
        #expect(outcome.result.actions.map(\.after) == ["Due Sat 5 Dec 2026, 07:30; also moves the checkpoint in Hub"])
        #expect(outcome.result.dropped.count == 1)
        #expect(outcome.result.dropped.first?.hasSuffix("is in the past.") == true)
    }

    @Test("A whole-day event ends at the start of the day after its last day")
    func allDayEnd() throws {
        let start = try #require(HubAssistantMoment("2026-12-01"))
        let end = HubActionRunner.eventEnd(start: start, end: start)
        #expect(HealthEngine.dateString(end) == "2026-12-02")
    }
}

@Suite("Ask Hub calendar rule")
struct HubPersonalCalendarTests {
    typealias Candidate = HubScheduleService.CalendarCandidate

    @Test("Only the iCloud calendar named Calendar is used")
    func picksICloudCalendar() throws {
        let candidates = [Candidate(title: "Family", sourceTitle: "iCloud", isCalDAV: true, writable: true),
                          Candidate(title: "Calendar", sourceTitle: "Example Work", isCalDAV: true, writable: true),
                          Candidate(title: "Calendar", sourceTitle: "iCloud", isCalDAV: true, writable: true)]
        #expect(try HubScheduleService.personalCalendarIndex(in: candidates).get() == 2)
    }

    @Test("Family alone, another account's Calendar, or two iCloud Calendars are refused",
          arguments: [[Candidate(title: "Family", sourceTitle: "iCloud", isCalDAV: true, writable: true)],
                      [Candidate(title: "Calendar", sourceTitle: "Example Work", isCalDAV: true, writable: true)],
                      [Candidate(title: "Calendar", sourceTitle: "iCloud", isCalDAV: true, writable: false)],
                      [Candidate(title: "Calendar", sourceTitle: "iCloud", isCalDAV: true, writable: true),
                       Candidate(title: "Calendar", sourceTitle: "iCloud", isCalDAV: true, writable: true)]])
    func refuses(candidates: [HubScheduleService.CalendarCandidate]) {
        #expect((try? HubScheduleService.personalCalendarIndex(in: candidates).get()) == nil)
    }

    @Test("A note is added on a dated line under what was there")
    func appendsNote() {
        #expect(HubScheduleService.appending("Called", to: "First line", on: today) == "First line\n2026-11-26: Called")
        #expect(HubScheduleService.appending("Called", to: nil, on: today) == "2026-11-26: Called")
    }
}

@Suite("Ask Hub sheet model", .serialized)
@MainActor
struct AskHubModelTests {
    @Test("Sending a suggestion answers, then Apply and Skip settle each card")
    func flow() async throws {
        let store = try makeStore()
        let hub = FakeHub(reply: HubAssistantReply(answer: "Moving it.", actions: [
            HubProposedAction(kind: "rescheduleTodo", due: "2026-12-04", todoID: "todo-insure"),
            HubProposedAction(kind: "completeTodo", todoID: "todo-call")
        ]))
        try await withHubConfigured(true) {
            let model = AskHubModel(section: .home, service: service(store, hub: hub, apple: FakeApple(nil)),
                                    apply: { await HubActionRunner.apply($0, store: store) })
            #expect(model.suggestions.count >= 3)
            model.send(model.suggestions[0])
            for _ in 0..<200 where model.isAsking { try await Task.sleep(for: .milliseconds(10)) }
            guard case .answered(let outcome) = model.phase else {
                Issue.record("Expected an answer, got \(model.phase)")
                return
            }
            #expect(outcome.result.actions.count == 2)
            await model.apply(outcome.result.actions[0])
            model.skip(outcome.result.actions[1])
            #expect(model.state(of: outcome.result.actions[0]) == .finished(.done("Moved ‘Insure the example house’ to Fri 4 Dec 2026.")))
            #expect(model.state(of: outcome.result.actions[1]) == .skipped)
            #expect(store.data.tasks.first { $0.id == "todo-call" }?.complete == false)
        }
    }

    @Test("No new question is sent while a card is applying, so its result lands on its own answer")
    func noQuestionWhileApplying() async throws {
        let store = try makeStore()
        let hub = FakeHub(reply: HubAssistantReply(answer: "Moving it.", actions: [
            HubProposedAction(kind: "rescheduleTodo", due: "2026-12-04", todoID: "todo-insure")
        ]))
        let gate = AsyncStream<Void>.makeStream()
        try await withHubConfigured(true) {
            let model = AskHubModel(section: .home, service: service(store, hub: hub, apple: FakeApple(nil)),
                                    apply: { _ in
                                        for await _ in gate.stream { break }
                                        return .done("Example done.")
                                    })
            model.send("Move the insurance")
            for _ in 0..<200 where model.isAsking { try await Task.sleep(for: .milliseconds(10)) }
            guard case .answered(let outcome) = model.phase else {
                Issue.record("Expected an answer, got \(model.phase)")
                return
            }
            let action = try #require(outcome.result.actions.first)
            let applying = Task { await model.apply(action) }
            for _ in 0..<200 where !model.isApplying { try await Task.sleep(for: .milliseconds(5)) }
            #expect(model.isApplying)
            model.question = "Another question"
            #expect(!model.canSend)
            model.send()
            #expect(!model.isAsking)
            #expect(hub.sent.withLock { $0.count } == 1, "nothing new was asked")

            gate.continuation.yield()
            await applying.value
            #expect(model.state(of: action) == .finished(.done("Example done.")))
            #expect(model.canSend)
        }
    }
}

/// The Apple model choice, from flags only: no model is created or asked here. Private Cloud Compute
/// crashed Hub on the owner's iPhone (HubAIRouter.privateCloudAllowed), so it is off unless the build
/// switches it on, and any cloud failure but the quota falls back to the on-device model.
@Suite("Apple model routing")
struct AppleModelRoutingTests {
    @Test("Private Cloud Compute is off unless Info.plist sets the switch to a Boolean true")
    func switchReadsABoolean() {
        #expect(!HubAIRouter.privateCloudAllowed(in: nil))
        #expect(!HubAIRouter.privateCloudAllowed(in: [:]))
        #expect(!HubAIRouter.privateCloudAllowed(in: [HubAIRouter.privateCloudInfoKey: false]))
        #expect(!HubAIRouter.privateCloudAllowed(in: [HubAIRouter.privateCloudInfoKey: "YES"]))
        #expect(HubAIRouter.privateCloudAllowed(in: [HubAIRouter.privateCloudInfoKey: true]))
    }

    @Test("This build leaves the switch off, so Apple's answer never comes from the cloud model")
    func thisBuildIsOnDevice() {
        #expect(!HubAIRouter.privateCloudAllowed)
        #expect(HubAIRouter.appleModel()?.provider != .privateCloud)
    }

    @Test("With the switch off an available cloud model is skipped for the on-device one")
    func switchOff() {
        #expect(HubAIRouter.appleChoice(cloudAllowed: false, cloudAvailable: true, localAvailable: true) == .onDevice)
        #expect(HubAIRouter.appleChoice(cloudAllowed: false, cloudAvailable: true, localAvailable: false) == nil)
        #expect(HubAIRouter.appleChoice(cloudAllowed: false, cloudAvailable: false, localAvailable: false) == nil)
    }

    @Test("With the switch on the cloud model goes first while it reports available")
    func switchOn() {
        #expect(HubAIRouter.appleChoice(cloudAllowed: true, cloudAvailable: true, localAvailable: true) == .privateCloud)
        #expect(HubAIRouter.appleChoice(cloudAllowed: true, cloudAvailable: true, localAvailable: false) == .privateCloud)
        #expect(HubAIRouter.appleChoice(cloudAllowed: true, cloudAvailable: false, localAvailable: true) == .onDevice)
        #expect(HubAIRouter.appleChoice(cloudAllowed: true, cloudAvailable: false, localAvailable: false) == nil)
    }

    @Test("Any cloud failure but the quota retries on device; the quota is reported; nothing else retries")
    func afterAFailure() {
        typealias Step = HubAIRouter.AppleFailureStep
        func step(_ first: HubAIProvider, quota: Bool = false, cancelled: Bool = false, local: Bool = true) -> Step {
            HubAIRouter.step(afterFailureOf: first, quotaReached: quota, cancelled: cancelled, localAvailable: local)
        }
        #expect(step(.privateCloud) == .retryOnDevice, "an error that is not a PrivateCloudComputeLanguageModel.Error")
        #expect(step(.privateCloud, quota: true) == .reportQuota)
        #expect(step(.privateCloud, local: false) == .rethrow)
        #expect(step(.privateCloud, cancelled: true) == .rethrow)
        #expect(step(.onDevice) == .rethrow, "the on-device model has nothing to fall back to")
    }
}
