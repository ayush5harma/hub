import Foundation
import Observation
import HubCore

/// cards.json: the owner's cards, statements, transactions and approved rule overrides.
/// It sits beside plan.json in the same directory with
/// the same file protection, and this store never reads or writes plan.json.
@MainActor @Observable
final class CardsStore {
    static let shared = CardsStore(directory: CardsStore.launchDirectory(), onSaved: { PlanStore.shared.publishWidget() })

    enum SeedKind: Equatable { case personal, example, empty }

    private(set) var workspace: CardsWorkspace
    let catalog: CardRulesCatalog
    private(set) var seedKind: SeedKind = .empty
    var persistenceMessage: String?
    private(set) var lastSaved: Date?
    /// Why the saved cards cannot be used; while set, nothing is written.
    private(set) var recovery: String?
    private var recoveryBlocked = false
    private var stateURL: URL
    private let homeStateURL: URL
    private let homePolicy: HubSeedPolicy
    private var policy: HubSeedPolicy
    private let encoder: JSONEncoder
    private let onSaved: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - directory: where cards.json lives; the app passes plan.json's directory.
    ///   - seed: the seed and whether it is personal; nil reads what `policy` names.
    init(directory: URL? = nil, seed: (seed: CardsSeed, isPersonal: Bool)? = nil, catalog: CardRulesCatalog? = nil,
         policy: HubSeedPolicy? = nil, onSaved: (@MainActor () -> Void)? = nil) {
        let base = directory ?? Self.defaultDirectory()
        let file = base.appendingPathComponent("cards.json")
        stateURL = file
        homeStateURL = file
        let policy = policy ?? PlanStore.launchPolicy
        homePolicy = policy
        self.policy = policy
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.onSaved = onSaved
        var catalogProblem: String?
        do { self.catalog = try catalog ?? CardRulesCatalog.bundled() } catch {
            self.catalog = CardRulesCatalog()
            catalogProblem = "The bundled card rules could not be read; rewards show as not known. \(error.localizedDescription)"
        }
        workspace = CardsWorkspace()
        load(seed: seed, note: catalogProblem)
    }

    private func load(seed: (seed: CardsSeed, isPersonal: Bool)? = nil, note: String? = nil) {
        recovery = nil; recoveryBlocked = false; lastSaved = nil
        var message = note
        func add(_ text: String) { message = message.map { $0 + " " + text } ?? text }
        var source: (seed: CardsSeed, isPersonal: Bool) = (CardsSeed(), false)
        var kind = SeedKind.empty
        do {
            source = try seed ?? Self.seed(for: policy)
            kind = source.isPersonal ? .personal : (source.seed.profiles.isEmpty ? .empty : .example)
        } catch {
            add("The cards inside this build of Hub could not be read, so none were added. \(error.localizedDescription)")
        }
        seedKind = kind

        var loaded: CardsWorkspace?
        let base = stateURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            if FileManager.default.fileExists(atPath: stateURL.path) {
                let restored = try JSONDecoder().decode(CardsWorkspace.self, from: Data(contentsOf: stateURL))
                let checked = Self.checked(restored)
                loaded = checked.workspace
                if let text = checked.message { add(text) }
            }
        } catch {
            if FileManager.default.fileExists(atPath: stateURL.path) {
                recoveryBlocked = true
                var kept = " A copy of them was made beside them."
                do {
                    let bytes = try Data(contentsOf: stateURL)
                    let copies = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
                    if !copies.contains(where: { $0.lastPathComponent.hasPrefix("unreadable-cards-") && (try? Data(contentsOf: $0)) == bytes }) {
                        try bytes.write(to: base.appendingPathComponent("unreadable-cards-\(UUID().uuidString).json"),
                                        options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    }
                } catch { kept = "" }
                recovery = "Your saved cards could not be read. They are kept as they are and nothing is written over them.\(kept) \(error.localizedDescription)"
                add(recovery!)
            } else {
                add("Local storage is unavailable. Card changes may not save. \(error.localizedDescription)")
            }
        }

        // Only the personal seed may extend a saved file: the example's fake cards exist for the
        // simulator and tests, and must never be merged into the owner's real cards. The example is
        // therefore shown from memory and only written once the owner changes something.
        let seeded: CardsWorkspace
        if let loaded {
            seeded = source.isPersonal ? loaded.seeded(with: source.seed) : loaded
        } else if recovery != nil {
            seeded = CardsWorkspace()
        } else {
            seeded = CardsWorkspace().seeded(with: source.seed)
        }
        workspace = seeded
        persistenceMessage = message
        let grew = loaded.map { $0 != seeded } ?? true
        // No widget refresh from here: the widget reads CardsStore.shared, which is still being built.
        if source.isPersonal && grew && message == nil { try? write(seeded, notify: false) }
    }

