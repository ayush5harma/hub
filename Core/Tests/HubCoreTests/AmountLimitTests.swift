import Foundation
import Testing
@testable import HubCore

/// Amounts come from files, backups, the hub and typed fields. They are bounded where they come in,
/// and no conversion to a whole number traps on one that slipped through (2026-12-27). All invented.
@Suite("Amount limits")
struct AmountLimitTests {
    static let absurd: [Double] = [1e13, 1e300, .infinity, .nan]

    @Test func anyDoubleBecomesAWholeNumber() {
        #expect(Int(saturating: .nan) == 0)
        #expect(Int(saturating: .infinity) == 9_007_199_254_740_992)
        #expect(Int(saturating: -1e300) == -9_007_199_254_740_992)
        #expect(Int(saturating: 12.9) == 12 && Int(saturating: -12.9) == -12)
        #expect(AmountLimit.holds(1e12) && AmountLimit.holds(-1e12) && !AmountLimit.holds(1e12 + 1) && !AmountLimit.holds(.nan))
    }

    private static func plan() -> PlanData {
        var plan = PlanData.blank(today: "2026-04-01")
        var home = HomeStatusFixtures.status()
        home.loan?.account = HomeLoanAccount(
            asOf: "2026-03-31", outstanding: 100, interest: [HomeLoanInterestEntry(id: "i1", appliedOn: "2026-01-31", amount: 10)],
            payments: [HomeLoanPayment(id: "p1", paidOn: "2026-02-02", amount: 5, charges: 1)], charges: 1)
        plan.homeStatus = home
        plan.moveIn = MoveInPlan(month: "2026-05", items: [
            MoveInItem(id: "m1", category: "Kitchen", title: "Kettle", budgetINR: 1_000,
                       options: [MoveInOption(id: "o1", name: "Sample kettle", priceINR: 900)])
        ])
        return plan
    }

    private static let places: [(String, @Sendable (inout PlanData, Double) -> Void)] = [
        ("inputs.price", { $0.inputs.price = $1 }),
        ("inputs.monthlySpending", { $0.inputs.monthlySpending = $1 }),
        ("inputs.expectedMonthlySurplus", { $0.inputs.expectedMonthlySurplus = -$1 }),
        ("loan.sanctionedAmount", { $0.homeStatus?.loan?.sanctionedAmount = $1 }),
        ("loan.emi", { $0.homeStatus?.loan?.emi = $1 }),
        ("loan.draw.amount", { $0.homeStatus?.loan?.draws[0].amount = $1 }),
        ("account.outstanding", { $0.homeStatus?.loan?.account?.outstanding = $1 }),
        ("account.interest.amount", { $0.homeStatus?.loan?.account?.interest[0].amount = $1 }),
        ("account.payments.amount", { $0.homeStatus?.loan?.account?.payments?[0].amount = $1 }),
        ("account.payments.charges", { $0.homeStatus?.loan?.account?.payments?[0].charges = $1 }),
        ("account.charges", { $0.homeStatus?.loan?.account?.charges = $1 }),
        ("construction.contractAmount", { $0.homeStatus?.construction?.contractAmount = $1 }),
        ("construction.stage.amount", { $0.homeStatus?.construction?.stages[0].amount = $1 }),
        ("moveIn.item.budgetINR", { $0.moveIn?.items[0].budgetINR = $1 }),
        ("moveIn.option.priceINR", { $0.moveIn?.items[0].options[0].priceINR = $1 }),
        ("finance.reserveFloor", { plan, value in
            var finance = FinanceWorkspace()
            finance.roadmap = FinanceRoadmap(asOf: "2026-04-01", reserveFloor: value)
            plan.financeWorkspace = finance
        }),
        ("finance.card.outstanding", { plan, value in
            var finance = FinanceWorkspace()
            finance.cards = [FinanceCard(id: "c1", name: "Sample card", outstanding: value)]
            plan.financeWorkspace = finance
        })
    ]

    @Test func thePlanUsedHereIsAcceptedAsItIs() throws {
        #expect(throws: Never.self) { try PlanValidation.validate(Self.plan()) }
    }

    @Test(arguments: Self.places.indices)
    func anAbsurdAmountIsRefused(_ index: Int) {
        let (name, put) = Self.places[index]
        for value in Self.absurd {
            var plan = Self.plan()
            put(&plan, value)
            #expect(throws: (any Error).self, "\(name) took \(value)") { try PlanValidation.validate(plan) }
        }
    }

    /// Validation stops these at the door; the arithmetic must still not trap on one.
    @Test func theSumsSurviveAnAbsurdAmount() {
        for value in Self.absurd {
            var plan = Self.plan()
            plan.homeStatus?.loan?.account?.interest[0].amount = value
            plan.homeStatus?.loan?.account?.payments?[0].amount = value
            let account = plan.homeStatus!.loan!.account!
            _ = account.unpaidInterest
            _ = HomeStatusSummary(status: plan.homeStatus!, payments: [], today: "2026-04-01")
            _ = HomeLoanPaymentAllocation(payments: account.payments ?? [], interest: account.interest)
            _ = MoveInRefresh.constraints([MoveInItem(id: "m1", category: "Kitchen", title: "Kettle", budgetINR: value)])
            _ = RewardsEngine.format(value)
        }
    }

    @Test func aPlanFileWithAnAbsurdAmountIsNotTaken() throws {
        var plan = Self.plan()
        plan.homeStatus?.loan?.account?.interest[0].amount = 1e300
        let reading = try PlanData.read(JSONEncoder().encode(plan))
        #expect(throws: (any Error).self) { try PlanValidation.validate(reading.plan) }
        // A number too large for a Double does not even decode.
        let text = String(decoding: try JSONEncoder().encode(Self.plan()), as: UTF8.self)
            .replacingOccurrences(of: "\"emi\":70000", with: "\"emi\":1e400")
        #expect(text.contains("1e400"))
        #expect(throws: (any Error).self) { try PlanData.read(Data(text.utf8)) }
    }
}
