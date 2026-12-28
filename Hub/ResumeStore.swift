import Foundation
import Observation
import HubCore

/// A résumé that has not been kept yet.
struct ResumeDraft: Equatable, Sendable {
    var tex: String?
    var pdf: Data?
    var label: String
    var instruction: String?
    /// The copy it was made from.
    var from: String?
    /// The name its PDF is shared under, before any company is added.
    var fileName: String
    var made: Date
}

/// The résumé files a fresh install starts with. The owner's own are added to the app only at release
/// time (PersonalResume/); the demo's are fictional.
struct ResumeSeed: Sendable {
    var tex: URL?
    var pdf: URL?
    var facts: URL?
    /// One line: the name the PDF is shared under. A bundle resource cannot keep it, being named for the app.
    var name: URL?

    static func named(_ prefix: String, in bundle: Bundle = .main) -> ResumeSeed {
        ResumeSeed(tex: bundle.url(forResource: prefix + "Resume", withExtension: "tex"),
                   pdf: bundle.url(forResource: prefix + "Resume", withExtension: "pdf"),
                   facts: bundle.url(forResource: prefix + "ResumeFacts", withExtension: "json"),
                   name: bundle.url(forResource: prefix + "ResumeName", withExtension: "txt"))
    }

    static var launch: ResumeSeed {
        // -HubResumeEmpty: the demo with no résumé yet, to drive the first-run state.
        if DemoSeed.isActive {
            return ProcessInfo.processInfo.arguments.contains("-HubResumeEmpty") ? ResumeSeed() : named("Demo")
        }
        return named("Personal")
    }
}

/// The résumé and every kept copy of it, under ResumeFiles.directory: `index.json`, `versions/<id>.tex`
/// and `.pdf` for each copy, and `resume.tex` and `resume.pdf`, which repeat the main one so other
/// screens can read it without the index.
@MainActor @Observable
final class ResumeStore {
    static let shared = ResumeStore()

    private(set) var library = ResumeLibrary()
    /// The last thing that went wrong, for the page.
    var problem: ResumeHub.Problem?
    /// What a build started on the page is doing, while it runs.
    private(set) var working: String?
    /// True once the hub has said it has no `resume-compile`. Unknown counts as false: a build asks again.
    private(set) var lacksPDFBuilds = false

    @ObservationIgnored let directory: URL
    @ObservationIgnored private let seed: ResumeSeed
    @ObservationIgnored private let hub: @MainActor () throws -> (any ResumeHubbing)?
    @ObservationIgnored private let openLeadIDs: @MainActor () -> Set<String>
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var readings: [String: ResumePDF.Reading] = [:]

    init(directory: URL = ResumeFiles.directory, seed: ResumeSeed = .launch,
         hub: (@MainActor () throws -> (any ResumeHubbing)?)? = nil,
         openLeadIDs: (@MainActor () -> Set<String>)? = nil, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.seed = seed
        self.hub = hub ?? ResumeHub.saved
        self.openLeadIDs = openLeadIDs ?? {
            Set(ResumeJob.openLeads(PlanStore.shared.financeWorkspace.jobSwitch?.leads ?? []).map(\.id))
        }
        self.now = now
        reload()
    }

    // MARK: where things are

    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private var versions: URL { directory.appendingPathComponent("versions", isDirectory: true) }
    private var mainTexURL: URL { directory.appendingPathComponent(ResumeFiles.tex.lastPathComponent) }
    private var mainPDFURL: URL { directory.appendingPathComponent(ResumeFiles.pdf.lastPathComponent) }
    private var factsURL: URL { directory.appendingPathComponent(ResumeFiles.facts.lastPathComponent) }
    private func texFile(_ id: String) -> URL { versions.appendingPathComponent(id + ".tex") }
    private func pdfFile(_ id: String) -> URL { versions.appendingPathComponent(id + ".pdf") }

    // MARK: reading

    var main: ResumeCopy? { library.main }
    func tex(of copy: ResumeCopy) -> String? { copy.hasTex ? try? String(contentsOf: texFile(copy.id), encoding: .utf8) : nil }
    func pdfURL(of copy: ResumeCopy) -> URL? { copy.hasPDF ? pdfFile(copy.id) : nil }

