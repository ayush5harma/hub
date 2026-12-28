import Foundation
import HubCore

/// Gathers what the app keeps and has `ProfileExport` write it as a profile folder. Reads only: nothing here
/// changes a store.
@MainActor struct HubProfileExport {
    let plan: PlanStore
    let cards: CardsStore
    let resume: ResumeStore
    var seed: ResumeSeed = .launch
    var settings: UserDefaults = .standard
    /// The addresses in use; empty or nil where there is no connection. Never a token or a key.
    var hubAddress: String
    var sheetAddress: String?
    var today: String

    static var app: HubProfileExport {
        HubProfileExport(plan: .shared, cards: .shared, resume: .shared, hubAddress: HubBridgeSettings.load().url,
                         sheetAddress: LedgerModel.shared.connectedAddress, today: HealthEngine.dateString(Date()))
    }

    /// Why nothing can be exported now, or nil.
    var refusal: String? {
        if plan.isSample { return "This is the sample, not your data. Leave the sample, then export." }
        if plan.recovery != nil || cards.recovery != nil {
            return "Hub could not read a saved file, so there is nothing sound to export. Restore a backup first."
        }
        return nil
    }

    private var directory: URL { plan.mediaDirectory.deletingLastPathComponent() }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func files(in folder: URL) -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        return found.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func gather() -> ProfileExport {
        // The example cards a launch shows before any are saved are nobody's, except beside the example plan.
        let ownCards = exists(directory.appendingPathComponent("cards.json")) || cards.seedKind == .personal || plan.showsExample
        var export = ProfileExport(plan: plan.data, cards: ownCards ? cards.workspace : CardsWorkspace(), today: today)

        let media = plan.mediaDirectory
        // Besides what the folders hold, what the plan names may be only inside a build made from a profile.
        // The writer keeps the first of two files with one name, so the copy on the phone goes first.
        export.documents = files(in: BundledDocuments.documentsFolder(beside: media))
            + ProfileExport.namedFiles(in: plan.data).compactMap { BundledDocuments.url(for: $0, mediaFolder: media) }
        export.media = files(in: media) + [HouseMedia.sitePlan(mediaFolder: media)].compactMap { $0 }
        export.photos = ProfileExport.photoNames(in: plan.data).compactMap { plan.photoURL($0) }.filter(exists)

        for name in ProfileFolder.resumeNames {
            let url = resume.directory.appendingPathComponent(name)
            if exists(url) { export.resume[name] = url }
        }
        if export.resume["name.txt"] == nil, export.resume["resume.tex"] != nil || export.resume["resume.pdf"] != nil {
            export.resume["name.txt"] = seed.name
        }
        export.resumeFolder = resume.directory

        var chosen = ProfileSettings()
        let name = (settings.string(forKey: HubMonogram.nameKey) ?? "")
            .components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { chosen.name = String(name.prefix(ProfileSettings.nameLimit)) }
        if let stored = settings.string(forKey: HubAreas.defaultsKey) {
            let hidden = HubAreas(stored: stored).hidden
            chosen.hiddenAreas = HubArea.allCases.filter(hidden.contains).map(\.rawValue)
        }
        export.settings = chosen

        // Under the rules an import applies, so nothing is written that would be refused.
        let suggested = HubProfileSuggestion.load(in: directory)
        let hub = ProfileConnection.hubURL(hubAddress) ?? suggested?.address.flatMap(ProfileConnection.hubURL)
        let sheet = sheetAddress.flatMap(LedgerAddress.url) ?? suggested?.sheetAddress.flatMap(LedgerAddress.url)
        if hub != nil || sheet != nil { export.connection = ProfileConnection(address: hub, sheetAddress: sheet) }
        return export
    }

    /// Where exports are made. The folders are plain files, so each export removes the one before, and a
    /// launch removes what is left (`HubBackupService.removeLeftovers`).
    nonisolated static let workPrefix = "hub-export-"

    nonisolated static func freshFolder() -> URL {
        let temporary = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(workPrefix) {
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
        }
        return temporary.appendingPathComponent(workPrefix + UUID().uuidString, isDirectory: true)
    }

    /// Writes the folder inside `parent`; what it could not take comes back beside it.
    nonisolated static func write(_ export: ProfileExport, into parent: URL) throws -> (folder: URL, notes: [ProfileNote]) {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let folder = parent.appendingPathComponent(ProfileExport.folderName(today: export.today), isDirectory: true)
        do {
            return (folder, try export.write(to: folder))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
