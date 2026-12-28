import Foundation

/// The wire contract of the shared ledger, a Google Sheet behind the web app in tools/hub-ledger/Code.gs.
/// That script is authoritative; these types only spell its JSON. Nothing here touches the network.
public struct LedgerSheet: Codable, Equatable, Sendable {
    public var name: String?
    public var url: String?
    public init(name: String? = nil, url: String? = nil) { self.name = name; self.url = url }
}

/// A Leads row. Every field is text as the sheet holds it; a request leaves out what it does not change.
public struct LedgerLead: Codable, Equatable, Sendable {
    public var link: String?
    public var company, role, pay, workMode, location, source, foundOn, status, note, nextDate: String?
    public var updatedOn, updatedBy: String?
    /// The normalized link, and the sheet row. Answers only.
    public var id: String?
    public var row: Int?

    public init(link: String? = nil, company: String? = nil, role: String? = nil, pay: String? = nil,
                workMode: String? = nil, location: String? = nil, source: String? = nil, foundOn: String? = nil,
                status: String? = nil, note: String? = nil, nextDate: String? = nil, id: String? = nil, row: Int? = nil) {
        self.link = link; self.company = company; self.role = role; self.pay = pay; self.workMode = workMode
        self.location = location; self.source = source; self.foundOn = foundOn; self.status = status
        self.note = note; self.nextDate = nextDate; self.id = id; self.row = row
    }
}

public struct LedgerAgendaItem: Codable, Equatable, Sendable {
    public var date, time, area, item, status, detail: String
    public init(date: String, time: String = "", area: String, item: String, status: String, detail: String = "") {
        self.date = date; self.time = time; self.area = area; self.item = item; self.status = status; self.detail = detail
    }
}

/// An Inbox row still waiting for the owner.
public struct LedgerInboxRow: Codable, Equatable, Sendable {
    public var id: String
    public var addedOn, addedBy, kind, title, date, amount, detail, link: String?
    public var row: Int?

    public init(id: String, addedOn: String? = nil, addedBy: String? = nil, kind: String? = nil, title: String? = nil,
                date: String? = nil, amount: String? = nil, detail: String? = nil, link: String? = nil, row: Int? = nil) {
        self.id = id; self.addedOn = addedOn; self.addedBy = addedBy; self.kind = kind; self.title = title
        self.date = date; self.amount = amount; self.detail = detail; self.link = link; self.row = row
    }
}

public struct LedgerSkippedRow: Codable, Equatable, Sendable {
    public var row: Int
    public var reason: String
    public init(row: Int, reason: String) { self.row = row; self.reason = reason }
}

public enum LedgerInboxDecision: String, Codable, Sendable { case taken, declined }

public struct LedgerHandled: Codable, Equatable, Sendable {
    public var id: String
    public var status: LedgerInboxDecision
    public init(id: String, status: LedgerInboxDecision) { self.id = id; self.status = status }
}

public struct LedgerRequest: Encodable, Equatable, Sendable {
    public var op: String
    public var key: String?
    public var today: String?
    public var by: String?
    public var leads: [LedgerLead]?
    /// Absent leaves the Agenda tab alone; an empty list clears it.
    public var agenda: [LedgerAgendaItem]?
    public var inboxHandled: [LedgerHandled]?
    /// As `agenda`, for the Snapshot tab.
    public var snapshot: [LedgerSnapshotRow]?

    public static let claim = LedgerRequest(op: "claim")
    public static func ping(key: String) -> LedgerRequest { LedgerRequest(op: "ping", key: key) }
    public static func sync(key: String, today: String, leads: [LedgerLead] = [], agenda: [LedgerAgendaItem]? = nil,
                            inboxHandled: [LedgerHandled] = [], snapshot: [LedgerSnapshotRow]? = nil) -> LedgerRequest {
        LedgerRequest(op: "sync", key: key, today: today, by: "Hub", leads: leads.isEmpty ? nil : leads, agenda: agenda,
                      inboxHandled: inboxHandled.isEmpty ? nil : inboxHandled, snapshot: snapshot)
    }
}

/// What a sync changed in the sheet. Only the counts the app acts on are read.
public struct LedgerWrote: Decodable, Equatable, Sendable {
    /// Absent from a script older than the Snapshot tab.
    public var snapshotRows: Int?

    public init(snapshotRows: Int? = nil) { self.snapshotRows = snapshotRows }
}

