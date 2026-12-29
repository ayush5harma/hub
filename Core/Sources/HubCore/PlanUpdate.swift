import Foundation

/// One plan update chosen from a file: a single patch group (profile folder, plan/updates/). It runs through
/// PlanPatchEngine like a bundled one, with one difference: a skipped run records nothing, because a person
/// chose it and may choose it again once the plan matches.
public struct PlanUpdate: Sendable {
    public let group: PlanPatchGroup

    public init(group: PlanPatchGroup) { self.group = group }

    public static func read(_ data: Data) throws -> PlanUpdate {
        guard data.count <= ProfileLimits.standard.updateBytes else { throw ProfileError.tooLarge }
        guard let group = try? JSONDecoder().decode(PlanPatchGroup.self, from: data),
              !group.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !group.ops.isEmpty else {
            throw ProfileError.notAnUpdate
        }
        return PlanUpdate(group: group)
    }

    /// How many places must still be as the update expects before anything changes.
    public var checks: Int { group.ops.filter { $0.op == "test" }.count }
    public var changes: Int { group.ops.count - checks }
    /// Every place it writes to, so what is shown does not rest on the summary its author wrote.
    public var places: [String] { group.ops.filter { $0.op != "test" }.map(\.path) }

    /// The parts of the app those places belong to.
    public var areas: [String] {
        let names = [
            "financeWorkspace": "Finance", "homeStatus": "Home", "healthWorkspace": "Health", "tasks": "To-dos",
            "moveIn": "Move-in shopping", "insurance": "Insurance", "snags": "Repairs", "furniture": "Furniture", "payments": "Payments",
            "inputs": "Purchase figures",
        ]
        var found: [String] = []
        for path in places {
            let top = PlanPatchEngine.pointer(path)?.first ?? ""
            let name = names[top] ?? (top.isEmpty ? "The whole plan" : top)
            if !found.contains(name) { found.append(name) }
        }
        return found
    }

    public enum Outcome: Sendable {
        case applied(PlanData)
        /// Why, naming places and fields only.
        case skipped(String)
        /// This phone decided an update with this id before.
        case alreadyDecided(AppliedPatch)
    }

    public func run(on plan: PlanData, today: String) -> Outcome {
        if let record = plan.appliedPatches?.first(where: { $0.id == group.id }) { return .alreadyDecided(record) }
        let outcome = PlanPatchEngine.apply(groups: [group], to: plan, today: today)
        if outcome.decided.first?.result == .applied { return .applied(outcome.plan) }
        guard case .failure(let failure) = PlanPatchEngine.attempt(group, plan: plan) else {
            return .skipped("It could not be applied.")
        }
        switch failure {
        case .checkFailed(let number, let path):
            return .skipped("Check \(number) of \(checks) does not match: \(path) is not what the update expects. "
                + "It may have been changed on this \(HubDevice.phone).")
        case .noSuchPlace(let path): return .skipped("The plan has nothing at \(path).")
        case .unknownOperation(let name): return .skipped("Hub does not know the operation \"\(name)\".")
        case .invalidResult(let why): return .skipped("The plan would not be valid afterwards: \(why)")
        }
    }
}
