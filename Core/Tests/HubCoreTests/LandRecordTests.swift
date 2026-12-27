import Foundation
import XCTest
@testable import HubCore

/// The land-record live check's model: the query and its validation, name matching, the stored
/// answer and its digest, change detection. Every name, village id and survey number is invented.
final class LandRecordTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private let lookFor = ["Asha Testperson", "आशा परीक्षण"]

    private func row(_ local: String = "", _ english: String = "", share: String? = nil, relation: String = "") -> LandOwnerRow {
        LandOwnerRow(localName: local, englishName: english, relation: relation, share: share)
    }

    private func query(surveys: [String] = ["65/2"], lookFor: [String]? = nil) -> LandRecordQuery {
        LandRecordQuery(villageID: 900001, place: "Sample village, Sample tehsil",
                        surveys: surveys.map { LandSurvey(surveyNo: $0) }, lookFor: lookFor ?? self.lookFor)
    }

    private func check(last: TaskLiveCheckResult? = nil, changedAt: String? = nil, landRecord: LandRecordQuery? = nil) -> TaskLiveCheck {
        TaskLiveCheck(kind: .mpBhulekhOwnerRecord, reference: "65/2", lastResult: last, changedAt: changedAt,
                      landRecord: landRecord ?? query())
    }

    private func plan(with check: TaskLiveCheck) -> PlanData {
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "land", stage: .aftercare, title: "Land record", detail: "", liveCheck: check)]
        return plan
    }

    private func answer(_ at: String, listed: Bool, digest: String = "0123456789abcdef", area: String? = nil) -> TaskLiveCheckResult {
        var result = TaskLiveCheckResult(checkedAt: at, status: listed ? "listed" : "notListed")
        result.ownerListed = listed; result.recordDigest = digest; result.area = area
        return result
    }

    // MARK: Name matching

    func testNormalisingDropsSpacesPunctuationAndCaseButKeepsVowelSigns() {
        XCTAssertEqual(LandNameMatch.normalised("  ASHA   Test-person. "), "ashatestperson")
        XCTAssertEqual(LandNameMatch.normalised("आशा  परीक्षण।"), "आशापरीक्षण")
        XCTAssertNotEqual(LandNameMatch.normalised("आशा"), LandNameMatch.normalised("आश"), "a vowel sign is part of the name")
        // Decomposed and precomposed spellings of the same letter compare equal.
        XCTAssertEqual(LandNameMatch.normalised("Jose\u{301}"), LandNameMatch.normalised("Jos\u{e9}"))
        XCTAssertEqual(LandNameMatch.normalised("आ\u{200D}शा"), LandNameMatch.normalised("आशा"), "zero-width joiners are dropped")
    }

    func testRunTogetherExtraSpacedAndMixedCaseNamesMatch() {
        XCTAssertTrue(LandNameMatch.matches(lookFor: lookFor, names: ["", "AshaTestperson"]))
        XCTAssertTrue(LandNameMatch.matches(lookFor: lookFor, names: ["", "  asha   TEST person "]))
        XCTAssertTrue(LandNameMatch.matches(lookFor: lookFor, names: ["आशापरीक्षणकुमारी", ""]), "contained in a longer run-together name")
        XCTAssertFalse(LandNameMatch.matches(lookFor: ["asha testperson"], names: ["Asha Kumari Testperson"]),
                       "a middle name between the words is a different spelling")
    }

    func testANameSharingOneWordDoesNotMatch() {
        XCTAssertFalse(LandNameMatch.matches(lookFor: lookFor, names: ["Asha Otherperson", "Ravi Testperson"]))
        XCTAssertFalse(LandNameMatch.matches(lookFor: lookFor, names: ["आशा अन्य", ""]))
    }

    func testASpellingThatReducesToNothingMatchesNobody() {
        XCTAssertFalse(LandNameMatch.matches(lookFor: [" .-. "], names: ["Asha Testperson"]))
        XCTAssertFalse(LandNameMatch.matches(lookFor: lookFor, names: ["", " "]))
    }

    // MARK: Outcome and result

    func testTheOutcomeKeepsOnlyTheOwnShareAndCountsEveryone() {
        let rows = [row("", "Asha Testperson", share: "9/186"), row("", "Ravi Otherperson", share: "20/186"), row("", "Meena Example")]
        let outcome = LandSurveyOutcome(surveyNo: "65/2", rows: rows, lookFor: lookFor, facts: LandParcelFacts(extent: "0.0917", landUse: "Agriculture"))
        XCTAssertTrue(outcome.listed)
        XCTAssertEqual(outcome.ownerCount, 3)
        XCTAssertEqual(outcome.ownerShare, "9/186")
        XCTAssertEqual(outcome.area, "0.0917")
        XCTAssertFalse(outcome.factsUnread)
        XCTAssertEqual(outcome.owners.count, 3)
        XCTAssertEqual(outcome.recordLines.count, 3)
    }

    func testAPortalCountCanOnlyRaiseTheCount() {
        let rows = [row("", "Ravi Otherperson"), row("", "Meena Example")]
        XCTAssertEqual(LandSurveyOutcome(surveyNo: "1", rows: rows, reportedCount: 5, lookFor: lookFor, facts: nil).ownerCount, 5)
        XCTAssertEqual(LandSurveyOutcome(surveyNo: "1", rows: rows, reportedCount: 1, lookFor: lookFor, facts: nil).ownerCount, 2)
    }

    func testTheStoredResultFoldsEverySurvey() throws {
        let one = LandSurveyOutcome(surveyNo: "65/2", rows: [row("", "Asha Testperson", share: "9/186"), row("", "Ravi Otherperson")],
                                    lookFor: lookFor, facts: LandParcelFacts(extent: "0.0917", landUse: "Agriculture"))
        let two = LandSurveyOutcome(surveyNo: "65/1/2", rows: [row("", "Meena Example")], lookFor: lookFor,
                                    facts: LandParcelFacts(extent: "0.2000", landUse: "Agriculture"))
        let result = LandRecordSummary.result(outcomes: [one, two], checkedAt: "2026-12-20T04:30:00Z")
        XCTAssertEqual(result.status, "listed")
        XCTAssertEqual(result.ownerListed, true)
        XCTAssertEqual(result.ownerShare, "65/2: 9/186")
        XCTAssertEqual(result.ownerCount, 3)
        XCTAssertEqual(result.area, "65/2: 0.0917; 65/1/2: 0.2000")
        XCTAssertEqual(result.landUse, "Agriculture", "one value when the surveys agree")
        XCTAssertNil(result.detailUnread)
        XCTAssertEqual(result.recordDigest?.count, 16)
        XCTAssertEqual(result.plainStatus, "Your name is on the record")
        XCTAssertEqual(result.plainSummary, "Your name is on the record")

        let none = LandRecordSummary.result(outcomes: [two], checkedAt: "2026-12-20T04:30:00Z")
        XCTAssertEqual(none.ownerListed, false)
        XCTAssertNil(none.ownerShare)
        XCTAssertEqual(none.plainStatus, "Your name is not on the record yet")
    }

    func testUnreadFactsMarkTheResultDetailUnread() {
        let outcome = LandSurveyOutcome(surveyNo: "65/2", rows: [row("", "Ravi Otherperson")], lookFor: lookFor, facts: nil)
        XCTAssertTrue(outcome.factsUnread)
        let result = LandRecordSummary.result(outcomes: [outcome], checkedAt: "2026-12-20T04:30:00Z")
        XCTAssertEqual(result.detailUnread, true)
        XCTAssertNil(result.area)
    }

    // MARK: Digest

    func testTheDigestIsStableWhateverOrderTheRowsComeIn() {
        let a = row("", "Asha Testperson", share: "9/186"), b = row("", "Ravi Otherperson", share: "20/186"), c = row("राम", "", share: "1/2")
        func digest(_ rows: [LandOwnerRow]) -> String {
            LandRecordSummary.result(outcomes: [LandSurveyOutcome(surveyNo: "65/2", rows: rows, lookFor: lookFor, facts: nil)],
                                     checkedAt: "2026-12-20T04:30:00Z").recordDigest!
        }
        XCTAssertEqual(digest([a, b, c]), digest([c, a, b]))
        XCTAssertEqual(digest([a, b, c]), digest([a, b, c]))
        let respelled = row("", "ASHA  testperson", share: "9/186")
        XCTAssertEqual(digest([a, b, c]), digest([b, respelled, c]), "spacing and case in a name are not a change")
    }

    func testTheDigestChangesWhenAShareAnOwnerOrASurveyChanges() {
        let a = row("", "Asha Testperson", share: "9/186"), b = row("", "Ravi Otherperson", share: "20/186")
        func digest(_ rows: [LandOwnerRow], survey: String = "65/2") -> String {
            LandRecordDigest.digest(LandSurveyOutcome(surveyNo: survey, rows: rows, lookFor: lookFor, facts: nil).recordLines)
        }
        let base = digest([a, b])
        XCTAssertNotEqual(base, digest([a]))
        XCTAssertNotEqual(base, digest([row("", "Asha Testperson", share: "10/186"), b]))
        XCTAssertNotEqual(base, digest([a, row("", "Ravi Otherperson", share: "20/187")]))
        XCTAssertNotEqual(base, digest([a, b], survey: "65/3"))
    }

    func testTheDigestIsSixteenHexCharactersOfASha256() {
        // SHA-256("a") starts ca978112ca1bbdca; one line, so no separator is involved.
        XCTAssertEqual(LandRecordDigest.digest(["a"]), "ca978112ca1bbdca")
        XCTAssertEqual(LandRecordDigest.digest([]), "e3b0c44298fc1c14", "the empty record has the empty hash")
    }

    func testNoOwnersNameIsInTheStoredResult() throws {
        let rows = [row("आशा परीक्षण", "Asha Testperson", share: "9/186", relation: "Guardian Example"), row("", "Ravi Otherperson")]
        let outcome = LandSurveyOutcome(surveyNo: "65/2", rows: rows, lookFor: lookFor, facts: LandParcelFacts(extent: "0.09", landUse: "Agriculture"))
        let result = LandRecordSummary.result(outcomes: [outcome], checkedAt: "2026-12-20T04:30:00Z")
        let text = String(decoding: try JSONEncoder().encode(result), as: UTF8.self).lowercased()
        for name in ["asha", "ravi", "testperson", "otherperson", "guardian", "आशा"] {
            XCTAssertFalse(text.contains(name), "\(name) must not be stored")
        }
    }

    // MARK: recording

    func testTheFirstAnswerIsNotAChange() {
        XCTAssertNil(check().recording(answer("2026-12-20T04:30:00Z", listed: false)).changedAt)
    }

    func testListingOrADigestChangeMarksTheChange() {
        let first = check().recording(answer("2026-12-20T04:30:00Z", listed: false))
        XCTAssertNil(first.recording(answer("2026-12-21T04:30:00Z", listed: false)).changedAt, "same answer, no change")
        XCTAssertEqual(first.recording(answer("2026-12-21T04:30:00Z", listed: true)).changedAt, "2026-12-21T04:30:00Z")
        XCTAssertEqual(first.recording(answer("2026-12-22T04:30:00Z", listed: false, digest: "fedcba9876543210")).changedAt,
                       "2026-12-22T04:30:00Z", "someone else's share changing is noticed")
        let moved = first.recording(answer("2026-12-21T04:30:00Z", listed: true))
        XCTAssertEqual(moved.recording(answer("2026-12-23T04:30:00Z", listed: true)).changedAt, "2026-12-21T04:30:00Z",
                       "an unchanged answer keeps the earlier change time")
    }

    func testAnAnswerWithUnreadFactsKeepsTheEarlierAreaAndLandUse() {
        var earlier = answer("2026-12-20T04:30:00Z", listed: true, area: "0.0917")
        earlier.landUse = "Agriculture"
        var later = answer("2026-12-21T04:30:00Z", listed: true)
        later.detailUnread = true
        let next = check(last: earlier).recording(later)
        XCTAssertEqual(next.lastResult?.area, "0.0917")
        XCTAssertEqual(next.lastResult?.landUse, "Agriculture")
        XCTAssertEqual(next.lastResult?.detailUnread, true)
        XCTAssertNil(next.changedAt)
    }

    // MARK: Validation

    func testAWellFormedLandCheckValidates() throws {
        try PlanValidation.validate(plan(with: check()))
        var full = answer("2026-12-20T04:30:00Z", listed: true, area: "0.0917")
        full.ownerShare = "65/2: 9/186"; full.ownerCount = 4; full.landUse = "Agriculture"
        try PlanValidation.validate(plan(with: check(last: full, changedAt: "2026-12-20T04:30:00Z")))
        try PlanValidation.validate(liveCheck: check(last: full))
    }

    func testTheReferenceIsTheSurveyNumbersJoinedAndStaysValid() {
        let four = query(surveys: ["12345678/1234", "12345678/1235", "12345678/1236", "12345678/1237"])
        XCTAssertEqual(query(surveys: ["65/2", "65/1/2"]).reference, "65/2_65/1/2")
        XCTAssertTrue(TaskLiveCheck.isValidReference(four.reference), "the longest allowed query still fits the reference rule")
        XCTAssertEqual(query(surveys: ["65/2", "65/1/2"]).surveysText, "65/2, 65/1/2")
    }

    func testValidationRefusesABadQuery() {
        func refuses(_ query: LandRecordQuery?, _ field: String, kind: TaskLiveCheckKind = .mpBhulekhOwnerRecord,
                     file: StaticString = #filePath, line: UInt = #line) {
            let bad = TaskLiveCheck(kind: kind, reference: "65/2", landRecord: query)
            XCTAssertThrowsError(try PlanValidation.validate(plan(with: bad)), file: file, line: line) { error in
                XCTAssertEqual(error as? FinanceError, .invalidInput(field), file: file, line: line)
            }
        }
        refuses(nil, "task.liveCheck.landRecord")
        var q = query(); q.villageID = 0
        refuses(q, "task.liveCheck.landRecord.villageID")
        refuses(query(surveys: []), "task.liveCheck.landRecord.surveys")
        refuses(query(surveys: ["1", "2", "3", "4", "5"]), "task.liveCheck.landRecord.surveys")
        refuses(query(surveys: ["65 2"]), "task.liveCheck.landRecord.surveys.surveyNo")
        refuses(query(surveys: ["<b>"]), "task.liveCheck.landRecord.surveys.surveyNo")
        refuses(query(surveys: [String(repeating: "1", count: 15)]), "task.liveCheck.landRecord.surveys.surveyNo")
        q = query(); q.surveys[0].parcelID = "a b"
        refuses(q, "task.liveCheck.landRecord.surveys.parcelID")
        refuses(query(lookFor: []), "task.liveCheck.landRecord.lookFor")
        refuses(query(lookFor: Array(repeating: "Asha Testperson", count: 7)), "task.liveCheck.landRecord.lookFor")
        refuses(query(lookFor: ["abc"]), "task.liveCheck.landRecord.lookFor")
        refuses(query(lookFor: [String(repeating: "a", count: 81)]), "task.liveCheck.landRecord.lookFor")
        refuses(query(lookFor: ["...."]), "task.liveCheck.landRecord.lookFor")
        q = query(); q.place = String(repeating: "x", count: 121)
        refuses(q, "task.liveCheck.landRecord.place")

        var digest = answer("2026-12-20T04:30:00Z", listed: true, digest: "XYZ")
        XCTAssertThrowsError(try PlanValidation.validate(liveCheck: check(last: digest))) { error in
            XCTAssertEqual(error as? FinanceError, .invalidInput("task.liveCheck.lastResult.recordDigest"))
        }
        digest = answer("2026-12-20T04:30:00Z", listed: true)
        digest.ownerCount = -1
        XCTAssertThrowsError(try PlanValidation.validate(liveCheck: check(last: digest)))
        digest = answer("2026-12-20T04:30:00Z", listed: true)
        digest.landUse = String(repeating: "x", count: TaskLiveCheckResult.textLimit + 1)
        XCTAssertThrowsError(try PlanValidation.validate(liveCheck: check(last: digest)))
    }

    /// A four-character Devanagari name is three Characters (the vowel sign joins its letter), so the
    /// bound counts scalars.
    func testAShortDevanagariNameIsAccepted() throws {
        XCTAssertEqual("आयुष".count, 3)
        try PlanValidation.validate(plan(with: check(landRecord: query(lookFor: ["आयुष"]))))
    }

    // MARK: JSON

    func testTheJSONShapeOfALandCheck() throws {
        var result = answer("2026-12-20T04:30:00Z", listed: true, area: "0.0917")
        result.ownerShare = "65/2: 9/186"; result.ownerCount = 4; result.landUse = "Agriculture"
        let task = JourneyTask(id: "land", stage: .aftercare, title: "T", detail: "", liveCheck: check(last: result))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(task), as: UTF8.self)
        XCTAssertTrue(text.contains(#""liveCheck":{"kind":"mpBhulekhOwnerRecord","landRecord":{"lookFor":["Asha Testperson","आशा परीक्षण"],"place":"Sample village, Sample tehsil","surveys":[{"surveyNo":"65/2"}],"villageID":900001},"lastResult":{"area":"0.0917","checkedAt":"2026-12-20T04:30:00Z","landUse":"Agriculture","ownerCount":4,"ownerListed":true,"ownerShare":"65/2: 9/186","recordDigest":"0123456789abcdef","status":"listed"},"reference":"65/2"}"#), text)
        XCTAssertEqual(try JSONDecoder().decode(JourneyTask.self, from: Data(text.utf8)).liveCheck, task.liveCheck)
    }

    /// A plan written before land checks existed carries none of the new keys, and re-encoding it
    /// must not add one.
    func testAnOldPlansLiveCheckRoundTripsByteForByte() throws {
        let old = #"{"complete":false,"detail":"","dueDate":"","id":"t","liveCheck":{"changedAt":"2026-11-20T04:30:00Z","kind":"mpRCMSApplicationStatus","lastResult":{"caseNumber":"1001/2026","checkedAt":"2026-11-20T04:30:00Z","court":"Example court","filedOn":"2026-11-02","stage":"Submited To PO","status":"InProces"},"reference":"0700000000000-APP-10000001"},"notes":"","required":true,"stage":"After purchase","title":"T"}"#
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let task = try JSONDecoder().decode(JourneyTask.self, from: Data(old.utf8))
        XCTAssertEqual(String(decoding: try encoder.encode(task), as: UTF8.self), old)
    }

    func testTheKindIsKnownByItsRawValue() throws {
        XCTAssertEqual(TaskLiveCheckKind(rawValue: "mpBhulekhOwnerRecord"), .mpBhulekhOwnerRecord)
        XCTAssertTrue(TaskLiveCheckKind.mpBhulekhOwnerRecord.isSupported)
        XCTAssertEqual(TaskLiveCheckKind.mpBhulekhOwnerRecord.sourceName, "MP Bhulekh")
        XCTAssertEqual(TaskLiveCheckKind.mpBhulekhOwnerRecord.rawValue, "mpBhulekhOwnerRecord")
    }

    // MARK: Ask Hub

    func testAskHubGetsTheListingAndTheOwnShareButNoOtherOwnerOrNumber() {
        var result = answer("2026-12-20T04:30:00Z", listed: true)
        result.ownerShare = "65/2: 9/186"
        let digest = HubAssistantDigest.build(.home, plan: plan(with: check(last: result)), today: "2026-12-21",
                                              now: TaskLiveCheck.date("2026-12-21T06:00:00Z")!, budget: HubAssistantDigest.hubBudget)
        XCTAssertTrue(digest.contains("MP Bhulekh status: Your name is on the record, share 65/2: 9/186 (checked 2026-12-20 (Sun))"), digest)
        XCTAssertFalse(digest.contains("900001"), "the village id stays out")
        XCTAssertFalse(digest.contains("0123456789abcdef"), "the digest stays out")
    }
}
