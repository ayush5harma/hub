import Foundation

// The hub's two résumé build jobs, `resume-update` (rewrite the LaTeX, then build the PDF) and
// `resume-compile` (build only). The third, `resume-fit`, rates job leads and is not here.

/// Why a request was not sent: the hub would refuse it, or cutting it would change what it says.
public enum ResumeRequestError: LocalizedError, Equatable {
    case noSource, sourceTooLong, noInstruction, instructionTooLong, factsTooLong

    public var errorDescription: String? {
        switch self {
        case .noSource: "There is no LaTeX source to work from."
        case .sourceTooLong: "The LaTeX source is longer than the hub accepts (60,000 characters)."
        case .noInstruction: "Say what should change."
        case .instructionTooLong: "Keep what should change under 2,000 characters."
        case .factsTooLong: "Your facts list is longer than the hub accepts (20,000 characters)."
        }
    }
}

/// The hub's limits are JavaScript string lengths, which count UTF-16 units.
private func cut(_ text: String, to limit: Int) -> String {
    guard text.utf16.count > limit else { return text }
    var kept = "", used = 0
    for character in text {
        used += character.utf16.count
        if used > limit { break }
        kept.append(character)
    }
    return kept
}

/// The job a copy is tailored to, sent as untrusted text for the hub to fence.
public struct ResumeListing: Codable, Equatable, Sendable {
    public let company: String
    public let role: String
    public let text: String

    public init(company: String, role: String, text: String) {
        self.company = cut(company, to: 200)
        self.role = cut(role, to: 200)
        self.text = cut(text, to: 8_000)
    }

    /// What the app holds about a lead. The link is in the text so the hub can read the posting itself.
    public init(lead: JobLead) {
        func filled(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let mode = lead.workMode == .unknown ? nil : lead.workMode.rawValue
        let place = filled(lead.location).map { place in mode.map { "\(place) (\($0))" } ?? place } ?? mode
        let lines = ["Role: \(lead.role) at \(lead.company)",
                     place.map { "Location: \($0)" },
                     filled(lead.note).map { "Note: \($0)" },
                     filled(lead.link).map { "Posting: \($0)" }]
        self.init(company: lead.company, role: lead.role, text: lines.compactMap { $0 }.joined(separator: "\n"))
    }
}

/// A nil field is left out of the JSON: the hub answers 400 to a null.
public struct ResumeUpdateRequest: Encodable, Equatable, Sendable {
    public static let instructionLimit = 2_000

    public let tex: String
    public let instruction: String
    public let today: String
    public let facts: String?
    public let listing: ResumeListing?

    public init(tex: String, instruction: String, today: String, facts: String?, listing: ResumeListing?) throws {
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let facts = facts.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        _ = try ResumeCompileRequest(tex: tex)
        guard !instruction.isEmpty else { throw ResumeRequestError.noInstruction }
        guard instruction.utf16.count <= Self.instructionLimit else { throw ResumeRequestError.instructionTooLong }
        // Never cut: the end of the list may be what the résumé must never claim.
        guard (facts?.utf16.count ?? 0) <= 20_000 else { throw ResumeRequestError.factsTooLong }
        self.tex = tex; self.instruction = instruction; self.today = today
        self.facts = facts; self.listing = listing
    }
}

public struct ResumeCompileRequest: Encodable, Equatable, Sendable {
    public let tex: String

    public init(tex: String) throws {
        guard !tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ResumeRequestError.noSource }
        guard tex.utf16.count <= 60_000 else { throw ResumeRequestError.sourceTooLong }
        self.tex = tex
    }
}

/// A PDF the hub built. Decoding refuses anything that is not a PDF, so nothing else can be previewed,
/// kept or shared as the résumé.
public struct ResumeBuild: Decodable, Equatable, Sendable {
    public let pdf: Data
    public let pages: Int
    public let warnings: [String]
    public let engine: String

    public init(pdf: Data, pages: Int, warnings: [String] = [], engine: String = "") {
        self.pdf = pdf; self.pages = pages; self.warnings = warnings; self.engine = engine
    }

    private enum CodingKeys: String, CodingKey { case pdf, pages, warnings, engine }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let data = Data(base64Encoded: try c.decode(String.self, forKey: .pdf)), Self.looksLikePDF(data) else {
            throw DecodingError.dataCorruptedError(forKey: .pdf, in: c, debugDescription: "not a base64 PDF")
        }
        pdf = data
        pages = try c.decode(Int.self, forKey: .pages)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        engine = try c.decodeIfPresent(String.self, forKey: .engine) ?? ""
    }

    public static func looksLikePDF(_ data: Data) -> Bool { data.starts(with: Data("%PDF".utf8)) }
}

public struct ResumeUpdateResult: Decodable, Equatable, Sendable {
    public let tex: String
    public let summary: String
    /// Nil when the hub does not build PDFs, which is its default since 27 Dec 2026.
    public let build: ResumeBuild?
    /// What the hub warned about, with or without a PDF.
    public let warnings: [String]

    public init(tex: String, summary: String, build: ResumeBuild?, warnings: [String] = []) {
        self.tex = tex; self.summary = summary; self.build = build
        self.warnings = build?.warnings ?? warnings
    }

    private enum CodingKeys: String, CodingKey { case tex, summary, pdf, pdfSkipped, warnings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tex = try c.decode(String.self, forKey: .tex)
        guard !tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .tex, in: c, debugDescription: "empty source")
        }
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        // A PDF may be missing only when the hub says it skipped it; otherwise the answer is broken.
        let skipped = try c.decodeIfPresent(String.self, forKey: .pdfSkipped)
        if let skipped, try c.decodeIfPresent(String.self, forKey: .pdf) == nil {
            build = nil
            // The hub repeats its reason among the warnings; the app words that itself.
            warnings = (try c.decodeIfPresent([String].self, forKey: .warnings) ?? []).filter { $0 != skipped }
        } else {
            let built = try ResumeBuild(from: decoder)
            build = built
            warnings = built.warnings
        }
    }
}

/// What a failed résumé job's message says went wrong. The hub leads the message with its error code.
public enum ResumeJobFailure: Equatable, Sendable {
    /// The rewrite used LaTeX commands the résumé did not already use.
    case unsafe
    /// It did not build; the log's last lines.
    case build(log: String)
    case noEngine
    /// The hub's operator has not approved this source for building.
    case unapprovedSource
    /// The rewrite added a link or address.
    case addedLink
    case other

    /// `detailClass` is the job's `errorDetail.class`, which an older hub does not send.
    public init(message: String, detailClass: String? = nil) {
        // Matched at the start only: the rest of these messages may quote the source.
        func has(_ code: String) -> Bool { detailClass == code || message.hasPrefix(code) }
        if has("unapproved-source") {
            self = .unapprovedSource
        } else if has("resume-link") {
            self = .addedLink
        } else if message.contains("resume-unsafe") {
            self = .unsafe
        } else if let found = message.range(of: "resume-compile") {
            let log = message[found.upperBound...].drop { $0 == ":" || $0.isWhitespace }
            self = .build(log: String(log))
        } else if message.contains("resume-engine-missing") {
            self = .noEngine
        } else {
            self = .other
        }
    }
}
