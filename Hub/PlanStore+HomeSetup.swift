import Foundation
import PDFKit
import HubCore

/// A PDF picked in Files, read into memory so nothing is written until the form is saved.
struct PickedPDF: Equatable, Sendable {
    /// A scanned deed runs to a few megabytes; every backup carries the whole file.
    static let sizeLimit = 30_000_000

    enum Refusal: LocalizedError {
        case tooLarge, notPDF

        var errorDescription: String? {
            switch self {
            case .tooLarge: "That file is over 30 MB. Attach a smaller copy."
            case .notPDF: "That file is not a PDF that opens."
            }
        }
    }

    let name: String
    let data: Data

    init(name: String, data: Data) throws {
        guard data.count <= Self.sizeLimit else { throw Refusal.tooLarge }
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { throw Refusal.notPDF }
        self.name = name
        self.data = data
    }

    /// The size is checked before reading, so a wrong pick of a huge file never loads into memory.
    /// Coordinated, because a file still in iCloud is only downloaded that way.
    nonisolated static func load(_ url: URL) -> Result<PickedPDF, any Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var result: Result<PickedPDF, any Error> = .failure(Refusal.notPDF)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { readable in
            result = Result {
                let size = (try? readable.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard size <= sizeLimit else { throw Refusal.tooLarge }
                return try PickedPDF(name: url.lastPathComponent, data: Data(contentsOf: readable))
            }
        }
        if let coordination { return .failure(coordination) }
        return result
    }
}

/// Saving what a person types to set a home up (Core's HomeSetup). Unlike the taps on a page, these
/// report why they were refused, so the form can say it.
extension PlanStore {
    /// Attached PDFs, beside the plan, so a backup carries them with it.
    var documentsDirectory: URL { BundledDocuments.documentsFolder(beside: mediaDirectory) }

    func applyHomeSetup(_ edit: (PlanData) throws -> PlanData) throws {
        let next = try edit(data)
        try PlanValidation.validate(next)
        data = next
    }

    /// Saves a document's row, storing `picked` as its copy first. The file comes off again when the
    /// row is refused, and a stored file no document names any more is deleted.
    func saveHomeDocument(_ document: HomeDocument, picked: PickedPDF?, today: String) throws {
        var document = document
        let replaced = data.homeStatus?.documents.first { $0.id == document.id }?.bundledFile
        var written: URL?
        if let picked {
            let folder = documentsDirectory
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stored = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let named = data.homeStatus?.documents.compactMap(\.bundledFile) ?? []
            let name = HomeDocument.storedFileName(for: picked.name, taken: Set(stored + named))
            let url = folder.appendingPathComponent(name)
            try picked.data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            written = url
            document.bundledFile = name
        }
        do {
            try applyHomeSetup { try $0.savingDocument(document, today: today) }
        } catch {
            if let written { try? FileManager.default.removeItem(at: written) }
            throw error
        }
        removeStoredDocument(replaced)
    }

    func removeHomeDocument(id: String, today: String) throws {
        let file = data.homeStatus?.documents.first { $0.id == id }?.bundledFile
        try applyHomeSetup { try $0.removingDocument(id: id, today: today) }
        removeStoredDocument(file)
    }

    private func removeStoredDocument(_ name: String?) {
        guard let name, HomeDocument.isValidBundledFile(name),
              data.homeStatus?.documents.contains(where: { $0.bundledFile == name }) != true else { return }
        try? FileManager.default.removeItem(at: documentsDirectory.appendingPathComponent(name))
    }

    static func newHomeID(_ prefix: String) -> String { "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())" }

    #if DEBUG
    private static var blankedHome = false

    /// A UI test of setting a home up starts from nothing: "-HubBlankHome" puts a new plan in place of
    /// the seed, once per launch. It acts only on a throwaway plan ("-HubPlanEphemeral"), so it can
    /// never empty a real one.
    func blankHomeForTesting() {
        let arguments = ProcessInfo.processInfo.arguments
        guard !Self.blankedHome, arguments.contains("-HubBlankHome"), arguments.contains("-HubPlanEphemeral") else { return }
        Self.blankedHome = true
        data = PlanData()
    }
    #endif
}
