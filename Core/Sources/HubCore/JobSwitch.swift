import Foundation

/// The owner's search for a higher-paying job. The owner's hub searches and reads pasted messages
/// (JobSwitchHub); other assistants are handed a brief (JobSearchBrief) and write to the shared sheet or
/// answer with lines the phone reads (JobLeadParser). What is unknown stays unknown.
public struct JobSwitchWorkspace: Codable, Equatable, Sendable {
    public var profile: JobSearchProfile
    public var current: JobCurrentPackage?
    public var leads: [JobLead]
    public var updatedOn: String?
    /// The last hub search that answered; nil until one has.
    public var lastSearch: JobSearchRun?
    /// JobLink keys of postings the owner deleted, so neither a search nor the shared sheet brings one back.
    public var removedLinks: [String]?

    public init(profile: JobSearchProfile = JobSearchProfile(), current: JobCurrentPackage? = nil,
                leads: [JobLead] = [], updatedOn: String? = nil, lastSearch: JobSearchRun? = nil,
                removedLinks: [String]? = nil) {
        self.profile = profile; self.current = current; self.leads = leads; self.updatedOn = updatedOn
        self.lastSearch = lastSearch; self.removedLinks = removedLinks
    }

    private enum CodingKeys: String, CodingKey { case profile, current, leads, updatedOn, lastSearch, removedLinks }

    /// A record written by hand or by a data group may leave out what it has nothing for.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = try c.decodeIfPresent(JobSearchProfile.self, forKey: .profile) ?? JobSearchProfile()
        current = try c.decodeIfPresent(JobCurrentPackage.self, forKey: .current)
        leads = try c.decodeIfPresent([JobLead].self, forKey: .leads) ?? []
        updatedOn = try c.decodeIfPresent(String.self, forKey: .updatedOn)
        lastSearch = try c.decodeIfPresent(JobSearchRun.self, forKey: .lastSearch)
        removedLinks = try c.decodeIfPresent([String].self, forKey: .removedLinks)
    }
}

/// What to look for. Pay is fixed cash in rupees a year.
public struct JobSearchProfile: Codable, Equatable, Sendable {
    public var roles: [String]
    public var skills: [String]
    public var minFixedAnnual: Double?
    public var targetFixedAnnual: Double?
    public var remotePreferred: Bool
    /// Cities an office role is acceptable in.
    public var officeCities: [String]
    /// What an office role must pay over a remote one, a year.
    public var officeExtraAnnual: Double?
    /// Companies or kinds of role to leave out.
    public var exclude: [String]
    public var notes: String?

    public init(roles: [String] = [], skills: [String] = [], minFixedAnnual: Double? = nil, targetFixedAnnual: Double? = nil,
                remotePreferred: Bool = false, officeCities: [String] = [], officeExtraAnnual: Double? = nil,
                exclude: [String] = [], notes: String? = nil) {
        self.roles = roles; self.skills = skills
        self.minFixedAnnual = minFixedAnnual; self.targetFixedAnnual = targetFixedAnnual
        self.remotePreferred = remotePreferred; self.officeCities = officeCities
        self.officeExtraAnnual = officeExtraAnnual; self.exclude = exclude; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case roles, skills, minFixedAnnual, targetFixedAnnual, remotePreferred, officeCities, officeExtraAnnual, exclude, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roles = try c.decodeIfPresent([String].self, forKey: .roles) ?? []
        skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? []
        minFixedAnnual = try c.decodeIfPresent(Double.self, forKey: .minFixedAnnual)
        targetFixedAnnual = try c.decodeIfPresent(Double.self, forKey: .targetFixedAnnual)
        remotePreferred = try c.decodeIfPresent(Bool.self, forKey: .remotePreferred) ?? false
        officeCities = try c.decodeIfPresent([String].self, forKey: .officeCities) ?? []
        officeExtraAnnual = try c.decodeIfPresent(Double.self, forKey: .officeExtraAnnual)
        exclude = try c.decodeIfPresent([String].self, forKey: .exclude) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }
}

