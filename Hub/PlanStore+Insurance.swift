import Foundation
import HubCore

/// Writes to the plan's insurance part. The change and its check are Core's (`editingInsurance`), so a
/// figure the plan would refuse never reaches it.
extension PlanStore {
    var insurance: InsurancePlan { data.insurance ?? InsurancePlan() }

    func editInsurance(_ edit: (inout InsurancePlan) -> Void) throws {
        if let next = try data.editingInsurance(edit) { data = next }
    }

    func setAdvisorCallDone(_ done: Bool) throws {
        try editInsurance { $0.advisorCall?.done = done }
    }

    func setAssignment(cover id: String, _ status: AssignmentStatus) throws {
        try editInsurance { $0.setAssignment(cover: id, status) }
    }
}
