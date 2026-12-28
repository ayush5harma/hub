import Foundation
import CryptoKit

/// One survey number (khasra) to look up. `parcelID` is the portal's own id for it once known; the
/// client finds it from the number when absent.
public struct LandSurvey: Codable, Sendable, Equatable, Hashable {
    public var surveyNo: String
    public var parcelID: String?
    public init(surveyNo: String, parcelID: String? = nil) { self.surveyNo = surveyNo; self.parcelID = parcelID }
}

/// What a land-record live check asks the MP Bhulekh portal: the village, the survey numbers of the
/// plot, and the spellings of the person's name to look for among the owners.
public struct LandRecordQuery: Codable, Sendable, Equatable {
    /// The portal's `loc_id` for the village (its village_id, not the LGD code).
    public var villageID: Int
    /// "Sample village, Sample tehsil", for display only; never sent.
    public var place: String?
    public var surveys: [LandSurvey]
    /// The person's name in the scripts and spellings the record may use. Any one found in an owner's
    /// name counts (LandNameMatch).
    public var lookFor: [String]

    public static let surveyRange = 1...4
    public static let lookForRange = 1...6
    /// Characters (Unicode scalars, so a Devanagari name is not cut short by combining marks).
    public static let lookForLength = 4...80
    /// Four survey numbers joined by "_" must stay within TaskLiveCheck.referenceLimit (64): 4 x 14 + 3 = 59.
    public static let surveyNoLimit = 14
    public static let parcelIDLimit = 64
    public static let placeLimit = 120

    public init(villageID: Int, place: String? = nil, surveys: [LandSurvey], lookFor: [String]) {
        self.villageID = villageID; self.place = place; self.surveys = surveys; self.lookFor = lookFor
    }

    /// The survey numbers as a to-do's `reference`: valid under TaskLiveCheck.isValidReference, which
    /// allows no comma or space, so "_" separates them.
    public var reference: String { surveys.map(\.surveyNo).joined(separator: "_") }

    /// The survey numbers for a person to read: "412/3, 412/1/3".
    public var surveysText: String { surveys.map(\.surveyNo).joined(separator: ", ") }

    public static func isValidSurveyNo(_ text: String) -> Bool {
        (1...surveyNoLimit).contains(text.count) && TaskLiveCheck.isValidReference(text)
    }

    static func isValidParcelID(_ text: String) -> Bool {
        (1...parcelIDLimit).contains(text.count)
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.:".unicodeScalars.contains($0)) }
    }
}

/// The words for the answer, shared by the row, the digest and the screen.
public enum LandRecordText {
    public static let listed = "Your name is on the record"
    public static let notListed = "Your name is not on the record yet"
    /// The stored `status` of the two answers.
    public static let listedStatus = "listed"
    public static let notListedStatus = "notListed"
}

/// Whether an owner's name holds one of the looked-for spellings. Land records write names run
/// together without spaces, with stray spaces, in Devanagari or Latin, so both sides are reduced to
/// letters before comparing.
public enum LandNameMatch {
    /// Precomposed Unicode, lower case, with every whitespace, punctuation and invisible format
    /// character (zero-width joiners are common in typed Devanagari) removed. Vowel signs and other
    /// combining marks stay: they are part of the name.
    public static func normalised(_ text: String) -> String {
        let dropped = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.controlCharacters)
        let scalars = text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.filter {
            !dropped.contains($0) && $0.properties.generalCategory != .format
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view).precomposedStringWithCanonicalMapping
    }

    /// A spelling that reduces to nothing is ignored: matching "" would list everybody.
    public static func matches(lookFor: [String], names: [String]) -> Bool {
        let haystacks = names.map(normalised).filter { !$0.isEmpty }
        return lookFor.map(normalised).filter { !$0.isEmpty }.contains { needle in haystacks.contains { $0.contains(needle) } }
    }
}

/// One owner as read from the portal. Held only for the screen's disclosure and to build the digest;
/// it is never stored in the plan.
public struct LandOwnerRow: Sendable, Equatable {
    public var localName: String
    public var englishName: String
    public var relation: String
    public var share: String?
    public init(localName: String, englishName: String, relation: String = "", share: String? = nil) {
        self.localName = localName; self.englishName = englishName; self.relation = relation; self.share = share
    }
    /// What the screen shows: the local-script name, else the English one.
    public var displayName: String { localName.isEmpty ? englishName : localName }
}

/// The parcel facts of the second call.
public struct LandParcelFacts: Sendable, Equatable {
    public var extent: String?
    public var landUse: String?
    public init(extent: String? = nil, landUse: String? = nil) { self.extent = extent; self.landUse = landUse }
}

/// One survey's answer: the fields that are stored, plus the transient `owners` for the screen.
public struct LandSurveyOutcome: Sendable, Equatable {
    public var surveyNo: String
    public var ownerCount: Int
    public var listed: Bool
    /// The person's own share text (each matching row's, joined by ", "); nil when none or unwritten.
    public var ownerShare: String?
    public var area: String?
    public var landUse: String?
    /// The parcel-facts call failed, so `area` and `landUse` are nil because unread, not because empty.
    public var factsUnread: Bool
    /// "survey|name|share", normalised, for LandRecordDigest. Holds names: transient, like `owners`.
    public var recordLines: [String]
    /// On-screen only; never stored or logged.
    public var owners: [LandOwnerRow]

    public init(surveyNo: String, ownerCount: Int, listed: Bool, ownerShare: String? = nil, area: String? = nil, landUse: String? = nil,
                factsUnread: Bool = false, recordLines: [String] = [], owners: [LandOwnerRow] = []) {
        self.surveyNo = surveyNo; self.ownerCount = ownerCount; self.listed = listed; self.ownerShare = ownerShare
        self.area = area; self.landUse = landUse; self.factsUnread = factsUnread; self.recordLines = recordLines; self.owners = owners
    }

