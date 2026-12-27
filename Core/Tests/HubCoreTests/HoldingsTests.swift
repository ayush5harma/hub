import XCTest
@testable import HubCore

/// The Investments page's grouping, as-of rule and hand changes. Fictional holdings.
final class HoldingsTests: XCTestCase {
    private func holding(_ id: String, _ value: Double, asOf: String = "2026-12-10", access: HoldingAccess? = nil,
                         status: EvidenceStatus = .providerSnapshot) -> HoldingSnapshot {
        HoldingSnapshot(id: id, name: "Example \(id)", value: value, asOf: asOf, status: status, source: "Example statement",
                        access: access)
    }

    func testGroupsAndSubtotalsFollowOnlyWhatTheOwnerSaid() throws {
        let summary = HoldingsSummary([
            holding("fixed deposit", 100, access: nil), holding("fund", 300, access: .anytime),
            holding("shares", 500, access: .anytime), holding("provident fund", 200, access: .locked),
        ], today: "2026-12-25")
        XCTAssertEqual(summary.sections.map(\.group), [.anytime, .locked, .unsorted])
        XCTAssertEqual(summary.sections.map(\.total), [800, 200, 100])
        XCTAssertEqual(summary.sections[0].holdings.map(\.id), ["shares", "fund"])
        XCTAssertEqual(summary.total, 1_100)
        XCTAssertEqual(summary.unsortedCount, 1, "a name like fixed deposit is not sorted by guess")
    }

    func testTheTotalIsAsOfItsOldestValueAndSaysWhatIsOldOrUndated() {
        // 45 days before 25 Dec is 10 Nov: that day is still current.
        let summary = HoldingsSummary([
            holding("a", 1, asOf: "2026-12-10"), holding("b", 1, asOf: "2026-11-10"), holding("c", 1, asOf: "2026-11-09"),
            holding("d", 1, asOf: ""),
        ], today: "2026-12-25")
        XCTAssertEqual(summary.oldestAsOf, "2026-11-09")
        XCTAssertEqual(summary.oldCount, 1)
        XCTAssertEqual(summary.undatedCount, 1)

        let empty = HoldingsSummary([], today: "2026-12-25")
        XCTAssertNil(empty.total, "no holdings is not a zero total")
        XCTAssertNil(empty.oldestAsOf)
        XCTAssertTrue(empty.sections.isEmpty)
    }

    func testAHoldingSavedBeforeTheNewFieldsStillLoadsAndKeepsItsShape() throws {
        let old = Data("""
        {"id":"h1","name":"Example fund","value":1000,"asOf":"2026-11-01","status":"Provider snapshot","source":"Example","note":""}
        """.utf8)
        let decoded = try JSONDecoder().decode(HoldingSnapshot.self, from: old)
        XCTAssertNil(decoded.access)
        XCTAssertNil(decoded.availableOn)
        XCTAssertNil(decoded.plannedUse)
        XCTAssertEqual(decoded.group, .unsorted)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        XCTAssertEqual(Set(written.keys), ["id", "name", "value", "asOf", "status", "source", "note"])
    }

    func testNewFieldsRoundTripAndAnUnknownAccessReadsAsNotSorted() throws {
        var kept = holding("h", 10, access: .locked)
        kept.availableOn = "2027-04-01"
        kept.plannedUse = "Sell 1 Apr, goes to the loan"
        let back = try JSONDecoder().decode(HoldingSnapshot.self, from: JSONEncoder().encode(kept))
        XCTAssertEqual(back.access, .locked)
        XCTAssertEqual(back.availableOn, "2027-04-01")
        XCTAssertEqual(back.plannedUse, "Sell 1 Apr, goes to the loan")

        let odd = Data("""
        {"id":"h1","name":"E","value":1,"asOf":"","status":"Reported","source":"","note":"","access":"someday"}
        """.utf8)
        XCTAssertNil(try JSONDecoder().decode(HoldingSnapshot.self, from: odd).access)
    }

    func testABadUnlockDateIsRefusedByPlanValidation() {
        var plan = PlanData()
        var bad = holding("h", 1, access: .locked)
        bad.availableOn = "soon"
        plan.holdings = [bad]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
    }

    func testSortingKeepsTheSourceAndANewValueBecomesTheOwnersDatedToday() {
        let before = [holding("h", 1_000, asOf: "2026-10-01", status: .documentVerified)]
        var draft = HoldingDraft(before[0])
        draft.access = .locked
        draft.availableOn = "2027-04-01"
        draft.plannedUse = "  Loan  "
        let sorted = draft.applied(to: before)[0]
        XCTAssertEqual(sorted.group, .locked)
        XCTAssertEqual(sorted.plannedUse, "Loan")
        XCTAssertEqual(sorted.asOf, "2026-10-01")
        XCTAssertEqual(sorted.source, "Example statement")
        XCTAssertEqual(sorted.status, .documentVerified)
        XCTAssertEqual(sorted.origin, "from a statement")

        draft.setValue(1_200, today: "2026-12-25")
        XCTAssertEqual(draft.asOf, "2026-12-25")
        let changed = draft.applied(to: before)[0]
        XCTAssertEqual(changed.value, 1_200)
        XCTAssertEqual(changed.asOf, "2026-12-25")
        XCTAssertEqual(changed.origin, "entered by you")

        // Typing back the old figure takes the old date back.
        draft.setValue(1_000, today: "2026-12-25")
        XCTAssertEqual(draft.asOf, "2026-10-01")
        // A date the owner picked is not moved by a later value.
        draft.setDate("2026-12-01")
        draft.setValue(1_300, today: "2026-12-25")
        XCTAssertEqual(draft.asOf, "2026-12-01")

        draft.access = .anytime
        XCTAssertNil(draft.applied(to: before)[0].availableOn, "only a locked holding has an unlock date")
    }

    func testAnUndatedHoldingCanBeSortedButANewValueNeedsADate() {
        let before = [holding("h", 5, asOf: "")]
        var draft = HoldingDraft(before[0])
        draft.access = .anytime
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.applied(to: before)[0].asOf, "")
        draft.setValue(6, today: "2026-12-25")
        draft.setDate("")
        XCTAssertEqual(draft.problem, "Pick the date the value is from.")
    }

    func testAddingNeedsANameAndAValue() {
        var draft = HoldingDraft(today: "2026-12-25")
        XCTAssertNil(draft.value, "a new holding's value is empty, not zero")
        XCTAssertEqual(draft.applied(to: []).count, 0)
        draft.name = "Example gold bond"
        XCTAssertEqual(draft.problem, "Enter the value.")
        draft.setValue(150_000, today: "2026-12-25")
        let added = draft.applied(to: [], newID: "new-1")
        XCTAssertEqual(added.map(\.id), ["new-1"])
        XCTAssertEqual(added[0].origin, "entered by you")
        XCTAssertEqual(added[0].group, .unsorted)
    }
}
