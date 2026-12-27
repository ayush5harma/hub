import Foundation
import Testing
@testable import HubCore

/// The optional "debt-free by" month on the repayment inputs, its comparison with the payoff month, and the patch group that adds it to a phone that already has a plan. Synthetic values only.
@Suite("Debt-free goal")
struct DebtFreeGoalTests {
    /// Hand-entered terms as a plan saved them; the goal is added to them by the patch group.
    private func inputs(goal: String? = nil) -> RepaymentInputs {
        var input = RepaymentInputs()
        input.principal = 1_200
        input.annualRate = 0
        input.termMonths = 12
        input.firstPaymentDate = "2027-01-31"
        input.monthlyExtra = 175
        input.baselineNetIncome = 1_000
        input.targetNetIncome = 1_000
        input.livingCosts = 200
        input.monthlySIPs = 100
        input.otherMonthlyObligations = 100
        input.debtFreeGoal = goal
        return input
    }

    // MARK: - The field

    @Test("a plan saved before the field existed decodes with no goal")
    func absentDecodesAsNil() throws {
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(inputs(goal: "2030-01"))) as? [String: Any])
        legacy.removeValue(forKey: "debtFreeGoal")
        let decoded = try JSONDecoder().decode(RepaymentInputs.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decoded.debtFreeGoal == nil)
        #expect(decoded.principal == 1_200)
    }

    @Test("a goal round-trips and an unset goal is not written")
    func roundTrip() throws {
        let withGoal = try JSONEncoder().encode(inputs(goal: "2032-10"))
        #expect(try JSONDecoder().decode(RepaymentInputs.self, from: withGoal).debtFreeGoal == "2032-10")
        let without = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(inputs())) as? [String: Any])
        #expect(without["debtFreeGoal"] == nil, "an absent goal must stay absent so a patch can add it")
    }

    // MARK: - Parsing

    @Test("only a real YYYY-MM month parses", arguments: [
        ("2032-10", true), ("2026-01", true), ("2032-1", false), ("2032-13", false), ("2032-00", false),
        ("2032-10-01", false), ("32-10", false), ("2032/10", false), ("", false), (" 2032-10", false), ("1800-05", false),
    ])
    func parsing(text: String, valid: Bool) {
        #expect(DebtFreeGoal.isValid(text) == valid)
    }

    @Test("months between goals counts across years")
    func monthsBetween() {
        #expect(DebtFreeGoal.months(from: "2027-12", to: "2032-10") == 58)
        #expect(DebtFreeGoal.months(from: "2032-10", to: "2032-10") == 0)
        #expect(DebtFreeGoal.months(from: "2033-01", to: "2032-10") == -3)
        #expect(DebtFreeGoal.months(from: "2033-1", to: "2032-10") == nil)
    }

    @Test("the goal date is the first of the month in the Hub calendar")
    func goalDate() throws {
        let date = try #require(DebtFreeGoal.date("2032-10"))
        let parts = ChartBucketing.calendar.dateComponents([.year, .month, .day], from: date)
        #expect(parts.year == 2032 && parts.month == 10 && parts.day == 1)
        #expect(DebtFreeGoal.date("2032-99") == nil)
    }

    // MARK: - Against the plan

    @Test("the payoff month against the goal", arguments: [
        ("2027-09", DebtFreeGoalStatus.ahead(months: 4)), ("2027-05", .onGoal), ("2027-02", .behind(months: 3)),
        ("next year", .unreadable), ("", .notSet),
    ])
    func status(goal: String, expected: DebtFreeGoalStatus) {
        #expect(DebtFreeGoal.status(goal: goal, payoffMonth: "2027-05") == expected)
    }

    @Test("with no payoff month nothing is claimed about a goal")
    func unknownPayoffMonth() {
        #expect(DebtFreeGoal.status(goal: nil, payoffMonth: "2027-05") == .notSet)
        #expect(DebtFreeGoal.status(goal: "2030-01", payoffMonth: nil) == .planUnknown(.notRepaidInSimulation))
        #expect(DebtFreeGoal.status(goal: "2030-01", payoffMonth: nil, computed: false) == .planUnknown(.loanIncomplete))
    }

    // MARK: - The patch group

    private func plan(repayment: RepaymentInputs) -> PlanData {
        var plan = PlanData()
        var finance = FinanceWorkspace()
        finance.repayment = repayment
        plan.financeWorkspace = finance
        return plan
    }

    /// The group as it is written: test the principal and the
    /// whole repayment object as read back (key-exact, so it also proves the goal is absent), then add.
    private func goalGroup(testing phone: PlanData, goal: String = "2032-10") throws -> PlanPatchGroup {
        let repayment = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(phone.financeWorkspace?.repayment))
        guard case .object(let fields) = repayment, let principal = fields["principal"] else { throw CocoaError(.coderInvalidValue) }
        let ops: [PlanPatchOp] = [
            PlanPatchOp(op: "test", path: "/financeWorkspace/repayment/principal", value: principal),
            PlanPatchOp(op: "test", path: "/financeWorkspace/repayment", value: repayment),
            PlanPatchOp(op: "add", path: "/financeWorkspace/repayment/debtFreeGoal", value: .string(goal)),
        ]
        return PlanPatchGroup(id: "2026-11-16-debt-free-goal", summary: "Debt-free goal", ops: ops)
    }

    @Test("the group adds the goal and changes nothing else")
    func groupAddsTheGoal() throws {
        let phone = plan(repayment: inputs())
        let out = PlanPatchEngine.apply(groups: [try goalGroup(testing: phone)], to: phone, today: "2026-11-16")
        #expect(out.decided == [AppliedPatch(id: "2026-11-16-debt-free-goal", result: .applied, date: "2026-11-16")])
        var expected = phone.financeWorkspace?.repayment
        expected?.debtFreeGoal = "2032-10"
        #expect(out.plan.financeWorkspace?.repayment == expected)
    }

    @Test("the group is skipped when the owner already set a goal on the phone")
    func groupSkippedWhenAGoalExists() throws {
        let seeded = plan(repayment: inputs())
        let edited = plan(repayment: inputs(goal: "2031-06"))
        let out = PlanPatchEngine.apply(groups: [try goalGroup(testing: seeded)], to: edited, today: "2026-11-16")
        #expect(out.decided.map(\.result) == [.skipped])
        #expect(out.plan.financeWorkspace?.repayment.debtFreeGoal == "2031-06", "the owner's goal is never overwritten")
    }

    @Test("the group is skipped when the principal changed on the phone")
    func groupSkippedWhenThePrincipalChanged() throws {
        let seeded = plan(repayment: inputs())
        var changed = inputs()
        changed.principal = 1_100
        let out = PlanPatchEngine.apply(groups: [try goalGroup(testing: seeded)], to: plan(repayment: changed), today: "2026-11-16")
        #expect(out.decided.map(\.result) == [.skipped])
        #expect(out.plan.financeWorkspace?.repayment.debtFreeGoal == nil)
    }
}
