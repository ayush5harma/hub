import Foundation
import HubCore

/// The addresses a profile suggested, waiting on the connection screens. A file in the data folder rather
/// than the Keychain: saved there, an address would be where the next saved token goes.
struct HubProfileSuggestion: Codable, Equatable {
    var address: String?
    var sheetAddress: String?

    private static let fileName = BackupInventory.addressSuggestionFile

    static func file(in directory: URL) -> URL { directory.appendingPathComponent(fileName) }

    static func load(in directory: URL) -> HubProfileSuggestion? {
        (try? Data(contentsOf: file(in: directory))).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    @MainActor static var current: HubProfileSuggestion? {
        load(in: PlanStore.shared.mediaDirectory.deletingLastPathComponent())
    }
}

/// A picked profile folder copied into the app, with what was already refused while looking at it.
struct HubStagedProfile {
    let folder: URL
    let notes: [ProfileNote]
}

/// What the person is shown before anything changes. An import does what these lines say and nothing else.
struct HubProfilePreview: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        let label: String
        let value: String
    }
    var rows: [Row] = []
    var changes: [String] = []
    var kept: [String] = []
    var notImported: [ProfileNote] = []
    var importsSomething: Bool { !changes.isEmpty }
}

/// Brings a profile folder, or one plan update, into the app's own storage.
@MainActor struct HubProfileImport {
    let plan: PlanStore
    let cards: CardsStore
    let resumeDirectory: URL
    /// A connected hub or sheet keeps its address: a folder must not be able to point a saved token elsewhere.
    let hubConnected: Bool
    let sheetConnected: Bool
    let today: String

    static var app: HubProfileImport {
        HubProfileImport(plan: .shared, cards: .shared, resumeDirectory: ResumeFiles.directory,
                         hubConnected: !HubBridgeSettings.load().url.isEmpty, sheetConnected: LedgerModel.shared.isConnected,
                         today: HealthEngine.dateString(Date()))
    }

    private var directory: URL { plan.mediaDirectory.deletingLastPathComponent() }

    // MARK: reading the folder

