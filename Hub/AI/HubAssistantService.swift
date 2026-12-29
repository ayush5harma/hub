import HubCore
import Foundation
import FoundationModels

/// Ask Hub's answer in Apple's typed generation: the same fields as the hub's `assistant` result,
/// so both providers go through one validation (HubAssistantValidator).
@Generable(description: "Hub's answer to the user's question, with any changes they asked for")
struct HubAssistantGenerated {
    @Guide(description: "The answer, plain text, at most a few sentences, only from the context")
    var answer: String
    @Guide(description: "Proposed changes; empty unless the owner asked for a change", .maximumCount(8))
    var actions: [HubAssistantGeneratedAction]

    var reply: HubAssistantReply {
        HubAssistantReply(answer: answer, actions: actions.map(\.proposed))
    }
}

@Generable(description: "One proposed change, with only the fields its kind needs")
struct HubAssistantGeneratedAction {
    @Guide(description: "One of the allowed action kinds named in the instructions")
    var kind: String
    @Guide(description: "One line: why this change")
    var why: String
    var title: String?
    @Guide(description: "YYYY-MM-DD or YYYY-MM-DDTHH:MM")
    var due: String?
    var notes: String?
    var reminderID: String?
    @Guide(description: "YYYY-MM-DD or YYYY-MM-DDTHH:MM")
    var start: String?
    @Guide(description: "YYYY-MM-DD or YYYY-MM-DDTHH:MM")
    var end: String?
    var eventID: String?
    var todoID: String?
    var itemName: String?
    var category: String?
    var budgetINR: Double?
    var needs: String?
    var interestID: String?
    @Guide(description: "YYYY-MM-DD")
    var paidOn: String?

    var proposed: HubProposedAction {
        HubProposedAction(kind: kind, why: why, title: title, due: due, notes: notes, reminderID: reminderID, start: start,
                          end: end, eventID: eventID, todoID: todoID, itemName: itemName, category: category,
                          budgetINR: budgetINR, needs: needs, interestID: interestID, paidOn: paidOn)
    }
}

/// Apple's side of Ask Hub behind a protocol, so unit tests never call a real model.
protocol HubAppleAssistant: Sendable {
    /// Which Apple model would answer now, or nil.
    func provider() -> HubAIProvider?
    func unavailableReason() -> String
    func answer(instructions: String, prompt: String) async throws -> (HubAssistantReply, HubAIProvider)
}

/// The real one: HubAIRouter's Apple model (on device unless the build allows Private Cloud Compute).
struct HubAppleFoundationAssistant: HubAppleAssistant {
    func provider() -> HubAIProvider? { HubAIRouter.appleModel()?.provider }
    func unavailableReason() -> String { HubAIRouter.appleUnavailableReason() }
    func answer(instructions: String, prompt: String) async throws -> (HubAssistantReply, HubAIProvider) {
        let (generated, provider) = try await HubAIRouter.generateWithApple(HubAssistantGenerated.self, instructions: instructions,
                                                                           prompt: prompt)
        return (generated.reply, provider)
    }
}

/// Ask Hub: builds the section digest, asks the hub's Claude when
/// the hub is set up and runs `assistant`, else Apple's models, and checks the reply against the
/// plan. Nothing here changes data: actions come back as cards the owner applies one by one.
@MainActor
final class HubAssistantService {
    struct Outcome: Equatable {
        var result: HubAssistantResult
        var provider: HubAIProvider
        /// Said when the hub was tried and Apple answered instead.
        var note: String?
    }

    static let jobType = "assistant"

    private let store: PlanStore
    private let cards: CardsStore?
    private let reminders: @MainActor () -> LinkedReminderTable
    private let makeBridge: @MainActor () throws -> any HubBridging
    private let apple: any HubAppleAssistant
    private let now: () -> Date
    private let eventCalendar: @MainActor (HubConnections) -> String?

    init(store: PlanStore = .shared, cards: CardsStore? = .shared,
         reminders: @escaping @MainActor () -> LinkedReminderTable = { LinkedReminderStore.shared.table },
         makeBridge: @escaping @MainActor () throws -> any HubBridging = { try HubBridgeSettings.makeClient() },
         apple: any HubAppleAssistant = HubAppleFoundationAssistant(), now: @escaping () -> Date = Date.init,
         eventCalendar: @escaping @MainActor (HubConnections) -> String? = { HubScheduleService.shared.newEventCalendarTitle($0) }) {
        self.store = store; self.cards = cards; self.reminders = reminders; self.makeBridge = makeBridge
        self.apple = apple; self.now = now; self.eventCalendar = eventCalendar
    }

