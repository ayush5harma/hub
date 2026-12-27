import HubCore
import Foundation
import Observation

/// The state of one "Update with AI" sheet: the pasted text, what the hub proposed, which of it is ticked,
/// and what was saved. Only `apply` and `undo` write to the plan.
@MainActor @Observable
final class HubUpdateModel {
    let page: HubUpdatePage
    var pasted = ""
    private(set) var status: String?
    private(set) var result: HubAssistantResult?
    private(set) var ticked: Set<Int> = []
    private(set) var problem: HubUpdateProblem?
    /// The one line that says what Apply (or Undo) did.
    private(set) var doneLine: String?
    private var undoRecord: HubUpdateUndo?
    @ObservationIgnored private let service: HubAssistantService
    @ObservationIgnored private let store: PlanStore
    @ObservationIgnored private var task: Task<Void, Never>?

    init(page: HubUpdatePage, service: HubAssistantService = HubAssistantService(), store: PlanStore = .shared) {
        self.page = page; self.service = service; self.store = store
    }

    var isAsking: Bool { status != nil }
    var isCut: Bool { HubAssistantRequest.isPasteCut(pasted) }
    var canSend: Bool { !isAsking && !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var changes: [HubAssistantAction] { result?.actions ?? [] }
    var canApply: Bool { doneLine == nil && !ticked.isEmpty }
    var applyTitle: String { "Apply " + HubUpdateModel.count(ticked.count) }
    var canUndo: Bool { undoRecord != nil }

    private static func count(_ changes: Int) -> String { "\(changes) change\(changes == 1 ? "" : "s")" }

    func send() {
        guard canSend else { return }
        task?.cancel()
        let text = pasted
        result = nil; problem = nil; doneLine = nil; undoRecord = nil; ticked = []
        status = "Getting ready…"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await service.update(page, pasted: text) { [weak self] line in
                    Task { @MainActor in
                        guard let self, self.isAsking else { return }
                        self.status = line
                    }
                }
                guard !Task.isCancelled else { return }
                result = answer
                ticked = Set(answer.actions.filter(\.startsTicked).map(\.id))
            } catch is CancellationError {
            } catch {
                problem = error as? HubUpdateProblem ?? .failed("Your hub could not finish this. Try again.")
            }
            status = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        status = nil
    }

    func toggle(_ id: Int) {
        guard doneLine == nil else { return }
        ticked.formSymmetricDifference([id])
    }

    /// All the ticked changes, or none of them.
    func apply() {
        guard canApply else { return }
        let chosen = changes.filter { ticked.contains($0.id) }
        let before = store.data
        do {
            let after = try before.applyingUpdates(chosen.map(\.change))
            store.data = after
            problem = nil
            if let failure = store.persistenceMessage {
                doneLine = failure
            } else {
                doneLine = "Saved \(Self.count(chosen.count)): \(Self.subjects(chosen))."
            }
            undoRecord = HubUpdateUndo(before: before, after: after)
        } catch let error as HubUpdateError {
            problem = .failed((error.errorDescription ?? "") + " Nothing was saved.")
        } catch {
            problem = .failed("These changes do not fit your plan. Nothing was saved.")
        }
    }

    func undo() {
        guard let undoRecord else { return }
        if let back = undoRecord.undone(store.data) {
            store.data = back
            doneLine = "Undone. Your plan is as it was."
        } else {
            doneLine = "Not undone: your money records have changed since."
        }
        self.undoRecord = nil
    }

    /// What was changed, by name, each once: "Insurance premium, bank balance and Example Midcap".
    private static func subjects(_ actions: [HubAssistantAction]) -> String {
        var names: [String] = []
        for action in actions {
            let name = switch action.change {
            case .setBankBalance: "bank balance"
            case .addRoadmapItem(let title, _, _, _, _, _), .addHolding(let title, _, _, _): title
            case .addLoanPrepayment: "a loan prepayment"
            default: action.target
            }
            if !names.contains(name) { names.append(name) }
        }
        guard let last = names.popLast() else { return "" }
        return names.isEmpty ? last : names.joined(separator: ", ") + " and " + last
    }
}
