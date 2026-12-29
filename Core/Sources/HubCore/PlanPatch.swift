import Foundation

/// Why a group did not apply. Carries places and field names, never a value from the plan or the group.
enum PlanPatchFailure: Error, Equatable {
    case checkFailed(number: Int, path: String)
    case noSuchPlace(path: String)
    case unknownOperation(String)
    case invalidResult(String)
}

/// A small RFC 6902 subset (test, replace, add, remove) over the plan's JSON, so a seed can
/// carry corrected facts without any value being written in code. A group applies atomically
/// and only if every `test` matches the saved plan; a mismatch means the owner edited those
/// fields on the phone, and their edit is never overwritten.
///
/// The plan is encoded without its nil optionals, so an absent key cannot be tested (a `test`
/// against it fails and the group is skipped) but can be `add`ed. An explicit null in an op value
/// is preserved and written as null.
public enum PlanPatchEngine {
    public struct Outcome: Sendable {
        public let plan: PlanData
        /// Groups decided in this run, in order.
        public let decided: [AppliedPatch]
    }

    /// Runs every group not yet in `appliedPatches`. Never throws: a group that cannot be
    /// applied is recorded as skipped. `pendingPatches` is cleared from the result.
    public static func apply(groups: [PlanPatchGroup], to plan: PlanData, today: String) -> Outcome {
        var current = plan
        var applied = plan.appliedPatches ?? []
        var decided: [AppliedPatch] = []
        for group in groups where !applied.contains(where: { $0.id == group.id }) {
            var result = PatchResult.skipped
            if let patched = patch(group, plan: current) {
                current = patched
                result = .applied
            }
            let record = AppliedPatch(id: group.id, result: result, date: today)
            applied.append(record)
            decided.append(record)
        }
        current.pendingPatches = nil
        if !decided.isEmpty { current.appliedPatches = applied }
        return Outcome(plan: current, decided: decided)
    }

    /// The patched plan, or nil when any op fails, the result no longer decodes, or it is invalid.
    static func patch(_ group: PlanPatchGroup, plan: PlanData) -> PlanData? {
        try? attempt(group, plan: plan).get()
    }

    /// The same run with the reason it stopped, so what a person is told and what is decided cannot differ.
    static func attempt(_ group: PlanPatchGroup, plan: PlanData) -> Result<PlanData, PlanPatchFailure> {
        var base = plan
        base.pendingPatches = nil
        guard let data = try? JSONEncoder().encode(base),
              var tree = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return .failure(.invalidResult("the saved plan could not be read"))
        }
        var checks = 0
        for op in group.ops {
            if op.op == "test" { checks += 1 }
            guard let next = run(op, on: tree) else {
                switch op.op {
                case "test": return .failure(.checkFailed(number: checks, path: op.path))
                case "replace", "add", "remove": return .failure(.noSuchPlace(path: op.path))
                default: return .failure(.unknownOperation(op.op))
                }
            }
            tree = next
        }
        do {
            let decoded = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(tree))
            try PlanValidation.validate(decoded)
            return .success(decoded.keepingSharing(of: plan, linksStand: true))
        } catch let error as DecodingError {
            return .failure(.invalidResult(ProfileFolder.describe(error)))
        } catch {
            return .failure(.invalidResult(error.localizedDescription))
        }
    }

    private static func run(_ op: PlanPatchOp, on tree: JSONValue) -> JSONValue? {
        guard let path = pointer(op.path) else { return nil }
        // A patch written before version 2 may still test the first stage by its old word.
        let old = JSONValue.string(PurchaseStage.firstMeetingWordBeforeVersion2)
        let tested = path.last == "stage" && op.value == old ? .string(PurchaseStage.meeting.rawValue) : op.value
        switch op.op {
        case "test":
            guard let expected = tested, let found = get(tree, path), found == expected else { return nil }
            return tree
        case "replace":
            guard let value = op.value, get(tree, path) != nil else { return nil }
            return set(tree, path, value, insert: false)
        case "add":
            guard let value = op.value else { return nil }
            return set(tree, path, value, insert: true)
        case "remove":
            return remove(tree, path)
        default:
            return nil
        }
    }

    /// RFC 6901: "" is the root, otherwise "/a/b" with ~1 for "/" and ~0 for "~".
    static func pointer(_ text: String) -> [String]? {
        if text.isEmpty { return [] }
        guard text.hasPrefix("/") else { return nil }
        return text.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map {
            $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
    }

    private static func index(_ token: String, count: Int, allowEnd: Bool) -> Int? {
        if allowEnd && token == "-" { return count }
        guard !token.isEmpty, token.allSatisfy(\.isNumber), token == "0" || !token.hasPrefix("0"),
              let i = Int(token), i < count || (allowEnd && i == count) else { return nil }
        return i
    }

    private static func get(_ tree: JSONValue, _ path: [String]) -> JSONValue? {
        guard let head = path.first else { return tree }
        let rest = Array(path.dropFirst())
        switch tree {
        case .object(let o): return o[head].flatMap { get($0, rest) }
        case .array(let a): return index(head, count: a.count, allowEnd: false).flatMap { get(a[$0], rest) }
        default: return nil
        }
    }

    /// Replaces (insert false) or adds (insert true) at the path. The parent must exist.
    private static func set(_ tree: JSONValue, _ path: [String], _ value: JSONValue, insert: Bool) -> JSONValue? {
        guard let head = path.first else { return value }
        let rest = Array(path.dropFirst())
        switch tree {
        case .object(var o):
            if rest.isEmpty { o[head] = value; return .object(o) }
            guard let child = o[head], let next = set(child, rest, value, insert: insert) else { return nil }
            o[head] = next
            return .object(o)
        case .array(var a):
            guard let i = index(head, count: a.count, allowEnd: insert && rest.isEmpty) else { return nil }
            if rest.isEmpty {
                if insert { a.insert(value, at: i) } else { a[i] = value }
                return .array(a)
            }
            guard let next = set(a[i], rest, value, insert: insert) else { return nil }
            a[i] = next
            return .array(a)
        default:
            return nil
        }
    }

    private static func remove(_ tree: JSONValue, _ path: [String]) -> JSONValue? {
        guard let head = path.first else { return nil }
        let rest = Array(path.dropFirst())
        switch tree {
        case .object(var o):
            guard let child = o[head] else { return nil }
            if rest.isEmpty { o[head] = nil; return .object(o) }
            guard let next = remove(child, rest) else { return nil }
            o[head] = next
            return .object(o)
        case .array(var a):
            guard let i = index(head, count: a.count, allowEnd: false) else { return nil }
            if rest.isEmpty { a.remove(at: i); return .array(a) }
            guard let next = remove(a[i], rest) else { return nil }
            a[i] = next
            return .array(a)
        default:
            return nil
        }
    }
}
