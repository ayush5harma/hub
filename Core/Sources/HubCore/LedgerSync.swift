import Foundation

public enum LedgerLeadField: String, Codable, CaseIterable, Comparable, Sendable {
    case status, note, nextDate
    public static func < (a: LedgerLeadField, b: LedgerLeadField) -> Bool { a.rawValue < b.rawValue }
}

/// An Inbox row as kept on the phone: cleaned, capped and shown as plain text.
public struct LedgerInboxItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// task, bill, date or note.
    public var kind: String
    public var title: String
    /// yyyy-MM-dd, or nil with `dateText` holding what was written instead.
    public var date: String?
    public var dateText: String?
    public var amount: String?
    public var detail: String?
    public var link: String?
    public var addedBy: String?

    /// Only a web page is ever opened.
    public var url: URL? { link.flatMap(JobLink.url) }
}

/// A sheet row the phone could not use, and why.
public struct LedgerRowNotice: Codable, Equatable, Sendable {
    public enum Tab: String, Codable, Sendable { case leads = "Leads", inbox = "Inbox" }
    public var tab: Tab
    public var row: Int
    public var reason: String
    public init(tab: Tab, row: Int, reason: String) { self.tab = tab; self.row = row; self.reason = reason }
}

/// What the phone keeps about the shared ledger, saved with the plan so that a change made offline and the
/// mark that it still has to be sent are written together and survive a restart.
public struct LedgerState: Codable, Equatable, Sendable {
    /// Lead id to the fields the owner changed here and the sheet does not show yet.
    public var changes: [String: [LedgerLeadField]] = [:]
    /// Links of the leads the sheet has had.
    public var known: [String] = []
    public var inbox: [LedgerInboxItem] = []
    /// Accepted or declined here and not yet stamped in the sheet.
    public var decisions: [String: LedgerInboxDecision] = [:]
    public var notices: [LedgerRowNotice] = []
    public var sheetName: String?
    public var sheetURL: String?
    public var lastSyncedAt: String?
    public var shareAgenda = false
    public var includeAmounts = false
    /// Sharing was switched off and the Agenda tab has not been emptied yet.
    public var agendaNeedsClearing = false
    /// The Snapshot tab's own switch, off unless the owner turns it on.
    public var shareSnapshot = false
    /// Sharing was switched off and the script has not yet said the Snapshot tab is empty.
    public var snapshotNeedsClearing = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        changes = try c.decodeIfPresent([String: [LedgerLeadField]].self, forKey: .changes) ?? [:]
        known = try c.decodeIfPresent([String].self, forKey: .known) ?? []
        inbox = try c.decodeIfPresent([LedgerInboxItem].self, forKey: .inbox) ?? []
        decisions = try c.decodeIfPresent([String: LedgerInboxDecision].self, forKey: .decisions) ?? [:]
        notices = try c.decodeIfPresent([LedgerRowNotice].self, forKey: .notices) ?? []
        sheetName = try c.decodeIfPresent(String.self, forKey: .sheetName)
        sheetURL = try c.decodeIfPresent(String.self, forKey: .sheetURL)
        lastSyncedAt = try c.decodeIfPresent(String.self, forKey: .lastSyncedAt)
        shareAgenda = try c.decodeIfPresent(Bool.self, forKey: .shareAgenda) ?? false
        includeAmounts = try c.decodeIfPresent(Bool.self, forKey: .includeAmounts) ?? false
        agendaNeedsClearing = try c.decodeIfPresent(Bool.self, forKey: .agendaNeedsClearing) ?? false
        shareSnapshot = try c.decodeIfPresent(Bool.self, forKey: .shareSnapshot) ?? false
        snapshotNeedsClearing = try c.decodeIfPresent(Bool.self, forKey: .snapshotNeedsClearing) ?? false
    }

    /// A connection this phone has no record of. The figures' switch is off, so a Snapshot tab an earlier
    /// connection filled is owed a clear; one empty send costs nothing where there was none.
    public static var newConnection: LedgerState {
        var state = LedgerState()
        state.snapshotNeedsClearing = true
        return state
    }

    /// What goes to the sheet is chosen on the phone, so a copy of the state taking the place of `own`
    /// (from a file, an update or an older save) never brings its switches with it. `newSheet`: the copy
    /// goes to a sheet the choices were not made for. `bringsSheet`: the sheet comes with the copy, so
    /// what the copy had filled in it is owed a clear.
    public mutating func keepSharing(of own: LedgerState?, newSheet: Bool = false, bringsSheet: Bool = false) {
        let filled = (agenda: shareAgenda || agendaNeedsClearing, snapshot: shareSnapshot || snapshotNeedsClearing)
        shareAgenda = !newSheet && own?.shareAgenda == true
        includeAmounts = !newSheet && own?.includeAmounts == true
        shareSnapshot = !newSheet && own?.shareSnapshot == true
        agendaNeedsClearing = !shareAgenda && (own?.agendaNeedsClearing == true || bringsSheet && filled.agenda)
        snapshotNeedsClearing = !shareSnapshot && (own?.snapshotNeedsClearing == true || bringsSheet && filled.snapshot)
    }

    public var sheet: LedgerSheet? {
        sheetName == nil && sheetURL == nil ? nil : LedgerSheet(name: sheetName, url: sheetURL)
    }

    public var suggestions: [LedgerInboxItem] { inbox.filter { decisions[$0.id] == nil } }
    public var handled: [LedgerHandled] { decisions.sorted { $0.key < $1.key }.map { LedgerHandled(id: $0.key, status: $0.value) } }

    /// Marks what an edit on this phone changed. `removed` are the link keys deleted before the edit.
    public mutating func noteLeadEdits(before: [JobLead], after: [JobLead], removed: Set<String> = []) {
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for lead in after {
            guard let was = old[lead.id] else {
                // Added again after a delete is a new job: the row the sheet kept must not bring its marks back.
                if let key = JobLink.key(lead.link), removed.contains(key) { changes[lead.id] = LedgerLeadField.allCases.sorted() }
                continue
            }
            // A new address may already have a row with older marks; what is set here goes with the job.
            let moved = JobLink.key(was.link) != JobLink.key(lead.link)
            let changed = LedgerLeadField.allCases.filter {
                let now = LedgerMerge.value($0, of: lead)
                return LedgerMerge.value($0, of: was) != now
                    || (moved && !now.isEmpty && !($0 == .status && lead.status == .new))
            }
            if !changed.isEmpty { changes[lead.id] = Set((changes[lead.id] ?? []) + changed).sorted() }
        }
        // A deleted lead owes the sheet nothing; left here, adding it again would send its old marks.
        for gone in Set(old.keys).subtracting(after.map(\.id)) { changes[gone] = nil }
    }

    public mutating func setAgendaSharing(_ on: Bool) {
        guard on != shareAgenda else { return }
        shareAgenda = on
        agendaNeedsClearing = !on
    }

    /// What this sync sends for the Agenda tab: the items while sharing, one empty list after it is switched
    /// off, otherwise nothing.
    public func agenda(_ items: () -> [LedgerAgendaItem]) -> [LedgerAgendaItem]? {
        shareAgenda ? items() : agendaNeedsClearing ? [] : nil
    }

    public mutating func agendaSent(_ items: [LedgerAgendaItem]) {
        if !shareAgenda && items.isEmpty { agendaNeedsClearing = false }
    }

    public mutating func setSnapshotSharing(_ on: Bool) {
        guard on != shareSnapshot else { return }
        shareSnapshot = on
        snapshotNeedsClearing = !on
    }

    /// What this sync sends for the Snapshot tab, by the rule of `agenda`.
    public func snapshot(_ rows: () -> [LedgerSnapshotRow]) -> [LedgerSnapshotRow]? {
        shareSnapshot ? rows() : snapshotNeedsClearing ? [] : nil
    }

    /// `written` is the script's count. A script from before the tab ignores the field and sends none,
    /// so the clear stays owed until one confirms it.
    public mutating func snapshotSent(_ rows: [LedgerSnapshotRow], written: Int?) {
        if !shareSnapshot && rows.isEmpty && written != nil { snapshotNeedsClearing = false }
    }

    /// True when the sheet's script is older than this switch and the owner has to paste the new one.
    public func scriptIgnoredSnapshot(sent: [LedgerSnapshotRow]?, written: Int?, problem: String? = nil) -> Bool {
        shareSnapshot && sent != nil && written == nil && problem == nil
    }
}

