import XCTest
import HubCore
@testable import Hub

/// The plan's calendar and list names at the store: a first run has none, a plan saved before them keeps the
/// old ones, and a choice in Connections is saved. The rules themselves are tested in Core.
@MainActor final class CalendarNamesStoreTests: XCTestCase {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAFirstRunHasNoNamesAndKeepsNoneAfterSaving() throws {
        let directory = folder()
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertEqual(store.connections.calendarRules, .generic)
        try store.startBlank()
        XCTAssertEqual(PlanStore(directory: directory, policy: .blank).connections.calendarRules, .generic)
    }

    func testAPlanSavedBeforeTheNamesKeepsTheOldOnesThroughAnEdit() throws {
        let directory = folder()
        var old = PlanData.blank(today: "2027-01-05")
        old.hubConnections = nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: directory.appendingPathComponent("plan.json"))
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertEqual(store.connections.calendarRules, .beforeSettings)
        store.connections.reminderListID = "example-list"
        XCTAssertEqual(PlanStore(directory: directory, policy: .blank).connections.calendarRules, .beforeSettings)
    }

    func testNamesChangedInConnectionsAreSaved() throws {
        let directory = folder()
        let store = PlanStore(directory: directory, policy: .blank)
        store.connections.leaveAlone("Example shared", true)
        store.connections.chooseEventCalendar("example-calendar")
        let saved = PlanStore(directory: directory, policy: .blank).connections
        XCTAssertEqual(saved.calendarRules.leftAlone, ["Example shared"])
        XCTAssertEqual(saved.eventCalendarID, "example-calendar")
    }

    func testAnEventInACalendarLeftAloneIsNotOfferedToSiri() {
        var plan = PlanData.blank(today: "2027-01-05")
        plan.healthWorkspace = HealthWorkspace(startDate: "2027-01-05")
        plan.healthWorkspace?.milestones = [HealthMilestone(id: "m", title: "Example check", dayOffset: 3,
                                                            calendarEventID: "EVT")]
        XCTAssertEqual(HubVoiceTargets.events(plan: plan, calendarTitles: ["EVT": "Family"]).map(\.id), ["EVT"])
        plan.hubConnections?.leaveAlone("family", true)
        XCTAssertEqual(HubVoiceTargets.events(plan: plan, calendarTitles: ["EVT": "Family"]), [])
    }

    private func save(_ bytes: Data, in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: directory.appendingPathComponent("plan.json"))
    }

    private func oldPlan() throws -> Data {
        var plan = PlanData.blank(today: "2027-01-05")
        plan.hubConnections = nil
        return try JSONEncoder().encode(plan)
    }

    func testAResetKeepsWhatThePhoneChose() throws {
        let directory = folder()
        try save(oldPlan(), in: directory)
        let store = PlanStore(directory: directory, policy: .blank)
        try store.resetToBundledPlan()
        XCTAssertEqual(store.connections.calendarRules, .beforeSettings)

        store.connections.leaveAlone("Example shared", true)
        store.connections.chooseEventCalendar("example-calendar")
        try store.resetToBundledPlan()
        XCTAssertEqual(store.connections.eventCalendarID, "example-calendar")
        XCTAssertEqual(store.connections.calendarRules.leftAlone, ["Family", "Example shared"])
    }

    func testStartingEmptyOverAnUnreadablePlanKeepsTheOldRules() throws {
        let directory = folder()
        try save(Data("not a plan".utf8), in: directory)
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertNotNil(store.recovery)
        try store.startEmpty()
        XCTAssertEqual(store.connections.calendarRules, .beforeSettings)
    }

    func testNothingIsWrittenToRemindersOrCalendarWhileThePlanCannotBeRead() throws {
        let directory = folder()
        try save(Data("not a plan".utf8), in: directory)
        let store = PlanStore(directory: directory, policy: .blank)
        XCTAssertNotNil(HubScheduleService.refusal(for: store))
        try store.startEmpty()
        XCTAssertNil(HubScheduleService.refusal(for: store))
    }

    func testAnImportedPlanCannotRedirectAPhoneThatHasOne() throws {
        let directory = folder()
        try save(oldPlan(), in: directory)
        let store = PlanStore(directory: directory, policy: .blank)
        var incoming = PlanData.blank(today: "2027-01-05")
        incoming.hubConnections?.eventCalendarName = "Example team"
        let file = directory.appendingPathComponent("incoming.json")
        try JSONEncoder().encode(incoming).write(to: file)
        try store.importPlan(from: file)
        XCTAssertEqual(store.connections.calendarRules, .beforeSettings)
    }
}
