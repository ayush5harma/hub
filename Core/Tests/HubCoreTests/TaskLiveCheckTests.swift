import Foundation
import XCTest
@testable import HubCore

/// A to-do can carry a live check: Hub asks an outside office's status page itself and keeps the
/// last answer. Plans saved before it existed must decode and re-encode without the key.
final class TaskLiveCheckTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private func result(_ checkedAt: String, status: String = "InProces", stage: String? = nil) -> TaskLiveCheckResult {
        TaskLiveCheckResult(checkedAt: checkedAt, status: status, stage: stage)
    }

    private func check(_ reference: String = "0700000000000-APP-10000001", last: TaskLiveCheckResult? = nil,
                       changedAt: String? = nil) -> TaskLiveCheck {
        TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: reference, lastResult: last, changedAt: changedAt)
    }

    private func plan(with check: TaskLiveCheck?) -> PlanData {
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "mutation", stage: .aftercare, title: "Mutation", detail: "", liveCheck: check)]
        return plan
    }

    private func date(_ iso: String) -> Date { TaskLiveCheck.date(iso)! }

    func testATaskSavedBeforeLiveChecksDecodesAndEncodesWithoutTheKey() throws {
        let old = #"{"id":"t","stage":"Registration","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":""}"#
        let decoded = try JSONDecoder().decode(JourneyTask.self, from: Data(old.utf8))
        XCTAssertNil(decoded.liveCheck)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertFalse(encoded.contains("liveCheck"), "an untouched task keeps the old shape")
    }

    func testTheJSONKeysAreTheOnesPrivatePlansAreWrittenAgainst() throws {
        let text = #"""
        {"id":"t","stage":"After purchase","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":"",
         "liveCheck":{"kind":"mpRCMSApplicationStatus","reference":"0700000000000-APP-10000001",
          "changedAt":"2026-11-20T04:30:00Z",
          "lastResult":{"checkedAt":"2026-11-20T04:30:00Z","status":"InProces","stage":"Submited To PO",
           "caseNumber":"1001/अ-6/2026-27","court":"Example court","filedOn":"2026-11-02","orderDate":"2026-12-01",
           "patwariReport":"Yes","patwariReportDate":"2026-11-25","noticeServed":"Yes","noticeDate":"2026-11-26"}}}
        """#
        let task = try JSONDecoder().decode(JourneyTask.self, from: Data(text.utf8))
        let check = try XCTUnwrap(task.liveCheck)
        XCTAssertEqual(check.kind, .mpRCMSApplicationStatus)
        XCTAssertEqual(check.reference, "0700000000000-APP-10000001")
        XCTAssertEqual(check.changedAt, "2026-11-20T04:30:00Z")
        let last = try XCTUnwrap(check.lastResult)
        XCTAssertEqual(last.status, "InProces")
        XCTAssertEqual(last.stage, "Submited To PO")
        XCTAssertEqual(last.caseNumber, "1001/अ-6/2026-27")
        XCTAssertEqual(last.court, "Example court")
        XCTAssertEqual(last.filedOn, "2026-11-02")
        XCTAssertEqual(last.orderDate, "2026-12-01")
        XCTAssertEqual(last.patwariReport, "Yes")
        XCTAssertEqual(last.patwariReportDate, "2026-11-25")
        XCTAssertEqual(last.noticeServed, "Yes")
        XCTAssertEqual(last.noticeDate, "2026-11-26")
        let back = try JSONDecoder().decode(JourneyTask.self, from: JSONEncoder().encode(task))
        XCTAssertEqual(back.liveCheck, check)
    }

    func testAResultWithOnlyAStatusEncodesNoEmptyKeys() throws {
        let encoded = String(decoding: try JSONEncoder().encode(check(last: result("2026-11-20T04:30:00Z"))), as: UTF8.self)
        for key in ["stage", "caseNumber", "court", "filedOn", "orderDate", "patwariReport", "noticeServed", "noticeDate", "changedAt",
                    "detailUnread"] {
            XCTAssertFalse(encoded.contains("\"\(key)\""), "\(key) is absent, not null")
        }
    }

    func testTheFirstResultIsNotAChange() {
        let first = check().recording(result("2026-11-20T04:30:00Z"))
        XCTAssertEqual(first.lastResult?.status, "InProces")
        XCTAssertNil(first.changedAt)
    }

    func testTheSameStatusAndStageKeepTheEarlierChangeTime() {
        let earlier = check(last: result("2026-11-20T04:30:00Z", stage: "Submited To PO"), changedAt: "2026-11-15T04:30:00Z")
        let next = earlier.recording(result("2026-11-22T04:30:00Z", stage: "Submited To PO"))
        XCTAssertEqual(next.lastResult?.checkedAt, "2026-11-22T04:30:00Z", "the check time moves on")
        XCTAssertEqual(next.changedAt, "2026-11-15T04:30:00Z")
    }

    func testANewStatusOrStageMarksTheChangeAtThisCheck() {
        let earlier = check(last: result("2026-11-20T04:30:00Z", stage: "Submited To PO"))
        XCTAssertEqual(earlier.recording(result("2026-11-22T04:30:00Z", status: "Disposed", stage: "Submited To PO")).changedAt,
                       "2026-11-22T04:30:00Z")
        XCTAssertEqual(earlier.recording(result("2026-11-23T04:30:00Z", stage: "Order passed")).changedAt,
                       "2026-11-23T04:30:00Z")
        XCTAssertEqual(earlier.recording(result("2026-11-24T04:30:00Z", stage: nil)).changedAt,
                       "2026-11-24T04:30:00Z", "a stage that disappears is a change too")
    }

    /// When only the portal's detailed view failed, its fields are carried from the answer before:
    /// otherwise the stage would read as gone on this check and as new on the next full one.
    func testAnAnswerReadWithoutItsDetailKeepsTheEarlierDetailAndIsNoChange() throws {
        var full = result("2026-11-20T04:30:00Z", stage: "Submited To PO")
        full.caseNumber = "1001/अ-6/2026-27"; full.orderDate = "2026-12-01"; full.patwariReport = "Yes"
        full.patwariReportDate = "2026-11-25"; full.noticeServed = "No"; full.noticeDate = "2026-11-26"
        let earlier = check(last: full, changedAt: "2026-11-15T04:30:00Z")
        var partial = result("2026-11-22T04:30:00Z")
        partial.court = "Example court"
        partial.detailUnread = true

        let next = earlier.recording(partial)
        let last = try XCTUnwrap(next.lastResult)
        XCTAssertEqual(last.checkedAt, "2026-11-22T04:30:00Z")
        XCTAssertEqual(last.court, "Example court", "the search answer's own fields are this check's")
        XCTAssertEqual(last.stage, "Submited To PO")
        XCTAssertEqual(last.caseNumber, "1001/अ-6/2026-27")
        XCTAssertEqual(last.orderDate, "2026-12-01")
        XCTAssertEqual(last.patwariReport, "Yes")
        XCTAssertEqual(last.patwariReportDate, "2026-11-25")
        XCTAssertEqual(last.noticeServed, "No")
        XCTAssertEqual(last.noticeDate, "2026-11-26")
        XCTAssertEqual(last.detailUnread, true, "the screen says the detail is from an earlier check")
        XCTAssertEqual(next.changedAt, "2026-11-15T04:30:00Z")

        var moved = partial
        moved.status = "Disposed"
        XCTAssertEqual(earlier.recording(moved).changedAt, "2026-11-22T04:30:00Z", "a new status is a change without the detail")

        XCTAssertEqual(next.recording(result("2026-11-24T04:30:00Z", stage: "Submited To PO")).changedAt, "2026-11-15T04:30:00Z")
        let after = next.recording(result("2026-11-24T04:30:00Z", stage: "Order passed"))
        XCTAssertEqual(after.changedAt, "2026-11-24T04:30:00Z", "the next full answer compares with the carried stage")
        XCTAssertNil(after.lastResult?.detailUnread)

        XCTAssertNil(check().recording(partial).lastResult?.stage, "a first answer has nothing to carry")
        let encoded = String(decoding: try JSONEncoder().encode(last), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"detailUnread\":true"), encoded)
    }

    func testACheckIsDueWithNoResultOrOneOlderThanADay() {
        let now = date("2026-12-07T12:00:00Z")
        XCTAssertTrue(check().isDue(now: now))
        XCTAssertTrue(check(last: result("2026-12-06T12:00:00Z")).isDue(now: now), "exactly 24 hours")
        XCTAssertFalse(check(last: result("2026-12-06T12:00:01Z")).isDue(now: now))
        XCTAssertFalse(check(last: result("2026-12-07T17:30:00+05:30")).isDue(now: now), "an offset reads as the same instant")
        XCTAssertFalse(check(last: result("2026-12-08T12:00:00Z")).isDue(now: now), "a clock behind the record does not loop")
    }

    func testAChangeIsShownForAWeek() {
        let now = date("2026-12-07T12:00:00Z")
        XCTAssertTrue(check(changedAt: "2026-12-01T12:00:00Z").changedRecently(now: now))
        XCTAssertFalse(check(changedAt: "2026-11-30T11:59:59Z").changedRecently(now: now))
        XCTAssertFalse(check().changedRecently(now: now))
    }

    func testTimestampsAreUTCWithoutFractions() {
        XCTAssertEqual(TaskLiveCheck.timestamp(date("2026-12-07T17:30:00+05:30")), "2026-12-07T12:00:00Z")
        XCTAssertNotNil(TaskLiveCheck.date("2026-12-07T12:00:00.250Z"), "fractions written by hand still read")
        XCTAssertNil(TaskLiveCheck.date("2026-12-07"))
        XCTAssertNil(TaskLiveCheck.date("yesterday"))
    }

    func testAResultReadsPlainlyWithItsStageWhenThereIsOne() {
        XCTAssertEqual(result("2026-11-20T04:30:00Z").plainSummary, "In process")
        let staged = result("2026-11-20T04:30:00Z", stage: "Submited To PO")
        XCTAssertEqual(staged.plainStatus, "In process")
        XCTAssertEqual(staged.plainStage, "With the presiding officer")
        XCTAssertEqual(staged.plainSummary, "In process · With the presiding officer")
        XCTAssertEqual(result("2026-11-20T04:30:00Z", status: "Disposed", stage: "Order Passed").plainSummary, "Disposed · Order Passed")
        XCTAssertEqual(result("2026-11-20T04:30:00Z", status: "InProcess", stage: "InProces").plainSummary, "In process",
                       "a stage that reads the same as the status is not repeated")
        XCTAssertEqual(TaskLiveCheckKind.mpRCMSApplicationStatus.sourceName, "RCMS")
    }

    func testAskHubSeesTheLastLiveStatusAndItsIndiaDayOnTheToDoLine() {
        var plan = PlanData()
        // 20:00 UTC on 6 Dec is 01:30 on 7 Dec in India: the day said is India's, like the Today line.
        let checked = TaskLiveCheckResult(checkedAt: "2026-12-06T20:00:00Z", status: "InProces", stage: "Submited To PO")
        plan.tasks = [
            JourneyTask(id: "mutation", stage: .aftercare, title: "Mutation", detail: "", dueDate: "2026-12-20",
                        liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: "0700000000000-APP-10000001", lastResult: checked)),
            JourneyTask(id: "unchecked", stage: .aftercare, title: "Unchecked", detail: "", dueDate: "2026-12-21",
                        liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: "0700000000000-APP-10000002")),
        ]
        let text = HubAssistantDigest.build(.home, plan: plan, today: "2026-12-07", now: date("2026-12-07T06:00:00Z"),
                                            budget: HubAssistantDigest.hubBudget)
        XCTAssertTrue(text.contains("- todoID mutation: Mutation; due 2026-12-20 (Sun); RCMS status: In process · With the presiding officer (checked 2026-12-07 (Mon))"), text)
        XCTAssertTrue(text.contains("- todoID unchecked: Unchecked; due 2026-12-21 (Mon)\n"), "no answer yet, no status")
        XCTAssertFalse(text.contains("0700000000000"), "the application number stays out of the digest")
    }

    /// A plan written by a later build can carry a kind this one does not know. It is kept as written,
    /// so the plan loads and saves unchanged, and this build never checks, judges or shows it.
    func testAnUnknownKindIsKeptAsWrittenAndNeverActedOn() throws {
        let text = #"""
        {"id":"future","stage":"After purchase","title":"Future","detail":"","required":true,"complete":false,"dueDate":"2026-12-22",
         "notes":"","liveCheck":{"kind":"futureOfficeStatus","reference":"ref with spaces",
          "lastResult":{"checkedAt":"2026-11-20T04:30:00Z","status":"Pending"}}}
        """#
        let task = try JSONDecoder().decode(JourneyTask.self, from: Data(text.utf8))
        let check = try XCTUnwrap(task.liveCheck)
        XCTAssertEqual(check.kind, .unsupported("futureOfficeStatus"))
        XCTAssertEqual(check.kind.rawValue, "futureOfficeStatus")
        XCTAssertFalse(check.kind.isSupported)
        XCTAssertEqual(check.reference, "ref with spaces")
        var plan = PlanData()
        plan.tasks = [task]
        XCTAssertNoThrow(try PlanValidation.validate(plan), "a later build's rules for its own kind are not this build's")

        let encoded = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        XCTAssertTrue(encoded.contains(#""kind":"futureOfficeStatus""#), encoded)
        XCTAssertEqual(try JSONDecoder().decode(JourneyTask.self, from: Data(encoded.utf8)).liveCheck, check)

        let digest = HubAssistantDigest.build(.home, plan: plan, today: "2026-12-07", now: date("2026-12-07T06:00:00Z"),
                                              budget: HubAssistantDigest.hubBudget)
        XCTAssertTrue(digest.contains("- todoID future: Future; due 2026-12-22 (Tue)\n"), digest)

        XCTAssertEqual(TaskLiveCheckKind(rawValue: "mpRCMSApplicationStatus"), .mpRCMSApplicationStatus)
        XCTAssertTrue(TaskLiveCheckKind.mpRCMSApplicationStatus.isSupported)
        let known = try JSONDecoder().decode(TaskLiveCheckKind.self, from: Data(#""mpRCMSApplicationStatus""#.utf8))
        XCTAssertEqual(known, .mpRCMSApplicationStatus)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(known), as: UTF8.self), #""mpRCMSApplicationStatus""#)
    }

    func testReferencesAreShortPlainASCII() {
        for good in ["0700000000000-APP-10000001", "MP00IGR00002026A100000001", "1001/2026", "a.b_c"] {
            XCTAssertTrue(TaskLiveCheck.isValidReference(good), good)
        }
        for bad in ["", " ", " 0700-APP-1", "0700-APP-1 ", "07 00", "0700&x=1", "<script>", "१२३", String(repeating: "1", count: 65)] {
            XCTAssertFalse(TaskLiveCheck.isValidReference(bad), bad)
        }
    }

    /// The app checks a new answer on its own before writing it, so one bad answer is refused
    /// instead of leaving a plan that no later edit can save.
    func testALiveCheckValidatesOnItsOwn() throws {
        try PlanValidation.validate(liveCheck: check(last: result("2026-11-20T04:30:00Z")))
        var ancient = result("2026-11-20T04:30:00Z")
        ancient.filedOn = "0001-01-01"
        XCTAssertThrowsError(try PlanValidation.validate(liveCheck: check(last: ancient))) { error in
            XCTAssertEqual(error as? FinanceError, .invalidInput("task.liveCheck.lastResult.filedOn"))
        }
    }

    func testValidationAcceptsAWellFormedCheck() throws {
        try PlanValidation.validate(plan(with: nil))
        try PlanValidation.validate(plan(with: check()))
        var full = result("2026-11-20T04:30:00Z", stage: "Submited To PO")
        full.caseNumber = "1001/अ-6/2026-27"; full.court = "Example court"; full.filedOn = "2026-11-02"
        full.orderDate = "2026-12-01"; full.patwariReport = "Yes"; full.patwariReportDate = "2026-11-25"
        full.noticeServed = "No"; full.noticeDate = "2026-11-26"
        try PlanValidation.validate(plan(with: check(last: full, changedAt: "2026-11-20T04:30:00Z")))
    }

    func testValidationRefusesABadReferenceTimeDateOrStatus() {
        func refuses(_ check: TaskLiveCheck, _ field: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertThrowsError(try PlanValidation.validate(plan(with: check)), file: file, line: line) { error in
                XCTAssertEqual(error as? FinanceError, .invalidInput(field), file: file, line: line)
            }
        }
        refuses(check(""), "task.liveCheck.reference")
        refuses(check("07 00"), "task.liveCheck.reference")
        refuses(check(changedAt: "2026-11-20"), "task.liveCheck.changedAt")
        refuses(check(last: result("not a time")), "task.liveCheck.lastResult.checkedAt")
        refuses(check(last: result("2026-11-20T04:30:00Z", status: "  ")), "task.liveCheck.lastResult.status")
        var badDate = result("2026-11-20T04:30:00Z")
        badDate.filedOn = "02/11/2026"
        refuses(check(last: badDate), "task.liveCheck.lastResult.filedOn")
        var badNotice = result("2026-11-20T04:30:00Z")
        badNotice.noticeDate = "2026-02-30"
        refuses(check(last: badNotice), "task.liveCheck.lastResult.noticeDate")
        var long = result("2026-11-20T04:30:00Z")
        long.court = String(repeating: "x", count: TaskLiveCheckResult.textLimit + 1)
        refuses(check(last: long), "task.liveCheck.lastResult.court")
        var heavy = result("2026-11-20T04:30:00Z")
        heavy.stage = String(repeating: "e\u{301}\u{301}\u{301}\u{301}\u{301}", count: TaskLiveCheckResult.textLimit)
        XCTAssertEqual(heavy.stage?.count, TaskLiveCheckResult.textLimit, "within the character count")
        refuses(check(last: heavy), "task.liveCheck.lastResult.stage")
    }

    func testALandRecordCheckIsFinishedOnlyOnceTheOwnerIsListed() {
        var check = TaskLiveCheck(kind: .mpBhulekhOwnerRecord, reference: "123/4")
        XCTAssertFalse(check.isFinished, "never checked")
        check.lastResult = TaskLiveCheckResult(checkedAt: "2026-11-20T04:30:00Z", status: "notListed", ownerListed: false)
        XCTAssertFalse(check.isFinished)
        check.lastResult = TaskLiveCheckResult(checkedAt: "2026-11-20T04:30:00Z", status: "listed", ownerListed: true)
        XCTAssertTrue(check.isFinished)
    }

    /// The portal's closed wording has not been seen on a real answer, so no RCMS answer counts:
    /// not an order date (an order can also refuse the application) and not the portal's words.
    func testAnRCMSCheckIsNeverFinishedByItsAnswer() {
        var answer = result("2026-11-20T04:30:00Z", status: "InProces", stage: "Submited To PO")
        XCTAssertFalse(check(last: answer).isFinished)
        answer.orderDate = "2026-12-01"
        XCTAssertFalse(check(last: answer).isFinished)
        answer.status = "Disposed"
        XCTAssertFalse(check(last: answer).isFinished)
        answer.ownerListed = true
        XCTAssertFalse(check(last: answer).isFinished, "ownerListed belongs to the land record")
        XCTAssertFalse(TaskLiveCheck(kind: .unsupported("later"), reference: "1", lastResult: answer).isFinished)
    }
}
