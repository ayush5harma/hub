import Foundation

// The wire types of the hub's `resume-fit` job and what its answer means for the leads, kept together so a late
// change to the contract is one edit. The answer is written after reading pages anyone can publish, so it is
// cleaned and checked like a row of the shared sheet.

/// `resume-fit` input. Of the search profile only the roles, the pay floor and where the owner will work go out:
/// never the target, the current package, the note or the leave-outs.
public struct JobFitRequest: Encodable, Equatable, Sendable {
    public static let resumeLimit = 60_000
    public static let leadLimit = 10
    static let wantsLimit = 1000

    public struct Lead: Encodable, Equatable, Sendable {
        public var id: String
        public var company: String
        public var role: String
        public var payText: String?
        public var workMode: String?
        public var location: String?
        public var link: String?
        public var text: String?

        public init(id: String, company: String, role: String, payText: String? = nil, workMode: String? = nil,
                    location: String? = nil, link: String? = nil, text: String? = nil) {
            self.id = id; self.company = company; self.role = role; self.payText = payText; self.workMode = workMode
            self.location = location; self.link = link; self.text = text
        }
    }

    public var resume: String
    public var today: String
    public var wants: String?
    public var leads: [Lead]

    /// Nil without a résumé the hub takes whole (none of it is cut) or a job it can be asked about. At most the
    /// first ten jobs go.
    public init?(resume: String, leads: [JobLead], profile: JobSearchProfile, today: String) {
        // The hub counts UTF-16 units, as JavaScript does.
        guard !resume.isEmpty, resume.utf16.count <= Self.resumeLimit else { return nil }
        let sent = leads.filter(Self.canSend).prefix(Self.leadLimit).map(Self.lead)
        guard !sent.isEmpty else { return nil }
        self.resume = resume
        self.today = today
        let wanted = Self.wants(profile)
        wants = wanted.isEmpty ? nil : wanted
        self.leads = Array(sent)
    }

    /// An id cannot be shortened, or the answer could not be matched to it.
    public static func canSend(_ lead: JobLead) -> Bool {
        (1...80).contains(lead.id.utf16.count)
            && !LedgerText.shown(lead.company, max: 200).isEmpty && !LedgerText.shown(lead.role, max: 200).isEmpty
    }

    private static func lead(_ lead: JobLead) -> Lead {
        func text(_ value: String?, _ limit: Int) -> String? {
            let shown = JobFitClip.clip(value, utf16: limit)
            return shown.isEmpty ? nil : shown
        }
        // A Gmail thread is not a posting: the hub cannot read it and it points into the owner's mail.
        let lower = lead.link.lowercased()
        let readable = lower.hasPrefix("https://") && !lower.hasPrefix("https://mail.google.com/") && lead.link.utf16.count <= 500
        return Lead(id: lead.id, company: JobFitClip.clip(lead.company, utf16: 200), role: JobFitClip.clip(lead.role, utf16: 200),
                    payText: text(lead.payText, 200), workMode: lead.workMode == .unknown ? nil : lead.workMode.rawValue,
                    location: text(lead.location, 200), link: readable ? lead.link : nil, text: text(lead.note, 6000))
    }

    /// What the owner is looking for, from the search profile, in plain words. Empty when it says nothing.
    public static func wants(_ profile: JobSearchProfile) -> String {
        var parts: [String] = []
        let roles = JobSearchRequest.lines(profile.roles, 6)
        if !roles.isEmpty { parts.append("Roles: \(roles.joined(separator: ", ")).") }
        if let floor = profile.minFixedAnnual { parts.append("Fixed pay of at least \(JobSwitchText.lakh(floor)) a year.") }
        let cities = JobSearchRequest.lines(profile.officeCities, 6).joined(separator: ", ")
        if profile.remotePreferred {
            parts.append("Prefers remote work" + (cities.isEmpty ? "." : "; an office role in \(cities) is acceptable."))
        } else if !cities.isEmpty {
            parts.append("Office roles in \(cities).")
        }
        return JobFitClip.clip(parts.joined(separator: " "), utf16: wantsLimit)
    }
}