extension PlanData {
    /// This plan as it may take the place of `own` on the phone: see `LedgerState.keepSharing`,
    /// `AppleSync.kept` and `HubConnections.keepingDestinations`. Every writer of outside content goes through
    /// here. `hasPlan`: false on a device with no plan of its own yet, which takes the file's calendar and list
    /// choices. `linksStand`: an update to `own` itself.
    public func keepingSharing(of own: PlanData, linksStand: Bool = false, hasPlan: Bool = true) -> PlanData {
        var next = self
        var state = next.ledger ?? LedgerState()
        state.keepSharing(of: own.ledger)
        if next.ledger != nil || state != LedgerState() { next.ledger = state }
        if hasPlan {
            let theirs = next.hubConnections ?? HubConnections()
            let kept = theirs.keepingDestinations(of: own.hubConnections ?? HubConnections(), update: linksStand)
            if !kept.sameDestinations(as: theirs) { next.hubConnections = kept }
        }
        let sync = AppleSync.kept(own.hubConnections?.sync, linksStand: linksStand)
        if next.hubConnections?.sync != sync {
            var connections = next.hubConnections ?? HubConnections()
            connections.sync = sync
            next.hubConnections = connections
        }
        return next
    }

    /// The only way a suggestion changes the plan: it becomes a new open to-do. It never touches money,
    /// another item or its date.
    public mutating func acceptSuggestion(_ id: String) {
        guard var state = ledger, let item = state.suggestions.first(where: { $0.id == id }) else { return }
        var notes: [String] = []
        if let text = item.dateText { notes.append("Date as written: \(text)") }
        if let amount = item.amount { notes.append("Amount: \(amount)") }
        if let detail = item.detail { notes.append(detail) }
        if let url = item.url { notes.append(url.absoluteString) }
        notes.append("Added\(item.addedBy.map { " by " + $0 } ?? "") through the shared ledger.")
        let taskID = "todo-ledger-\(item.id)"
        if !tasks.contains(where: { $0.id == taskID }) {
            tasks.append(JourneyTask(id: taskID, stage: .handover, title: item.title, detail: "", required: false,
                                     dueDate: item.date ?? "", notes: notes.joined(separator: "\n")))
        }
        state.decisions[id] = .taken
        ledger = state
    }

