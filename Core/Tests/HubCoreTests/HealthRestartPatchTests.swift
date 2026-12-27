import Foundation
import XCTest
@testable import HubCore

/// A patch group that changes the Health routine on a phone that already has a plan: `test` the saved
/// habits array, then `replace` it. Synthetic values only, shaped like a phone plan saved before routine
/// lengths existed.
final class HealthRestartPatchTests: XCTestCase {
    private func phonePlan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(startDate: "2026-10-05", durationDays: 100, habits: [
            HealthHabit(id: "wake", title: "Wake", time: "05:00", category: "Sleep"),
            HealthHabit(id: "training", title: "Training", time: "05:45", category: "Movement", weekdays: [2, 3, 4, 5, 6]),
            HealthHabit(id: "morning-walk", title: "Morning walk", time: "09:20", category: "Movement"),
            HealthHabit(id: "lunch", title: "Lunch", time: "13:00", category: "Food"),
            HealthHabit(id: "evening-walk", title: "Evening walk", time: "20:40", category: "Movement", weekdays: [1, 2, 3, 4, 5]),
            HealthHabit(id: "weigh", title: "Weigh", time: "07:00", category: "Tracking", weekdays: [7])
        ])
        return plan
    }

    /// The group as the script writes it: the test value is the phone's habits array as the app
    /// encodes it; the replacement is literal JSON carrying durationMinutes.
    private func restartGroup(testing plan: PlanData, replacementMinutes: Int = 60) throws -> PlanPatchGroup {
        let phone = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(plan.healthWorkspace!.habits))
        func habit(_ id: String, _ time: String, _ minutes: Int, _ weekdays: String = "[]") -> String {
            #"{"id":"\#(id)","title":"\#(id)","time":"\#(time)","detail":"","category":"Movement","weekdays":\#(weekdays),"enabled":true,"requiresClinicalConfirmation":false,"durationMinutes":\#(minutes)}"#
        }
        let kept = ["wake", "lunch", "weigh"].map { id in plan.healthWorkspace!.habits.first { $0.id == id }! }
        let keptJSON = try kept.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let replacement = "[" + [keptJSON[0],
                                 habit("weigh-in-monday", "05:20", 5, "[2]"), habit("strength", "05:30", replacementMinutes),
                                 habit("walk-am", "06:30", 90), habit("walk-pm", "14:30", 90), habit("walk-eve", "18:00", 90),
                                 keptJSON[1], keptJSON[2]].joined(separator: ",") + "]"
        let text = #"{"id":"health-restart","summary":"Restart","ops":[{"op":"test","path":"/healthWorkspace/habits","value":"# +
            String(decoding: try JSONEncoder().encode(phone), as: UTF8.self) +
            #"},{"op":"replace","path":"/healthWorkspace/habits","value":"# + replacement + "}]}"
        return try JSONDecoder().decode(PlanPatchGroup.self, from: Data(text.utf8))
    }

    func testRestartGroupSwapsTheMovementRoutinesAndKeepsTheRest() throws {
        let plan = phonePlan()
        let out = PlanPatchEngine.apply(groups: [try restartGroup(testing: plan)], to: plan, today: "2026-11-16")
        XCTAssertEqual(out.decided, [AppliedPatch(id: "health-restart", result: .applied, date: "2026-11-16")])
        let health = try XCTUnwrap(out.plan.healthWorkspace)
        XCTAssertEqual(health.habits.map(\.id), ["wake", "weigh-in-monday", "strength", "walk-am", "walk-pm", "walk-eve", "lunch", "weigh"])
        XCTAssertEqual(health.habits.map(\.durationMinutes), [nil, 5, 60, 90, 90, 90, nil, nil])
        XCTAssertEqual(health.habits.first { $0.id == "weigh-in-monday" }?.weekdays, [2])
        let before = Dictionary(uniqueKeysWithValues: plan.healthWorkspace!.habits.map { ($0.id, $0) })
        for kept in ["wake", "lunch", "weigh"] {
            XCTAssertEqual(health.habits.first { $0.id == kept }, before[kept], "\(kept) keeps its time and fields")
        }
        // The sprint itself is the owner's to restart in the app.
        XCTAssertEqual(health.startDate, "2026-10-05")
        XCTAssertEqual(health.durationDays, 100)
        XCTAssertNil(health.cycleID)
        XCTAssertNoThrow(try HealthEngine.validate(health))
    }

    func testRestartGroupRunsOnlyOnce() throws {
        let plan = phonePlan()
        let group = try restartGroup(testing: plan)
        let first = PlanPatchEngine.apply(groups: [group], to: plan, today: "2026-11-16")
        let again = PlanPatchEngine.apply(groups: [group], to: first.plan, today: "2026-11-17")
        XCTAssertTrue(again.decided.isEmpty)
        XCTAssertEqual(again.plan.healthWorkspace, first.plan.healthWorkspace)
    }

    func testRestartGroupIsSkippedWhenTheOwnerEditedARoutineOnThePhone() throws {
        let seeded = phonePlan()
        var edited = seeded
        edited.healthWorkspace!.habits[3].time = "13:30"
        let out = PlanPatchEngine.apply(groups: [try restartGroup(testing: seeded)], to: edited, today: "2026-11-16")
        XCTAssertEqual(out.decided.map(\.result), [.skipped])
        XCTAssertEqual(out.plan.healthWorkspace, edited.healthWorkspace)
    }

    func testRestartGroupWithAnInvalidLengthIsSkipped() throws {
        let plan = phonePlan()
        let out = PlanPatchEngine.apply(groups: [try restartGroup(testing: plan, replacementMinutes: 601)], to: plan, today: "2026-11-16")
        XCTAssertEqual(out.decided.map(\.result), [.skipped])
        XCTAssertEqual(out.plan.healthWorkspace, plan.healthWorkspace)
    }
}