    /// Copies the files Hub reads, and no others, into a folder of the app's own. The preview and the import
    /// both work from this copy, so what was shown is what goes in, even if the folder changes meanwhile.
    /// Coordinated, so a file still in iCloud Drive is downloaded first.
    nonisolated static func stage(_ picked: URL) throws -> HubStagedProfile {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("hub-profile-\(UUID().uuidString)", isDirectory: true)
        let limits = ProfileLimits.standard
        var coordination: NSError?
        var failure: Error?
        var notes: [ProfileNote] = []
        NSFileCoordinator().coordinate(readingItemAt: picked, options: [], error: &coordination) { folder in
            do {
                var isFolder: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
                    throw ProfileError.notAFolder
                }
                try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: FileProtectionType.complete])
                let listed = ProfileFolder.list(folder, limits: limits)
                notes = listed.notes
                var total = 0
                for file in listed.files {
                    var inner: NSError?
                    var copyFailure: Error?
                    NSFileCoordinator().coordinate(readingItemAt: file.url, options: [], error: &inner) { url in
                        do {
                            total += try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                            guard total <= limits.totalBytes else { throw ProfileError.tooLarge }
                            let target = staged.appendingPathComponent(file.path)
                            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try FileManager.default.copyItem(at: url, to: target)
                        } catch { copyFailure = error }
                    }
                    if let copyFailure, copyFailure is ProfileError { throw copyFailure }
                    if inner != nil || copyFailure != nil {
                        notes.append(ProfileNote(path: file.path, reason: "Could not be read. If it is in iCloud Drive, download it and try again."))
                    }
                }
            } catch { failure = error }
        }
        if let error = coordination ?? failure {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return HubStagedProfile(folder: staged, notes: notes)
    }

    nonisolated static func read(_ staged: HubStagedProfile) throws -> ProfileFolder {
        do {
            var profile = try ProfileFolder.read(staged.folder)
            profile.add(notes: staged.notes)
            return profile
        } catch ProfileError.nothingToImport where !staged.notes.isEmpty {
            // Everything in it was refused before the copy: show why rather than "nothing there".
            var profile = ProfileFolder()
            profile.add(notes: staged.notes)
            return profile
        }
    }

    nonisolated static func discard(_ staged: HubStagedProfile) {
        try? FileManager.default.removeItem(at: staged.folder)
    }

    // MARK: what an import would do

    private struct Copy {
        let source: URL
        let target: URL
    }

    private struct Work {
        var copies: [Copy] = []
        var suggestion: HubProfileSuggestion?
        var cards: CardsWorkspace?
        var plan: PlanData?
        var preview = HubProfilePreview()
    }

    func preview(_ profile: ProfileFolder) -> HubProfilePreview { work(profile).preview }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

    private func work(_ profile: ProfileFolder) -> Work {
        var work = Work()
        let summary = profile.summary
        var changes: [String] = []
        var kept: [String] = []

        if let ready = profile.planForImport(today: today) {
            work.plan = ready.plan
            changes.append(plan.hasSavedPlan
                ? "Plan: the folder's, in place of the one on this \(HubDevice.phone) and everything typed into it. A copy is kept."
                : "Plan: the folder's, in place of what Hub shows now.")
            if ready.applied + ready.skipped > 0 {
                changes.append("Updates inside the plan file: \(ready.applied) matching, "
                    + "\(ready.skipped) not matching and left out.")
            }
        } else {
            kept.append("The plan on this \(HubDevice.phone).")
        }

        if let seed = profile.cards {
            let saved = exists(directory.appendingPathComponent("cards.json"))
            // Cards shown but never saved are the example's, and are not kept alongside real ones.
            let base = saved || cards.seedKind == .personal ? cards.workspace : CardsWorkspace()
            let next = base.seeded(with: seed)
            if next != base {
                work.cards = next
                let added = next.profiles.count - base.profiles.count
                if !saved && cards.seedKind == .example && !cards.workspace.profiles.isEmpty {
                    changes.append("Cards: \(added) from the folder, in place of the example cards.")
                } else {
                    var line = "Cards: \(added) added."
                    if !base.profiles.isEmpty {
                        line += " \(counted(base.profiles.count, "card")) already here \(base.profiles.count == 1 ? "stays" : "stay")."
                    }
                    changes.append(line)
                }
                let entries = next.transactions.count - base.transactions.count
                if entries > 0 { changes.append("Card charges listed in the folder: \(entries) added.") }
                let terms = next.maskTerms.count - base.maskTerms.count
                if terms > 0 { changes.append("Words to hide from statement text: \(terms) added.") }
            } else {
                kept.append("Your cards: the folder's cards are already here.")
            }
        } else {
            kept.append("Your cards.")
        }

        func files(_ list: [ProfileFile], into folder: URL, label: String) {
            guard !list.isEmpty else { return }
            let copies = list.map { Copy(source: $0.url, target: folder.appendingPathComponent($0.name)) }
            let replaced = copies.filter { exists($0.target) }.count
            work.copies += copies
            var line = "\(label): \(copies.count) added"
            if replaced > 0 {
                line += ", \(replaced) of them over \(replaced == 1 ? "a copy" : "copies") already on this \(HubDevice.phone)"
            }
            changes.append(line + ".")
        }
        files(profile.documents, into: BundledDocuments.documentsFolder(beside: plan.mediaDirectory), label: "Documents")
        files(profile.media, into: HouseMedia.folder(in: directory), label: "Videos and pictures")

        if !profile.resume.isEmpty {
            // With kept copies the résumé page rewrites resume.tex and resume.pdf from its own list, so new
            // ones written under it would vanish at the next launch.
            let hasCopies = exists(resumeDirectory.appendingPathComponent("index.json"))
            let wanted = profile.resume.filter { !hasCopies || !$0.name.hasPrefix("resume.") }
            let copies = wanted.map { Copy(source: $0.url, target: resumeDirectory.appendingPathComponent($0.name)) }
            work.copies += copies
            if hasCopies {
                kept.append("Your résumé and its saved copies.")
                if !copies.isEmpty { changes.append("Résumé notes: updated from the folder.") }
            } else {
                changes.append(copies.contains { exists($0.target) } ? "Résumé: the folder's, in place of yours." : "Résumé: added.")
            }
        }

        var suggestion = HubProfileSuggestion.load(in: directory) ?? HubProfileSuggestion()
        let before = suggestion
        if let address = profile.connection?.address {
            if hubConnected {
                kept.append("The hub address: this \(HubDevice.phone) is already connected to a hub.")
            } else {
                suggestion.address = address.absoluteString
                changes.append("Hub connection: \(address.host() ?? "the address") filled in. The token is yours to type.")
            }
        }
        if let sheet = profile.connection?.sheetAddress {
            if sheetConnected {
                kept.append("The shared sheet: this \(HubDevice.phone) is already connected to one.")
            } else {
                suggestion.sheetAddress = sheet.absoluteString
                changes.append("Shared sheet: address filled in. Connecting it is up to you.")
            }
        }
        if suggestion != before { work.suggestion = suggestion }
        kept.append("Photos, settings, saved tokens and passwords.")

        var rows = [
            ("plan", "Plan", summary.hasPlan
                ? "1, \(summary.roadmapItems) roadmap item\(summary.roadmapItems == 1 ? "" : "s")" : "none"),
            ("cards", "Cards", "\(summary.cards)"),
            ("documents", "Documents", "\(summary.documents.count)"),
            ("media", "Videos and pictures", "\(summary.media.count)"),
            ("resume", "Résumé", summary.resume.isEmpty ? "no" : "yes"),
            ("hub", "Hub address", summary.hubHost ?? "no"),
        ]
        if !summary.updates.isEmpty { rows.append(("updates", "Plan updates", "\(summary.updates.count)")) }
        work.preview = HubProfilePreview(rows: rows.map { HubProfilePreview.Row(id: $0.0, label: $0.1, value: $0.2) },
                                         changes: changes, kept: kept, notImported: profile.notes)
        return work
    }

    // MARK: importing

    /// Does what the preview said. Everything that will be overwritten is copied aside first, and a step that
    /// fails puts back what the earlier ones changed. The plan goes last, through the plan import.
    @discardableResult func apply(_ profile: ProfileFolder) throws -> HubProfilePreview {
        let work = work(profile)
        let manager = FileManager.default
        let safety = directory.appendingPathComponent("before-profile-import", isDirectory: true)
        // One copy only: older ones would pile up and go into every backup.
        try? manager.removeItem(at: safety)
        try manager.createDirectory(at: safety, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.complete])

        /// Where each file that may change was copied, or nil for one that was not there.
        var changed: [(target: URL, copy: URL?)] = []
        func keep(_ target: URL, as name: String) throws {
            var copy: URL?
            var isFolder: ObjCBool = false
            if manager.fileExists(atPath: target.path, isDirectory: &isFolder), !isFolder.boolValue {
                let saved = safety.appendingPathComponent(name)
                try manager.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: target, to: saved)
                copy = saved
            }
            changed.append((target, copy))
        }

        func undo() {
            for (target, copy) in changed.reversed() {
                var isFolder: ObjCBool = false
                if manager.fileExists(atPath: target.path, isDirectory: &isFolder), !isFolder.boolValue {
                    try? manager.removeItem(at: target)
                }
                if let copy { try? manager.copyItem(at: copy, to: target) }
            }
            cards.reload()
        }

        do {
            if plan.hasSavedPlan { try manager.copyItem(at: directory.appendingPathComponent("plan.json"), to: safety.appendingPathComponent("plan.json")) }
            for file in work.copies {
                try manager.createDirectory(at: file.target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                try keep(file.target, as: "\(file.target.deletingLastPathComponent().lastPathComponent)/\(file.target.lastPathComponent)")
                try? manager.removeItem(at: file.target)
                try manager.copyItem(at: file.source, to: file.target)
                try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                          ofItemAtPath: file.target.path)
            }
            if let suggestion = work.suggestion {
                let target = HubProfileSuggestion.file(in: directory)
                try keep(target, as: target.lastPathComponent)
                try JSONEncoder().encode(suggestion).write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            if let next = work.cards {
                try keep(directory.appendingPathComponent("cards.json"), as: "cards.json")
                try cards.replace(with: next)
            }
            if let incoming = work.plan {
                let file = safety.appendingPathComponent("incoming-plan.json")
                try JSONEncoder().encode(incoming).write(to: file, options: [.atomic, .completeFileProtection])
                defer { try? manager.removeItem(at: file) }
                try plan.importPlan(from: file)
            }
        } catch {
            undo()
            throw error
        }
        // The résumé page reads its folder once; without this an imported résumé shows at the next launch.
        if resumeDirectory == ResumeFiles.directory { ResumeStore.shared.reload() }
        return work.preview
    }

    // MARK: one plan update

    /// Runs one update against the plan as it is now. Only an applied one is saved, after a copy of the plan.
    func apply(_ update: PlanUpdate) throws -> PlanUpdate.Outcome {
        let outcome = update.run(on: plan.data, today: today)
        guard case .applied(let next) = outcome else { return outcome }
        let before = plan.data
        try JSONEncoder().encode(before).write(to: directory.appendingPathComponent("before-plan-update.json"),
                                               options: [.atomic, .completeFileProtection])
        let saved = plan.lastSaved
        plan.data = next
        // A store that cannot write keeps its old date; showing the change as made would be wrong.
        guard plan.lastSaved != saved else {
            let why = plan.persistenceMessage ?? "The plan could not be saved."
            plan.data = before
            throw StoreError.message("Nothing was changed. \(why)")
        }
        return outcome
    }
}
