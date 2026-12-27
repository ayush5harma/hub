import HubCore
import Foundation
import Observation

/// The state of one Ask Hub sheet: the question, the answer and each card's progress.
@MainActor @Observable
final class AskHubModel {
    enum Phase: Equatable {
        case idle
        case asking(String)
        case answered(HubAssistantService.Outcome)
        /// `needsConnection` adds the link to Hub connection: nothing could answer.
        case failed(String, needsConnection: Bool)
    }

    enum CardState: Equatable {
        case pending, applying, skipped
        case finished(HubActionOutcome)
    }

    let section: HubAssistantSection
    var question = ""
    private(set) var phase: Phase = .idle
    private(set) var cards: [Int: CardState] = [:]
    @ObservationIgnored private let service: HubAssistantService
    @ObservationIgnored private let apply: @MainActor (HubAssistantAction) async -> HubActionOutcome
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts answers. Card ids are positions (0-7) and repeat from one answer to the next, so a
    /// result is written only to the answer whose card was applied.
    @ObservationIgnored private var answerNumber = 0

    init(section: HubAssistantSection, service: HubAssistantService = HubAssistantService(),
         apply: @escaping @MainActor (HubAssistantAction) async -> HubActionOutcome = { await HubActionRunner.apply($0) }) {
        self.section = section
        self.service = service
        self.apply = apply
    }

    var isAsking: Bool { if case .asking = phase { true } else { false } }
    /// True while a card's change is being made; a new question waits for it.
    var isApplying: Bool { cards.values.contains(.applying) }
    var canSend: Bool { !isAsking && !isApplying && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Suggested questions for the section: what it holds, and one change it can make.
    var suggestions: [String] { Self.suggestions(for: section) }

    static func suggestions(for section: HubAssistantSection) -> [String] {
        switch section {
        case .summary:
            ["What needs me this week?", "What is overdue?", "What money goes out this month?"]
        case .home:
            ["What's due this week?", "Move the next follow-up to Friday", "Is any loan interest unpaid?",
             "What's left on the move-in list?"]
        case .finance:
            ["How much loan interest is due this month?", "What money goes out in the next 30 days?",
             "Which card payments are due soon?", "Mark last month's interest paid today"]
        case .health:
            ["What's today's plan?", "Which day of the sprint is it?", "When is the next checkpoint?",
             "Move the next checkpoint to Saturday"]
        case .moveIn:
            ["What's left to buy?", "How much of the budget is spent?", "Add a microwave to the kitchen list"]
        }
    }

    func send(_ text: String? = nil) {
        if let text { question = text }
        guard canSend else { return }
        task?.cancel()
        let asked = question
        answerNumber += 1
        cards = [:]
        phase = .asking("Getting ready…")
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let outcome = try await service.ask(section: section, question: asked) { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.isAsking else { return }
                        self.phase = .asking(status)
                    }
                }
                guard !Task.isCancelled else { return }
                cards = Dictionary(uniqueKeysWithValues: outcome.result.actions.map { ($0.id, CardState.pending) })
                phase = .answered(outcome)
            } catch is CancellationError {
                phase = .idle
            } catch let error as HubAIError {
                if case .noProvider = error { phase = .failed(error.localizedDescription, needsConnection: true) }
                else { phase = .failed(error.localizedDescription, needsConnection: false) }
            } catch {
                phase = .failed(error.localizedDescription, needsConnection: false)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if isAsking { phase = .idle }
    }

    func state(of action: HubAssistantAction) -> CardState { cards[action.id] ?? .pending }

    func apply(_ action: HubAssistantAction) async {
        guard state(of: action) == .pending else { return }
        let answer = answerNumber
        cards[action.id] = .applying
        let outcome = await apply(action)
        guard answer == answerNumber else { return }
        cards[action.id] = .finished(outcome)
    }

    func skip(_ action: HubAssistantAction) {
        guard state(of: action) == .pending else { return }
        cards[action.id] = .skipped
    }
}