    public mutating func declineSuggestion(_ id: String) {
        guard ledger?.suggestions.contains(where: { $0.id == id }) == true else { return }
        ledger?.decisions[id] = .declined
    }
}

/// Puts the sheet and the phone together.
///
/// The rule for both directions: a field the owner changed here and the sheet does not show yet keeps the
/// phone's value and is sent again; every other field is the sheet's. Only status, note and next date can be
/// changed here. A lead the sheet does not have is sent whole.
public enum LedgerMerge {
    /// What to send after a pull, and the state with anything newly owed to the sheet marked.
    public static func prepare(_ leads: [JobLead], state: LedgerState, answer: LedgerAnswer) -> (send: [LedgerLead], state: LedgerState) {
        var state = state
        var send: [LedgerLead] = []
        let rows = byKey(answer.leads ?? [])
        let known = Set(state.known)
        var seen = Set<String>()
        for lead in leads {
            guard let key = JobLink.key(lead.link), seen.insert(key).inserted else { continue }
            var fields = Set(state.changes[lead.id] ?? [])
            if let row = rows[key] {
                if !known.contains(key) {
                    // First sight: what the owner set here fills the sheet's empty cells rather than vanishing.
                    if lead.status != .new, ["", "new"].contains(cell(.status, of: row)) { fields.insert(.status) }
                    for field in [LedgerLeadField.note, .nextDate] where !value(field, of: lead).isEmpty && cell(field, of: row).isEmpty {
                        fields.insert(field)
                    }
                    if !fields.isEmpty { state.changes[lead.id] = fields.sorted() }
                }
                let differing = fields.filter { value($0, of: lead) != cell($0, of: row) }
                if !differing.isEmpty { send.append(partial(row.link ?? lead.link, lead, differing)) }
            } else if known.contains(key), answer.leadsSkipped?.isEmpty == false {
                // Its row may be one of those the sheet cannot read; a whole lead would be written over it.
                if !fields.isEmpty { send.append(partial(lead.link, lead, fields)) }
            } else {
                send.append(LedgerLead(link: lead.link, company: lead.company, role: lead.role, pay: lead.payText ?? "",
                                       workMode: lead.workMode.rawValue, location: lead.location ?? "", source: lead.source ?? "",
                                       foundOn: lead.foundOn ?? "", status: lead.status.rawValue,
                                       note: value(.note, of: lead), nextDate: value(.nextDate, of: lead)))
            }
        }
        return (send, state)
    }

