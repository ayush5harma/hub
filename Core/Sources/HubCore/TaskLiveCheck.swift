import Foundation

/// The outside status page a to-do's live check reads. Written in the plan as a plain string.
public enum TaskLiveCheckKind: Codable, Hashable, Sendable {
    /// Madhya Pradesh Revenue Case Management System, citizen application status
    /// (rcms.mp.gov.in/citizen/applicationstatus.aspx): no login and no captcha.
    case mpRCMSApplicationStatus
    /// Madhya Pradesh land records (webgis2.mpbhulekh.gov.in): who is recorded as owner of a survey
    /// number, and whether the person's own name is on it yet. Needs a captcha on every lookup.
    case mpBhulekhOwnerRecord
    /// A kind written by a later build. Decoding it must not fail, or an older build could not load
    /// a newer plan at all; it is kept as written so saving does not lose it, and never acted on.
    case unsupported(String)

    public init(rawValue: String) {
        switch rawValue {
        case "mpRCMSApplicationStatus": self = .mpRCMSApplicationStatus
        case "mpBhulekhOwnerRecord": self = .mpBhulekhOwnerRecord
        default: self = .unsupported(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .mpRCMSApplicationStatus: "mpRCMSApplicationStatus"
        case .mpBhulekhOwnerRecord: "mpBhulekhOwnerRecord"
        case .unsupported(let raw): raw
        }
    }

    /// Whether this build can check, judge and show a check of this kind.
    public var isSupported: Bool {
        if case .unsupported = self { return false }
        return true
    }

    /// The short name the owner knows the page by.
    public var sourceName: String {
        switch self {
        case .mpRCMSApplicationStatus: "RCMS"
        case .mpBhulekhOwnerRecord: "MP Bhulekh"
        case .unsupported: "Live check"
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// A to-do whose progress an outside office publishes: Hub asks the office's page itself and keeps
/// the last answer, so the owner sees where the application stands without opening the site.
public struct TaskLiveCheck: Codable, Sendable, Equatable {
    public var kind: TaskLiveCheckKind
    /// What the page is searched by: the application number (LSK ID or registry number also work there).
    public var reference: String
    /// The last answer read; nil until the first check succeeds.
    public var lastResult: TaskLiveCheckResult?
    /// When the status or stage last differed from the answer before it (ISO 8601 date-time).
    /// The first answer is not a change, so a check that has only ever seen one stage has none.
    public var changedAt: String?
    /// What a land-record check looks up. Present exactly for `mpBhulekhOwnerRecord` (a check of that
    /// kind without it is invalid) and absent from every other check's JSON.
    public var landRecord: LandRecordQuery?

    public init(kind: TaskLiveCheckKind, reference: String, lastResult: TaskLiveCheckResult? = nil, changedAt: String? = nil,
                landRecord: LandRecordQuery? = nil) {
        self.kind = kind; self.reference = reference; self.lastResult = lastResult; self.changedAt = changedAt
        self.landRecord = landRecord
    }

    /// "RCMS: In process · With the presiding officer", the words of the to-do's row and of the sheet's
    /// Snapshot tab. Nil before the first answer.
    public var statusLine: String? {
        guard kind.isSupported, let result = lastResult else { return nil }
        let summary = result.plainSummary
        // "MP Bhulekh: your name is on the record": the sentence continues the source's name.
        guard kind == .mpBhulekhOwnerRecord else { return "\(kind.sourceName): \(summary)" }
        return "\(kind.sourceName): \(summary.prefix(1).lowercased())\(summary.dropFirst())"
    }

    /// A check older than this starts again by itself when the to-do is opened.
    public static let staleAfter: TimeInterval = 24 * 60 * 60
    /// How long a change stays called out on the to-do.
    public static let changeShownFor: TimeInterval = 7 * 24 * 60 * 60
    public static let referenceLimit = 64

    /// Application, LSK and registry numbers measured on the portal are ASCII letters, digits and
    /// hyphens; dots, slashes and underscores are allowed for other offices' numbering. Anything
    /// else (spaces, `&`, `=`, markup) is refused so the search box gets exactly what was saved.
    public static func isValidReference(_ text: String) -> Bool {
        (1...referenceLimit).contains(text.count)
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-/._".unicodeScalars.contains($0)) }
    }

    /// Whether the stored answer alone says the step is done. A land record says so once the name is
    /// listed. An RCMS answer never does: only "in process" wording has been seen on the portal, so
    /// no status, stage or order date can be read as closed (an order can also refuse).
    public var isFinished: Bool {
        kind == .mpBhulekhOwnerRecord && lastResult?.ownerListed == true
    }

    /// This check with `result` as its last answer; `changedAt` moves to the result's time when the
    /// status or stage differs from the answer before it (for a land record: when the name's
    /// presence or the record's digest differs). A result read without the detailed view takes that
    /// view's fields from the answer before, so the stage is compared with the last one actually
    /// read rather than with nothing.
    public func recording(_ result: TaskLiveCheckResult) -> TaskLiveCheck {
        var next = self
        var result = result
        if result.detailUnread == true, let previous = lastResult, kind == .mpBhulekhOwnerRecord {
            // The parcel facts come from a second call; without it the earlier ones stand.
            result.area = previous.area
            result.landUse = previous.landUse
        } else if result.detailUnread == true, let previous = lastResult {
            result.stage = previous.stage
            result.caseNumber = result.caseNumber ?? previous.caseNumber
            result.orderDate = previous.orderDate
            result.patwariReport = previous.patwariReport
            result.patwariReportDate = previous.patwariReportDate
            result.noticeServed = previous.noticeServed
            result.noticeDate = previous.noticeDate
        }
        if let previous = lastResult {
            let changed = kind == .mpBhulekhOwnerRecord
                ? previous.ownerListed != result.ownerListed || previous.recordDigest != result.recordDigest
                : previous.status != result.status || previous.stage != result.stage
            if changed { next.changedAt = result.checkedAt }
        }
        next.lastResult = result
        return next
    }

    /// True with no answer yet, an unreadable check time, or one at least `staleAfter` old. A check
    /// time ahead of `now` (a clock set back) is not due, so the to-do does not check on every open.
    public func isDue(now: Date) -> Bool {
        guard let checked = lastResult.flatMap({ Self.date($0.checkedAt) }) else { return true }
        return now.timeIntervalSince(checked) >= Self.staleAfter
    }

    public func changedRecently(now: Date) -> Bool {
        guard let changed = changedAt.flatMap(Self.date) else { return false }
        let age = now.timeIntervalSince(changed)
        return age >= 0 && age <= Self.changeShownFor
    }

    /// "2026-12-07T04:30:00Z": UTC, whole seconds, as the app writes check times.
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Reads an ISO 8601 date-time with a zone (Z or an offset such as +05:30), with or without
    /// fractional seconds; a bare day or anything else is nil.
    public static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

/// One answer from the status page. Text keeps the portal's own words; dates are YYYY-MM-DD.
/// Party names and phone numbers on the page are never read into it.
public struct TaskLiveCheckResult: Codable, Sendable, Equatable {
    /// When Hub read the page (ISO 8601 date-time).
    public var checkedAt: String
    /// The application's status as the portal wrote it, e.g. "InProces".
    public var status: String
    /// The case's stage from the detailed view, e.g. "Submited To PO".
    public var stage: String?
    public var caseNumber: String?
    /// The court the case was registered in.
    public var court: String?
    /// The day the application was made.
    public var filedOn: String?
    public var orderDate: String?
    /// Whether the patwari's report has arrived, in the portal's words.
    public var patwariReport: String?
    public var patwariReportDate: String?
    /// Whether the notice was served, in the portal's words.
    public var noticeServed: String?
    public var noticeDate: String?
    /// True when the search answered but the portal's detailed view could not be read on this check;
    /// the stage, order, report and notice fields are then the previous answer's. Absent otherwise.
    public var detailUnread: Bool?
    /// Land record: whether one of the looked-for spellings is among the owners of any of the surveys.
    public var ownerListed: Bool?
    /// Land record: only the person's own share, per survey, e.g. "412/3: 7/120".
    public var ownerShare: String?
    /// Land record: how many owners the record lists, over all the surveys.
    public var ownerCount: Int?
    /// Land record: the parcel's extent as the portal gives it.
    public var area: String?
    public var landUse: String?
    /// Land record: the first 16 hex characters of a SHA-256 over the owners' normalised
    /// "survey|name|share" lines (LandRecordDigest), so a change in the record is noticed while no
    /// owner's name is stored.
    public var recordDigest: String?

    /// The longest text field validation accepts; the measured court name is about 70 characters.
    public static let textLimit = 300
    /// The most UTF-8 bytes a text field may take: one Character can carry any number of combining
    /// marks, so the character count alone does not bound it. Devanagari cells on the measured page
    /// ran 3.3-4.2 bytes a character (a 55-character court name is 182 bytes), so 4 a character.
    public static let byteLimit = 1_200

    /// Within both limits.
    public static func fits(_ text: String) -> Bool {
        text.count <= textLimit && text.utf8.count <= byteLimit
    }

    /// The longest start of `text` within both limits, cut only between characters, so a letter
    /// never loses its marks; a first character already over the byte limit leaves "".
    public static func clipped(_ text: String) -> String {
        var end = text.startIndex
        var count = 0
        var bytes = 0
        while end < text.endIndex, count < textLimit {
            let size = text[end].utf8.count
            guard bytes + size <= byteLimit else { break }
            bytes += size
            count += 1
            end = text.index(after: end)
        }
        return String(text[..<end])
    }

    public init(checkedAt: String, status: String, stage: String? = nil, caseNumber: String? = nil, court: String? = nil,
                filedOn: String? = nil, orderDate: String? = nil, patwariReport: String? = nil, patwariReportDate: String? = nil,
                noticeServed: String? = nil, noticeDate: String? = nil, detailUnread: Bool? = nil,
                ownerListed: Bool? = nil, ownerShare: String? = nil, ownerCount: Int? = nil, area: String? = nil,
                landUse: String? = nil, recordDigest: String? = nil) {
        self.checkedAt = checkedAt; self.status = status; self.stage = stage; self.caseNumber = caseNumber; self.court = court
        self.filedOn = filedOn; self.orderDate = orderDate; self.patwariReport = patwariReport
        self.patwariReportDate = patwariReportDate; self.noticeServed = noticeServed; self.noticeDate = noticeDate
        self.detailUnread = detailUnread
        self.ownerListed = ownerListed; self.ownerShare = ownerShare; self.ownerCount = ownerCount; self.area = area
        self.landUse = landUse; self.recordDigest = recordDigest
    }

    public var plainStatus: String {
        guard let ownerListed else { return RCMSStatusPage.plain(status) }
        return ownerListed ? LandRecordText.listed : LandRecordText.notListed
    }
    public var plainStage: String? { stage.map(RCMSStatusPage.plain) }

    /// "In process · With the presiding officer": the status, then the stage unless it reads the same.
    public var plainSummary: String {
        guard let stage = plainStage, stage.caseInsensitiveCompare(plainStatus) != .orderedSame else { return plainStatus }
        return "\(plainStatus) · \(stage)"
    }
}
