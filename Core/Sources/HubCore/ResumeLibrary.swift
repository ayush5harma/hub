import Foundation

/// The job a copy of the résumé was made for, as it stood then: the lead may be gone later.
public struct ResumeJob: Codable, Equatable, Sendable {
    public var leadID: String
    public var company: String
    public var role: String

    public init(leadID: String, company: String, role: String) {
        self.leadID = leadID; self.company = company; self.role = role
    }

    public init(lead: JobLead) { self.init(leadID: lead.id, company: lead.company, role: lead.role) }

    /// The leads a résumé may still be tailored for, and whose copies are never dropped.
    public static func openLeads(_ leads: [JobLead]) -> [JobLead] {
        leads.filter { $0.status != .rejected && $0.status != .skipped }
    }
}

/// One kept copy of the résumé. Its files are `versions/<id>.tex` and `versions/<id>.pdf`.
public struct ResumeCopy: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// ISO 8601. For a bundled or brought-in PDF it is when the PDF was made, when it says.
    public var createdAt: String
    public var label: String
    /// Set on a copy made for one job only; nil for the main résumé and earlier versions of it.
    public var job: ResumeJob?
    /// What the owner asked the AI for, on a copy it wrote.
    public var instruction: String?
    public var pages: Int?
    /// The copy it was made from.
    public var from: String?
    /// The name the PDF is shared under.
    public var fileName: String
    public var hasTex: Bool
    public var hasPDF: Bool

    public init(id: String, createdAt: String, label: String, job: ResumeJob? = nil, instruction: String? = nil,
                pages: Int? = nil, from: String? = nil, fileName: String, hasTex: Bool = true, hasPDF: Bool = true) {
        self.id = id; self.createdAt = createdAt; self.label = label; self.job = job; self.instruction = instruction
        self.pages = pages; self.from = from; self.fileName = fileName; self.hasTex = hasTex; self.hasPDF = hasPDF
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, label, job, instruction, pages, from, fileName, hasTex, hasPDF
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        job = try c.decodeIfPresent(ResumeJob.self, forKey: .job)
        instruction = try c.decodeIfPresent(String.self, forKey: .instruction)
        pages = try c.decodeIfPresent(Int.self, forKey: .pages)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ResumeFileName.standard
        hasTex = try c.decodeIfPresent(Bool.self, forKey: .hasTex) ?? false
        hasPDF = try c.decodeIfPresent(Bool.self, forKey: .hasPDF) ?? false
    }
}

/// `Resume/index.json`: every kept copy, and which one is the main résumé. Each change returns the
/// copies it dropped, whose files the store then deletes.
public struct ResumeLibrary: Codable, Equatable, Sendable {
    /// How many copies other than the main and those for open jobs are kept.
    public static let kept = 20

    public var version: Int
    public private(set) var mainID: String?
    public private(set) var copies: [ResumeCopy]

    public init() { version = 1; mainID = nil; copies = [] }

    /// Calls every copy `name`, as a name.txt in the folder does.
    mutating func name(every name: String) {
        for index in copies.indices {
            copies[index].fileName = copies[index].job.map { ResumeFileName.forJob(name, company: $0.company) }
                ?? ResumeFileName.pdf(name)
        }
    }

    /// Gives `name` to the copies kept under the standard one, which have no name of their own.
    public mutating func name(unnamedCopies name: String) {
        for index in copies.indices {
            let company = copies[index].job?.company
            func called(_ text: String) -> String {
                company.map { ResumeFileName.forJob(text, company: $0) } ?? ResumeFileName.pdf(text)
            }
            if copies[index].fileName == called(ResumeFileName.standard) { copies[index].fileName = called(name) }
        }
    }

