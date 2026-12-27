import Foundation
import Observation
import HubCore

/// One field that differs between the current and the proposed rule set. nil means the field is not
/// stated on that side (added or removed).
struct CardRuleChange: Identifiable, Equatable {
    let path: [String]
    let old: String?
    let new: String?
    /// The nearest source the proposal cites for this field (an earn rule's, cap's, milestone's or fee's).
    let sourceUrl: String?
    var id: String { path.joined(separator: "/") }
    var label: String { path.joined(separator: " › ") }
}

/// A field-by-field diff of two rule sets. Lists of rules, milestones and fees are matched by id and
/// sources by URL, so a reordered list is not a change; anything else is compared by position.
enum CardRuleDiff {
    static func changes(from old: CardRuleSet?, to new: CardRuleSet) -> [CardRuleChange] {
        let before = old.map { flatten(json($0)) } ?? [:]
        let after = flatten(json(new))
        return Set(before.keys).union(after.keys).sorted { $0.joined(separator: "/") < $1.joined(separator: "/") }.compactMap { path in
            let a = before[path], b = after[path]
            guard a?.value != b?.value else { return nil }
            return CardRuleChange(path: path, old: a?.value, new: b?.value, sourceUrl: b?.source ?? a?.source)
        }
    }

    private static func json(_ set: CardRuleSet) -> Any {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? JSONSerialization.jsonObject(with: encoder.encode(set))) ?? [:]
    }

    private struct Leaf { let value: String; let source: String? }

    /// Field names that read badly as split words. "stacks: yes" does not say on top of what.
    static let fieldLabels = ["sourceUrl": "source", "stacks": "Stacks on top of base"]

    private static func flatten(_ value: Any, path: [String] = [], source: String? = nil) -> [[String]: Leaf] {
        switch value {
        case let dict as [String: Any]:
            let here = dict["sourceUrl"] as? String ?? source
            var out: [[String]: Leaf] = [:]
            for (key, entry) in dict {
                out.merge(flatten(entry, path: path + [fieldLabels[key] ?? words(key)], source: here)) { a, _ in a }
            }
            return out
        case let list as [Any]:
            if list.isEmpty { return [path: Leaf(value: "none", source: source)] }
            var out: [[String]: Leaf] = [:]
            for (i, element) in list.enumerated() {
                let dict = element as? [String: Any]
                let key = (dict?["id"] as? String) ?? (dict?["url"] as? String) ?? "\(i + 1)"
                out.merge(flatten(element, path: path + [key], source: source)) { a, _ in a }
            }
            return out
        case let number as NSNumber:
            let text = CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "yes" : "no") : CardText.number(number.doubleValue)
            return [path: Leaf(value: text, source: source)]
        case let text as String:
            return [path: Leaf(value: text, source: source)]
        default:
            return [:]
        }
    }

    /// "amountINR" -> "amount INR", "creditLagDays" -> "credit lag days": acronyms stay upper case.
    static func words(_ key: String) -> String {
        let chars = Array(key)
        var out = ""
        for (i, c) in chars.enumerated() {
            guard c.isUppercase else { out.append(c); continue }
            let startsWord = i + 1 < chars.count && chars[i + 1].isLowercase
            if i > 0 && (chars[i - 1].isLowercase || startsWord) { out.append(" ") }
            out.append(startsWord ? Character(c.lowercased()) : c)
        }
        return out
    }
}

/// The rules refresh: one terms job for the products the owner holds, then a proposal per card that
/// changes nothing until the owner approves it. Shared so a running job survives leaving the screen.
@MainActor @Observable
final class CardRulesRefresh {
    static let shared = CardRulesRefresh()
    static let cardKeyPattern = #"^[a-z0-9][a-z0-9-]{0,39}$"#

    private(set) var running = false
    private(set) var progress: HubJobProgress?
    private(set) var proposals: [TermsCardResult] = []
    var error: String?
    /// A terms job the hub was still working on at its deadline, left running until the owner keeps
    /// waiting or stops it.
    private(set) var waitingJob: String?
    private var waiting: (input: TermsJobInput, bridge: any HubBridging)?
    private var task: Task<Void, Never>?