/// What the owner is paid now and what leaving costs. Every field may be unknown.
public struct JobCurrentPackage: Codable, Equatable, Sendable {
    public var fixedAnnual: Double?
    public var bonusAnnual: Double?
    public var monthlyInHand: Double?
    public var joinedOn: String?
    public var noticeDays: Int?
    public var paybackAmount: Double?
    /// A last working day on or before this date means `paybackAmount` is owed.
    public var paybackUntil: String?
    /// Where these figures came from.
    public var source: String?

    public init(fixedAnnual: Double? = nil, bonusAnnual: Double? = nil, monthlyInHand: Double? = nil,
                joinedOn: String? = nil, noticeDays: Int? = nil, paybackAmount: Double? = nil,
                paybackUntil: String? = nil, source: String? = nil) {
        self.fixedAnnual = fixedAnnual; self.bonusAnnual = bonusAnnual; self.monthlyInHand = monthlyInHand
        self.joinedOn = joinedOn; self.noticeDays = noticeDays; self.paybackAmount = paybackAmount
        self.paybackUntil = paybackUntil; self.source = source
    }
}

public enum JobWorkMode: String, Codable, CaseIterable, Sendable { case remote, hybrid, office, unknown }

public enum JobLeadStatus: String, Codable, CaseIterable, Sendable {
    case new, shortlisted, applied, interviewing, offer, rejected, skipped
}

/// One role somebody found.
public struct JobLead: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var company: String
    public var role: String
    /// Exactly as found; it is never turned into a number.
    public var payText: String?
    public var workMode: JobWorkMode
    public var location: String?
    public var link: String
    public var source: String?
    /// Nil for a row in the shared sheet that does not say.
    public var foundOn: String?
    public var status: JobLeadStatus
    public var note: String?
    public var nextDate: String?
    /// How well it fits the résumé, once the hub has rated it. Kept on the phone only: the shared sheet has no
    /// column for it, so a sync never drops or overwrites it (LedgerMerge).
    public var fit: JobFit?
    /// Which of company, role and pay ("company", "role", "pay") the owner changed on the phone. The sheet's
    /// script never rewrites those for a row it has, so a sync keeps the phone's.
    public var ownFields: [String]?

    public init(id: String, company: String, role: String, payText: String? = nil, workMode: JobWorkMode = .unknown,
                location: String? = nil, link: String, source: String? = nil, foundOn: String?,
                status: JobLeadStatus = .new, note: String? = nil, nextDate: String? = nil, fit: JobFit? = nil,
                ownFields: [String]? = nil) {
        self.id = id; self.company = company; self.role = role; self.payText = payText; self.workMode = workMode
        self.location = location; self.link = link; self.source = source; self.foundOn = foundOn
        self.status = status; self.note = note; self.nextDate = nextDate; self.fit = fit; self.ownFields = ownFields
    }

    private enum CodingKeys: String, CodingKey {
        case id, company, role, payText, workMode, location, link, source, foundOn, status, note, nextDate, fit, ownFields
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        company = try c.decode(String.self, forKey: .company)
        role = try c.decode(String.self, forKey: .role)
        payText = try c.decodeIfPresent(String.self, forKey: .payText)
        workMode = try c.decodeIfPresent(JobWorkMode.self, forKey: .workMode) ?? .unknown
        location = try c.decodeIfPresent(String.self, forKey: .location)
        link = try c.decode(String.self, forKey: .link)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        foundOn = try c.decodeIfPresent(String.self, forKey: .foundOn)
        status = try c.decodeIfPresent(JobLeadStatus.self, forKey: .status) ?? .new
        note = try c.decodeIfPresent(String.self, forKey: .note)
        nextDate = try c.decodeIfPresent(String.self, forKey: .nextDate)
        fit = try c.decodeIfPresent(JobFit.self, forKey: .fit)
        ownFields = try c.decodeIfPresent([String].self, forKey: .ownFields)
    }
}

/// A posting's address. It is opened in the browser and compared to spot a role already kept, so only a
/// whole http or https address counts.
public enum JobLink {
    public static func url(_ text: String) -> URL? { parts(text)?.url }

