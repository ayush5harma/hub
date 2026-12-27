import XCTest
import HubCore
@testable import Hub

/// The first run's rules at the store: a release start holds nothing invented, the sample never
/// reaches the saved plan, a file that cannot be read stops every write, and an import is taken as
/// it is in the file.
@MainActor final class FirstRunStoreTests: XCTestCase {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("first-run-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func saved(in folder: URL) -> Data? { try? Data(contentsOf: folder.appendingPathComponent("plan.json")) }

    func testAReleaseStartHasNoHouseRoadmapOrCards() throws {
        XCTAssertEqual(HubSeedPolicy.forLaunch(arguments: ["app"], underTest: false, hasPersonalSeed: false, debug: false), .blank)
        let directory = folder()
        let store = PlanStore(directory: directory, policy: .blank)
        let cards = CardsStore(directory: directory, policy: .blank)
        XCTAssertNil(store.data.homeStatus)
        XCTAssertNil(store.data.financeWorkspace)
        XCTAssertNil(store.data.healthWorkspace)
        XCTAssertNil(store.data.moveIn)
        XCTAssertTrue(store.data.tasks.isEmpty)
        XCTAssertFalse(store.showsExample)
        XCTAssertTrue(cards.workspace.profiles.isEmpty)
        XCTAssertEqual(cards.seedKind, .empty)
        XCTAssertNil(saved(in: directory), "looking is not saving")
        try store.startBlank()
        try cards.startBlank()
        XCTAssertNotNil(saved(in: directory))
        let relaunched = PlanStore(directory: directory, policy: .blank)
        XCTAssertNil(relaunched.data.homeStatus)
        XCTAssertNil(relaunched.data.financeWorkspace)
        XCTAssertNil(relaunched.persistenceMessage)
    }

    func testABlankReportPrintsNoFigureOrEmptyDate() throws {
        let store = PlanStore(directory: folder(), policy: .blank)
        let report = try String(contentsOf: store.exportReport(), encoding: .utf8)
        XCTAssertFalse(report.contains("₹"), report)
        XCTAssertFalse(report.contains("Meeting:"), report)
        XCTAssertFalse(report.contains("Planning snapshot: \n"), report)
    }

    func testSampleEditsNeverReachTheSavedPlan() throws {
        let home = folder(), sample = folder()
        let store = PlanStore(directory: home, policy: .blank)
        let cards = CardsStore(directory: home, policy: .blank)
        store.showSample(in: sample)
        cards.showSample(in: sample)
        XCTAssertTrue(store.isSample)
        XCTAssertTrue(store.showsExample)
        XCTAssertNotNil(store.data.homeStatus)
        XCTAssertFalse(cards.workspace.profiles.isEmpty)
        store.data.propertyName = "Changed in the sample"
        store.saveBeforeBackup()
        XCTAssertNil(saved(in: home))
        XCTAssertNil(try? Data(contentsOf: home.appendingPathComponent("cards.json")))

        store.reload()
        cards.reload()
        XCTAssertFalse(store.isSample)
        XCTAssertNil(store.data.homeStatus)
        XCTAssertEqual(store.data.propertyName, "Your home")
        XCTAssertTrue(cards.workspace.profiles.isEmpty)
    }

    func testABundledPlansSharingNeverStartsOnThisPhone() throws {
        var plan = try PlanStore.seed(for: .example).plan
        var state = LedgerState.newConnection
        state.shareAgenda = true
        state.includeAmounts = true
        state.setSnapshotSharing(true)
        plan.ledger = state
        let seeded = try PlanStore.seedPlan(JSONEncoder().encode(plan))
        XCTAssertNil(seeded.ledger, "a plan built into the app says nothing about what this phone shares")
        XCTAssertEqual(seeded.tasks.count, plan.tasks.count, "the rest of the plan is taken as it is")
    }

    func testAnUnreadableSavedPlanBlocksEveryWriteUntilItIsSetAside() throws {
        let directory = folder()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"{"schemaVersion": 2, "tasks": [{"title": "no id"}]}"#.utf8)
        let state = directory.appendingPathComponent("plan.json")
        try bytes.write(to: state)

        let store = PlanStore(directory: directory, policy: .example)
        XCTAssertNotNil(store.recovery)
        XCTAssertNil(store.data.homeStatus, "an unreadable plan is never replaced by the example")
        store.data.propertyName = "Typed while blocked"
        XCTAssertThrowsError(try store.resetToBundledPlan())
        XCTAssertThrowsError(try store.importPlan(from: state))
        XCTAssertEqual(saved(in: directory), bytes)
        XCTAssertEqual(try Data(contentsOf: store.exportSavedFile()), bytes)

        // A second launch keeps one copy, not one for every try.
        store.reload()
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(kept.filter { $0.hasPrefix("unreadable-") }.count, 1)

        try store.startEmpty()
        XCTAssertNil(store.recovery)
        XCTAssertNotEqual(saved(in: directory), bytes)
        let aside = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: directory.path).first { $0.hasPrefix("set-aside-") })
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(aside)), bytes, "set aside, not deleted")
    }

    func testAPlanFromANewerHubIsNotWrittenOver() throws {
        let directory = folder()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"{"schemaVersion": 99, "inputs": {}}"#.utf8)
        try bytes.write(to: directory.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertTrue(store.recovery?.contains("newer Hub") == true, store.recovery ?? "nil")
        store.data.propertyName = "x"
        XCTAssertEqual(saved(in: directory), bytes)
    }

    func testAnUpgradedPlanKeepsTheFileAsItWas() throws {
        let directory = folder()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"{"schemaVersion": 1, "inputs": {}, "generalNotes": "mine"}"#.utf8)
        try bytes.write(to: directory.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertNil(store.recovery)
        XCTAssertEqual(store.data.generalNotes, "mine")
        let copy = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: directory.path).first { $0.hasPrefix("before-upgrade-") })
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(copy)), bytes)
    }

    func testAnImportIsNotToppedUpFromTheExample() throws {
        let directory = folder()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"schemaVersion": 2, "inputs": {}, "propertyName": "Mine"}"#.utf8).write(to: file)
        let store = PlanStore(directory: directory, policy: .example)
        try store.importPlan(from: file)
        XCTAssertEqual(store.data.propertyName, "Mine")
        XCTAssertNil(store.data.financeWorkspace)
        XCTAssertNil(store.data.healthWorkspace)
        XCTAssertNil(store.data.propertyReview)
        XCTAssertNil(store.data.meetingPreparation)
        XCTAssertTrue(store.data.tasks.isEmpty)
    }

    func testUnreadableCardsShowNoneRatherThanInventedOnes() throws {
        let directory = folder()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data("not cards".utf8)
        try bytes.write(to: directory.appendingPathComponent("cards.json"))
        let cards = CardsStore(directory: directory, policy: .example)
        XCTAssertNotNil(cards.recovery)
        XCTAssertTrue(cards.workspace.profiles.isEmpty)
        XCTAssertThrowsError(try cards.replace(with: CardsWorkspace()))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("cards.json")), bytes)
        try cards.startEmpty()
        XCTAssertNil(cards.recovery)
    }

    func testASwitchedOffAreaCarriesNothingOfItsOwnIntoTheWidgetTheTourOrAddAPaper() throws {
        let store = PlanStore(directory: folder(), policy: .example)
        var areas = HubAreas(hidden: [])
        areas.set(.money, shown: false)
        areas.set(.health, shown: false)
        let widget = store.widgetSnapshot(areas: areas, cards: CardsWorkspace())
        XCTAssertEqual(widget.finance.headline, "Switched off")
        XCTAssertEqual(widget.health.headline, "Switched off")
        XCTAssertTrue(widget.finance.metrics.isEmpty && widget.finance.nextEvent == nil && widget.finance.cardDue == nil)
        XCTAssertNotEqual(widget.home.headline, "Switched off")
        XCTAssertTrue(HubTourPart.health.steps(showing: areas).isEmpty)
        XCTAssertFalse(HubTourPart.home.steps(showing: areas).isEmpty)
        let papers = HubPaper.offered(holdsMoney: true, areas: areas)
        XCTAssertFalse(papers.contains(.cardStatement) || papers.contains(.bankStatement) || papers.contains(.taxPapers))
    }

    func testTheWidgetOfABlankPlanStatesNoFigureOrDate() {
        let store = PlanStore(directory: folder(), policy: .blank)
        let widget = store.widgetSnapshot(areas: HubAreas(hidden: []), cards: CardsWorkspace())
        XCTAssertEqual(widget.home.detail, "No house details yet")
        XCTAssertNil(widget.home.sourceDate)
        XCTAssertNil(widget.home.progress)
        XCTAssertEqual(widget.finance.headline, "No home loan yet")
        XCTAssertNil(widget.finance.sourceDate)
        XCTAssertTrue(widget.finance.metrics.isEmpty && widget.health.metrics.isEmpty)
    }
}
