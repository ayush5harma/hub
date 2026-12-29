import XCTest
import HubCore
@testable import Hub

/// Writing to Reminders and Calendar without a preview is chosen and agreed on this phone: one test for each
/// way content from outside takes the plan's place. A restore and its undo are HubCore's (BackupTests).
@MainActor final class LinkedSyncStoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private let turnedOn = AppleSync(agreed: true, items: ["reminder/todo/example": LinkedState(link: "R", when: "2027-01-20")])

    private func store(_ sync: AppleSync?) -> PlanStore {
        let store = PlanStore(directory: folder)
        var connections = store.connections
        connections.sync = sync
        store.connections = connections
        return store
    }

    private func incoming(_ store: PlanStore) throws -> URL {
        var file = store.data
        var connections = file.hubConnections ?? HubConnections()
        connections.sync = turnedOn
        file.hubConnections = connections
        let url = folder.appendingPathComponent("import.json")
        try JSONEncoder().encode(file).write(to: url)
        return url
    }

    /// A profile import brings its plan in through this same call.
    func testAnImportedPlanCannotSwitchItOn() throws {
        let off = store(AppleSync(automatic: false))
        try off.importPlan(from: incoming(off))
        XCTAssertEqual(off.connections.sync, AppleSync(automatic: false))
        let asking = store(nil)
        try asking.importPlan(from: incoming(asking))
        XCTAssertNil(asking.connections.sync, "the file's yes is not this phone's")
    }

    func testResettingKeepsTheSwitchAndForgetsWhatWasAgreed() throws {
        let off = store(AppleSync(automatic: false, items: turnedOn.items))
        try off.resetToBundledPlan()
        XCTAssertEqual(off.connections.sync, AppleSync(automatic: false))
        XCTAssertEqual(PlanStore(directory: folder).connections.sync, AppleSync(automatic: false), "and it is saved")
    }

    func testAnUpdateGroupCannotSwitchItOn() throws {
        let off = store(AppleSync(automatic: false))
        let cards = CardsStore(directory: folder.appendingPathComponent("cards"), seed: (try CardsSeed.bundledExample(), false))
        let importer = HubProfileImport(plan: off, cards: cards, resumeDirectory: folder.appendingPathComponent("Resume"),
                                        hubConnected: false, sheetConnected: false, today: "2027-01-20")
        let update = PlanUpdate(group: PlanPatchGroup(id: "g", summary: "", ops: [
            PlanPatchOp(op: "add", path: "/hubConnections/sync/agreed", value: .bool(true)),
            PlanPatchOp(op: "remove", path: "/hubConnections/sync/automatic", value: nil)]))
        guard case .applied = try importer.apply(update) else { return XCTFail("not applied") }
        XCTAssertEqual(off.connections.sync, AppleSync(automatic: false))
    }

    func testAPlanBuiltIntoTheAppAgreesToNothing() throws {
        var plan = try PlanStore.seed(for: .example).plan
        var connections = plan.hubConnections ?? HubConnections()
        connections.sync = turnedOn
        plan.hubConnections = connections
        XCTAssertNil(try PlanStore.seedPlan(JSONEncoder().encode(plan)).hubConnections?.sync)
    }
}
