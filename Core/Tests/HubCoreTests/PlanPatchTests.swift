import Foundation
import XCTest
@testable import HubCore

final class PlanPatchTests: XCTestCase {
    private func plan() -> PlanData {
        var p = PlanData()
        p.inputs.bankCash = 1000
        p.inputs.monthlySpending = 40
        p.generalNotes = "mine"
        var finance = FinanceWorkspace()
        finance.cards = [FinanceCard(id: "c1", name: "Card", outstanding: 5), FinanceCard(id: "c2", name: "Other")]
        p.financeWorkspace = finance
        return p
    }

    private func group(_ id: String, _ ops: [PlanPatchOp]) -> PlanPatchGroup { PlanPatchGroup(id: id, summary: id, ops: ops) }
    private func op(_ name: String, _ path: String, _ value: JSONValue? = nil) -> PlanPatchOp { PlanPatchOp(op: name, path: path, value: value) }

    func testPassingTestsApplyAllOps() throws {
        let g = group("g1", [
            op("test", "/inputs/bankCash", .number(1000)),
            op("replace", "/inputs/bankCash", .number(2000)),
            op("add", "/inputs/otherMonthlyEMIs", .number(7)),
            op("remove", "/inputs/monthlySpending"),
            op("replace", "/financeWorkspace/cards/0/name", .string("Renamed")),
            op("add", "/financeWorkspace/cards/-", .object(["id": .string("c3"), "name": .string("New"), "note": .string("")]))
        ])
        let out = PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06")
        XCTAssertEqual(out.decided, [AppliedPatch(id: "g1", result: .applied, date: "2026-11-06")])
        XCTAssertEqual(out.plan.inputs.bankCash, 2000)
        XCTAssertEqual(out.plan.inputs.otherMonthlyEMIs, 7)
        XCTAssertNil(out.plan.inputs.monthlySpending)
        XCTAssertEqual(out.plan.financeWorkspace?.cards.map(\.name), ["Renamed", "Other", "New"])
        XCTAssertEqual(out.plan.generalNotes, "mine")
        XCTAssertEqual(out.plan.appliedPatches?.first?.result, .applied)
    }

    func testAPatchThatTestsTheOldStageWordStillApplies() {
        var saved = plan()
        saved.tasks = [JourneyTask(id: "t1", stage: .meeting, title: "Ask", detail: "")]
        let g = group("g1", [op("test", "/tasks/0/stage", .string("18 October discussion")),
                             op("replace", "/tasks/0/title", .string("Asked"))])
        let out = PlanPatchEngine.apply(groups: [g], to: saved, today: "2026-11-06")
        XCTAssertEqual(out.decided.map(\.result), [.applied])
        XCTAssertEqual(out.plan.tasks.map(\.title), ["Asked"])
    }

    func testFailingTestSkipsAndLeavesOwnerEditAlone() {
        let g = group("g1", [op("test", "/inputs/bankCash", .number(999)), op("replace", "/inputs/bankCash", .number(2000))])
        let out = PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06")
        XCTAssertEqual(out.decided.first?.result, .skipped)
        XCTAssertEqual(out.plan.inputs.bankCash, 1000)
    }

    func testGroupIsAtomic() {
        let g = group("g1", [op("replace", "/inputs/bankCash", .number(2000)), op("test", "/generalNotes", .string("not mine"))])
        let out = PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06")
        XCTAssertEqual(out.plan.inputs.bankCash, 1000, "an earlier op of a failed group must not persist")
        XCTAssertEqual(out.decided.first?.result, .skipped)
    }

    func testAppliedAndSkippedGroupsNeverRunAgain() {
        let g = group("g1", [op("replace", "/inputs/bankCash", .number(2000))])
        let first = PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06")
        var edited = first.plan
        edited.inputs.bankCash = 3000
        let second = PlanPatchEngine.apply(groups: [g], to: edited, today: "2026-11-07")
        XCTAssertTrue(second.decided.isEmpty)
        XCTAssertEqual(second.plan.inputs.bankCash, 3000)
        XCTAssertEqual(second.plan.appliedPatches?.count, 1)

        let skipped = group("g2", [op("test", "/inputs/bankCash", .number(1))])
        let s1 = PlanPatchEngine.apply(groups: [skipped], to: plan(), today: "2026-11-06")
        var matching = s1.plan
        matching.inputs.bankCash = 1
        let s2 = PlanPatchEngine.apply(groups: [PlanPatchGroup(id: "g2", summary: "", ops: [op("test", "/inputs/bankCash", .number(1)), op("replace", "/inputs/bankCash", .number(9))])],
                                       to: matching, today: "2026-11-07")
        XCTAssertTrue(s2.decided.isEmpty, "a skipped group stays skipped")
        XCTAssertEqual(s2.plan.inputs.bankCash, 1)
    }

