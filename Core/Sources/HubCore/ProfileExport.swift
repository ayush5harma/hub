import Foundation

// Writes what is in the app back out as a profile folder, in the layout ProfileFolder reads and
// scripts/hub_profile.py checks, so the same folder can be imported on a new phone, built from with
// --profile, or edited by hand. The folder is not encrypted. Nothing from the Keychain is ever in it: no
// token, key or statement password; nor the sheet's sharing switches.

public struct ProfileExport: Sendable {
    /// The plan as it is saved now. Its ledger state is left out, as a bundled plan's is.
    public var plan: PlanData
    public var cards: CardsWorkspace
    public var settings = ProfileSettings()
    public var connection: ProfileConnection?
    /// Papers kept with the app, PDFs and videos; a video goes to media/.
    public var documents: [URL] = []
    public var media: [URL] = []
    /// The pictures the plan's repairs name (`photoNames(in:)`).
    public var photos: [URL] = []
    /// By the names of `ProfileFolder.resumeNames`.
    public var resume: [String: URL] = [:]
    /// Where index.json and versions/ are kept, when the résumé has kept copies.
    public var resumeFolder: URL?
    /// The name file a build made from a profile carries inside the app.
    public var builtInResumeName: URL?
    /// YYYY-MM-DD.
    public var today: String

    public init(plan: PlanData, cards: CardsWorkspace, today: String) {
        self.plan = plan; self.cards = cards; self.today = today
    }

    /// The time is in the name so a second export the same day does not meet the first: choosing "Replace"
    /// in Files left the mover open and the folder was never reported saved (simulator, 29 Dec 2026).
    public static func folderName(today: String, at time: Date = Date()) -> String {
        let clock = Calendar.current.dateComponents([.hour, .minute, .second], from: time)
        return "Hub profile \(today) " + String(format: "%02d%02d%02d", clock.hour ?? 0, clock.minute ?? 0, clock.second ?? 0)
    }

    /// The papers, and the walkthrough video, a plan names. Some may be only inside the app's build.
    public static func namedFiles(in plan: PlanData) -> [String] {
        var seen = Set<String>()
        return ((plan.homeStatus?.documents.compactMap(\.bundledFile) ?? [])
            + [plan.moveIn?.walkthrough?.file].compactMap { $0 })
            .filter { HomeDocument.isValidBundledFile($0) && seen.insert($0).inserted }
    }

    /// The repair photos a plan names; a picture no repair names is not something the app can show.
    public static func photoNames(in plan: PlanData) -> [String] {
        var seen = Set<String>()
        return (plan.snags + (plan.meetingPreparation?.recommendedSnags ?? [])).flatMap(\.photoNames)
            .filter { seen.insert($0).inserted }
    }

    /// Writes the folder at `root`, which must not exist yet, then reads it back as an import would.
    /// Returns what an import of it would not have: every one of them is something to tell the person.
    public func write(to root: URL, limits: ProfileLimits = .standard) throws -> [ProfileNote] {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        var notes: [ProfileNote] = []

        func url(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return url
        }
        func write(_ data: Data, _ path: String) throws { try data.write(to: url(path), options: .atomic) }
        func json(_ value: some Encodable, _ path: String) throws {
            let encoder = JSONEncoder()
            // As the plan file is shared, so a person can read and edit it.
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try write(try encoder.encode(value), path)
        }
        var taken = Set<String>()
        func copy(_ source: URL, _ path: String) throws {
            guard taken.insert(path).inserted else { return }
            do { try files.copyItem(at: source, to: url(path)) } catch {
                notes.append(ProfileNote(path: path, reason: "Could not be copied."))
            }
        }

        struct Head: Encodable { var format = ProfileFolder.formatName; var version = ProfileFolder.version; var updated: String }
        try json(Head(updated: today), "profile.json")

        var plan = plan
        plan.ledger = nil
        plan.pendingPatches = nil
        try PlanValidation.validate(plan)
        try json(plan, ProfileFolder.planPath)

        let seed = cards.profileSeed()
        if !cards.profiles.isEmpty || !cards.maskTerms.isEmpty || !cards.ruleOverrides.isEmpty
            || !cards.quarantinedOverrides.isEmpty {
            try json(seed, ProfileFolder.cardsPath)
        }
        if !settings.isEmpty { try json(settings, ProfileFolder.settingsPath) }

        for source in documents + media {
            let name = source.lastPathComponent
            let ext = (name as NSString).pathExtension.lowercased()
            if HouseWalkthrough.isValidFile(name) || ProfileFolder.imageExtensions.contains(ext) {
                try copy(source, "media/\(name)")
            } else if ext == "pdf" {
                try copy(source, "documents/\(name)")
            } else {
                notes.append(ProfileNote(path: "documents/\(name)", reason: "Not a PDF, a video or a picture."))
            }
        }
        for source in photos { try copy(source, "photos/\(source.lastPathComponent)") }

        for name in ProfileFolder.resumeNames {
            if let source = resume[name] { try copy(source, "resume/\(name)") }
        }
        // A name built into the app names only copies without their own. A name.txt names every copy, so
        // it is written only when no copy would lose its name to it.
        let builtIn = resume["name.txt"] == nil ? builtInResumeName.flatMap(ResumeFileName.firstLine) : nil
        let ownNames = try writeResumeHistory(unnamed: builtIn, copy: copy, write: write, notes: &notes)
        if builtIn != nil, !ownNames, resume["resume.tex"] != nil || resume["resume.pdf"] != nil, let file = builtInResumeName {
            try copy(file, "resume/name.txt")
        }

        var addresses: [String: String] = [:]
        addresses["address"] = connection?.address?.absoluteString
        addresses["sheetAddress"] = connection?.sheetAddress?.absoluteString
        if !addresses.isEmpty { try json(addresses, "hub/connection.json") }

        try write(Data(Self.readme(today: today).utf8), "README.md")

        notes += missing(from: taken)
        let read = try ProfileFolder.read(root, limits: limits)
        notes += read.notes.filter { !notes.contains($0) }
        return notes
    }

