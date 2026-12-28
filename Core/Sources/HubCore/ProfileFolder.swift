import Foundation

// A Hub profile folder: one person's plan, cards, documents, résumé and hub address, kept outside the app and
// outside its source. The layout is template/profile/README.md. Every part is optional and anything else in the
// folder is ignored, so the same folder can also hold what only a Mac build reads (build.json, signing/).
//
// The folder is chosen by a person but may have been written by anyone, so names, kinds, sizes and counts are
// checked here, links are not followed, and nothing this file reports ever quotes what a file holds.

/// The most of each thing a profile may hold. Past a limit a file is left out and said so, except the total,
/// which refuses the folder.
public struct ProfileLimits: Sendable, Equatable {
    /// profile.json, settings.json, hub/connection.json, resume/name.txt.
    public var textBytes = 100_000
    /// As `PlanStore.importPlan` refuses a plan.
    public var planBytes = 9_999_999
    public var cardsBytes = 5_000_000
    public var updateBytes = 1_000_000
    public var documentBytes = 50_000_000
    public var mediaBytes = 1_000_000_000
    public var resumeBytes = 10_000_000
    /// As `PlanStore.addPhoto` refuses a picture.
    public var photoBytes = 24_000_000
    public var totalBytes = 2_000_000_000
    public var updates = 50
    public var documents = 100
    public var media = 20
    public var photos = 500
    /// Kept résumé copies; each may have a .tex and a .pdf in resume/versions.
    public var resumeCopies = 200
    public init() {}
    public static let standard = ProfileLimits()
}

public enum ProfileError: LocalizedError, Equatable {
    case notAFolder, notAProfile, newerVersion, nothingToImport, tooLarge, notAnUpdate

    public var errorDescription: String? {
        switch self {
        case .notAFolder: "That is not a folder."
        case .notAProfile: "profile.json does not say this is a Hub profile."
        case .newerVersion: "This profile was made for a newer Hub. Update Hub first."
        case .nothingToImport: "There is nothing Hub can import in this folder."
        case .tooLarge: "This is too large to import."
        case .notAnUpdate: "This file is not a plan update."
        }
    }
}

/// A file Hub reads from a profile: where it sits in the folder, its bare name, and where it is now.
public struct ProfileFile: Equatable, Sendable {
    public let path: String
    public let url: URL
    public let size: Int
    public var name: String { url.lastPathComponent }
}

/// Something left out, with why.
public struct ProfileNote: Equatable, Sendable, Identifiable {
    public let path: String
    public let reason: String
    public var id: String { path + " " + reason }
    public init(path: String, reason: String) { self.path = path; self.reason = reason }
}

/// The addresses a profile suggests. Never a token or a key: those are typed on the phone.
public struct ProfileConnection: Equatable, Sendable {
    public let address: URL?
    public let sheetAddress: URL?
    public init(address: URL?, sheetAddress: URL?) { self.address = address; self.sheetAddress = sheetAddress }

    /// An address a token may later be sent to: https, a host, and nothing that could carry a credential.
    public static func hubURL(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false, parts.user == nil,
              parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.url
    }
}

/// The choices kept in the app's settings rather than in the plan (settings.json). A part a file leaves
/// out is left as it is on the phone.
public struct ProfileSettings: Codable, Equatable, Sendable {
    /// The name behind the avatar.
    public var name: String?
    /// The areas switched off, by `HubArea`'s words.
    public var hiddenAreas: [String]?
    public init(name: String? = nil, hiddenAreas: [String]? = nil) { self.name = name; self.hiddenAreas = hiddenAreas }
    public var isEmpty: Bool { name == nil && hiddenAreas == nil }
    public static let nameLimit = 100
}

/// What the preview shows: counts and names, no contents.
public struct ProfileSummary: Equatable, Sendable {
    public var hasPlan = false
    public var roadmapItems = 0
    public var todos = 0
    public var cards = 0
    public var documents: [String] = []
    public var media: [String] = []
    public var resume: [String] = []
    public var updates: [String] = []
    public var photos: [String] = []
    public var resumeCopies = 0
    public var hasSettings = false
    public var hubHost: String?
    public var hasSheetAddress = false
    public init() {}

    public var line: String {
        let plan = hasPlan ? "1, \(roadmapItems) roadmap item\(roadmapItems == 1 ? "" : "s")" : "none"
        return "Plan: \(plan). Cards: \(cards). Documents: \(documents.count). "
            + "Résumé: \(resume.isEmpty ? "no" : "yes"). Hub address: \(hubHost == nil ? "no" : "yes")"
    }
}