    func testBadPointersAndOpsSkipWithoutCrashing() {
        let bad: [[PlanPatchOp]] = [
            [op("replace", "inputs/bankCash", .number(1))],
            [op("replace", "/inputs/doesNotExist", .number(1))],
            [op("replace", "/financeWorkspace/cards/9/name", .string("x"))],
            [op("replace", "/financeWorkspace/cards/01/name", .string("x"))],
            [op("remove", "/nope/deeper")],
            [op("add", "/nope/deeper", .number(1))],
            [op("add", "/inputs/bankCash/deeper", .number(1))],
            [op("move", "/inputs/bankCash", .number(1))],
            [op("replace", "/inputs/bankCash")],
            [op("replace", "", .number(1))],
            [op("test", "/inputs/bankCash")],
            [op("replace", "/inputs/bankCash", .string("not a number"))]
        ]
        for (i, ops) in bad.enumerated() {
            let out = PlanPatchEngine.apply(groups: [group("b\(i)", ops)], to: plan(), today: "2026-11-06")
            XCTAssertEqual(out.decided.first?.result, .skipped, "case \(i)")
            XCTAssertEqual(out.plan.inputs.bankCash, 1000, "case \(i)")
        }
    }

    func testInvalidResultIsSkipped() {
        let g = group("g1", [op("replace", "/schemaVersion", .number(99))])
        XCTAssertEqual(PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06").decided.first?.result, .skipped)
    }

    func testPointerEscapesAndTestValueTypes() {
        XCTAssertEqual(PlanPatchEngine.pointer("/a~1b/c~0d"), ["a/b", "c~d"])
        XCTAssertEqual(PlanPatchEngine.pointer(""), [])
        XCTAssertNil(PlanPatchEngine.pointer("a"))
        let g = group("g1", [op("test", "/inputs/registeredAgreement", .bool(false)), op("test", "/generalNotes", .string("mine")),
                             op("test", "/inputs/monthlySpending", .number(40.0))])
        XCTAssertEqual(PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06").decided.first?.result, .applied)
    }

    func testPendingPatchesAreNotCarriedIntoTheSavedPlanAndPlanRoundTrips() throws {
        var p = plan()
        p.pendingPatches = [group("g1", [op("replace", "/inputs/bankCash", .number(5))])]
        let out = PlanPatchEngine.apply(groups: [], to: p, today: "2026-11-06")
        XCTAssertNil(out.plan.pendingPatches)
        XCTAssertNil(out.plan.appliedPatches)
        let decoded = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(decoded.pendingPatches, p.pendingPatches)
    }

    func testNumbersSurviveTheJSONRoundTrip() throws {
        var p = plan()
        p.inputs.price = 13_300_000
        p.inputs.annualRate = 7.55
        p.inputs.years = 20
        let g = group("g1", [op("replace", "/generalNotes", .string("changed"))])
        let out = PlanPatchEngine.apply(groups: [g], to: p, today: "2026-11-06").plan
        XCTAssertEqual(out.inputs.price, 13_300_000)
        XCTAssertEqual(out.inputs.annualRate, 7.55)
        XCTAssertEqual(out.inputs.years, 20)
    }

    func testExplicitNullInAnOpValueIsPreserved() throws {
        let json = #"{"id":"g","summary":"","ops":[{"op":"replace","path":"/inputs/monthlySpending","value":null},{"op":"add","path":"/inputs/otherMonthlyEMIs"}]}"#
        let decoded = try JSONDecoder().decode(PlanPatchGroup.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.ops[0].value, JSONValue.null)
        XCTAssertNil(decoded.ops[1].value, "an absent value stays nil")
        let reencoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertTrue(reencoded.contains("null"))
    }

    func testReplaceWithNullClearsAnOptionalAndAddWithoutValueSkips() throws {
        let nulling = group("g1", [op("replace", "/inputs/monthlySpending", JSONValue.null)])
        let out = PlanPatchEngine.apply(groups: [nulling], to: plan(), today: "2026-11-06")
        XCTAssertEqual(out.decided.first?.result, .applied)
        XCTAssertNil(out.plan.inputs.monthlySpending)
        let missingValue = group("g2", [op("add", "/inputs/otherMonthlyEMIs")])
        XCTAssertEqual(PlanPatchEngine.apply(groups: [missingValue], to: plan(), today: "2026-11-06").decided.first?.result, .skipped)
    }

    func testAbsentKeysCannotBeTested() {
        let g = group("g1", [op("test", "/inputs/otherMonthlyEMIs", JSONValue.null), op("replace", "/generalNotes", .string("x"))])
        let out = PlanPatchEngine.apply(groups: [g], to: plan(), today: "2026-11-06")
        XCTAssertEqual(out.decided.first?.result, .skipped, "nil optionals are not encoded, so there is nothing to test")
        XCTAssertEqual(out.plan.generalNotes, "mine")
    }
}