    /// Cards a personal build's seed added may still be only in memory: a launch with something to say
    /// about the saved file writes nothing. A backup copies files.
    func saveBeforeBackup() {
        guard seedKind == .personal, policy != .sample, recovery == nil else { return }
        let saved = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(CardsWorkspace.self, from: $0) }
        if saved != workspace { try? write(workspace, notify: false) }
    }

    /// The sample's cards, from the sample's own temporary folder.
    func showSample(in folder: URL) {
        stateURL = folder.appendingPathComponent("cards.json")
        policy = .sample
        load()
    }

    /// The first run's "Start fresh": no cards, written only where none are saved.
    func startBlank() throws {
        guard !FileManager.default.fileExists(atPath: stateURL.path) else { return }
        try write(CardsWorkspace())
        load()
    }

    /// Sets an unreadable cards file aside, never deleting it, and starts with none.
    func startEmpty() throws {
        if FileManager.default.fileExists(atPath: stateURL.path) {
            try FileManager.default.moveItem(at: stateURL, to: stateURL.deletingLastPathComponent()
                .appendingPathComponent("set-aside-cards-\(UUID().uuidString).json"))
        }
        recovery = nil; recoveryBlocked = false
        try write(CardsWorkspace())
        load()
    }

    /// The unreadable saved cards exactly as they are on disk.
    func exportSavedFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hub-saved-cards.json")
        try Data(contentsOf: stateURL).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// A file that decodes is the owner's data even when it fails validation, so it is always shown
    /// as saved: overrides that fail are set aside (kept in `quarantinedOverrides`, the bundled rules
    /// apply), and any other problem is reported. Nothing is written here; a later save that still
    /// fails validation is refused, so the file is never replaced by the seed.
    private static func checked(_ restored: CardsWorkspace) -> (workspace: CardsWorkspace, message: String?) {
        let (workspace, moved) = CardsValidation.quarantiningInvalidOverrides(restored)
        var notes: [String] = []
        if !moved.isEmpty {
            let names = moved.map { "\($0.productKey) (\($0.problem))" }.joined(separator: ", ")
            notes.append("Approved card rules that failed a check were set aside and the bundled rules apply: \(names).")
        }
        do { try CardsValidation.validate(workspace) } catch {
            notes.append("The saved cards have a problem: \(error.localizedDescription). They are shown as saved; a change that keeps the problem cannot be saved.")
        }
        return (workspace, notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// Reads cards.json again after a restore replaced it, always from the person's own folder.
    func reload() {
        stateURL = homeStateURL
        policy = homePolicy
        load()
    }

    // MARK: changes

    /// Applies a change, validates it and saves it atomically. The in-memory copy only changes
    /// when the save succeeds, so what the screen shows is what is on disk.
    func update(_ change: (CardsWorkspace) throws -> CardsWorkspace) throws {
        let next = try change(workspace)
        try write(next)
        workspace = next
    }

    func replace(with next: CardsWorkspace) throws { try update { _ in next } }

    func setChasing(_ milestoneId: String, chasing: Bool, cardId: String) throws {
        try update { ws in
            var copy = ws
            guard let i = copy.profiles.firstIndex(where: { $0.id == cardId }) else { return ws }
            var ids = copy.profiles[i].chasingMilestoneIds.filter { $0 != milestoneId }
            if chasing { ids.append(milestoneId) }
            copy.profiles[i].chasingMilestoneIds = ids
            return copy
        }
    }

    func setStoredPassword(_ stored: Bool, cardId: String) throws {
        try update { ws in
            var copy = ws
            guard let i = copy.profiles.firstIndex(where: { $0.id == cardId }) else { return ws }
            copy.profiles[i].hasStoredPassword = stored
            return copy
        }
    }

    func addManualTransaction(_ transaction: CardTransaction) throws {
        try update { ws in
            guard !ws.transactions.contains(where: { $0.id == transaction.id }) else {
                throw StoreError.message("This charge is already recorded for that card and date.")
            }
            var copy = ws
            copy.transactions.append(transaction)
            return copy
        }
    }

    func removeManualTransaction(id: String) throws {
        try update { $0.removingManualRow(id: id) }
    }

    /// The owner's category and route for a row. Marked as an owner edit, which a re-import of the
    /// row's statement keeps (Core's importer carries edited rows over by id).
    func editTransaction(id: String, category: CardCategory, paidVia: CardPaidVia?) throws {
        guard let row = workspace.transactions.first(where: { $0.id == id }),
              row.category != category || row.paidVia != paidVia else { return }
        try update { ws in
            var copy = ws
            guard let i = copy.transactions.firstIndex(where: { $0.id == id }) else { return ws }
            copy.transactions[i].category = category
            copy.transactions[i].paidVia = paidVia
            copy.transactions[i].ownerEdited = true
            return copy
        }
    }

    func setMaskTerms(_ terms: [String]) throws {
        try update { ws in
            var copy = ws
            copy.maskTerms = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return copy
        }
    }

    // MARK: derived

    func ruleSet(for profile: CardProfile) -> CardRuleSet? { workspace.ruleSet(for: profile.productKey, catalog: catalog) }

    var activeProfiles: [CardProfile] { workspace.profiles.filter(\.active) }

    // MARK: storage

    private func write(_ next: CardsWorkspace, notify: Bool = true) throws {
        guard !recoveryBlocked else { throw StoreError.message("Saving is blocked while the saved cards cannot be read.") }
        do {
            try CardsValidation.validate(next)
            try encoder.encode(next).write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            lastSaved = Date()
            persistenceMessage = nil
        } catch {
            persistenceMessage = "Card changes could not be saved. The previous saved cards are intact. \(error.localizedDescription)"
            throw error
        }
        if notify { onSaved?() }
    }

    static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(HubBuildConfig.dataFolderName, isDirectory: true)
    }

    /// plan.json's directory, except that a DEBUG build launched with -HubCardsEphemeral keeps
    /// cards.json in a fresh temporary directory, so UI tests start from the example seed every
    /// launch and never touch a simulator's saved cards.
    static func launchDirectory() -> URL {
        #if DEBUG
        if let sandbox = HubBackupService.sandboxDataDirectory { return sandbox }
        if ProcessInfo.processInfo.arguments.contains("-HubCardsEphemeral") || DemoSeed.isActive {
            return FileManager.default.temporaryDirectory.appendingPathComponent("cards-\(UUID().uuidString)", isDirectory: true)
        }
        #endif
        return defaultDirectory()
    }

    static func bundledSeed() -> (seed: CardsSeed, isPersonal: Bool) {
        (try? seed(for: PlanStore.launchPolicy)) ?? (CardsSeed(), false)
    }

    /// CardsPersonal.json when a personal build bundled it; otherwise the fictional example for the
    /// tests and the sample, and nothing for a person starting fresh. A damaged CardsPersonal.json is an
    /// error, not a reason to show invented cards.
    static func seed(for policy: HubSeedPolicy) throws -> (seed: CardsSeed, isPersonal: Bool) {
        if policy != .sample, let url = Bundle.main.url(forResource: "CardsPersonal", withExtension: "json") {
            let seed = try JSONDecoder().decode(CardsSeed.self, from: Data(contentsOf: url))
            try CardsValidation.validate(CardsWorkspace().seeded(with: seed))
            return (seed, true)
        }
        switch policy {
        case .example, .sample: return (try CardsSeed.bundledExample(), false)
        case .personal, .blank: return (CardsSeed(), false)
        }
    }
}