    /// The kept copies, without any whose files are gone: an import takes the list whole or not at all.
    /// Says whether any copy is called something other than `unnamed`, the name built into this app.
    private func writeResumeHistory(unnamed: String?, copy: (URL, String) throws -> Void,
                                    write: (Data, String) throws -> Void, notes: inout [ProfileNote]) throws -> Bool {
        guard let folder = resumeFolder,
              let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
              var library = try? JSONDecoder().decode(ResumeLibrary.self, from: data) else { return false }
        var ownNames = false
        if let unnamed {
            library.name(unnamedCopies: unnamed)
            var called = library
            called.name(every: unnamed)
            ownNames = called != library
        }
        func versions(_ kept: ResumeCopy) -> [URL] {
            [kept.hasTex ? "tex" : nil, kept.hasPDF ? "pdf" : nil].compactMap { $0 }
                .map { folder.appendingPathComponent("versions/\(kept.id).\($0)") }
        }
        func whole(_ kept: ResumeCopy) -> Bool { versions(kept).allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }
        guard let main = library.main, whole(main) else {
            notes.append(ProfileNote(path: ProfileFolder.resumeIndexPath,
                                     reason: "Earlier résumé copies are left out: the main copy's files are missing."))
            return ownNames
        }
        let broken = library.copies.filter { !whole($0) }
        for kept in broken { _ = library.delete(kept.id) }
        if !broken.isEmpty {
            notes.append(ProfileNote(path: ProfileFolder.resumeIndexPath, reason: broken.count == 1
                ? "One earlier résumé copy is left out: its file is missing."
                : "\(broken.count) earlier résumé copies are left out: their files are missing."))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(try encoder.encode(library), ProfileFolder.resumeIndexPath)
        for file in library.copies.flatMap(versions) {
            try copy(file, "\(ProfileFolder.resumeVersionsFolder)/\(file.lastPathComponent)")
        }
        return ownNames
    }

    /// Files the plan names that there was no copy of to write.
    private func missing(from written: Set<String>) -> [ProfileNote] {
        let papers = Self.namedFiles(in: plan)
            .map { (HouseWalkthrough.isValidFile($0) ? "media/" : "documents/") + $0 }
        let photos = Self.photoNames(in: plan).map { "photos/\($0)" }
        var seen = Set<String>()
        return (papers + photos).filter { !written.contains($0) && seen.insert($0).inserted }
            .map { ProfileNote(path: $0, reason: "The plan names it, and Hub holds no copy.") }
    }

    static func readme(today: String) -> String {
        """
        # Hub profile

        Format \(ProfileFolder.formatName), version \(ProfileFolder.version). Exported from Hub on \(today).

        This folder is not encrypted: anyone who can open it can read your plan. Keep it private and out of
        any git repository. A password backup from Hub is the protected copy.

        - profile.json: what this folder is.
        - plan/PersonalPlan.json: the plan.
        - cards/CardsPersonal.json: cards, statements, charges, approved card rules.
        - settings.json: your name and the areas switched off.
        - documents/, media/, photos/: papers, videos and pictures, repair photos.
        - resume/: the résumé, its facts, and earlier copies.
        - hub/connection.json: addresses only.

        Not here: saved passwords and tokens, the sheet's sharing switches, and other app settings.

        To use it: Hub > Settings > Backup & restore > Import a profile folder. To build an app with it
        on a Mac, add a build.json (see template/profile/README.md in Hub's source). Check an edited folder
        with: python3 scripts/hub_profile.py check <this folder>

        """
    }
}

/// What the export does with every part of what the app keeps. A new plan key, card key, data file or
/// setting is in none of these until someone decides, and ProfileExportTests fails until it is.
public enum ProfileExportInventory {
    public enum Rule: Equatable, Sendable {
        case exported(String)
        case leftOut(String)
    }

