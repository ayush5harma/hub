import Foundation

// The wire types of the hub's `job-search` and `job-parse` jobs and what their answers mean for the leads.
// Both are kept here so a late change to the contract is one edit. An answer is made of text read off web
// pages and pasted messages, so it is cleaned and checked like a row of the shared sheet.

/// `job-search` input. Only the search profile and links already kept go out: never the pay or the employer
/// in the current package, the target, the office extra or the note.
public struct JobSearchRequest: Encodable, Equatable, Sendable {
    public var roles: [String]
    public var skills: [String]
    public var minPay: String
    public var workMode: String
    public var cities: [String]
    public var exclude: [String]
    public var known: [String]
    public var today: String

    /// Nil without a job title: the hub needs at least one.
    public init?(record: JobSwitchWorkspace, today: String) {
        let profile = record.profile
        roles = Self.lines(profile.roles, 6)
        guard !roles.isEmpty else { return nil }
        skills = Self.lines(profile.skills, 12)
        minPay = profile.minFixedAnnual.map { "\(JobSwitchText.lakh($0)) a year of fixed pay" } ?? ""
        cities = Self.lines(profile.officeCities, 6)
        // Preferring remote while naming cities means an office role there is still wanted.
        workMode = profile.remotePreferred && cities.isEmpty ? "remote" : "any"
        exclude = Self.lines(profile.exclude, 20)
        known = record.knownLinks
        self.today = today
    }

    static func lines(_ values: [String], _ count: Int) -> [String] {
        Array(values.map { LedgerText.shown($0, max: 100) }.filter { !$0.isEmpty }.prefix(count))
    }
}

/// `job-parse` input: the pasted text.
public struct JobParseRequest: Encodable, Equatable, Sendable {
    public static let textLimit = 20_000

    public var text: String
    public var today: String
    public var known: [String]
    public var exclude: [String]

    /// Nil when there is nothing to read or more than the hub takes; nothing is cut silently.
    public init?(text: String, record: JobSwitchWorkspace, today: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The hub counts UTF-16 units, as JavaScript does.
        guard !text.isEmpty, text.utf16.count <= Self.textLimit else { return nil }
        self.text = text
        self.today = today
        known = record.knownLinks
        exclude = JobSearchRequest.lines(record.profile.exclude, 20)
    }
}

/// One posting in an answer. Lenient: a field that is missing or not text is unknown.
public struct JobFoundLead: Decodable, Equatable, Sendable {
    public var company, role, payText, workMode, location, link, source, postedOn, note: String?

    public init(company: String? = nil, role: String? = nil, payText: String? = nil, workMode: String? = nil,
                location: String? = nil, link: String? = nil, source: String? = nil, postedOn: String? = nil,
                note: String? = nil) {
        self.company = company; self.role = role; self.payText = payText; self.workMode = workMode
        self.location = location; self.link = link; self.source = source; self.postedOn = postedOn; self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case company, role, payText, workMode, location, link, source, postedOn, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { try? c.decode(String.self, forKey: key) }
        company = text(.company); role = text(.role); payText = text(.payText); workMode = text(.workMode)
        location = text(.location); link = text(.link); source = text(.source); postedOn = text(.postedOn)
        note = text(.note)
    }

    public init(_ lead: JobLead) {
        self.init(company: lead.company, role: lead.role, payText: lead.payText, workMode: lead.workMode.rawValue,
                  location: lead.location, link: lead.link, source: lead.source, note: lead.note)
    }
}

/// A posting the pasted text named without a usable link.
public struct JobIncompleteLead: Decodable, Equatable, Sendable {
    public var posting: JobFoundLead
    /// What the hub says is missing; it may answer with one word or a list.
    public var missing: String?

    public init(posting: JobFoundLead, missing: String? = nil) {
        self.posting = posting; self.missing = missing
    }

    private enum CodingKeys: String, CodingKey { case missing }

    public init(from decoder: Decoder) throws {
        posting = try JobFoundLead(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        missing = (try? c.decode(String.self, forKey: .missing))
            ?? (try? c.decode([String].self, forKey: .missing))?.joined(separator: ", ")
    }

    /// Company and role are what a lead cannot do without; a link alone does not complete it otherwise.
    public var canTakeALink: Bool {
        !LedgerText.shown(posting.company, max: 200).isEmpty && !LedgerText.shown(posting.role, max: 200).isEmpty
    }

    public func completed(link: String) -> JobFoundLead {
        var lead = posting
        lead.link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return lead
    }
}

/// The `job-search` result.
public struct JobSearchResponse: Decodable, Equatable, Sendable {
    public var checkedOn: String?
    public var leads: [JobFoundLead]
    /// The job-site pages the hub read. None means nothing was searched, whatever `leads` says.
    public var pagesRead: [String]
    public var remarks: [String]

    public init(checkedOn: String? = nil, leads: [JobFoundLead], pagesRead: [String], remarks: [String] = []) {
        self.checkedOn = checkedOn; self.leads = leads; self.pagesRead = pagesRead; self.remarks = remarks
    }

    private enum CodingKeys: String, CodingKey { case checkedOn, leads, pagesRead, remarks }

    /// `leads` must be there: an answer without it is not a result, and never "nothing new".
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkedOn = try? c.decode(String.self, forKey: .checkedOn)
        leads = try c.decode([JobFoundLead].self, forKey: .leads)
        pagesRead = (try? c.decode([String].self, forKey: .pagesRead)) ?? []
        remarks = (try? c.decode([String].self, forKey: .remarks)) ?? []
    }
}

/// The `job-parse` result.
public struct JobParseResponse: Decodable, Equatable, Sendable {
    public var leads: [JobFoundLead]
    public var incomplete: [JobIncompleteLead]