public struct ProfileFolder: Sendable {
    public static let formatName = "hub-profile"
    public static let version = 1

    public private(set) var updated: String?
    /// Decoded and validated, `pendingPatches` still on it.
    public private(set) var plan: PlanData?
    public private(set) var cards: CardsSeed?
    public private(set) var updates: [ProfileFile] = []
    public private(set) var documents: [ProfileFile] = []
    public private(set) var media: [ProfileFile] = []
    public private(set) var resume: [ProfileFile] = []
    /// Repair photos, by the names the plan's repairs hold.
    public private(set) var photos: [ProfileFile] = []
    /// resume/index.json and the files of resume/versions it names; empty when there is no usable list.
    public private(set) var resumeHistory: [ProfileFile] = []
    public private(set) var resumeLibrary: ResumeLibrary?
    public private(set) var settings: ProfileSettings?
    public private(set) var connection: ProfileConnection?
    public private(set) var notes: [ProfileNote] = []

    public static let planPath = "plan/PersonalPlan.json"
    public static let cardsPath = "cards/CardsPersonal.json"
    public static let resumeNames = ["facts.json", "name.txt", "resume.pdf", "resume.tex"]
    public static let resumeIndexPath = "resume/index.json"
    public static let resumeVersionsFolder = "resume/versions"
    public static let settingsPath = "settings.json"
    public static let imageExtensions = ["jpg", "jpeg", "png"]

