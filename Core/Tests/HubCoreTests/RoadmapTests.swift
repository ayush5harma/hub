import Foundation
import XCTest
@testable import HubCore

final class RoadmapTests: XCTestCase {
    private func event(_ id: String, _ date: String, _ direction: RoadmapDirection, _ amount: Double?,
                       status: RoadmapStatus = .planned, remind: Bool = false, time: String? = nil) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, time: time, title: id, kind: .bill, direction: direction,
                     amount: amount, status: status, remind: remind)
    }

    private func roadmap(floor: Double? = 50, events: [RoadmapEvent]) -> FinanceRoadmap {
        FinanceRoadmap(asOf: "2026-11-01", openingBalance: RoadmapBalance(amount: 100, asOf: "2026-11-01", source: "test"),
                       reserveFloor: floor, events: events)
    }

    func testDecodeUnknownStringsFallBackAndMissingKeysDefault() throws {
        let json = #"""
        {"asOf":"2026-11-01","title":"T","events":[{"id":"a","date":"2026-11-02","title":"X","kind":"lottery","direction":"sideways","status":"maybe"}],
         "assumptions":[{"id":"s","text":"t","status":"???"}]}
        """#
        let decoded = try JSONDecoder().decode(FinanceRoadmap.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.events[0].kind, .other)
        XCTAssertEqual(decoded.events[0].direction, .neutral)
        XCTAssertEqual(decoded.events[0].status, .toConfirm)
        XCTAssertFalse(decoded.events[0].remind)
        XCTAssertNil(decoded.events[0].amount)
        XCTAssertEqual(decoded.assumptions[0].status, .toConfirm)
        XCTAssertNil(decoded.openingBalance)
    }

    func testOldPlanWithoutRoadmapDecodes() throws {
        var finance = FinanceWorkspace()
        finance.asOf = "2026-10-16"
        var plan = PlanData()
        plan.financeWorkspace = finance
        let encoded = try JSONEncoder().encode(plan)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("roadmap"))
        XCTAssertFalse(text.contains("pendingPatches"))
        let decoded = try JSONDecoder().decode(PlanData.self, from: encoded)
        XCTAssertNil(decoded.financeWorkspace?.roadmap)
        XCTAssertNil(decoded.appliedPatches)
    }

    func testRoadmapRoundTripsThroughPlan() throws {
        var finance = FinanceWorkspace()
        finance.roadmap = roadmap(events: [event("a", "2026-11-05", .outflow, 10, remind: true, time: "08:30")])
        var plan = PlanData()
        plan.financeWorkspace = finance
        let back = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(back.financeWorkspace?.roadmap, finance.roadmap)
        try PlanValidation.validate(back)
    }

    func testSortedByDateThenTimeThenID() {
        let events = [event("c", "2026-11-09", .inflow, 1), event("b", "2026-11-02", .inflow, 1, time: "10:00"),
                      event("a", "2026-11-02", .inflow, 1, time: "09:00"), event("z", "2026-11-02", .inflow, 1)]
        XCTAssertEqual(RoadmapEngine.sorted(events).map(\.id), ["z", "a", "b", "c"])
    }

    func testMonthsProjectBalanceFromEventsAfterOpening() {
        let r = roadmap(events: [
            event("before", "2026-11-01", .outflow, 999),          // on opening date: already in the balance
            event("salary", "2026-11-27", .inflow, 70),
            event("emi", "2026-11-10", .outflow, 40),
            event("neutral", "2026-11-11", .neutral, 500),
            event("skipped", "2026-11-12", .outflow, 500, status: .skipped),
            event("unknown", "2026-11-13", .outflow, nil),
            event("dec", "2026-12-05", .outflow, 90)
        ])
        let months = RoadmapEngine.months(r)
        XCTAssertEqual(months.map(\.month), ["2026-11", "2026-12"])
        XCTAssertEqual(months[0].inflow, 70)
        XCTAssertEqual(months[0].outflow, 40 + 999)
        XCTAssertEqual(months[0].unknownAmountCount, 1)
        XCTAssertEqual(months[0].endBalance, 100 + 70 - 40)
        XCTAssertEqual(months[1].endBalance, 130 - 90)
    }

    func testNoOpeningBalanceMeansUnknownBalances() {
        var r = roadmap(events: [event("a", "2026-11-05", .outflow, 10)])
        r.openingBalance = nil
        XCTAssertNil(RoadmapEngine.months(r)[0].endBalance)
        XCTAssertNil(RoadmapEngine.trough(r))
    }

    func testMonthBeforeOpeningHasNoBalance() {
        let r = roadmap(events: [event("old", "2026-10-20", .outflow, 5), event("new", "2026-11-20", .outflow, 5)])
        let months = RoadmapEngine.months(r)
        XCTAssertNil(months[0].endBalance)
        XCTAssertEqual(months[1].endBalance, 95)
    }

    func testTroughAndFloor() throws {
        let r = roadmap(floor: 50, events: [
            event("a", "2026-11-10", .outflow, 70), event("b", "2026-12-01", .inflow, 100), event("c", "2027-01-05", .outflow, 10)
        ])
        let t = try XCTUnwrap(RoadmapEngine.trough(r))
        XCTAssertEqual(t.month, "2026-11")
        XCTAssertEqual(t.balance, 30)
        XCTAssertTrue(t.isBelowFloor)
        var noFloor = r
        noFloor.reserveFloor = nil
        XCTAssertFalse(try XCTUnwrap(RoadmapEngine.trough(noFloor)).isBelowFloor)
        var low = r
        low.reserveFloor = 30
        XCTAssertFalse(try XCTUnwrap(RoadmapEngine.trough(low)).isBelowFloor, "equal to the floor is not below it")
    }

    func testTroughIsTheLowestRunningBalanceNotTheMonthEnd() throws {
        // A mid-month outflow lands before the late-month salary: month end looks safe, the 20th does not.
        let r = roadmap(floor: 50, events: [
            event("rent", "2026-11-20", .outflow, 90),
            event("salary", "2026-11-28", .inflow, 200)
        ])
        let month = try XCTUnwrap(RoadmapEngine.months(r).first)
        XCTAssertEqual(month.endBalance, 210)
        XCTAssertEqual(month.lowBalance, 10)
        XCTAssertEqual(month.lowDate, "2026-11-20")
        let t = try XCTUnwrap(RoadmapEngine.trough(r))
        XCTAssertEqual(t.balance, 10)
        XCTAssertEqual(t.date, "2026-11-20")
        XCTAssertTrue(t.isBelowFloor, "judged on the running minimum, not the month end")
    }

    func testOpeningBalanceCanBeTheLowPoint() throws {
        let r = roadmap(floor: 50, events: [event("salary", "2026-11-05", .inflow, 10)])
        let t = try XCTUnwrap(RoadmapEngine.trough(r))
        XCTAssertEqual(t.balance, 100)
        XCTAssertEqual(t.date, "2026-11-01")
    }

    func testSameDayEventsRunInTimeOrder() throws {
        let r = roadmap(floor: nil, events: [
            event("in", "2026-11-10", .inflow, 100, time: "12:00"),
            event("out", "2026-11-10", .outflow, 150, time: "09:00")
        ])
        XCTAssertEqual(try XCTUnwrap(RoadmapEngine.trough(r)).balance, -50)
    }

    func testTroughCarriesTheUnknownAmountCaveatFromEarlierMonthsToo() throws {
        let r = roadmap(events: [
            event("tax", "2026-11-15", .outflow, nil),
            event("big", "2026-12-10", .outflow, 70),
            event("late", "2027-01-10", .outflow, nil)
        ])
        let t = try XCTUnwrap(RoadmapEngine.trough(r))
        XCTAssertEqual(t.month, "2026-12")
        XCTAssertEqual(t.unknownAmountCount, 1, "the January unknown is after the low point")
        let clean = roadmap(events: [event("a", "2026-11-15", .outflow, 10)])
        XCTAssertEqual(RoadmapEngine.trough(clean)?.unknownAmountCount, 0)
    }

    func testEventIDsMustSurviveAReminderMarkerRoundTrip() throws {
        for bad in ["", "a/b", "a b", "é", "..", ".", "a?b", "a#b", "a%2Fb", String(repeating: "x", count: 81)] {
            XCTAssertThrowsError(try RoadmapEngine.validate(roadmap(events: [event(bad, "2026-11-05", .outflow, 1)])), "id \(bad)")
        }
        for good in ["e-emi-nov", "a.b_c-1", "E1", ".hidden"] {
            XCTAssertNoThrow(try RoadmapEngine.validate(roadmap(events: [event(good, "2026-11-05", .outflow, 1)])), "id \(good)")
            let url = URL(string: "hub://finance/roadmap")!.appendingPathComponent(good)
            XCTAssertEqual(url.pathComponents, ["/", "roadmap", good])
        }
    }

    func testTimesMustBeTwoDigitHHmmAndSortUsesThem() {
        for bad in ["9:30", "09:5", "9:5", "24:00", "09:60", "0930", "", "09:30:00"] {
            XCTAssertThrowsError(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-11-05", .outflow, 1, time: bad)])), "time \(bad)")
        }
        XCTAssertNoThrow(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-11-05", .outflow, 1, time: "09:05")])))
        XCTAssertEqual(RoadmapEngine.validTime("9:30"), nil)
        // "10:00" sorts after "09:00" by the validated value; an unparsable time sorts as untimed.
        let sorted = RoadmapEngine.sorted([event("b", "2026-11-05", .inflow, 1, time: "10:00"),
                                           event("c", "2026-11-05", .inflow, 1, time: "9:30"),
                                           event("a", "2026-11-05", .inflow, 1, time: "09:00")])
        XCTAssertEqual(sorted.map(\.id), ["c", "a", "b"])
    }

    func testNextAndOverdueUseInjectedToday() {
        let r = roadmap(events: [
            event("late", "2026-11-02", .outflow, 1),
            event("lateDone", "2026-11-03", .outflow, 1, status: .done),
            event("lateConfirm", "2026-11-04", .outflow, 1, status: .toConfirm),
            event("todayDone", "2026-11-06", .outflow, 1, status: .done),
            event("today", "2026-11-06", .outflow, 1, time: "10:00"),
            event("later", "2026-11-20", .outflow, 1)
        ])
        XCTAssertEqual(RoadmapEngine.next(r, today: "2026-11-06")?.id, "today")
        XCTAssertEqual(RoadmapEngine.next(r, today: "2026-11-07")?.id, "later")
        XCTAssertNil(RoadmapEngine.next(r, today: "2026-12-01"))
        XCTAssertEqual(RoadmapEngine.overdue(r, today: "2026-11-06").map(\.id), ["late", "lateConfirm"])
    }

    func testToConfirmCountIncludesAssumptions() {
        var r = roadmap(events: [event("a", "2026-11-05", .outflow, 1, status: .toConfirm), event("b", "2026-11-05", .outflow, 1)])
        r.assumptions = [RoadmapAssumption(id: "x", text: "t"), RoadmapAssumption(id: "y", text: "t", status: .confirmed)]
        XCTAssertEqual(RoadmapEngine.toConfirmCount(r), 2)
    }

    func testReminderMappingAndAlarmDates() throws {
        let r = roadmap(events: [
            event("timed", "2026-11-10", .outflow, 1, remind: true, time: "08:15"),
            event("untimed", "2026-11-11", .outflow, 1, remind: true),
            event("badtime", "2026-11-12", .outflow, 1, remind: true, time: "25:99"),
            event("off", "2026-11-13", .outflow, 1),
            event("done", "2026-11-14", .outflow, 1, status: .done, remind: true),
            event("skipped", "2026-11-15", .outflow, 1, status: .skipped, remind: true),
            event("past", "2026-11-05", .outflow, 1, remind: true),
            event("today", "2026-11-06", .outflow, 1, status: .toConfirm, remind: true)
        ])
        let items = RoadmapEngine.reminders(r, today: "2026-11-06")
        XCTAssertEqual(items.map(\.eventID), ["today", "timed", "untimed", "badtime"])
        let timed = try XCTUnwrap(items.first { $0.eventID == "timed" })
        let parts = HealthEngine.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: timed.due)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2026, 11, 10, 8, 15])
        XCTAssertEqual(items.first { $0.eventID == "untimed" }?.time, "09:00")
        XCTAssertEqual(items.first { $0.eventID == "badtime" }?.time, "09:00")
    }

    func testValidationRejectsDuplicateIDsAndBadDates() {
        XCTAssertThrowsError(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-11-05", .outflow, 1), event("a", "2026-11-06", .outflow, 1)])))
        XCTAssertThrowsError(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-13-05", .outflow, 1)])))
        XCTAssertThrowsError(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-11-05", .outflow, -1)])))
        XCTAssertNoThrow(try RoadmapEngine.validate(roadmap(events: [event("a", "2026-11-05", .outflow, nil)])))
    }
}

final class ExamplePlanTests: XCTestCase {
    private func example() throws -> PlanData {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Hub/Resources/ExamplePlan.json")
        return try PlanData.read(Data(contentsOf: url)).plan
    }

    func testExampleDecodesValidatesAndCarriesRoadmapAndPatch() throws {
        let plan = try example()
        try PlanValidation.validate(plan)
        let roadmap = try XCTUnwrap(plan.financeWorkspace?.roadmap)
        XCTAssertGreaterThan(roadmap.events.count, 5)
        let trough = try XCTUnwrap(RoadmapEngine.trough(roadmap))
        XCTAssertTrue(trough.isBelowFloor, "the example shows the below-floor state")
        XCTAssertEqual(plan.pendingPatches?.count, 1)
    }

    func testExamplePatchAppliesOnceAndSkipsAnEditedPlan() throws {
        let plan = try example()
        let groups = try XCTUnwrap(plan.pendingPatches)
        let applied = PlanPatchEngine.apply(groups: groups, to: plan, today: "2026-11-06")
        XCTAssertEqual(applied.plan.financeWorkspace?.bankCash, 550_000)
        var edited = plan
        edited.financeWorkspace?.bankCash = 123
        let skipped = PlanPatchEngine.apply(groups: groups, to: edited, today: "2026-11-06")
        XCTAssertEqual(skipped.plan.financeWorkspace?.bankCash, 123)
        XCTAssertEqual(skipped.decided.first?.result, .skipped)
    }
}
