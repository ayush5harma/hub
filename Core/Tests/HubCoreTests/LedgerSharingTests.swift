import Testing
import Foundation
@testable import HubCore

/// What goes to the sheet is chosen on the phone: nothing that arrives in a file or an update chooses it.
@Suite struct LedgerSharingTests {
    private static func state(_ on: Bool, owed: Bool = false) -> LedgerState {
        var state = LedgerState()
        state.shareAgenda = on; state.includeAmounts = on; state.shareSnapshot = on
        state.agendaNeedsClearing = owed; state.snapshotNeedsClearing = owed
        return state
    }

    private static func choices(_ state: LedgerState?) -> [Bool] {
        guard let state else { return [] }
        return [state.shareAgenda, state.includeAmounts, state.shareSnapshot, state.agendaNeedsClearing,
                state.snapshotNeedsClearing]
    }

    private static func plan(_ state: LedgerState?) -> PlanData {
        var plan = PlanData()
        plan.ledger = state
        return plan
    }

    @Test func theCopyTakingAPlansPlaceKeepsThePhonesChoices() {
        var incoming = Self.state(true)
        incoming.sheetName = "Sheet of the copy"
        let kept = Self.plan(incoming).keepingSharing(of: Self.plan(Self.state(false, owed: true)))
        #expect(Self.choices(kept.ledger) == [false, false, false, true, true])
        #expect(kept.ledger?.sheetName == "Sheet of the copy", "only the choices are the phone's")
        #expect(Self.choices(Self.plan(Self.state(true)).keepingSharing(of: Self.plan(nil)).ledger) == [false, false, false, false, false])
        #expect(Self.choices(Self.plan(nil).keepingSharing(of: Self.plan(Self.state(true))).ledger) == [true, true, true, false, false])
        #expect(Self.plan(nil).keepingSharing(of: Self.plan(nil)).ledger == nil, "nothing to keep adds nothing")
    }

    /// The same engine runs a profile's update files and the updates a build carries.
    @Test func aPlanUpdateCannotChooseWhatIsShared() {
        var plan = Self.plan(Self.state(false))
        plan.ledger?.sheetName = "Sheet"
        let group = PlanPatchGroup(id: "g", summary: "", ops: [
            PlanPatchOp(op: "replace", path: "/ledger/shareSnapshot", value: .bool(true)),
            PlanPatchOp(op: "replace", path: "/ledger/shareAgenda", value: .bool(true))])
        let outcome = PlanPatchEngine.apply(groups: [group], to: plan, today: "2026-12-28")
        #expect(Self.choices(outcome.plan.ledger) == [false, false, false, false, false])
        let whole = PlanPatchGroup(id: "w", summary: "", ops: [PlanPatchOp(op: "remove", path: "/ledger", value: nil)])
        let removed = PlanPatchEngine.apply(groups: [whole], to: Self.plan(Self.state(true)), today: "2026-12-28")
        #expect(Self.choices(removed.plan.ledger) == [true, true, true, false, false])
    }

    /// The typed changes an assistant can propose have no way to name a switch.
    @Test func anAssistantsChangesLeaveTheChoices() throws {
        let plan = Self.plan(Self.state(true))
        let changed = try plan.applyingUpdates([.setBankBalance(amountINR: 5, asOf: "2026-12-28")])
        #expect(changed.ledger == plan.ledger)
    }

    @Test func aNewConnectionOwesTheSnapshotTabAClear() {
        let state = LedgerState.newConnection
        #expect(Self.choices(state) == [false, false, false, false, true])
        #expect(state.agenda { [] } == nil && state.snapshot { [] } == [])
    }
}
