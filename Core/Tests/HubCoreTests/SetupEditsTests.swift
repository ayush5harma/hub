import XCTest
@testable import HubCore

/// Setting up a money roadmap, cards and a health sprint from nothing, and what each refuses. All invented.
final class SetupEditsTests: XCTestCase {
    private func assertRefused<T>(_ problem: SetupProblem, _ run: () throws -> T, _ message: String = "",
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try run(), message, file: file, line: line) {
            XCTAssertEqual($0 as? SetupProblem, problem, message, file: file, line: line)
        }
    }

    // MARK: roadmap

    func testARoadmapStartsFromABalanceItsDayAndAFloor() throws {
        let finance = try FinanceWorkspace().creatingRoadmap(balance: 250_000, on: "2027-01-05", reserveFloor: 100_000)
        let roadmap = try XCTUnwrap(finance.roadmap)
        XCTAssertEqual(roadmap.openingBalance, RoadmapBalance(amount: 250_000, asOf: "2027-01-05", source: "You entered"))
        XCTAssertEqual(roadmap.reserveFloor, 100_000)
        XCTAssertEqual(roadmap.asOf, "2027-01-05")
        XCTAssertTrue(roadmap.events.isEmpty)
        try HubValidation.validate(finance)
        XCTAssertNil(try FinanceWorkspace().creatingRoadmap(balance: 0, on: "2027-01-05", reserveFloor: nil).roadmap?.reserveFloor,
                     "no floor given is no floor, not zero")
    }

    func testARoadmapRefusesWhatItCannotShow() throws {
        let empty = FinanceWorkspace()
        assertRefused(.date) { try empty.creatingRoadmap(balance: 1, on: "2027-02-30", reserveFloor: nil) }
        assertRefused(.balance) { try empty.creatingRoadmap(balance: .nan, on: "2027-01-05", reserveFloor: nil) }
        assertRefused(.balance) { try empty.creatingRoadmap(balance: 2e12, on: "2027-01-05", reserveFloor: nil) }
        assertRefused(.floor) { try empty.creatingRoadmap(balance: 1, on: "2027-01-05", reserveFloor: -1) }
        let made = try empty.creatingRoadmap(balance: 1, on: "2027-01-05", reserveFloor: nil)
        assertRefused(.roadmapExists) { try made.creatingRoadmap(balance: 2, on: "2027-01-05", reserveFloor: nil) }
    }

    func testTheReserveFloorCanBeChangedAndCleared() throws {
        assertRefused(.noRoadmap) { try FinanceWorkspace().settingReserveFloor(1) }
        let made = try FinanceWorkspace().creatingRoadmap(balance: 1, on: "2027-01-05", reserveFloor: nil)
        let floored = try made.settingReserveFloor(50_000)
        XCTAssertEqual(floored.roadmap?.reserveFloor, 50_000)
        XCTAssertNil(try floored.settingReserveFloor(nil).roadmap?.reserveFloor)
        assertRefused(.floor) { try made.settingReserveFloor(-.infinity) }
    }

    // MARK: cards

    private func card(_ id: String = "card-a", name: String = "Blue card", last4: String? = "4321") -> CardProfile {
        CardProfile(id: id, productKey: "custom-" + id, nickname: name, last4: last4)
    }

    func testACardIsAddedThenEditedByHand() throws {
        let added = try CardsWorkspace().savingProfile(card(name: "  Blue card  ", last4: " 4321 "))
        XCTAssertEqual(added.profiles.map(\.nickname), ["Blue card"])
        XCTAssertEqual(added.profiles.first?.last4, "4321")
        try CardsValidation.validate(added)
        var edit = try XCTUnwrap(added.profiles.first)
        edit.statementDay = 12; edit.dueOffsetDays = 20; edit.creditLimitINR = 300_000
        let edited = try added.savingProfile(edit)
        XCTAssertEqual(edited.profiles.count, 1)
        XCTAssertEqual(edited.profiles.first?.statementDay, 12)
        XCTAssertNil(try CardsWorkspace().savingProfile(card(last4: "")).profiles.first?.last4, "a blank last 4 is not known")
    }

    func testACardRefusesWhatWouldBreakItsDates() throws {
        let ws = CardsWorkspace()
        assertRefused(.cardName) { try ws.savingProfile(card(name: "   ")) }
        assertRefused(.cardLast4) { try ws.savingProfile(card(last4: "12a4")) }
        assertRefused(.cardLast4) { try ws.savingProfile(card(last4: "123")) }
        for (change, problem) in [
            ({ (p: inout CardProfile) in p.statementDay = 0 }, SetupProblem.cardDay),
            ({ p in p.cycleEndDay = 32 }, .cardDay),
            ({ p in p.dueOffsetDays = 61 }, .cardDueDays),
            ({ p in p.creditLimitINR = -1 }, .cardLimit),
        ] {
            var profile = card()
            change(&profile)
            assertRefused(problem) { try ws.savingProfile(profile) }
        }
        let one = try ws.savingProfile(card())
        var twin = card("card-b")
        twin.productKey = "custom-card-a"
        assertRefused(.cardDuplicate) { try one.savingProfile(twin) }
        XCTAssertEqual(try one.savingProfile(card("card-b", name: "Other")).profiles.count, 2,
                       "two banks' cards may share a last 4")
    }

    func testRemovingACardTakesItsStatementsAndRowsAndItNeverComesBackFromTheSeed() throws {
        let seed = CardsSeed(profiles: [card("seeded")])
        var ws = CardsWorkspace().seeded(with: seed)
        ws = try ws.savingProfile(card("kept", last4: "1111"))
        ws.statements = [CardStatement(id: "seeded-s", cardId: "seeded", kind: .monthly, importedAt: "",
                                       reconciliation: CardReconciliation(status: .notApplicable, openingINR: nil, debitsINR: 0,
                                                                          creditsINR: 0, computedINR: nil, printedINR: nil, differenceINR: nil))]
        ws.transactions = [
            CardTransaction(id: "t1", cardId: "seeded", date: "2027-01-02", description: "Shop", amountINR: 10),
            CardTransaction(id: "t2", cardId: "kept", date: "2027-01-02", description: "Shop", amountINR: 10),
        ]
        let removed = try ws.removingProfile(id: "seeded")
        XCTAssertEqual(removed.profiles.map(\.id), ["kept"])
        XCTAssertTrue(removed.statements.isEmpty)
        XCTAssertEqual(removed.transactions.map(\.id), ["t2"])
        XCTAssertEqual(removed.seeded(with: seed).profiles.map(\.id), ["kept"])
        try CardsValidation.validate(removed)
        assertRefused(.cardUnknown) { try removed.removingProfile(id: "seeded") }
    }

    // MARK: health

    func testASprintIsSetUpWithItsStartAndLength() throws {
        let sprint = try HealthWorkspace().settingUpSprint(start: "2027-01-04", days: 42, today: "2027-01-01")
        XCTAssertEqual(sprint.startDate, "2027-01-04")
        XCTAssertEqual(sprint.durationDays, 42)
        XCTAssertNotNil(sprint.cycleID)
        XCTAssertEqual(sprint.sourceDate, "2027-01-01")
        XCTAssertTrue(sprint.habits.isEmpty && sprint.milestones.isEmpty, "nothing is invented")
        assertRefused(.sprintExists) { try sprint.settingUpSprint(start: "2027-02-01", days: 10, today: "2027-01-01") }
        assertRefused(.date) { try HealthWorkspace().settingUpSprint(start: "", days: 10, today: "2027-01-01") }
        assertRefused(.sprintLength) { try HealthWorkspace().settingUpSprint(start: "2027-01-04", days: 0, today: "2027-01-01") }
        assertRefused(.sprintLength) { try sprint.settingLength(3661) }
        XCTAssertEqual(try sprint.settingLength(60).durationDays, 60)
    }

    func testABlockIsAddedChangedAndRemoved() throws {
        let sprint = try HealthWorkspace().settingUpSprint(start: "2027-01-04", days: 42, today: "2027-01-01")
        let block = HealthHabit(id: "b1", title: " Morning walk ", time: "07:30", weekdays: [2, 4], durationMinutes: 30)
        let added = try sprint.savingHabit(block)
        XCTAssertEqual(added.habits.map(\.title), ["Morning walk"])
        XCTAssertEqual(HealthEngine.habits(in: added, on: try XCTUnwrap(HealthEngine.date("2027-01-04"))).map(\.id), ["b1"])
        var changed = added.habits[0]
        changed.time = "18:00"
        XCTAssertEqual(try added.savingHabit(changed).habits.map(\.time), ["18:00"])
        XCTAssertTrue(try added.removingHabit(id: "b1").habits.isEmpty)
        assertRefused(.blockTitle) { try sprint.savingHabit(HealthHabit(title: " ")) }
        XCTAssertThrowsError(try sprint.savingHabit(HealthHabit(title: "Walk", time: "7pm")))
        XCTAssertThrowsError(try sprint.savingHabit(HealthHabit(title: "Walk", durationMinutes: 4)))
        assertRefused(.gone) { try sprint.removingHabit(id: "b1") }
    }

    func testACheckpointIsAddedChangedAndRemovedKeepingItsLinks() throws {
        let sprint = try HealthWorkspace().settingUpSprint(start: "2027-01-04", days: 42, today: "2027-01-01")
        let added = try sprint.savingMilestone(HealthMilestone(id: "m1", title: "Review", dayOffset: 13))
        XCTAssertEqual(HealthEngine.scheduledDate(for: added.milestones[0], in: added), "2027-01-17")
        var linked = added
        linked.milestones[0].reminderID = "r-1"
        var changed = linked.milestones[0]
        changed.title = "Review with coach"
        let saved = try linked.savingMilestone(changed)
        XCTAssertEqual(saved.milestones.map(\.title), ["Review with coach"])
        XCTAssertEqual(saved.milestones[0].reminderID, "r-1")
        XCTAssertTrue(try saved.removingMilestone(id: "m1").milestones.isEmpty)
        assertRefused(.checkpointTitle) { try sprint.savingMilestone(HealthMilestone(title: "")) }
        XCTAssertThrowsError(try sprint.savingMilestone(HealthMilestone(title: "x", fixedDate: "2027-13-01")))
        assertRefused(.gone) { try sprint.removingMilestone(id: "m1") }
    }

    /// Nothing here adds a stored field, so a plan saved before it reads as before.
    func testAPlanWithoutARoadmapOrASprintStillDecodes() throws {
        let plan = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(PlanData()))
        XCTAssertNil(plan.financeWorkspace?.roadmap)
        XCTAssertNil(plan.healthWorkspace)
    }
}
