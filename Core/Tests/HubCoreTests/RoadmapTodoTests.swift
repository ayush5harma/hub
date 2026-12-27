import XCTest
@testable import HubCore

/// Actions on the money roadmap: what a plan saved before them still reads, how they group on a fixed
/// day, the count other screens show, and the lowest balance still ahead. Fictional values only.
final class RoadmapTodoTests: XCTestCase {
    private let today = "2026-12-10" // a Thursday

    private func action(_ id: String, _ date: String, status: RoadmapStatus = .planned, why: String = "Example reason") -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: id, status: status, action: RoadmapAction(why: why, steps: ["One", "Two"]))
    }

    private func roadmap(_ events: [RoadmapEvent], opening: Double? = 500_000, floor: Double? = 300_000) -> FinanceRoadmap {
        FinanceRoadmap(openingBalance: opening.map { RoadmapBalance(amount: $0, asOf: "2026-12-01") }, reserveFloor: floor, events: events)
    }

    // MARK: Stored shape

    func testARoadmapSavedBeforeActionsStillDecodes() throws {
        let saved = """
        {"asOf":"2026-11-01","title":"Money roadmap","reserveFloor":300000,
         "assumptions":[{"id":"a1","text":"Example assumption","status":"confirmed","source":"Fictional"}],
         "events":[{"id":"e1","date":"2026-11-03","title":"Example premium","kind":"insurance","direction":"outflow",
                    "amount":12000,"status":"planned","remind":false}]}
        """
        let decoded = try JSONDecoder().decode(FinanceRoadmap.self, from: Data(saved.utf8))
        XCTAssertNil(decoded.events[0].action)
        XCTAssertNil(decoded.assumptions[0].title)
        XCTAssertNil(decoded.events[0].covers)
        let written = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        XCTAssertFalse(written.contains("\"action\""), "an absent action is not written back as null")
        XCTAssertFalse(written.contains("\"title\":null"))
        XCTAssertFalse(written.contains("\"covers\""), "an absent cover list adds no key")
    }

    func testCoversRoundTripAndAKindThisBuildDoesNotKnowIsKeptAsWritten() throws {
        let saved = """
        {"events":[{"id":"e1","date":"2027-03-12","title":"Example balance","covers":
                     [{"kind":"tax","sourceID":"2026-27"},{"kind":"example","sourceID":"x"},{"kind":"loanInterest"}]}]}
        """
        let decoded = try JSONDecoder().decode(FinanceRoadmap.self, from: Data(saved.utf8))
        XCTAssertEqual(decoded.events[0].covers, [RoadmapCover(kind: .tax, sourceID: "2026-27"),
                                                  RoadmapCover(kind: "example", sourceID: "x"),
                                                  RoadmapCover(kind: .loanInterest, sourceID: "")])
        XCTAssertEqual(try JSONDecoder().decode(FinanceRoadmap.self, from: JSONEncoder().encode(decoded)), decoded)
    }

    func testActionAndAssumptionTitleDecodeAndRoundTrip() throws {
        let saved = """
        {"assumptions":[{"id":"a1","title":"Example short title","text":"Long text","status":"toConfirm"}],
         "events":[{"id":"e1","date":"2026-12-15","title":"Example step","action":
                     {"why":"Saves an example amount.","steps":["Open the example portal","Submit"],"link":"https://example.com/form"}},
                   {"id":"e2","date":"2026-12-16","title":"Bare action","action":{}}]}
        """
        let decoded = try JSONDecoder().decode(FinanceRoadmap.self, from: Data(saved.utf8))
        XCTAssertEqual(decoded.assumptions[0].title, "Example short title")
        XCTAssertEqual(decoded.events[0].action?.steps, ["Open the example portal", "Submit"])
        XCTAssertEqual(decoded.events[0].action?.url?.absoluteString, "https://example.com/form")
        XCTAssertEqual(decoded.events[1].action, RoadmapAction(why: "", steps: []), "an empty object still makes it a to-do")
        XCTAssertEqual(try JSONDecoder().decode(FinanceRoadmap.self, from: JSONEncoder().encode(decoded)), decoded)
    }

    func testOnlyHttpsAndHubLinksOpen() {
        XCTAssertNotNil(RoadmapAction(link: "hub://home-loan").url)
        XCTAssertNotNil(RoadmapAction(link: "https://example.com").url)
        XCTAssertNil(RoadmapAction(link: "http://example.com").url)
        XCTAssertNil(RoadmapAction(link: "tel:100").url)
        XCTAssertNil(RoadmapAction(link: "  ").url)
        XCTAssertNil(RoadmapAction().url)
    }

    /// The owner's plan is changed by patch groups after the code lands.
    func testAPatchGroupCanTurnAnEventIntoAnAction() throws {
        var plan = PlanData()
        var finance = FinanceWorkspace()
        finance.roadmap = roadmap([RoadmapEvent(id: "e1", date: "2026-12-15", title: "Example step")])
        plan.financeWorkspace = finance
        let group = PlanPatchGroup(id: "example-actions", summary: "Fictional", ops: [
            PlanPatchOp(op: "test", path: "/financeWorkspace/roadmap/events/0/id", value: .string("e1")),
            PlanPatchOp(op: "add", path: "/financeWorkspace/roadmap/events/0/action",
                        value: .object(["why": .string("Example"), "steps": .array([.string("One")])])),
        ])
        let outcome = PlanPatchEngine.apply(groups: [group], to: plan, today: today)
        XCTAssertEqual(outcome.decided.map(\.result), [.applied])
        XCTAssertEqual(outcome.plan.financeWorkspace?.roadmap?.events[0].action, RoadmapAction(why: "Example", steps: ["One"]))
    }

    // MARK: Grouping

    func testActionsGroupByHowSoonTheyAreDueAndMoneyLinesStayOut() {
        let groups = RoadmapTodos.groups(roadmap([
            action("late", "2026-12-08", status: .toConfirm),
            action("today", "2026-12-10"),
            action("day7", "2026-12-17"),
            action("day8", "2026-12-18"),
            action("monthEnd", "2026-12-31"),
            action("jan-b", "2027-01-20"),
            action("jan-a", "2027-01-05"),
            action("feb", "2027-02-01"),
            action("done", "2026-12-01", status: .done),
            action("skipped", "2026-12-05", status: .skipped),
            RoadmapEvent(id: "salary", date: "2026-12-09", title: "Money line"),
        ]), today: today)
        XCTAssertEqual(groups.overdue.map(\.id), ["late"])
        XCTAssertEqual(groups.thisWeek.map(\.id), ["today", "day7"])
        XCTAssertEqual(groups.thisMonth.map(\.id), ["day8", "monthEnd"])
        XCTAssertEqual(groups.later.map(\.month), ["2027-01", "2027-02"])
        XCTAssertEqual(groups.later.first?.events.map(\.id), ["jan-a", "jan-b"])
        XCTAssertEqual(groups.done.map(\.id), ["skipped", "done"], "newest first")
        XCTAssertEqual(groups.openCount, 8)
    }

    func testAWeekThatCrossesTheMonthEndIsStillThisWeek() {
        let groups = RoadmapTodos.groups(roadmap([action("new-year", "2027-01-02")]), today: "2026-12-28")
        XCTAssertEqual(groups.thisWeek.map(\.id), ["new-year"])
    }

    // MARK: Counts

    func testDueSoonCountsOpenActionsOverdueOrWithinSevenDays() {
        let plan = roadmap([
            action("late", "2026-11-01"),
            action("today", "2026-12-10"),
            action("day7", "2026-12-17"),
            action("day8", "2026-12-18"),
            action("done", "2026-12-11", status: .done),
            RoadmapEvent(id: "salary", date: "2026-12-11", title: "Money line"),
        ])
        XCTAssertEqual(RoadmapTodos.dueSoonCount(plan, today: today), 3)
        XCTAssertEqual(RoadmapTodos.upcoming(plan, today: today, limit: 3).map(\.id), ["day7", "day8"],
                       "today's is already due, and a done one is not ahead")
    }

    func testTimingInWords() {
        XCTAssertEqual(RoadmapTodos.timing("2026-12-08", today: today), "2 days late")
        XCTAssertEqual(RoadmapTodos.timing("2026-12-09", today: today), "1 day late")
        XCTAssertEqual(RoadmapTodos.timing("2026-12-10", today: today), "today")
        XCTAssertEqual(RoadmapTodos.timing("2026-12-11", today: today), "tomorrow")
        XCTAssertEqual(RoadmapTodos.timing("2026-12-13", today: today), "in 3 days")
        XCTAssertNil(RoadmapTodos.timing("soon", today: today))
    }

    // MARK: Lowest balance ahead

    func testLowestAheadIgnoresAPastDip() throws {
        let low = try XCTUnwrap(RoadmapEngine.lowestAhead(roadmap([
            RoadmapEvent(id: "a", date: "2026-12-03", title: "Past", direction: .outflow, amount: 400_000),
            RoadmapEvent(id: "b", date: "2026-12-05", title: "Past", direction: .inflow, amount: 300_000),
            RoadmapEvent(id: "c", date: "2026-12-20", title: "Ahead", direction: .outflow, amount: 50_000),
            RoadmapEvent(id: "d", date: "2026-12-28", title: "Ahead", direction: .inflow, amount: 200_000),
        ]), today: today))
        XCTAssertEqual(low.balance, 350_000)
        XCTAssertEqual(low.date, "2026-12-20")
        XCTAssertFalse(low.isBelowFloor)
    }

    func testLowestAheadCanBeWhatStandsTodayAndCountsUnknownAmounts() throws {
        let low = try XCTUnwrap(RoadmapEngine.lowestAhead(roadmap([
            RoadmapEvent(id: "a", date: "2026-12-03", title: "Unknown", direction: .outflow),
            RoadmapEvent(id: "b", date: "2026-12-20", title: "In", direction: .inflow, amount: 1_000),
        ], opening: 250_000), today: today))
        XCTAssertEqual(low.balance, 250_000)
        XCTAssertEqual(low.date, today)
        XCTAssertEqual(low.unknownAmountCount, 1)
        XCTAssertTrue(low.isBelowFloor)
    }

    func testLowestAheadNeedsAnOpeningBalance() {
        XCTAssertNil(RoadmapEngine.lowestAhead(roadmap([], opening: nil), today: today))
    }
}