public struct LedgerAnswer: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var message: String?
    public var version: Int?
    public var key: String?
    public var sheet: LedgerSheet?
    public var leads: [LedgerLead]?
    public var leadsSkipped: [LedgerSkippedRow]?
    public var inbox: [LedgerInboxRow]?
    public var inboxSkipped: [LedgerSkippedRow]?
    public var wrote: LedgerWrote?
    /// Why the Snapshot tab was not written or emptied, in the script's words. The rest of the sync went through.
    public var snapshotProblem: String?

    public init(ok: Bool = true, version: Int? = 1, key: String? = nil, sheet: LedgerSheet? = nil,
                leads: [LedgerLead]? = nil, leadsSkipped: [LedgerSkippedRow]? = nil,
                inbox: [LedgerInboxRow]? = nil, inboxSkipped: [LedgerSkippedRow]? = nil, wrote: LedgerWrote? = nil) {
        self.ok = ok; self.version = version; self.key = key; self.sheet = sheet; self.leads = leads
        self.leadsSkipped = leadsSkipped; self.inbox = inbox; self.inboxSkipped = inboxSkipped
        self.wrote = wrote
    }

    /// The answer, or the error it reports. Anything that is not the script's JSON is `unexpectedAnswer`:
    /// a wrong deployment setting answers with a sign-in page and status 200.
    public static func read(_ data: Data) throws -> LedgerAnswer {
        guard let answer = try? JSONDecoder().decode(LedgerAnswer.self, from: data) else { throw LedgerError.unexpectedAnswer }
        guard !answer.ok else { return answer }
        let message = LedgerText.shown(answer.message ?? "", max: 300)
        switch answer.error {
        case "unauthorized": throw LedgerError.unauthorized
        case "already_claimed": throw LedgerError.alreadyClaimed
        case "layout_changed": throw LedgerError.layoutChanged(message)
        case "too_large": throw LedgerError.tooLarge(message)
        case "bad_request", "not_open": throw LedgerError.refused(message)
        default: throw LedgerError.unexpectedAnswer
        }
    }
}

public enum LedgerError: LocalizedError, Equatable, Sendable {
    case invalidAddress, unauthorized, alreadyClaimed, unexpectedAnswer
    case layoutChanged(String), tooLarge(String), refused(String), unreachable(String)
    case server(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "Paste the web app address: it starts with https://script.google.com/macros/s/ and ends with /exec."
        case .unauthorized: "The ledger no longer accepts this \(HubDevice.phone)'s key. Reconnect to get a new one."
        case .alreadyClaimed: "This ledger is already connected. In the sheet, choose Hub ledger > Reset connection, then Allow a phone to connect, and connect again."
        case .unexpectedAnswer: "The ledger did not answer as expected. Check the deployment's access is set to Anyone."
        case .layoutChanged(let why), .tooLarge(let why): why
        case .refused(let why): "The ledger did not accept the request: \(why)"
        case .unreachable(let why): "The ledger could not be reached: \(why)"
        case .server(let code): "The ledger had a problem (HTTP \(code)). Try again later."
        }
    }
}

/// The only address the key is ever sent to.
public enum LedgerAddress {
    public static func url(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.wholeMatch(of: #/https://script\.google\.com/macros/s/[A-Za-z0-9_\-]+/exec/#) != nil else { return nil }
        return URL(string: trimmed)
    }
}

/// Text from the sheet was typed by an outside program.
public enum LedgerText {
    /// A cell as the script writes it (`text_` in Code.gs), for comparing the phone's value with the sheet's.
    /// Sheets drops a leading apostrophe, so both sides do.
    public static func cell(_ text: String?) -> String {
        var value = (text ?? "").replacing(#/[\r\n\t]+/#, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        while value.utf16.count > 2000 { value.removeLast() }
        if value.hasPrefix("'") { value.removeFirst() }
        return value
    }

    /// A cell as it is shown and kept: plain text, no control or direction-override characters, capped.
    public static func shown(_ text: String?, max: Int = 2000) -> String {
        let flat = (text ?? "").replacing(#/[\r\n\t]+/#, with: " ")
        let clean = flat.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: false
            default: scalar.properties.generalCategory != .control
            }
        }
        // Trimmed as the records' own checks trim, so nothing they would call empty passes as text.
        return String(String(String.UnicodeScalarView(clean)).trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
    }
}
