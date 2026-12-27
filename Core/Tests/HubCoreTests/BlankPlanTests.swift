import XCTest
@testable import HubCore

/// The rules a first install rests on: what it starts from, that nothing in it is an invented
/// figure, which parts can be switched off, and what Today asks to have set up.
final class BlankPlanTests: XCTestCase {
    private let today = "2027-01-05"

    func testAReleaseLaunchStartsBlankUnlessAPersonalPlanIsBundled() {
        for underTest in [false, true] {
            XCTAssertEqual(HubSeedPolicy.forLaunch(arguments: ["app", "-HubDemoRich"], underTest: underTest,
                                                   hasPersonalSeed: false, debug: false), .blank)
        }
        XCTAssertEqual(HubSeedPolicy.forLaunch(arguments: ["app"], underTest: false, hasPersonalSeed: true, debug: false), .personal)
        XCTAssertEqual(HubSeedPolicy.forLaunch(arguments: ["app"], underTest: false, hasPersonalSeed: false, debug: true), .blank)
    }

    func testDebugTestLaunchesKeepTheExample() {
        func policy(_ arguments: [String], underTest: Bool = false, personal: Bool = false) -> HubSeedPolicy {
            HubSeedPolicy.forLaunch(arguments: arguments, underTest: underTest, hasPersonalSeed: personal, debug: true)
        }
        XCTAssertEqual(policy(["app"], underTest: true), .example)
        XCTAssertEqual(policy(["app", "-HubSkipWhatsNew"]), .example)
        XCTAssertEqual(policy(["app", "-HubDemoRich"]), .sample)
        XCTAssertEqual(policy(["app", "-HubSkipWhatsNew", "-HubFirstRun"], personal: true), .blank)
        XCTAssertEqual(policy(["app", "-HubSkipWhatsNew"], personal: true), .personal)
    }

    func testABlankPlanValidatesAndHoldsNoFigure() throws {
        let plan = PlanData.blank(today: today)
        XCTAssertNoThrow(try PlanValidation.validate(plan))
        XCTAssertEqual(plan.asOf, today)
        XCTAssertEqual(plan.title, "")
        XCTAssertEqual(plan.meetingDate, "")
        XCTAssertEqual(plan.selectedBankID, "")
        XCTAssertEqual(plan.inputs.inputNotes, "")
        XCTAssertNil(plan.homeStatus)
        XCTAssertNil(plan.financeWorkspace)
        XCTAssertNil(plan.healthWorkspace)
        XCTAssertNil(plan.moveIn)
        XCTAssertTrue(plan.tasks.isEmpty && plan.banks.isEmpty && plan.payments.isEmpty && plan.holdings.isEmpty)
        // Every number that is not nil is zero, apart from the schema version and the form's usual term.
        let tree = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(figures(tree), ["inputs.years": 20, "schemaVersion": Double(PlanData.currentSchemaVersion)])
    }

    func testABlankPlanRoundTripsThroughTheReader() throws {
        let reading = try PlanData.read(JSONEncoder().encode(PlanData.blank(today: today)))
        XCTAssertNil(reading.upgradedFrom)
        XCTAssertEqual(reading.replaced, [])
    }

    private func figures(_ tree: JSONValue, at path: String = "") -> [String: Double] {
        switch tree {
        case .object(let object):
            return object.reduce(into: [:]) { found, pair in
                found.merge(figures(pair.value, at: path.isEmpty ? pair.key : "\(path).\(pair.key)")) { first, _ in first }
            }
        case .number(let number): return number == 0 ? [:] : [path: number]
        default: return [:]
        }
    }

    // MARK: areas

    func testHidingMoneyHidesItsPartsAndTheLastTabStays() {
        var areas = HubAreas()
        areas.set(.money, shown: false)
        XCTAssertFalse(areas.shows(.cards))
        XCTAssertFalse(areas.shows(category: "tax"))
        XCTAssertTrue(areas.shows(category: "loan-draws"), "the draws belong to the house")
        areas.set(.health, shown: false)
        XCTAssertFalse(areas.canHide(.home))
        areas.set(.home, shown: false)
        XCTAssertTrue(areas.shows(.home))
        XCTAssertTrue(areas.canHide(.cards))
    }

    func testAreasSaveAsWordsAndIgnoreOnesTheyDoNotKnow() {
        var areas = HubAreas()
        areas.set(.jobSwitch, shown: false)
        areas.set(.health, shown: false)
        XCTAssertEqual(areas.stored, "health,jobSwitch")
        XCTAssertEqual(HubAreas(stored: areas.stored), areas)
        XCTAssertEqual(HubAreas(stored: "pets,cards").hidden, [.cards])
        XCTAssertEqual(HubAreas(stored: "home,money,health").hidden, [])
    }

    func testEveryPageBelongsToAnArea() {
        for id in ["status", "ownership", "loan-draws", "construction", "todos", "handover", "move-in", "history",
                   "roadmap", "home-loan", "cards", "holdings", "tax", "held", "job-switch", "today", "checkpoints", "plan-apps"] {
            XCTAssertNotNil(HubArea.of(category: id), id)
        }
    }

    // MARK: set up

    func testABlankPlanAsksForThreeThingsAndTheNextOnesFollow() {
        let blank = PlanData.blank(today: today)
        func ids(_ plan: PlanData, hasCard: Bool = false, areas: HubAreas = HubAreas(), dismissed: Set<String> = []) -> [String] {
            HubSetupStep.pending(plan: plan, hasCard: hasCard, areas: areas, dismissed: dismissed).map(\.id)
        }
        XCTAssertEqual(ids(blank), ["house", "loan", "roadmap"])
        XCTAssertEqual(ids(blank, dismissed: ["house", "loan"]), ["roadmap", "card", "sprint"])
        XCTAssertEqual(ids(blank, hasCard: true, areas: HubAreas(hidden: [.home, .homeLoan])), ["roadmap", "sprint"])
        XCTAssertEqual(ids(blank, areas: HubAreas(hidden: [.money])), ["house", "sprint"])
    }

    func testAStepIsDoneOnceThePlanHoldsIt() {
        var plan = PlanData.blank(today: today)
        func done(_ id: String) -> Bool { HubSetupStep.all.first { $0.id == id }!.isDone(plan, false) }
        for step in HubSetupStep.all { XCTAssertFalse(done(step.id), step.id) }
        plan.homeStatus = HomeStatus(asOf: today)
        XCTAssertTrue(done("house"))
        XCTAssertFalse(done("loan"))
        var finance = FinanceWorkspace()
        finance.repayment.principal = 1
        finance.roadmap = FinanceRoadmap()
        plan.financeWorkspace = finance
        XCTAssertTrue(done("loan"))
        XCTAssertTrue(done("roadmap"))
        plan.healthWorkspace = HealthWorkspace(startDate: today)
        XCTAssertFalse(done("sprint"), "a start with no block is not a sprint")
        plan.healthWorkspace?.habits = [HealthHabit(title: "Walk")]
        XCTAssertTrue(done("sprint"))
    }
}