    /// The terms job input, and the products that cannot be checked (no https source, or a key the
    /// hub refuses). At most 10 cards and 5 sources each, the hub's limits.
    static func termsInput(_ workspace: CardsWorkspace, catalog: CardRulesCatalog) -> (input: TermsJobInput?, skipped: [String]) {
        var cards: [TermsJobInput.Card] = []
        var skipped: [String] = []
        var seen = Set<String>()
        for profile in workspace.profiles where profile.active && !profile.isDebit && seen.insert(profile.productKey).inserted {
            let key = profile.productKey
            guard let rules = workspace.ruleSet(for: key, catalog: catalog),
                  key.range(of: cardKeyPattern, options: .regularExpression) != nil else { skipped.append(key); continue }
            let sources = rules.sources.map(\.url).filter { URL(string: $0)?.scheme == "https" }
            let issuer = rules.issuer.isEmpty ? profile.issuer : rules.issuer
            guard !sources.isEmpty, !issuer.isEmpty, cards.count < 10 else { skipped.append(key); continue }
            cards.append(.init(cardKey: key, issuer: issuer, product: rules.product.isEmpty ? profile.nickname : rules.product,
                               sources: Array(sources.prefix(5)), current: rules))
        }
        return (cards.isEmpty ? nil : TermsJobInput(cards: cards, model: "sonnet"), skipped)
    }

    func refresh(store: CardsStore, bridge: any HubBridging) {
        guard !running, waitingJob == nil, let input = Self.termsInput(store.workspace, catalog: store.catalog).input else { return }
        run(input, bridge: bridge, store: store) { try await bridge.extractTerms(input, progress: $0) }
    }

    /// Waits again for the terms job that was still running at its deadline.
    func keepWaiting(store: CardsStore) {
        guard !running, let jobId = waitingJob, let waiting else { return }
        waitingJob = nil
        let cards = waiting.input.cards.count
        run(waiting.input, bridge: waiting.bridge, store: store) { [bridge = waiting.bridge] in
            try await bridge.resumeTerms(jobId: jobId, cards: cards, progress: $0)
        }
    }

    /// Stops and deletes the terms job that was still running at its deadline.
    func stopWaiting() {
        guard let jobId = waitingJob, let bridge = waiting?.bridge else { return }
        waitingJob = nil
        waiting = nil
        error = nil
        Task { await bridge.discardJob(jobId) }
    }

    private func run(_ input: TermsJobInput, bridge: any HubBridging, store: CardsStore,
                     _ job: @escaping @Sendable (@escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult) {
        running = true
        error = nil
        progress = nil
        task = Task {
            defer { running = false; task = nil }
            do {
                let result = try await job { update in Task { @MainActor in self.progress = update } }
                waiting = nil
                let asked = Set(input.cards.map(\.cardKey))
                proposals = result.cards.filter { asked.contains($0.cardKey) }
                try? store.update { ws in
                    var copy = ws
                    copy.lastRulesRefresh = ISO8601DateFormatter().string(from: Date())
                    return copy
                }
            } catch is CancellationError {
            } catch {
                if case HubBridgeError.stillRunning(let jobId, _) = error {
                    waitingJob = jobId
                    waiting = (input, bridge)
                }
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel() }

    /// Why the proposal cannot be approved; empty when it can.
    func problems(_ proposal: TermsCardResult) -> [String] {
        guard let rules = proposal.ruleSet else { return ["The hub could not verify this card."] }
        var problems = CardsValidation.ruleSetProblems(rules)
        if rules.productKey != proposal.cardKey { problems.insert("The proposal is for \(rules.productKey), not \(proposal.cardKey).", at: 0) }
        return problems
    }

    func approve(_ proposal: TermsCardResult, store: CardsStore) throws {
        guard let rules = proposal.ruleSet, problems(proposal).isEmpty else { return }
        try store.update { $0.approving(rules, on: HealthEngine.dateString(Date())) }
        proposals.removeAll { $0.cardKey == proposal.cardKey }
    }

    func reject(_ proposal: TermsCardResult) {
        proposals.removeAll { $0.cardKey == proposal.cardKey }
    }

    func undo(_ productKey: String, store: CardsStore) throws {
        try store.update { $0.undoingOverride(for: productKey) }
    }
}