    /// The leads and state after a sync answer. `leads` and `state` are as they are now, so an edit made while
    /// the request was out is still owed to the sheet. `removed` are the link keys the owner deleted: the
    /// sheet keeps those rows, and they are not taken in again.
    public static func apply(_ answer: LedgerAnswer, to leads: [JobLead], state: LedgerState,
                             at time: String, removed: Set<String> = []) -> (leads: [JobLead], state: LedgerState) {
        var state = state
        var notices = (answer.leadsSkipped ?? []).map { notice(.leads, $0) }
        var rows: [(key: String, row: LedgerLead, lead: JobLead)] = []
        var keys = Set<String>()
        for row in answer.leads ?? [] {
            guard let key = JobLink.key(row.link), !keys.contains(key) else { continue }
            let number = row.row ?? 0
            func refuse(_ reason: String) { notices.append(LedgerRowNotice(tab: .leads, row: number, reason: reason)) }
            let company = LedgerText.shown(row.company, max: 200), role = LedgerText.shown(row.role, max: 200)
            let link = LedgerText.shown(row.link, max: 2001)
            guard !company.isEmpty, !role.isEmpty else { refuse("The company or role has no readable text."); continue }
            guard link.count <= 2000, JobLink.url(link) != nil else { refuse("The link is not a full web address Hub can open."); continue }
            func text(_ value: String?, max: Int = 200) -> String? {
                let shown = LedgerText.shown(value, max: max)
                return shown.isEmpty ? nil : shown
            }
            func date(_ value: String?, _ column: String) -> String? {
                guard let written = text(value) else { return nil }
                if HeldDay.number(written) != nil { return written }
                refuse("\(column) is not a date written yyyy-MM-dd, so it is not shown.")
                return nil
            }
            keys.insert(key)
            rows.append((key, row, JobLead(
                id: "", company: company, role: role, payText: text(row.pay),
                workMode: JobWorkMode(rawValue: row.workMode ?? "") ?? .unknown, location: text(row.location), link: link,
                source: text(row.source), foundOn: date(row.foundOn, "Found on"),
                status: JobLeadStatus(rawValue: row.status ?? "") ?? .new, note: text(row.note, max: 2000),
                nextDate: date(row.nextDate, "Next date"))))
        }

        let byKey = Dictionary(rows.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var result = leads
        var matched = Set<String>()
        for index in result.indices {
            let local = result[index]
            guard let key = JobLink.key(local.link), let found = byKey[key], matched.insert(key).inserted else { continue }
            let owed = (state.changes[local.id] ?? []).filter { value($0, of: local) != cell($0, of: found.row) }
            var lead = found.lead
            lead.id = local.id
            lead.foundOn = lead.foundOn ?? local.foundOn
            // The sheet has no column for it.
            lead.fit = local.fit
            lead.ownFields = local.ownFields
            for field in local.ownFields ?? [] {
                switch field {
                case "company": lead.company = local.company
                case "role": lead.role = local.role
                case "pay": lead.payText = local.payText
                default: break
                }
            }
            if owed.contains(.status) { lead.status = local.status }
            if owed.contains(.note) { lead.note = local.note }
            if owed.contains(.nextDate) { lead.nextDate = local.nextDate }
            result[index] = lead
            state.changes[local.id] = owed.isEmpty ? nil : owed
        }
        var taken = Set(result.map(\.id))
        for found in rows where !matched.contains(found.key) && !removed.contains(found.key) {
            var lead = found.lead
            let base = "lead-" + CardImporter.fnv1a(found.key)
            var id = base, number = 2
            while taken.contains(id) {
                id = "\(base)-\(number)"
                number += 1
            }
            taken.insert(id)
            lead.id = id
            result.append(lead)
        }
        state.known = Set(state.known).union(keys).sorted()

        var inbox: [LedgerInboxItem] = []
        var ids = Set<String>()
        for row in answer.inbox ?? [] where row.id.wholeMatch(of: #/[0-9a-f]{1,64}/#) != nil && ids.insert(row.id).inserted {
            func text(_ value: String?, max: Int) -> String? {
                let shown = LedgerText.shown(value, max: max)
                return shown.isEmpty ? nil : shown
            }
            guard inbox.count < 100, let title = text(row.title, max: 200) else { continue }
            let written = text(row.date, max: 100)
            let date = written.flatMap { HeldDay.number($0) == nil ? nil : $0 }
            let kind = ["task", "bill", "date", "note"].contains(row.kind ?? "") ? row.kind! : "note"
            inbox.append(LedgerInboxItem(id: row.id, kind: kind, title: title, date: date,
                                         dateText: date == nil ? written : nil, amount: text(row.amount, max: 60),
                                         detail: text(row.detail, max: 1000), link: text(row.link, max: 2000),
                                         addedBy: text(row.addedBy, max: 60)))
        }
        state.inbox = inbox
        state.decisions = state.decisions.filter { decision in answer.inbox?.contains { $0.id == decision.key } == true }

        notices += (answer.inboxSkipped ?? []).map { notice(.inbox, $0) }
        state.notices = Array(notices.sorted { ($0.tab.rawValue, $0.row) > ($1.tab.rawValue, $1.row) }.reversed().prefix(100))
        if let sheet = answer.sheet {
            let name = LedgerText.shown(sheet.name, max: 100)
            state.sheetName = name.isEmpty ? nil : name
            state.sheetURL = sheet.url.flatMap { JobLink.url($0)?.scheme == "https" ? $0 : nil }
        }
        state.lastSyncedAt = time
        return (result, state)
    }

    /// The first row of each link, as the script writes.
    private static func byKey(_ rows: [LedgerLead]) -> [String: LedgerLead] {
        Dictionary(rows.compactMap { row in JobLink.key(row.link).map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
    }

    static func value(_ field: LedgerLeadField, of lead: JobLead) -> String {
        switch field {
        case .status: lead.status.rawValue
        case .note: LedgerText.cell(lead.note)
        case .nextDate: LedgerText.cell(lead.nextDate)
        }
    }

    private static func cell(_ field: LedgerLeadField, of row: LedgerLead) -> String {
        switch field {
        case .status: LedgerText.cell(row.status)
        case .note: LedgerText.cell(row.note)
        case .nextDate: LedgerText.cell(row.nextDate)
        }
    }

    private static func partial(_ link: String, _ lead: JobLead, _ fields: Set<LedgerLeadField>) -> LedgerLead {
        LedgerLead(link: link, status: fields.contains(.status) ? value(.status, of: lead) : nil,
                   note: fields.contains(.note) ? value(.note, of: lead) : nil,
                   nextDate: fields.contains(.nextDate) ? value(.nextDate, of: lead) : nil)
    }

    private static func notice(_ tab: LedgerRowNotice.Tab, _ row: LedgerSkippedRow) -> LedgerRowNotice {
        LedgerRowNotice(tab: tab, row: row.row, reason: LedgerText.shown(row.reason, max: 300))
    }
}
