import Foundation
import XCTest
@testable import HubCore

/// A check can be retired when later facts make it obsolete: it stays on record with its notes,
/// but no longer counts as done or open. Plans saved before the flag existed must still load.
final class JourneyTaskTests: XCTestCase {
    private func task(_ id: String, _ stage: PurchaseStage, required: Bool = true, complete: Bool = false,
                      due: String = "", retired: Bool? = nil) -> JourneyTask {
        JourneyTask(id: id, stage: stage, title: id, detail: "", required: required, complete: complete, dueDate: due, retired: retired)
    }

    func testPlansSavedBeforeTheFlagStillDecodeAndEncodeWithoutIt() throws {
        let old = #"{"id":"t","stage":"Registration","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":""}"#
        let decoded = try JSONDecoder().decode(JourneyTask.self, from: Data(old.utf8))
        XCTAssertNil(decoded.retired)
        XCTAssertFalse(decoded.isRetired)
        XCTAssertTrue(decoded.isOpen)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertFalse(encoded.contains("retired"), "an untouched task keeps the old shape")

        let furniture = #"{"id":"f","name":"Sofa","disposition":"To confirm","condition":"Inspect","confirmed":false}"#
        XCTAssertNil(try JSONDecoder().decode(FurnitureItem.self, from: Data(furniture.utf8)).notes)
    }

    func testRetiredFlagRoundTrips() throws {
        let retired = task("t", .agreement, retired: true)
        let back = try JSONDecoder().decode(JourneyTask.self, from: JSONEncoder().encode(retired))
        XCTAssertTrue(back.isRetired)
        XCTAssertFalse(back.isOpen)
    }

    func testProgressLeavesRetiredChecksOut() {
        var plan = PlanData()
        plan.tasks = [task("a", .diligence, complete: true), task("b", .diligence, retired: true),
                      task("c", .diligence, complete: true, retired: true), task("d", .agreement)]
        let diligence = DecisionEngine.progress(plan: plan).first { $0.stage == .diligence }!
        XCTAssertEqual(diligence.total, 1)
        XCTAssertEqual(diligence.completed, 1)
        XCTAssertEqual(diligence.requiredRemaining, 0)
        let agreement = DecisionEngine.progress(plan: plan).first { $0.stage == .agreement }!
        XCTAssertEqual(agreement.requiredRemaining, 1)
    }

    func testNextTaskPrefersTheEarliestDatedRequiredCheck() {
        var plan = PlanData()
        plan.tasks = [task("held", .meeting), task("later", .aftercare, due: "2027-05-31"),
                      task("retired", .meeting, due: "2026-10-01", retired: true),
                      task("done", .funds, complete: true, due: "2026-10-02"),
                      task("optional", .funds, required: false, due: "2026-11-01"),
                      task("soon", .agreement, due: "2026-11-20"), task("tie", .funds, due: "2026-11-20")]
        XCTAssertEqual(DecisionEngine.nextTask(plan: plan)?.id, "soon", "earliest date, plan order on a tie")
    }

    func testNextTaskWithoutDatesKeepsPlanOrder() {
        var plan = PlanData()
        plan.tasks = [task("retired", .meeting, retired: true), task("optional", .meeting, required: false),
                      task("first", .diligence), task("second", .meeting)]
        XCTAssertEqual(DecisionEngine.nextTask(plan: plan)?.id, "first")
        plan.tasks = [task("retired", .meeting, retired: true), task("optional", .meeting, required: false)]
        XCTAssertEqual(DecisionEngine.nextTask(plan: plan)?.id, "optional")
        plan.tasks = [task("retired", .meeting, retired: true)]
        XCTAssertNil(DecisionEngine.nextTask(plan: plan))
    }

