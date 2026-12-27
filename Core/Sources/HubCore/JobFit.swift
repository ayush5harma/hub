import CryptoKit
import Foundation

// How well a job fits the owner's résumé: what is kept on the lead, which jobs are due for a rating, the order
// ratings give the list and the words for it. The hub does the rating (JobFitHub).

public enum JobFitLevel: String, Codable, Sendable {
    case strong, good, stretch, weak

    /// The hub contract's bands (`resume-fit`).
    public init(score: Int) {
        self = score >= 80 ? .strong : score >= 65 ? .good : score >= 45 ? .stretch : .weak
    }
}

/// What the rating rests on: the posting's own page, text kept on the phone, or nothing but the title.
public enum JobFitBasis: String, Codable, Sendable { case listing, pasted, title }

public struct JobFit: Codable, Equatable, Sendable {
    /// 0 to 100.
    public var score: Int
    public var basis: JobFitBasis
    public var matches: [String]
    public var gaps: [String]
    public var summary: String
    public var ratedOn: String
    /// `JobFitStamp` of the résumé it was rated against.
    public var resumeStamp: String
    /// Never kept apart from the score, so the two cannot disagree. It is written so the stored record reads whole.
    public var level: JobFitLevel { JobFitLevel(score: score) }

    public init(score: Int, basis: JobFitBasis, matches: [String] = [], gaps: [String] = [], summary: String = "",
                ratedOn: String, resumeStamp: String) {
        self.score = score; self.basis = basis; self.matches = matches; self.gaps = gaps; self.summary = summary
        self.ratedOn = ratedOn; self.resumeStamp = resumeStamp
    }

    private enum CodingKeys: String, CodingKey { case score, level, basis, matches, gaps, summary, ratedOn, resumeStamp }

    /// A score, a basis, a day and a stamp make a rating; a data patch that lacks one is refused whole.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        score = try c.decode(Int.self, forKey: .score)
        basis = try c.decode(JobFitBasis.self, forKey: .basis)
        matches = try c.decodeIfPresent([String].self, forKey: .matches) ?? []
        gaps = try c.decodeIfPresent([String].self, forKey: .gaps) ?? []
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        ratedOn = try c.decode(String.self, forKey: .ratedOn)
        resumeStamp = try c.decode(String.self, forKey: .resumeStamp)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(score, forKey: .score)
        try c.encode(level, forKey: .level)
        try c.encode(basis, forKey: .basis)
        try c.encode(matches, forKey: .matches)
        try c.encode(gaps, forKey: .gaps)
        try c.encode(summary, forKey: .summary)
        try c.encode(ratedOn, forKey: .ratedOn)
        try c.encode(resumeStamp, forKey: .resumeStamp)
    }
}

/// Tells one version of the résumé from another: the first 12 hex characters of its source's SHA-256.
public enum JobFitStamp {
    public static func of(_ source: String) -> String {
        SHA256.hash(data: Data(source.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}

/// Which unrated jobs one tap of the page's button sends. Every request spends the owner's AI tokens.
public enum JobFitDue {
    public static let batch = JobFitRequest.leadLimit
    public static let perVisit = 30

    /// Still being looked at or pursued.
    public static func isOpen(_ lead: JobLead) -> Bool { lead.status != .rejected && lead.status != .skipped }

    /// Open jobs with no rating, newest first.
    public static func unrated(_ leads: [JobLead]) -> [JobLead] {
        JobFitOrder.newestFirst(leads.filter { isOpen($0) && $0.fit == nil && JobFitRequest.canSend($0) }, scores: [:])
    }

    /// How many are still to be sent this visit: `tried` have had their answer, `sent` have gone out.
    public static func remaining(_ leads: [JobLead], tried: Set<String>, sent: Int) -> Int {
        max(0, min(unrated(leads).filter { !tried.contains($0.id) }.count, perVisit - sent))
    }

    /// The next request's jobs.
    public static func next(_ leads: [JobLead], tried: Set<String>, sent: Int) -> [JobLead] {
        Array(unrated(leads).filter { !tried.contains($0.id) }.prefix(max(0, min(batch, perVisit - sent))))
    }

    /// Open jobs rated against another résumé than the one on the phone. They keep their rating until the owner asks.
    public static func stale(_ leads: [JobLead], stamp: String?) -> [JobLead] {
        guard let stamp else { return [] }
        return leads.filter { isOpen($0) && $0.fit != nil && $0.fit?.resumeStamp != stamp && JobFitRequest.canSend($0) }
    }
}

public enum JobFitOrder {
    /// The scores as they are now. The page takes them when it appears and orders by them until it appears again,
    /// so a row never moves under the owner's finger when an answer arrives.
    public static func scores(_ leads: [JobLead]) -> [String: Int] {
        Dictionary(leads.compactMap { lead in lead.fit.map { (lead.id, $0.score) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Highest score first, unrated last; ties newest first, then as kept.
    public static func newestFirst(_ leads: [JobLead], scores: [String: Int]) -> [JobLead] {
        leads.enumerated().sorted { a, b in
            let left = scores[a.element.id] ?? -1, right = scores[b.element.id] ?? -1
            if left != right { return left > right }
            let older = a.element.foundOn ?? "", newer = b.element.foundOn ?? ""
            return older != newer ? older > newer : a.offset < b.offset
        }.map(\.element)
    }
}

public enum JobFitText {
    public static let noResume = "Add your résumé to see how well each job fits"
    public static let tooLong = "Your résumé is too long to rate jobs against. The hub takes up to 60,000 characters."

    public static func level(_ level: JobFitLevel) -> String {
        switch level {
        case .strong: "Strong"
        case .good: "Good"
        case .stretch: "Stretch"
        case .weak: "Weak"
        }
    }

    /// "Fit 82 · Strong". A rating made on the title alone says that instead of a verdict.
    public static func chip(_ fit: JobFit, stale: Bool) -> String {
        "Fit \(fit.score) · " + (fit.basis == .title ? "rated on the title only" : level(fit.level))
            + (stale ? " · older résumé" : "")
    }

    public static func basis(_ basis: JobFitBasis) -> String {
        switch basis {
        case .listing: "Rated on the posting's page"
        case .pasted: "Rated on the text saved with this job"
        case .title: "Rated on the job title only"
        }
    }

    public static func rating(_ count: Int, new: Bool) -> String {
        "Rating \(count) \(new ? "new " : "")\(count == 1 ? "job" : "jobs") against your résumé"
    }

    // Rating sends the résumé to the hub, so every button that starts one says so (2026-12-27).
    public static func sendToRate(_ count: Int) -> String {
        "Send my résumé to your hub to rate \(count == 1 ? "1 job" : "\(count) jobs")"
    }

    public static let sendForThisJob = "Send my résumé and rate this job"
    public static let sendAgainForThisJob = "Send my résumé and rate it again"
    public static let sendAgain = "Send my résumé again"

    public static func rateAll(_ count: Int) -> String {
        "Send my résumé and rate \(count == 1 ? "1 job" : "\(count) jobs") again"
    }
}