    public init(leads: [JobFoundLead], incomplete: [JobIncompleteLead] = []) {
        self.leads = leads; self.incomplete = incomplete
    }

    private enum CodingKeys: String, CodingKey { case leads, incomplete }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        leads = try c.decode([JobFoundLead].self, forKey: .leads)
        incomplete = try c.decodeIfPresent([JobIncompleteLead].self, forKey: .incomplete) ?? []
    }
}

/// The last search that answered.
public struct JobSearchRun: Codable, Equatable, Sendable {
    /// ISO 8601, to the second.
    public var at: String
    public var added: Int
    public var remarks: [String]?

    public init(at: String, added: Int, remarks: [String]? = nil) {
        self.at = at; self.added = added; self.remarks = remarks
    }
}

public enum JobSearchSchedule {
    public static let interval: TimeInterval = 12 * 3600

    /// More than 12 hours since the last search that answered, or never. A time in the future, which a
    /// changed clock leaves behind, does not hold the next search back.
    public static func isDue(_ run: JobSearchRun?, now: Date) -> Bool {
        guard let run, let then = ISO8601DateFormatter().date(from: run.at) else { return true }
        return abs(now.timeIntervalSince(then)) > interval
    }

    /// "Checked 2 min ago, 3 new".
    public static func line(_ run: JobSearchRun, now: Date) -> String {
        let found = run.added == 0 ? "nothing new" : "\(run.added) new"
        guard let then = ISO8601DateFormatter().date(from: run.at) else { return "Checked, \(found)" }
        let seconds = max(0, now.timeIntervalSince(then))
        let ago = seconds < 60 ? "just now"
            : seconds < 3600 ? "\(Int(seconds / 60)) min ago"
            : seconds < 86_400 ? "\(Int(seconds / 3600)) h ago"
            : "on \(HeldMoneyText.date(HealthEngine.dateString(then)))"
        return "Checked \(ago), \(found)"
    }
}

extension JobSwitchWorkspace {
    /// The newest 300 https links already kept, as the hub takes them. A Gmail thread is left out: the hub
    /// cannot read it and it points into the owner's mail.
    var knownLinks: [String] {
        let newestLast = leads.enumerated().sorted { ($0.element.foundOn ?? "", $0.offset) < ($1.element.foundOn ?? "", $1.offset) }
        return Array(newestLast.map(\.element.link).filter {
            let lower = $0.lowercased()
            return lower.hasPrefix("https://") && !lower.hasPrefix("https://mail.google.com/") && $0.utf16.count <= 2048
        }.suffix(300))
    }

    /// The postings not already kept, as new leads found today. A posting is the same as another by its
    /// link alone (JobLink.key), as the shared sheet has it. One without a company, a role and a whole web
    /// address is dropped.
    public func newLeads(from found: [JobFoundLead], today: String) -> [JobLead] {
        var keys = Set(leads.compactMap { JobLink.key($0.link) })
        var ids = Set(leads.map(\.id))
        var fresh: [JobLead] = []
        for posting in found {
            func text(_ value: String?, max: Int = 200) -> String? {
                let shown = LedgerText.shown(value, max: max)
                return shown.isEmpty ? nil : shown
            }
            guard let company = text(posting.company), let role = text(posting.role),
                  let link = text(posting.link, max: 2001), link.count <= 2000,
                  let url = JobLink.url(link), let key = JobLink.key(link), keys.insert(key).inserted else { continue }
            let host = url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            let base = "lead-" + CardImporter.fnv1a(key)
            var id = base, number = 2
            while !ids.insert(id).inserted {
                id = "\(base)-\(number)"
                number += 1
            }
            fresh.append(JobLead(id: id, company: company, role: role, payText: text(posting.payText),
                                 workMode: JobWorkMode(rawValue: posting.workMode?.lowercased() ?? "") ?? .unknown,
                                 location: text(posting.location), link: link, source: text(posting.source) ?? host,
                                 foundOn: today, note: text(posting.note, max: 2000)))
        }
        return fresh
    }

    /// Jobs waiting for a yes or no: new ones and offers.
    public var awaitingDecision: Int { leads.filter { $0.status == .new || $0.status == .offer }.count }

    /// The earliest dated step of a job still being pursued; one past its date comes first until it is dealt with.
    public var nextStep: JobLead? {
        leads.filter { $0.status != .rejected && $0.status != .skipped && $0.nextDate != nil }
            .min { ($0.nextDate ?? "", $0.company) < ($1.nextDate ?? "", $1.company) }
    }
}

extension FinanceWorkspace {
    /// Files what a search found and remembers that it ran, in one save.
    public func recordingJobSearch(_ found: [JobFoundLead], remarks: [String], at: String, today: String) -> FinanceWorkspace {
        guard var record = jobSwitch else { return self }
        // Some job sites require that their postings are shown as theirs, so a searched lead's source is a
        // site's address: the link's host when the hub named something else.
        let attributed = found.map { posting in
            var posting = posting
            if posting.source?.contains(".") != true { posting.source = nil }
            return posting
        }
        // A search is not the owner asking again, so what they deleted stays deleted.
        let removed = Set(record.removedLinks ?? [])
        let fresh = record.newLeads(from: attributed, today: today)
            .filter { lead in JobLink.key(lead.link).map { !removed.contains($0) } ?? true }
        record.leads += fresh
        let said = remarks.map { LedgerText.shown($0, max: 200) }.filter { !$0.isEmpty }.prefix(3)
        record.lastSearch = JobSearchRun(at: at, added: fresh.count, remarks: said.isEmpty ? nil : Array(said))
        if !fresh.isEmpty { record.updatedOn = today }
        var next = self
        next.jobSwitch = record
        return next
    }
}