    /// Judges `rows` against the looked-for spellings. `reportedCount` is the portal's own count when
    /// it gave one; it can only raise the count, never hide a row that was read.
    public init(surveyNo: String, rows: [LandOwnerRow], reportedCount: Int? = nil, lookFor: [String], facts: LandParcelFacts?) {
        let own = rows.filter { LandNameMatch.matches(lookFor: lookFor, names: [$0.localName, $0.englishName]) }
        let shares = own.compactMap { $0.share?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.init(surveyNo: surveyNo, ownerCount: max(rows.count, reportedCount ?? 0), listed: !own.isEmpty,
                  ownerShare: shares.isEmpty ? nil : shares.joined(separator: ", "),
                  area: facts?.extent, landUse: facts?.landUse, factsUnread: facts == nil,
                  recordLines: rows.map { LandRecordDigest.line(survey: surveyNo, row: $0) }, owners: rows)
    }
}

/// A short, stable fingerprint of who is on a record and with what share.
public enum LandRecordDigest {
    /// "survey|names|share": survey and share lose their whitespace only (a share's "/" matters), the
    /// names are fully normalised, local script then English.
    static func line(survey: String, row: LandOwnerRow) -> String {
        let share = (row.share ?? "").components(separatedBy: .whitespacesAndNewlines).joined()
        let surveyNo = survey.components(separatedBy: .whitespacesAndNewlines).joined()
        return "\(surveyNo)|\(LandNameMatch.normalised(row.localName))/\(LandNameMatch.normalised(row.englishName))|\(share)"
    }

    /// 16 hex characters of SHA-256 over the sorted lines, so the order the portal lists rows in
    /// never matters.
    public static func digest(_ lines: [String]) -> String {
        let hash = SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8))
        return hash.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// Folds every survey's outcome into the one stored result.
public enum LandRecordSummary {
    public static func result(outcomes: [LandSurveyOutcome], checkedAt: String) -> TaskLiveCheckResult {
        let listed = outcomes.contains { $0.listed }
        var result = TaskLiveCheckResult(checkedAt: checkedAt, status: listed ? LandRecordText.listedStatus : LandRecordText.notListedStatus)
        result.ownerListed = listed
        result.ownerCount = outcomes.reduce(0) { $0 + $1.ownerCount }
        let shares = outcomes.compactMap { outcome in outcome.ownerShare.map { "\(outcome.surveyNo): \($0)" } }
        result.ownerShare = shares.isEmpty ? nil : TaskLiveCheckResult.clipped(shares.joined(separator: "; "))
        result.area = perSurvey(outcomes.map { ($0.surveyNo, $0.area) })
        result.landUse = perSurvey(outcomes.map { ($0.surveyNo, $0.landUse) })
        if outcomes.contains(where: \.factsUnread) { result.detailUnread = true }
        result.recordDigest = LandRecordDigest.digest(outcomes.flatMap(\.recordLines))
        return result
    }

    /// One value when every survey that has one agrees, else "survey: value" for each.
    static func perSurvey(_ pairs: [(String, String?)]) -> String? {
        let known = pairs.compactMap { pair in pair.1.map { (pair.0, $0) } }.filter { !$0.1.isEmpty }
        guard let first = known.first else { return nil }
        let text = known.allSatisfy({ $0.1 == first.1 }) ? first.1 : known.map { "\($0.0): \($0.1)" }.joined(separator: "; ")
        return TaskLiveCheckResult.clipped(text)
    }
}

/// A captcha image and the timestamp that identifies it to the portal.
public struct CaptchaChallenge: Sendable, Equatable {
    public var image: Data
    public var timestamp: Int64
    public init(image: Data, timestamp: Int64) { self.image = image; self.timestamp = timestamp }
}

/// Something that can look a survey up. The portal needs a fresh captcha for every owners call, so
/// the caller gets a challenge, reads or asks for its text, and hands both back. Errors are
/// LandRecordError, or CancellationError when the caller went away; the app swaps in a stub for UI
/// tests and the demo.
public protocol LandRecordChecking: Sendable {
    func challenge() async throws -> CaptchaChallenge
    func check(_ query: LandRecordQuery, survey: LandSurvey, challenge: CaptchaChallenge, answer: String) async throws -> LandSurveyOutcome
}

/// Why a land-record check gave no answer.
public enum LandRecordError: Error, Equatable, Sendable, LocalizedError {
    /// The portal refused the code (HTTP 400, CAPTCHA_*): wrong, or already used.
    case wrongCaptcha
    /// The phone could not read the image and no one typed the code.
    case captchaUnreadable
    /// The village has no survey with this number.
    case surveyNotFound(String)
    case offline
    case httpStatus(Int)
    /// A reply was not the JSON this client expects: the portal changed. The value names what.
    case pageChanged(String)
    /// The saved query is not one the portal should be sent.
    case invalidQuery

    public var errorDescription: String? {
        switch self {
        case .wrongCaptcha: "The MP Bhulekh portal did not accept the code."
        case .captchaUnreadable: "Hub could not read the code on the image."
        case .surveyNotFound(let number): "The MP Bhulekh portal lists no survey number \(number) in this village."
        case .offline: "Hub could not reach the MP Bhulekh portal. Check the connection and try again."
        case .httpStatus(let code): "The MP Bhulekh portal answered with an error (HTTP \(code)). Try again later."
        case .pageChanged: "The MP Bhulekh portal has changed, so Hub could not read its answer. Open the website to check by hand."
        case .invalidQuery: "This land-record check has details the portal does not take."
        }
    }
}