    private enum CodingKeys: String, CodingKey { case version, mainID, copies }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        mainID = try c.decodeIfPresent(String.self, forKey: .mainID)
        copies = try c.decodeIfPresent([ResumeCopy].self, forKey: .copies) ?? []
    }

    public func copy(_ id: String) -> ResumeCopy? { copies.first { $0.id == id } }
    public var main: ResumeCopy? { mainID.flatMap(copy) }
    /// Earlier versions of the main résumé, newest first.
    public var history: [ResumeCopy] { newestFirst(copies.filter { $0.id != mainID && $0.job == nil }) }
    public var jobCopies: [ResumeCopy] { newestFirst(copies.filter { $0.id != mainID && $0.job != nil }) }

    /// Copies made in the same second keep the order they were kept in, latest first.
    private func newestFirst(_ list: [ResumeCopy]) -> [ResumeCopy] {
        list.enumerated().sorted { ($0.element.createdAt, $0.offset) > ($1.element.createdAt, $1.offset) }.map(\.element)
    }

    /// The new main résumé; the old one moves to the earlier versions.
    public mutating func keepAsMain(_ new: ResumeCopy, openLeadIDs: Set<String>) -> [ResumeCopy] {
        var new = new
        new.job = nil
        let old = mainID
        add(new)
        mainID = new.id
        return cap(openLeadIDs: openLeadIDs, sparing: [old, new.id])
    }

    /// A copy for one job only; the main résumé stays.
    public mutating func keepForJob(_ new: ResumeCopy, job: ResumeJob, openLeadIDs: Set<String>) -> [ResumeCopy] {
        var new = new
        new.job = job
        add(new)
        return cap(openLeadIDs: openLeadIDs, sparing: [new.id])
    }

    /// An earlier version becomes the main one again, and the main one becomes an earlier version.
    @discardableResult public mutating func restore(_ id: String) -> Bool {
        guard id != mainID, let found = copy(id), found.job == nil else { return false }
        mainID = id
        return true
    }

    /// Any copy but the main résumé.
    public mutating func delete(_ id: String) -> ResumeCopy? {
        guard id != mainID, let index = copies.firstIndex(where: { $0.id == id }) else { return nil }
        return copies.remove(at: index)
    }

    private mutating func add(_ new: ResumeCopy) {
        copies.removeAll { $0.id == new.id }
        copies.append(new)
    }

    /// Keeps the newest `kept` of everything that may be dropped. The main résumé and a copy for a job
    /// that is still open may not; `sparing` holds what this change just touched.
    private mutating func cap(openLeadIDs: Set<String>, sparing: [String?]) -> [ResumeCopy] {
        let droppable = newestFirst(copies.filter { copy in
            copy.id != mainID && !(copy.job.map { openLeadIDs.contains($0.leadID) } ?? false)
        })
        let excess = droppable.count - Self.kept
        guard excess > 0 else { return [] }
        let dropped = Array(droppable.reversed().filter { !sparing.contains($0.id) }.prefix(excess))
        let ids = Set(dropped.map(\.id))
        copies.removeAll { ids.contains($0.id) }
        return dropped
    }
}

/// The names the résumé is shared under: the PDF's own name, and the company's on a copy for one job.
public enum ResumeFileName {
    public static let standard = "Resume.pdf"

    /// A part of a file name: no path separators or control characters, short enough for any file system.
    private static func clean(_ text: String, bytes: Int) -> String {
        let spaced = String(text.unicodeScalars.map { scalar in
            "/\\:".unicodeScalars.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        })
        var name = spaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.hasPrefix(".") || name.hasPrefix(" ") { name.removeFirst() }
        while name.utf8.count > bytes { name.removeLast() }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private static func stem(_ name: String?) -> String {
        var text = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasSuffix(".pdf") { text.removeLast(4) }
        let cleaned = clean(text, bytes: 120)
        return cleaned.isEmpty ? "Resume" : cleaned
    }

    /// Whether a kept copy's name is one file name. It is joined to a temporary folder to share or preview
    /// the PDF, and index.json can come from a profile folder or a backup: "../" there reached the plan.
    public static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 250 && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    public static func safe(_ name: String) -> String { isPlain(name) ? name : standard }

    /// The first line of a name file that says something.
    public static func firstLine(of file: URL) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    public static func pdf(_ name: String?) -> String { stem(name) + ".pdf" }
    public static func tex(_ name: String?) -> String { stem(name) + ".tex" }

    public static func forJob(_ name: String, company: String) -> String {
        let company = clean(company, bytes: 70)
        return company.isEmpty ? pdf(name) : "\(stem(name)) - \(company).pdf"
    }
}