    /// `PlanData`'s stored properties.
    public static let planKeys: [String: Rule] = {
        var keys: [String: Rule] = [:]
        for key in ["schemaVersion", "title", "asOf", "propertyName", "propertyAddress", "mapURL", "meetingDate",
                    "advertisedPlotSqFt", "approvedPlotSqM", "inputs", "banks", "evidence", "holdings", "lots",
                    "tasks", "snags", "furniture", "payments", "decisionWorkspace", "financeWorkspace",
                    "healthWorkspace", "propertyReview", "homeStatus", "hubConnections", "meetingPreparation",
                    "moveIn", "insurance", "appliedPatches", "meetingNotes", "negotiationTarget", "maximumOffer",
                    "selectedBankID", "generalNotes"] {
            keys[key] = .exported(ProfileFolder.planPath)
        }
        keys["ledger"] = .leftOut("the shared sheet's switches and unsent changes belong to this phone")
        keys["pendingPatches"] = .leftOut("updates a build still has to run; a saved plan holds none")
        return keys
    }()

    /// `CardsWorkspace`'s stored properties.
    public static let cardKeys: [String: Rule] = [
        "schemaVersion": .exported(ProfileFolder.cardsPath),
        "profiles": .exported(ProfileFolder.cardsPath),
        "statements": .exported(ProfileFolder.cardsPath),
        "transactions": .exported(ProfileFolder.cardsPath),
        "ruleOverrides": .exported(ProfileFolder.cardsPath),
        "quarantinedOverrides": .exported(ProfileFolder.cardsPath),
        "maskTerms": .exported(ProfileFolder.cardsPath),
        "lastRulesRefresh": .exported(ProfileFolder.cardsPath),
        "seededIds": .leftOut("bookkeeping of what a bundled seed added here; an import records its own"),
        "removedRowIds": .leftOut("which typed rows are gone from here; the folder does not hold them"),
        "settledThrough": .leftOut("never saved with the cards; the plan holds it"),
    ]

    /// Names in the app's data folder and its Resume folder; one ending in "-" is a prefix.
    public static let dataEntries: [String: Rule] = [
        "plan.json": .exported(ProfileFolder.planPath),
        "cards.json": .exported(ProfileFolder.cardsPath),
        "set-aside-cards-": .leftOut("a damaged file, set aside"),
        "unreadable-cards-": .leftOut("a damaged file, set aside"),
        "Documents": .exported("documents/"),
        "Media": .exported("media/"),
        "PropertyPlan.jpg": .exported("media/"),
        "Photos": .exported("photos/"),
        "Resume": .exported("resume/"),
        "resume.tex": .exported("resume/"),
        "resume.pdf": .exported("resume/"),
        "facts.json": .exported("resume/"),
        "name.txt": .exported("resume/"),
        "index.json": .exported(ProfileFolder.resumeIndexPath),
        "versions": .exported(ProfileFolder.resumeVersionsFolder),
        BackupInventory.addressSuggestionFile: .exported("hub/connection.json"),
        "index-unreadable-": .leftOut("a damaged list, set aside"),
        "before-profile-import": .leftOut("the safety copy of the last import"),
        "incoming-plan.json": .leftOut("exists only while an import runs"),
        "before-plan-update.json": .leftOut("the safety copy of the last plan update"),
        "before-import-": .leftOut("a safety copy"),
        "before-reset-": .leftOut("a safety copy"),
        "before-upgrade-": .leftOut("a safety copy"),
        "unreadable-": .leftOut("a damaged file, set aside"),
        "set-aside-": .leftOut("a damaged file, set aside"),
        "HubScheduleBackups": .leftOut("copies of calendar entries before Hub changed them"),
    ]

    /// Every setting `BackupInventory` lists.
    public static let settingsKeys: [String: Rule] = {
        var keys: [String: Rule] = [
            "hub.profile.name": .exported(ProfileFolder.settingsPath),
            HubAreas.defaultsKey: .exported(ProfileFolder.settingsPath),
            "hub.summary.pins": .leftOut("no screen reads it any more"),
        ]
        for key in ["cards.statementTextShown", "hub.summary.dismissedAlerts", "hub.summary.dismissedSuggestions",
                    "hub.whatsNew.seenVersion", "hub.onboarding.seenVersion", "hub.loanRate.lastAutomaticLookup",
                    "hub.backup.restoreOffered", HubSetupStep.dismissedKey, AppUpdateKeys.automatic,
                    AppUpdateKeys.skippedVersion, "howToOpen-"] {
            keys[key] = .leftOut("what this phone has shown or put away; a backup carries it")
        }
        return keys
    }()
}