    /// The posting's identity: the script's `normalizeLink_` (tools/hub-ledger/Code.gs), rule for rule, so a
    /// lead pasted here and a row in the shared sheet for one posting are one lead. Nil when it is not a link.
    public static func key(_ text: String?) -> String? {
        var rest = Substring.UnicodeScalarView((text ?? "").unicodeScalars)
        while let first = rest.first, isScriptSpace(first) { rest.removeFirst() }
        while let last = rest.last, isScriptSpace(last) { rest.removeLast() }
        guard !rest.contains(where: isScriptSpace) else { return nil }
        var address = String(Substring(rest))
        let lower = address.lowercased()
        guard let scheme = ["https://", "http://"].first(where: lower.hasPrefix) else { return nil }
        address = String(String.UnicodeScalarView(address.unicodeScalars.dropFirst(scheme.unicodeScalars.count)))

        var scalars = Substring.UnicodeScalarView(address.unicodeScalars)
        func take(until stops: String) -> String {
            let end = scalars.firstIndex { stops.unicodeScalars.contains($0) } ?? scalars.endIndex
            let taken = String(Substring(scalars[..<end]))
            scalars = scalars[end...]
            return taken
        }
        var host = take(until: "/?#").lowercased()
        guard !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard !host.isEmpty else { return nil }
        var path = take(until: "?#")
        while path.unicodeScalars.last == "/" { path.unicodeScalars.removeLast() }
        let written = scalars.first == "?" ? take(until: "#").dropFirst() : ""
        let query = written.split(separator: "&").map(String.init).filter { part in
            let name = part.prefix { $0 != "=" }.lowercased()
            return !(name.hasPrefix("utm_") || name == "gclid" || name == "fbclid")
        }
        // The script's sort is by UTF-16 code unit.
        .sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
        // Gmail names the thread in the fragment.
        let fragment = String(Substring(scalars))
        let thread = host == "mail.google.com" && fragment.unicodeScalars.count > 1 ? fragment : ""
        return "https://" + host + path + (query.isEmpty ? "" : "?" + query.joined(separator: "&")) + thread
    }

    /// What a JavaScript `\s` matches.
    private static func isScriptSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    private static func parts(_ text: String) -> URLComponents? {
        // An address cut short with an ellipsis leads somewhere else.
        guard !text.contains(where: \.isWhitespace), !text.contains("…"), !text.hasSuffix("..."),
              let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host,
              host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."),
              parts.user == nil, parts.password == nil else { return nil }
        return parts
    }
}

extension JobSwitchWorkspace {
    public func validate() throws {
        func fail(_ what: String) -> FinanceError { .invalidInput("Job switch \(what)") }
        func date(_ text: String?) -> Bool { text.map { HeldDay.number($0) != nil } ?? true }
        func amounts(_ values: [Double?]) -> Bool { values.compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1e12 } }
        func filled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        guard date(updatedOn) else { throw fail("date") }
        guard amounts([profile.minFixedAnnual, profile.targetFixedAnnual, profile.officeExtraAnnual]) else { throw fail("search pay") }
        if let current {
            guard amounts([current.fixedAnnual, current.bonusAnnual, current.monthlyInHand, current.paybackAmount]),
                  current.noticeDays.map({ $0 >= 0 }) ?? true else { throw fail("current pay") }
            guard date(current.joinedOn), date(current.paybackUntil) else { throw fail("current date") }
        }
        guard Set(leads.map(\.id)).count == leads.count, leads.allSatisfy({ filled($0.id) }) else { throw fail("lead id") }
        for lead in leads {
            guard filled(lead.company), filled(lead.role) else { throw fail("lead company or role") }
            guard JobLink.url(lead.link) != nil else { throw fail("lead link") }
            guard date(lead.foundOn), date(lead.nextDate) else { throw fail("lead date") }
            if let fit = lead.fit {
                guard (0...100).contains(fit.score), date(fit.ratedOn) else { throw fail("lead fit") }
            }
        }
    }
}