    /// True for a name Hub may store a document or a video under: one plain component with no control or
    /// direction-override character, which could make one file read as another in the preview.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 120 && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
            && name.trimmingCharacters(in: .whitespacesAndNewlines) == name
            && !name.unicodeScalars.contains { scalar in
                scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
            }
    }

    // MARK: listing

    /// The files of a folder that Hub would read, by name and place alone, and the ones it will not. The app
    /// copies exactly these off iCloud Drive before anything is opened.
    public static func list(_ root: URL, limits: ProfileLimits = .standard) -> (files: [ProfileFile], notes: [ProfileNote]) {
        var files: [ProfileFile] = []
        var notes: [ProfileNote] = []

        /// The entries of one folder: the name each stands for, and whether it may be opened.
        func entries(_ path: String) -> [(name: String, url: URL, size: Int)] {
            let folder = path.isEmpty ? root : root.appendingPathComponent(path, isDirectory: true)
            if !path.isEmpty {
                // A link anywhere on the way would let a folder read what is outside it.
                var walked = root
                for part in path.split(separator: "/") {
                    walked.appendPathComponent(String(part))
                    if (try? walked.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                        notes.append(ProfileNote(path: path, reason: "A link, not a folder."))
                        return []
                    }
                }
            }
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            var found: [(String, URL, Int)] = []
            for actual in names {
                // iCloud Drive lists a file it has not downloaded as ".Name.icloud".
                var name = actual
                if name.hasPrefix("."), name.hasSuffix(".icloud") { name = String(name.dropFirst().dropLast(7)) }
                if name.hasPrefix(".") { continue }
                let onDisk = folder.appendingPathComponent(actual)
                let values = try? onDisk.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                if values?.isSymbolicLink == true {
                    notes.append(ProfileNote(path: path.isEmpty ? name : "\(path)/\(name)", reason: "A link, not a file."))
                    continue
                }
                guard values?.isRegularFile == true else { continue }
                found.append((name, folder.appendingPathComponent(name), name == actual ? values?.fileSize ?? 0 : 0))
            }
            return found
        }

        func take(_ path: String, _ entry: (name: String, url: URL, size: Int), limit: Int) {
            guard entry.size <= limit else {
                notes.append(ProfileNote(path: path, reason: "Too large."))
                return
            }
            files.append(ProfileFile(path: path, url: entry.url, size: entry.size))
        }

        /// One file Hub knows by name.
        func single(_ folder: String, _ wanted: String, limit: Int) {
            guard let entry = entries(folder).first(where: { $0.name == wanted }) else { return }
            take(folder.isEmpty ? wanted : "\(folder)/\(wanted)", entry, limit: limit)
        }

        /// A folder of files of one kind, up to a count.
        func many(_ folder: String, limit: Int, count: Int, wrongKind: String, accepts: (String) -> Bool) {
            var taken = 0
            for entry in entries(folder) {
                let path = "\(folder)/\(entry.name)"
                guard isPlainName(entry.name) else {
                    notes.append(ProfileNote(path: path, reason: "The name has characters Hub does not accept."))
                    continue
                }
                guard accepts(entry.name) else { notes.append(ProfileNote(path: path, reason: wrongKind)); continue }
                guard taken < count else { notes.append(ProfileNote(path: path, reason: "Past the limit of \(count).")); continue }
                let before = files.count
                take(path, entry, limit: limit)
                taken += files.count - before
            }
        }

        single("", "profile.json", limit: limits.textBytes)
        single("plan", "PersonalPlan.json", limit: limits.planBytes)
        many("plan/updates", limit: limits.updateBytes, count: limits.updates, wrongKind: "Not a .json file.") {
            $0.lowercased().hasSuffix(".json")
        }
        single("cards", "CardsPersonal.json", limit: limits.cardsBytes)
        many("documents", limit: limits.documentBytes, count: limits.documents, wrongKind: "Not a PDF.") {
            HomeDocument.isValidBundledFile($0) && $0.lowercased().hasSuffix(".pdf")
        }
        many("media", limit: limits.mediaBytes, count: limits.media, wrongKind: "Not a video or a picture.") { name in
            HouseWalkthrough.isValidFile(name) || imageExtensions.contains((name as NSString).pathExtension.lowercased())
        }
        for name in resumeNames {
            single("resume", name, limit: name == "name.txt" ? limits.textBytes : limits.resumeBytes)
        }
        single("resume", "index.json", limit: limits.resumeBytes)
        many(resumeVersionsFolder, limit: limits.resumeBytes, count: 2 * limits.resumeCopies, wrongKind: "Not a .tex or .pdf file.") {
            ["tex", "pdf"].contains(($0 as NSString).pathExtension)
        }
        many("photos", limit: limits.photoBytes, count: limits.photos, wrongKind: "Not a .jpg picture.") {
            // The app opens a repair photo only under a lower-case .jpg name.
            $0.hasSuffix(".jpg")
        }
        single("", "settings.json", limit: limits.textBytes)
        single("hub", "connection.json", limit: limits.textBytes)
        // A linked folder is noted once however many names are looked for in it.
        var seen = Set<String>()
        return (files, notes.filter { seen.insert($0.id).inserted })
    }

    // MARK: reading

    public static func read(_ root: URL, limits: ProfileLimits = .standard) throws -> ProfileFolder {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw ProfileError.notAFolder
        }
        let listed = list(root, limits: limits)
        guard listed.files.reduce(0, { $0 + $1.size }) <= limits.totalBytes else { throw ProfileError.tooLarge }

        var profile = ProfileFolder()
        profile.notes = listed.notes
        for file in listed.files {
            do {
                try profile.add(file)
            } catch let error as ProfileError where file.path == "profile.json" {
                // Only the head file says what the folder is; anything wrong elsewhere costs that file alone.
                throw error
            } catch let problem as Unfit {
                profile.notes.append(ProfileNote(path: file.path, reason: problem.reason))
            } catch let error as DecodingError {
                profile.notes.append(ProfileNote(path: file.path, reason: describe(error)))
            } catch {
                profile.notes.append(ProfileNote(path: file.path, reason: error.localizedDescription))
            }
        }
        profile.checkResumeHistory()
        // A folder whose only files were refused should say why, not that it is empty.
        let nothing = profile.plan == nil && profile.cards == nil && profile.connection == nil && profile.settings == nil
            && (profile.updates + profile.documents + profile.media + profile.resume + profile.photos
                + profile.resumeHistory).isEmpty
        if nothing && profile.notes.isEmpty { throw ProfileError.nothingToImport }
        return profile
    }

    private struct Unfit: Error { let reason: String }

    private mutating func add(_ file: ProfileFile) throws {
        func bytes() throws -> Data {
            guard let data = try? Data(contentsOf: file.url) else { throw Unfit(reason: "Could not be read.") }
            return data
        }
        func isPDF() throws -> Bool {
            guard let handle = try? FileHandle(forReadingFrom: file.url) else { throw Unfit(reason: "Could not be read.") }
            defer { try? handle.close() }
            return try handle.read(upToCount: 5) == Data("%PDF-".utf8)
        }
        switch file.path {
        case "profile.json":
            struct Head: Decodable { var format: String; var version: Int; var updated: String? }
            guard let head = try? JSONDecoder().decode(Head.self, from: bytes()), head.format == Self.formatName,
                  head.version >= 1 else { throw ProfileError.notAProfile }
            guard head.version <= Self.version else { throw ProfileError.newerVersion }
            updated = head.updated
        case Self.planPath:
            // Read as the app reads a saved plan, so a profile written by an older Hub still imports.
            let decoded = try PlanData.read(bytes()).plan
            try PlanValidation.validate(decoded)
            plan = decoded
        case Self.cardsPath:
            cards = try Self.cardsSeed(bytes())
        case "hub/connection.json":
            try addConnection(bytes(), path: file.path)
        case Self.settingsPath:
            try addSettings(bytes(), path: file.path)
        case Self.resumeIndexPath:
            guard let library = try? JSONDecoder().decode(ResumeLibrary.self, from: bytes()) else {
                throw Unfit(reason: "Not a list of résumé copies.")
            }
            resumeLibrary = library
            resumeHistory.append(file)
        default:
            if file.path.hasPrefix("plan/updates/") {
                let ops = try PlanUpdate.read(bytes()).group.ops
                guard ops.allSatisfy({ ["test", "replace", "add", "remove"].contains($0.op) }) else {
                    throw Unfit(reason: "Has an operation Hub does not know.")
                }
                updates.append(file)
            } else if file.path.hasPrefix("documents/") {
                guard try isPDF() else { throw Unfit(reason: "Not a PDF.") }
                documents.append(file)
            } else if file.path.hasPrefix("media/") {
                guard file.size > 0 else { throw Unfit(reason: "Empty.") }
                media.append(file)
            } else if file.path.hasPrefix("photos/") {
                guard file.size > 0 else { throw Unfit(reason: "Empty.") }
                photos.append(file)
            } else if file.path.hasPrefix(Self.resumeVersionsFolder + "/") {
                if file.name.hasSuffix(".pdf") {
                    guard try isPDF() else { throw Unfit(reason: "Not a PDF.") }
                } else {
                    guard String(data: try bytes(), encoding: .utf8) != nil else { throw Unfit(reason: "Not UTF-8 text.") }
                }
                resumeHistory.append(file)
            } else {
                switch file.name {
                case "resume.pdf": guard try isPDF() else { throw Unfit(reason: "Not a PDF.") }
                case "facts.json":
                    guard (try? JSONSerialization.jsonObject(with: bytes())) != nil else { throw Unfit(reason: "Not JSON.") }
                default:
                    guard let text = String(data: try bytes(), encoding: .utf8), !text.isEmpty else {
                        throw Unfit(reason: "Not UTF-8 text.")
                    }
                }
                resume.append(file)
            }
        }
    }

    private static func cardsSeed(_ data: Data) throws -> CardsSeed {
        let seed = try JSONDecoder().decode(CardsSeed.self, from: data)
        // As a restore refuses a figure past AmountLimit: statement totals are checked by nothing else.
        guard BackupEngine.onlyUsableNumbers(try JSONDecoder().decode(JSONValue.self, from: data)) else {
            throw Unfit(reason: "Has an amount too large to be real.")
        }
        let ids = Set(seed.profiles.map(\.id))
        guard seed.transactions.allSatisfy({ ids.contains($0.cardId) }),
              (seed.statements ?? []).allSatisfy({ ids.contains($0.cardId) }) else {
            throw Unfit(reason: "Has a charge or a statement for a card it does not hold.")
        }
        try CardsValidation.validate(CardsWorkspace().importing(seed))
        guard !seed.profiles.isEmpty || !seed.maskTerms.isEmpty || !(seed.ruleOverrides ?? []).isEmpty
                || !(seed.quarantinedOverrides ?? []).isEmpty else { throw Unfit(reason: "Holds no cards.") }
        return seed
    }

    private mutating func addSettings(_ data: Data, path: String) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Unfit(reason: "Not a JSON object.")
        }
        var found = ProfileSettings()
        if let value = object["name"] {
            guard let name = value as? String, name.count <= ProfileSettings.nameLimit,
                  !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                throw Unfit(reason: "name must be a short line of text.")
            }
            found.name = name.isEmpty ? nil : name
        }
        if let value = object["hiddenAreas"] {
            guard let words = value as? [String] else { throw Unfit(reason: "hiddenAreas must be a list of words.") }
            let known = words.filter { HubArea(rawValue: $0) != nil }
            if known.count != words.count {
                notes.append(ProfileNote(path: path, reason: "hiddenAreas has a word Hub does not know; it is ignored."))
            }
            found.hiddenAreas = known
        }
        if !found.isEmpty { settings = found }
    }

    /// The résumé copies are taken whole or not at all: an id becomes a file name on the phone, and the
    /// page reads every file the list names.
    private mutating func checkResumeHistory() {
        defer { if resumeLibrary == nil { resumeHistory = [] } }
        guard let library = resumeLibrary else {
            if resumeHistory.contains(where: { $0.path != Self.resumeIndexPath }) {
                notes.append(ProfileNote(path: Self.resumeVersionsFolder, reason: "Left out: there is no resume/index.json naming them."))
            }
            return
        }
        func refuse(_ reason: String) {
            notes.append(ProfileNote(path: Self.resumeIndexPath, reason: reason))
            resumeLibrary = nil
        }
        let ids = library.copies.map(\.id)
        let safe = ids.allSatisfy { id in
            !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        guard safe, Set(ids).count == ids.count, library.main != nil else {
            return refuse("The copies need their own plain ids, and mainID must name one of them.")
        }
        guard library.copies.allSatisfy({ ResumeFileName.isPlain($0.fileName) }) else {
            return refuse("A copy's fileName must be one plain file name.")
        }
        let wanted = Set(library.copies.flatMap { copy in
            [copy.hasTex ? "\(copy.id).tex" : nil, copy.hasPDF ? "\(copy.id).pdf" : nil].compactMap { $0 }
        })
        let held = Set(resumeHistory.filter { $0.path != Self.resumeIndexPath }.map(\.name))
        guard wanted.isSubset(of: held) else { return refuse("It names a copy whose file is missing.") }
        resumeHistory = resumeHistory.filter { $0.path == Self.resumeIndexPath || wanted.contains($0.name) }
    }

    private mutating func addConnection(_ data: Data, path: String) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Unfit(reason: "Not a JSON object.")
        }
        let extra = object.keys.filter { $0 != "address" && $0 != "sheetAddress" }
        if !extra.isEmpty {
            notes.append(ProfileNote(path: path, reason: "Hub reads only the two addresses. A token or key is typed on the \(HubDevice.phone)."))
        }
        func text(_ key: String) -> String? { (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let address = text("address").flatMap(ProfileConnection.hubURL)
        let sheet = text("sheetAddress").flatMap(LedgerAddress.url)
        if text("address") != nil && address == nil {
            notes.append(ProfileNote(path: path, reason: "The hub address is not a plain https address."))
        }
        if text("sheetAddress") != nil && sheet == nil {
            notes.append(ProfileNote(path: path, reason: "The sheet address is not a script.google.com web app address."))
        }
        if address != nil || sheet != nil { connection = ProfileConnection(address: address, sheetAddress: sheet) }
    }

    /// A decoding failure as a place in the file, without what was found there.
    static func describe(_ error: DecodingError) -> String {
        func place(_ path: [any CodingKey]) -> String {
            path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "Missing \(place(context.codingPath + [key]))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return context.codingPath.isEmpty ? "Not the expected JSON." : "Unexpected value at \(place(context.codingPath))."
        @unknown default:
            return "Not the expected JSON."
        }
    }

    // MARK: what it holds

    /// An empty profile, for notes about a folder nothing could be taken from.
    public init() {}

    /// Adds what was refused before this folder was read, without saying anything twice.
    public mutating func add(notes more: [ProfileNote]) {
        notes += more.filter { !notes.contains($0) }
    }

    /// The plan as an import saves it: its own pending updates run first, as a fresh install runs them.
    public func planForImport(today: String) -> (plan: PlanData, applied: Int, skipped: Int)? {
        guard let plan else { return nil }
        let outcome = PlanPatchEngine.apply(groups: plan.pendingPatches ?? [], to: plan, today: today)
        return (outcome.plan, outcome.decided.filter { $0.result == .applied }.count,
                outcome.decided.filter { $0.result == .skipped }.count)
    }

    public var summary: ProfileSummary {
        var summary = ProfileSummary()
        summary.hasPlan = plan != nil
        summary.roadmapItems = plan?.financeWorkspace?.roadmap?.events.count ?? 0
        summary.todos = plan?.tasks.count ?? 0
        summary.cards = cards?.profiles.count ?? 0
        summary.documents = documents.map(\.name)
        summary.media = media.map(\.name)
        summary.resume = resume.map(\.name)
        summary.updates = updates.map(\.name)
        summary.photos = photos.map(\.name)
        summary.resumeCopies = resumeLibrary?.copies.count ?? 0
        summary.hasSettings = settings != nil
        summary.hubHost = connection?.address?.host()
        summary.hasSheetAddress = connection?.sheetAddress != nil
        return summary
    }
}