    func testPlansSavedBeforeTheLinkStillDecodeAndEncodeWithoutIt() throws {
        let old = #"{"id":"t","stage":"Registration","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":"","reminderID":"R"}"#
        let decoded = try JSONDecoder().decode(JourneyTask.self, from: Data(old.utf8))
        XCTAssertNil(decoded.link)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertFalse(encoded.contains("link"), "a to-do without a link keeps the old shape: \(encoded)")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: Data(old.utf8)) as? NSDictionary)
    }

    func testALinkDecodesWithAndWithoutItsNoteAndRoundTrips() throws {
        let json = #"{"id":"t","stage":"After purchase","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":"","link":{"title":"Case status","url":"https://example.com/case","note":"Case 12/2026"}}"#
        let decoded = try JSONDecoder().decode(JourneyTask.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.link, TaskLink(title: "Case status", url: "https://example.com/case", note: "Case 12/2026"))
        XCTAssertEqual(decoded.link?.webURL?.absoluteString, "https://example.com/case")
        XCTAssertEqual(decoded.link?.copyableNote, "Case 12/2026")
        let back = try JSONDecoder().decode(JourneyTask.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(back.link, decoded.link)

        let bare = #"{"id":"t","stage":"After purchase","title":"T","detail":"","required":true,"complete":false,"dueDate":"","notes":"","link":{"title":"Case status","url":"https://example.com"}}"#
        let noNote = try JSONDecoder().decode(JourneyTask.self, from: Data(bare.utf8))
        XCTAssertNil(noNote.link?.note)
        XCTAssertNil(noNote.link?.copyableNote)
        let encoded = String(decoding: try JSONEncoder().encode(noNote), as: UTF8.self)
        XCTAssertFalse(encoded.contains("note\":"), "an absent note is not written: \(encoded)")
        XCTAssertNil(TaskLink(title: "T", url: "https://example.com", note: "  \n").copyableNote)
    }

    func testOnlyAnHTTPSLinkWithATitleValidates() throws {
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "t", stage: .aftercare, title: "T", detail: "",
                                  link: TaskLink(title: "Case status", url: "https://example.com/status?case=1", note: "1"))]
        XCTAssertNoThrow(try PlanValidation.validate(plan))
        for bad in ["http://example.com", "ftp://example.com", "javascript:alert(1)", "example.com", "", "https://", "https://exa mple.com",
                    "https://user:pass@example.com"] {
            plan.tasks[0].link?.url = bad
            XCTAssertThrowsError(try PlanValidation.validate(plan), bad) { error in
                XCTAssertEqual(error as? FinanceError, .invalidInput("task.link.url"), bad)
            }
            XCTAssertTrue(bad.hasPrefix("https://") || TaskLink(title: "T", url: bad).webURL == nil, "webURL must refuse \(bad)")
        }
        plan.tasks[0].link = TaskLink(title: " ", url: "https://example.com")
        XCTAssertThrowsError(try PlanValidation.validate(plan)) { error in
            XCTAssertEqual(error as? FinanceError, .invalidInput("task.link.title"))
        }
    }

    /// The integrator adds a link to a saved plan with a patch; a non-https one is refused whole.
    func testPatchCanAddALinkAndRefusesAnHTTPOne() throws {
        var plan = PlanData()
        plan.tasks = [task("t", .aftercare)]
        func group(_ url: String) -> PlanPatchGroup {
            PlanPatchGroup(id: "link-\(url)", summary: "", ops: [
                PlanPatchOp(op: "test", path: "/tasks/0/id", value: .string("t")),
                PlanPatchOp(op: "add", path: "/tasks/0/link", value: .object([
                    "title": .string("Case status"), "url": .string(url), "note": .string("Case 12/2026")
                ]))
            ])
        }
        let added = PlanPatchEngine.apply(groups: [group("https://example.com/case")], to: plan, today: "2026-11-27")
        XCTAssertEqual(added.decided.map(\.result), [.applied])
        XCTAssertEqual(added.plan.tasks[0].link?.note, "Case 12/2026")
        let refused = PlanPatchEngine.apply(groups: [group("http://example.com/case")], to: plan, today: "2026-11-27")
        XCTAssertNotEqual(refused.decided.map(\.result), [.applied])
        XCTAssertNil(refused.plan.tasks[0].link)
    }

    /// The seed retires a check with an `add` of the absent key, so the result must decode and validate.
    func testPatchCanRetireATaskAndNoteAFurnitureRow() throws {
        var plan = PlanData()
        plan.tasks = [task("t", .agreement)]
        plan.furniture = [FurnitureItem(id: "f", name: "Sofa")]
        let group = PlanPatchGroup(id: "retire", summary: "", ops: [
            PlanPatchOp(op: "test", path: "/tasks/0/id", value: .string("t")),
            PlanPatchOp(op: "add", path: "/tasks/0/retired", value: .bool(true)),
            PlanPatchOp(op: "add", path: "/furniture/0/notes", value: .string("On hold"))
        ])
        let out = PlanPatchEngine.apply(groups: [group], to: plan, today: "2026-11-16")
        XCTAssertEqual(out.decided.map(\.result), [.applied])
        XCTAssertTrue(out.plan.tasks[0].isRetired)
        XCTAssertEqual(out.plan.furniture[0].notes, "On hold")
    }
}