// MARK: Edits

/// A job as the owner types or changes it. Company, role and a whole web address are needed: the address is
/// how the phone and the shared sheet tell one job from another.
public struct JobLeadDraft: Equatable, Sendable {
    /// Nil for a new job.
    public let leadID: String?
    public var company: String
    public var role: String
    public var payText: String
    public var link: String
    public static let ownerSource = "Added by you"
    /// The four as the editor opened with them.
    private let opened: [String]

    public init() { leadID = nil; company = ""; role = ""; payText = ""; link = ""; opened = ["", "", "", ""] }

    public init(_ lead: JobLead) {
        leadID = lead.id; company = lead.company; role = lead.role; payText = lead.payText ?? ""; link = lead.link
        opened = [lead.company, lead.role, lead.payText ?? "", lead.link]
    }

    public var isChanged: Bool { [company, role, payText, link] != opened }

    func changed(_ field: KeyPath<JobLeadDraft, String>) -> Bool {
        let fields: [KeyPath<JobLeadDraft, String>] = [\.company, \.role, \.payText, \.link]
        return fields.firstIndex(of: field).map { self[keyPath: field] != opened[$0] } ?? false
    }

    var trimmedCompany: String { LedgerText.shown(company, max: 200) }
    var trimmedRole: String { LedgerText.shown(role, max: 200) }
    var trimmedPay: String? {
        let text = LedgerText.shown(payText, max: 200)
        return text.isEmpty ? nil : text
    }
    var trimmedLink: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why it cannot be saved, in words; nil once it can.
    public func problem(among leads: [JobLead]) -> String? {
        if trimmedCompany.isEmpty { return "Enter the company." }
        if trimmedRole.isEmpty { return "Enter the role." }
        if trimmedLink.isEmpty { return "Enter the posting's link." }
        guard trimmedLink.count <= 2000, JobLink.url(trimmedLink) != nil, let key = JobLink.key(trimmedLink) else {
            return "That is not a full web address."
        }
        // Two rows an older sync left with one address can still be corrected.
        if changed(\.link), leads.contains(where: { $0.id != leadID && JobLink.key($0.link) == key }) {
            return "That job is already in your list."
        }
        return nil
    }

    func newLead(key: String, taken: Set<String>, today: String) -> JobLead {
        let base = "lead-" + CardImporter.fnv1a(key)
        var id = base, number = 2
        while taken.contains(id) {
            id = "\(base)-\(number)"
            number += 1
        }
        // Typed, so a row the sheet already has for this address does not write over it.
        return JobLead(id: id, company: trimmedCompany, role: trimmedRole, payText: trimmedPay, link: trimmedLink,
                       source: Self.ownerSource, foundOn: today,
                       ownFields: trimmedPay == nil ? ["company", "role"] : ["company", "pay", "role"])
    }
}

extension JobSwitchWorkspace {
    /// The deleted postings' keys, oldest dropped first past this many.
    static let removedKept = 500

    mutating func dropLink(_ key: String) {
        removedLinks = Array(((removedLinks ?? []).filter { $0 != key } + [key]).suffix(Self.removedKept))
    }

    /// Whether the link was one the owner had deleted.
    @discardableResult mutating func keepLink(_ link: String) -> Bool {
        guard let key = JobLink.key(link), let removed = removedLinks, removed.contains(key) else { return false }
        let left = removed.filter { $0 != key }
        removedLinks = left.isEmpty ? nil : left
        return true
    }
}

extension FinanceWorkspace {
    public func settingUpJobSwitch(today: String) -> FinanceWorkspace {
        guard jobSwitch == nil else { return self }
        var next = self
        next.jobSwitch = JobSwitchWorkspace(updatedOn: today)
        return next
    }

    public func savingJobProfile(_ profile: JobSearchProfile, today: String) -> FinanceWorkspace {
        updatingJobSwitch(today: today) { $0.profile = profile }
    }