    /// `allowActions` false asks for an answer only (Siri, which cannot show an action card).
    func ask(section: HubAssistantSection, question: String, allowActions: Bool = true,
             progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Outcome {
        let asked = now()
        let today = HealthEngine.dateString(asked)
        let actions = allowActions ? section.allowedActions : []
        // Checked first so an empty question never costs a health check.
        _ = try HubAssistantRequest.make(section: section, question: question, today: today, context: "", actions: actions)
        let table = reminders()
        let plan = store.data
        var targets = HubAssistantTargets(plan: plan, reminders: table)
        // A card names the calendar the event will go to; only this device knows its title.
        if actions.contains(.createEvent) { targets.eventCalendarTitle = eventCalendar(store.connections) }

        var hubFailure: String?
        let bridge = try? makeBridge()
        progress("Checking your Hub…")
        if let bridge, await HubAIRouter.hubRuns(Self.jobType, bridge: bridge) {
            let request = try HubAssistantRequest.make(section: section, question: question, today: today,
                                                       context: digest(section, plan: plan, table: table, today: today, now: asked,
                                                                       budget: HubAssistantDigest.hubBudget),
                                                       actions: actions)
            progress("Asking Claude via your Hub…")
            do {
                let reply = try await bridge.assistant(request) { _ in }
                return Outcome(result: try validate(reply, actions: actions, targets: targets, today: today, now: asked), provider: .hub)
            } catch is CancellationError {
                throw CancellationError()
            } catch HubBridgeError.stillRunning(let jobId, _) {
                await bridge.discardJob(jobId)
                hubFailure = "Your Hub did not answer within 2 minutes."
            } catch let error as HubAssistantError {
                hubFailure = "Your Hub's answer could not be used: \(error.localizedDescription)"
            } catch {
                hubFailure = "Your Hub could not answer: \(error.localizedDescription)"
            }
        }

        guard let appleProvider = apple.provider() else {
            throw HubAIError.noProvider([hubFailure, apple.unavailableReason()].compactMap { $0 }.joined(separator: " "))
        }
        let budget = appleProvider == .privateCloud ? HubAssistantDigest.privateCloudBudget : HubAssistantDigest.onDeviceBudget
        let request = try HubAssistantRequest.make(section: section, question: question, today: today,
                                                   context: digest(section, plan: plan, table: table, today: today, now: asked, budget: budget),
                                                   actions: actions)
        progress("Asking \(appleProvider.label)…")
        let (reply, provider) = try await apple.answer(
            instructions: HubAssistantPrompt.instructions(section: section, today: today, actions: actions),
            prompt: HubAssistantPrompt.prompt(question: request.question, context: request.context))
        let result: HubAssistantResult
        do { result = try validate(reply, actions: actions, targets: targets, today: today, now: asked) } catch {
            throw HubAIError.invalidAnswer(error.localizedDescription)
        }
        return Outcome(result: result, provider: provider, note: hubFailure.map { "\($0) \(provider.label) answered instead." })
    }

    /// "Update with AI" (HubUpdate.swift): the pasted text to the hub's Claude, and its reply checked against the
    /// plan. Hub only, with no Apple fallback: Apple's typed answer has none of the money fields. Every failure is
    /// a HubUpdateProblem, in the owner's words.
    func update(_ page: HubUpdatePage, pasted: String,
                progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> HubAssistantResult {
        let asked = now()
        let today = HealthEngine.dateString(asked)
        let plan = store.data
        let targets = HubAssistantTargets(plan: plan, reminders: nil)
        let bridge: any HubBridging
        do { bridge = try makeBridge() } catch { throw HubUpdateProblem.notConnected }
        do {
            progress("Checking your Hub…")
            let health = try await bridge.health()
            guard health.ok, (health.types ?? []).contains(Self.jobType) else { throw HubUpdateProblem.needsUpdate }
            let request = try HubAssistantRequest.update(
                page, pasted: pasted, today: today,
                context: HubAssistantDigest.updates(plan: plan, today: today, now: asked))
            progress("Asking Claude via your Hub…")
            let reply = try await bridge.assistant(request) { _ in }
            return try validate(reply, actions: page.actions, targets: targets, today: today, now: asked)
        } catch is CancellationError {
            throw CancellationError()
        } catch let problem as HubUpdateProblem {
            throw problem
        } catch HubBridgeError.stillRunning(let jobId, _) {
            await bridge.discardJob(jobId)
            throw HubUpdateProblem.failed("Your hub did not answer in time. Try again.")
        } catch let error as HubBridgeError {
            throw HubUpdateProblem(error)
        } catch {
            throw HubUpdateProblem.failed("Your hub's answer could not be used. Try again.")
        }
    }

    private func digest(_ section: HubAssistantSection, plan: PlanData, table: LinkedReminderTable, today: String,
                        now: Date, budget: Int) -> String {
        HubAssistantDigest.build(section, plan: plan, cards: cards?.workspace.settled(through: store.financeWorkspace.cardsSettledThrough), catalog: cards?.catalog, reminders: table,
                                 today: today, now: now, budget: budget)
    }

    /// A time must be later than when the question was asked, not only on a day from today on.
    private func validate(_ reply: HubAssistantReply, actions: [HubActionKind], targets: HubAssistantTargets,
                          today: String, now: Date) throws -> HubAssistantResult {
        try HubAssistantValidator.validate(reply, allowed: actions, targets: targets, today: today, now: now)
    }
}

/// Why an update could not be asked for or saved. The hub's own words are never shown.
enum HubUpdateProblem: LocalizedError, Equatable {
    case notConnected
    case needsUpdate
    case failed(String)

    init(_ error: HubBridgeError) {
        switch error {
        case .notConfigured, .insecureURL: self = .notConnected
        case .appEndpointsMissing: self = .needsUpdate
        // A hub from before this feature answers 400 "input.pasted is not a field of assistant" or
        // "input.actions[0] is not an action kind" (bridge/app-jobs.js, read 26 Dec 2026).
        case .rejected(let why) where why.contains("not an action kind") || why.contains("pasted is not a field"):
            self = .needsUpdate
        case .rejected: self = .failed("Your hub could not take this. Try again.")
        case .unauthorized, .forbidden: self = .failed("Your hub did not accept this app's token. Check it in Settings.")
        case .busy: self = .failed("Your hub is busy. Try again in a minute.")
        case .unreachable, .redirected, .server:
            self = .failed("Your hub could not be reached. Check the connection and try again.")
        case .jobGone, .jobFailed, .invalidResponse, .stillRunning: self = .failed("Your hub could not finish this. Try again.")
        }
    }

    var message: String {
        switch self {
        case .notConnected: "Connect your hub in Settings."
        case .needsUpdate: "Your hub needs updating."
        case .failed(let message): message
        }
    }

    var errorDescription: String? { message }
    var opensSettings: Bool { self == .notConnected }
}
