import Foundation
import Testing
@testable import HubCore

private let updateFile = templateProfile.appendingPathComponent("plan/updates/2027-02-01-registration-booked.json")

@Suite("Apply a plan update")
struct PlanUpdateTests {
    private func templatePlan() throws -> PlanData { try #require(try ProfileFolder.read(templateProfile).plan) }

    private func update(_ ops: [PlanPatchOp], id: String = "u1") -> PlanUpdate {
        PlanUpdate(group: PlanPatchGroup(id: id, summary: "s", ops: ops))
    }

    @Test("the template update says what it checks and changes, then applies")
    func applies() throws {
        let update = try PlanUpdate.read(Data(contentsOf: updateFile))
        #expect(update.group.id == "2027-02-01-registration-booked")
        #expect(update.checks == 1 && update.changes == 2)
        #expect(update.areas == ["Home", "To-dos"])
        #expect(update.places == ["/homeStatus/headline", "/tasks/-"])
        guard case .applied(let plan) = update.run(on: try templatePlan(), today: "2027-01-05") else {
            Issue.record("the template update did not apply"); return
        }
        #expect(plan.homeStatus?.headline == "Registration booked for 12 February")
        #expect(plan.tasks.contains { $0.id == "sample-registration" })
        #expect(plan.appliedPatches == [AppliedPatch(id: "2027-02-01-registration-booked", result: .applied, date: "2027-01-05")])
    }

    @Test("an applied update is not applied twice")
    func once() throws {
        let update = try PlanUpdate.read(Data(contentsOf: updateFile))
        guard case .applied(let plan) = update.run(on: try templatePlan(), today: "2027-01-05") else {
            Issue.record("did not apply"); return
        }
        guard case .alreadyDecided(let record) = update.run(on: plan, today: "2027-01-06") else {
            Issue.record("ran twice"); return
        }
        #expect(record.date == "2027-01-05" && record.result == .applied)
    }

    @Test("an update whose check does not match is skipped, saying which place, never the value")
    func skippedByCheck() throws {
        var plan = try templatePlan()
        plan.homeStatus?.headline = "SECRETWORD"
        let update = try PlanUpdate.read(Data(contentsOf: updateFile))
        guard case .skipped(let why) = update.run(on: plan, today: "2027-01-05") else {
            Issue.record("applied over an edit"); return
        }
        #expect(why.contains("/homeStatus/headline"))
        #expect(why.contains("Check 1"))
        #expect(!why.contains("SECRETWORD") && !why.contains("registration next"))
    }

    @Test("a missing place, an unknown operation and a result the plan cannot hold each say so")
    func skippedForOtherReasons() throws {
        let plan = try templatePlan()
        let missing = update([PlanPatchOp(op: "replace", path: "/homeStatus/nothing", value: .string("x"))])
        let unknown = update([PlanPatchOp(op: "move", path: "/title")])
        let invalid = update([PlanPatchOp(op: "replace", path: "/asOf", value: .string("never"))])
        for (candidate, word) in [(missing, "/homeStatus/nothing"), (unknown, "move"), (invalid, "asOf")] {
            guard case .skipped(let why) = candidate.run(on: plan, today: "2027-01-05") else {
                Issue.record("applied"); continue
            }
            #expect(why.contains(word), "\(why)")
        }
    }

    @Test("the reason comes from the same run that decides", arguments: [1, 2])
    func failureAgreesWithEngine(_ price: Int) throws {
        let plan = try templatePlan()
        let group = PlanPatchGroup(id: "g\(price)", summary: "s", ops: [
            PlanPatchOp(op: "test", path: "/inputs/price", value: .number(Double(price))),
        ])
        #expect(PlanPatchEngine.apply(groups: [group], to: plan, today: "2027-01-05").decided.first?.result == .skipped)
        #expect(throws: PlanPatchFailure.self) { try PlanPatchEngine.attempt(group, plan: plan).get() }
    }

    @Test("a file that is not one update is refused", arguments: [
        "{}", "[]", "nonsense", #"{"id":"","summary":"s","ops":[{"op":"test","path":"/a","value":1}]}"#,
        #"{"id":"a","summary":"s","ops":[]}"#,
    ])
    func notAnUpdate(_ text: String) {
        #expect(throws: ProfileError.notAnUpdate) { try PlanUpdate.read(Data(text.utf8)) }
    }

    @Test("an oversize update is refused")
    func oversize() {
        #expect(throws: ProfileError.tooLarge) {
            try PlanUpdate.read(Data(count: ProfileLimits.standard.updateBytes + 1))
        }
    }
}