    /// A package with nothing in it is no package: what is not set stays not set.
    public func savingJobPackage(_ package: JobCurrentPackage, today: String) -> FinanceWorkspace {
        var kept = package
        let source = package.source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        kept.source = source.isEmpty ? nil : source
        return updatingJobSwitch(today: today) { $0.current = kept == JobCurrentPackage() ? nil : kept }
    }

    /// The parser already skips what is kept; this holds if the record changed while the answer was on screen.
    public func addingJobLeads(_ leads: [JobLead], today: String) -> FinanceWorkspace {
        updatingJobSwitch(today: today) { record in
            for lead in leads where !record.leads.contains(where: { $0.id == lead.id }) {
                var lead = lead
                // Added by hand or pasted again, so it is wanted after all: a new job, whose company, role and
                // pay the row the sheet kept does not replace.
                if record.keepLink(lead.link) {
                    var own = Set(lead.ownFields ?? []).union(["company", "role"])
                    if lead.payText != nil { own.insert("pay") }
                    lead.ownFields = own.sorted()
                }
                record.leads.append(lead)
            }
        }
    }

    public func updatingJobLead(id: String, status: JobLeadStatus, note: String?, nextDate: String?,
                                today: String) -> FinanceWorkspace {
        func kept(_ text: String?) -> String? {
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        return updatingJobSwitch(today: today) { record in
            guard let index = record.leads.firstIndex(where: { $0.id == id }) else { return }
            record.leads[index].status = status
            record.leads[index].note = kept(note)
            record.leads[index].nextDate = kept(nextDate)
        }
    }

    /// Adds a typed job, or saves what the draft changes of one that is there. Unchanged when the draft has
    /// a `problem`.
    public func savingJobLead(_ draft: JobLeadDraft, today: String) -> FinanceWorkspace {
        updatingJobSwitch(today: today) { record in
            guard draft.problem(among: record.leads) == nil, let key = JobLink.key(draft.trimmedLink) else { return }
            guard let id = draft.leadID else {
                record.leads.append(draft.newLead(key: key, taken: Set(record.leads.map(\.id)), today: today))
                record.keepLink(draft.trimmedLink)
                return
            }
            guard let index = record.leads.firstIndex(where: { $0.id == id }) else { return }
            var lead = record.leads[index]
            var own = Set(lead.ownFields ?? [])
            // Only what was typed over: a sync may have changed the rest while the job was open.
            if draft.changed(\.company), draft.trimmedCompany != lead.company {
                lead.company = draft.trimmedCompany; own.insert("company"); lead.fit = nil
            }
            if draft.changed(\.role), draft.trimmedRole != lead.role {
                lead.role = draft.trimmedRole; own.insert("role"); lead.fit = nil
            }
            if draft.changed(\.payText), draft.trimmedPay != lead.payText { lead.payText = draft.trimmedPay; own.insert("pay") }
            if draft.changed(\.link), draft.trimmedLink != lead.link {
                let old = JobLink.key(lead.link)
                if old != key {
                    // The sheet still has a row for the old address, which would come back as another job.
                    if let old { record.dropLink(old) }
                    record.keepLink(draft.trimmedLink)
                    // A rating is of the posting that was read.
                    lead.fit = nil
                }
                lead.link = draft.trimmedLink
            }
            lead.ownFields = own.isEmpty ? nil : own.sorted()
            record.leads[index] = lead
        }
    }

    public func removingJobLead(id: String, today: String) -> FinanceWorkspace {
        updatingJobSwitch(today: today) { record in
            guard let index = record.leads.firstIndex(where: { $0.id == id }) else { return }
            if let key = JobLink.key(record.leads[index].link) { record.dropLink(key) }
            record.leads.remove(at: index)
        }
    }

    /// An edit that changes nothing leaves the date too, so a stale tap saves nothing.
    private func updatingJobSwitch(today: String, _ edit: (inout JobSwitchWorkspace) -> Void) -> FinanceWorkspace {
        guard let record = jobSwitch else { return self }
        var changed = record
        edit(&changed)
        guard changed != record else { return self }
        changed.updatedOn = today
        var next = self
        next.jobSwitch = changed
        return next
    }
}