    var facts: String? {
        guard let text = try? String(contentsOf: factsURL, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    /// Pages and text check of a kept PDF. A copy's files never change, so each is read once.
    func reading(of copy: ResumeCopy) -> ResumePDF.Reading? {
        if let known = readings[copy.id] { return known }
        guard let url = pdfURL(of: copy), let data = try? Data(contentsOf: url), let reading = ResumePDF.read(data) else { return nil }
        readings[copy.id] = reading
        return reading
    }

    /// The PDF under the name it should be received as; the share sheet and the preview use the file's own.
    func sharePDF(_ copy: ResumeCopy) -> URL? { pdfURL(of: copy).flatMap { named($0, shareName(copy), id: copy.id) } }
    func shareTex(_ copy: ResumeCopy) -> URL? {
        copy.hasTex ? named(texFile(copy.id), ResumeFileName.tex(shareName(copy)), id: copy.id) : nil
    }

    /// A profile states the name in name.txt: imported into the folder, where it outranks what a copy was
    /// kept under, or built into the app, which names only a copy that never had a name.
    private func shareName(_ copy: ResumeCopy) -> String {
        func forCopy(_ name: String) -> String {
            copy.job.map { ResumeFileName.forJob(name, company: $0.company) } ?? ResumeFileName.pdf(name)
        }
        let imported = Self.name(in: directory.appendingPathComponent("name.txt"))
        let bundled = copy.fileName == forCopy(ResumeFileName.standard) ? Self.name(in: seed.name) : nil
        return (imported ?? bundled).map(forCopy) ?? ResumeFileName.safe(copy.fileName)
    }

    /// The first line of a name file that says something.
    private static func name(in file: URL?) -> String? {
        file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    private static var shareFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("resume-share", isDirectory: true)
    }

    private func named(_ source: URL, _ name: String, id: String) -> URL? {
        let target = Self.shareFolder.appendingPathComponent(id, isDirectory: true).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        do {
            try folder(target.deletingLastPathComponent())
            try FileManager.default.copyItem(at: source, to: target)
            return target
        } catch {
            return nil
        }
    }

    // MARK: loading

    /// Reads the folder again, as after a restore replaced it, and fills an empty one from the app.
    func reload() {
        readings = [:]
        library = ResumeLibrary()
        problem = nil
        var unreadable = false
        if let data = try? Data(contentsOf: indexURL) {
            if let read = try? JSONDecoder().decode(ResumeLibrary.self, from: data) {
                library = read
            } else {
                // Kept for a person to look at; the résumé files themselves are read in again below.
                try? FileManager.default.moveItem(at: indexURL,
                                                  to: directory.appendingPathComponent("index-unreadable-\(UUID().uuidString).json"))
                unreadable = true
            }
        }
        if library.main == nil {
            if FileManager.default.fileExists(atPath: mainTexURL.path) || FileManager.default.fileExists(atPath: mainPDFURL.path) {
                adopt(tex: mainTexURL, pdf: mainPDFURL, label: "Your résumé", fileName: ResumeFileName.standard)
            } else if seed.tex != nil || seed.pdf != nil {
                adopt(tex: seed.tex, pdf: seed.pdf, label: "First copy", fileName: ResumeFileName.pdf(Self.name(in: seed.name)))
            }
        } else {
            // A change cut short between the index and the two files is finished here.
            try? publish()
        }
        seedFacts()
        // Said last: reading the résumé in again is a save, which clears the line.
        if unreadable {
            problem = ResumeHub.Problem(message: "The list of earlier copies could not be read. Your current résumé is still here.")
        }
    }

    private func adopt(tex: URL?, pdf: URL?, label: String, fileName: String) {
        let data = pdf.flatMap { try? Data(contentsOf: $0) }
        let text = tex.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        guard data != nil || text != nil else { return }
        let made = data.flatMap(ResumePDF.read)?.made ?? now()
        _ = keep(ResumeDraft(tex: text, pdf: data, label: label, fileName: fileName, made: made))
    }

    private func seedFacts() {
        guard !FileManager.default.fileExists(atPath: factsURL.path), let source = seed.facts,
              let data = try? Data(contentsOf: source) else { return }
        try? folder(directory)
        try? write(data, to: factsURL)
    }

    // MARK: changing

    private func folder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The new copy's files, then the index, then the two main files, then what was dropped. A failure
    /// before the index leaves everything as it was.
    private func commit(files: [(URL, Data)] = [], _ change: (inout ResumeLibrary) -> [ResumeCopy]) -> Bool {
        var next = library
        let dropped = change(&next)
        do {
            try folder(versions)
            for (url, data) in files { try write(data, to: url) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try write(try encoder.encode(next), to: indexURL)
        } catch {
            for (url, _) in files { try? FileManager.default.removeItem(at: url) }
            problem = ResumeHub.Problem(message: "That could not be saved on this \(HubDevice.phone). \(error.localizedDescription)")
            return false
        }
        library = next
        problem = nil
        do { try publish() } catch {
            problem = ResumeHub.Problem(message: "Saved, but the current résumé file could not be written. Open Hub again.")
        }
        for copy in dropped {
            for url in [texFile(copy.id), pdfFile(copy.id), Self.shareFolder.appendingPathComponent(copy.id)] {
                try? FileManager.default.removeItem(at: url)
            }
            readings[copy.id] = nil
        }
        return true
    }

    /// Makes `resume.tex` and `resume.pdf` the main copy's.
    private func publish() throws {
        guard let main = library.main else { return }
        for (has, source, target) in [(main.hasTex, texFile(main.id), mainTexURL), (main.hasPDF, pdfFile(main.id), mainPDFURL)] {
            guard has else {
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                continue
            }
            let data = try Data(contentsOf: source)
            if (try? Data(contentsOf: target)) != data { try write(data, to: target) }
        }
    }

    /// Keeps a draft as the main résumé, or as a copy for one job.
    @discardableResult func keep(_ draft: ResumeDraft, job: ResumeJob? = nil) -> Bool {
        let id = UUID().uuidString
        let copy = ResumeCopy(
            id: id, createdAt: ISO8601DateFormatter().string(from: draft.made), label: draft.label, instruction: draft.instruction,
            pages: draft.pdf.flatMap(ResumePDF.read)?.pages, from: draft.from,
            fileName: job.map { ResumeFileName.forJob(draft.fileName, company: $0.company) } ?? ResumeFileName.pdf(draft.fileName),
            hasTex: draft.tex != nil, hasPDF: draft.pdf != nil)
        let files = [draft.tex.map { (texFile(id), Data($0.utf8)) }, draft.pdf.map { (pdfFile(id), $0) }].compactMap { $0 }
        let open = openLeadIDs()
        return commit(files: files) { library in
            job.map { library.keepForJob(copy, job: $0, openLeadIDs: open) } ?? library.keepAsMain(copy, openLeadIDs: open)
        }
    }

    @discardableResult func restore(_ id: String) -> Bool {
        var changed = library
        guard changed.restore(id) else { return false }
        return commit { $0 = changed; return [] }
    }

    @discardableResult func delete(_ id: String) -> Bool {
        var changed = library
        guard let removed = changed.delete(id) else { return false }
        return commit { $0 = changed; return [removed] }
    }

    // MARK: bringing in and rebuilding

    /// A `.tex`, a `.pdf` or one of each, from Files, becomes the main résumé. A source on its own is
    /// built by the hub; without that nothing is kept, so the résumé and its source never disagree.
    @discardableResult func bringIn(_ urls: [URL]) async -> Bool {
        let tex = urls.filter { $0.pathExtension.lowercased() == "tex" }
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !urls.isEmpty, tex.count <= 1, pdfs.count <= 1, tex.count + pdfs.count == urls.count else {
            return refuse("Choose a .tex file, a .pdf, or one of each.")
        }
        var source: String?, built: Data?, fileName = main?.fileName ?? ResumeFileName.standard, made = now()
        if let url = tex.first {
            guard let data = Self.contents(of: url, limit: 1 << 20), let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return refuse("That .tex file could not be read.")
            }
            source = text
        }
        if let url = pdfs.first {
            guard let data = Self.contents(of: url, limit: 20 << 20), let reading = ResumePDF.read(data) else {
                return refuse("That PDF could not be opened.")
            }
            built = data
            fileName = ResumeFileName.pdf(url.lastPathComponent)
            made = reading.made ?? made
        }
        if built == nil, let source {
            guard let pdf = await compile(source, saying: "Your hub is building the PDF") else { return false }
            built = pdf
        }
        return keep(ResumeDraft(tex: source, pdf: built, label: "Brought in from Files", from: main?.id, fileName: fileName, made: made))
    }

    /// Asks the hub whether it compiles, so the page does not offer what it would refuse.
    func checkHub() async {
        guard let client = try? hub(), let types = try? await client.resumeTypes() else { return }
        lacksPDFBuilds = !types.contains("resume-compile")
    }

    /// Has the hub build the main source again; the PDF it replaces stays under earlier versions.
    @discardableResult func rebuild() async -> Bool {
        guard let main, let source = tex(of: main) else { return refuse("There is no LaTeX source to build from.") }
        guard let pdf = await compile(source, saying: "Your hub is building the PDF") else { return false }
        // Another copy became the main one while the hub worked: this PDF belongs to the old one.
        guard library.mainID == main.id else { return false }
        return keep(ResumeDraft(tex: source, pdf: pdf, label: "Rebuilt PDF", from: main.id, fileName: main.fileName, made: now()))
    }

    private func compile(_ source: String, saying line: String) async -> Data? {
        guard working == nil else { return nil }
        working = line
        problem = nil
        defer { working = nil }
        do {
            let request = try ResumeCompileRequest(tex: source)
            let client = try await ResumeHub.ready(for: "resume-compile", hub: hub)
            let build = try await client.resumeCompile(request)
            try Task.checkCancellation()
            guard ResumePDF.read(build.pdf) != nil else {
                problem = ResumeHub.Problem(message: "The PDF the hub sent could not be opened.")
                return nil
            }
            return build.pdf
        } catch is CancellationError {
            return nil
        } catch {
            problem = ResumeHub.problem(error)
            return nil
        }
    }

    private func refuse(_ why: String) -> Bool {
        problem = ResumeHub.Problem(message: why)
        return false
    }

    /// A picked file's bytes. Coordinated, so one still in iCloud Drive is downloaded first.
    private static func contents(of url: URL, limit: Int) -> Data? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordination) { url in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { return }
            data = try? Data(contentsOf: url)
        }
        return data
    }
}