/// One rating as answered. Lenient, so one bad entry does not lose the rest.
public struct JobFitRating: Decodable, Equatable, Sendable {
    public var id: String?
    public var score: Int?
    public var basis: String?
    public var matches: [String]
    public var gaps: [String]
    public var summary: String

    public init(id: String?, score: Int?, basis: String?, matches: [String] = [], gaps: [String] = [], summary: String = "") {
        self.id = id; self.score = score; self.basis = basis; self.matches = matches; self.gaps = gaps; self.summary = summary
    }

    private enum CodingKeys: String, CodingKey { case id, score, basis, matches, gaps, summary }

    /// A score from 0 to 100 on a basis the app knows. Anything else is not filed.
    public var isUsable: Bool { score.map((0...100).contains) == true && basis.flatMap(JobFitBasis.init(rawValue:)) != nil }

    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        id = try? c?.decode(String.self, forKey: .id)
        score = try? c?.decode(Int.self, forKey: .score)
        basis = try? c?.decode(String.self, forKey: .basis)
        matches = (try? c?.decode([String].self, forKey: .matches)) ?? []
        gaps = (try? c?.decode([String].self, forKey: .gaps)) ?? []
        summary = (try? c?.decode(String.self, forKey: .summary)) ?? ""
    }
}

/// The `resume-fit` result.
public struct JobFitResponse: Decodable, Equatable, Sendable {
    public var ratings: [JobFitRating]
    public var pagesRead: [String]
    public var dropped: Int

    public init(ratings: [JobFitRating], pagesRead: [String] = [], dropped: Int = 0) {
        self.ratings = ratings; self.pagesRead = pagesRead; self.dropped = dropped
    }

    private enum CodingKeys: String, CodingKey { case ratings, pagesRead, dropped }

    /// `ratings` must be there: an answer without it is not a result.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ratings = try c.decode([JobFitRating].self, forKey: .ratings)
        pagesRead = (try? c.decode([String].self, forKey: .pagesRead)) ?? []
        dropped = (try? c.decode(Int.self, forKey: .dropped)) ?? 0
    }
}

enum JobFitClip {
    /// Cleaned as a sheet cell is, then cut between characters to at most `limit` UTF-16 units.
    static func clip(_ text: String?, utf16 limit: Int) -> String {
        var kept = Substring(LedgerText.shown(text, max: limit))
        while kept.utf16.count > limit { kept.removeLast() }
        return kept.trimmingCharacters(in: .whitespaces)
    }
}

extension FinanceWorkspace {
    /// Files an answer. Only jobs that were asked about are rated, the first rating of each counts, and one with a
    /// score outside 0 to 100 or no known basis is left out. The job search's own date stays: nothing was edited.
    public func recordingJobFits(_ ratings: [JobFitRating], asked: [String], resumeStamp: String,
                                 today: String) -> FinanceWorkspace {
        guard var record = jobSwitch else { return self }
        var waiting = Set(asked)
        for rating in ratings {
            guard let id = rating.id, waiting.contains(id), rating.isUsable, let score = rating.score,
                  let basis = rating.basis.flatMap(JobFitBasis.init(rawValue:)),
                  let index = record.leads.firstIndex(where: { $0.id == id }) else { continue }
            waiting.remove(id)
            func lines(_ values: [String]) -> [String] {
                Array(values.map { JobFitClip.clip($0, utf16: 160) }.filter { !$0.isEmpty }.prefix(4))
            }
            record.leads[index].fit = JobFit(score: score, basis: basis, matches: lines(rating.matches), gaps: lines(rating.gaps),
                                             summary: JobFitClip.clip(rating.summary, utf16: 300), ratedOn: today,
                                             resumeStamp: resumeStamp)
        }
        var next = self
        next.jobSwitch = record
        return next
    }
}
