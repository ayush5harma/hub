import XCTest
@testable import HubCore

final class DecisionEngineTests: XCTestCase {
    private func inputs() -> PurchaseInputs {
        var value = PurchaseInputs()
        value.price = 1_000_000
        value.requestedLoan = 500_000
        value.annualRate = 8
        value.bankAcceptedCost = 1_000_000
        value.bankValuation = 1_000_000
        value.sanctionedLoan = 500_000
        value.stampDuty = 0; value.registrationFee = 0; value.gst = 0
        value.otherFees = 0; value.mortgageCharges = 0; value.renovationBudget = 0
        value.alreadyPaid = 0
        value.bankCash = 700_000
        value.emergencyReserve = 100_000
        value.operatingReserve = 0
        value.taxReserve = 0
        value.otherCommitted = 0
        value.closingDate = "2026-01-20"
        return value
    }

    func testOldSchemaDecodesAndWorkspaceRoundTrips() throws {
        let old = try JSONEncoder().encode(PlanData())
        let decoded = try JSONDecoder().decode(PlanData.self, from: old)
        XCTAssertNil(decoded.decisionWorkspace)
        var plan = decoded
        plan.decisionWorkspace = .empty
        plan.decisionWorkspace?.tokenOptions = [TokenOption(id: "one", title: "Option", amount: 50_000)]
        let restored = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(restored.schemaVersion, PlanData.currentSchemaVersion)
        XCTAssertEqual(restored.decisionWorkspace?.tokenOptions.first?.amount, 50_000)
        XCTAssertEqual(restored.decisionWorkspace?.protections.count, ProtectionKind.allCases.count)
    }

    func testTokenCashCumulativeCapAndProtections() throws {
        var plan = PlanData(); plan.inputs = inputs()
        plan.inputs.alreadyPaid = 25_000
        plan.inputs.isPromoterSale = true
        plan.inputs.otherCommitted = nil
        var workspace = DecisionWorkspace.empty
        workspace.tokenOptions = [TokenOption(id: "small", title: "Small", amount: 50_000, refundable: false)]
        let result = try XCTUnwrap(DecisionEngine.tokenComparison(plan: plan, workspace: workspace).first)
        XCTAssertEqual(result.currentCash, 600_000)
        XCTAssertEqual(result.cashAfterToken, 550_000)
        XCTAssertEqual(result.cumulativeAdvance, 75_000)
        XCTAssertEqual(result.advanceCap, 100_000)
        XCTAssertEqual(result.capExcess, 0)
        XCTAssertEqual(result.unconfirmedProtections.count, 8)
        XCTAssertTrue(result.warnings.contains { $0.contains("nonrefundable") })
        XCTAssertTrue(result.warnings.contains { $0.contains("provisional") })
        plan.inputs.isPromoterSale = nil
        let unknown = try XCTUnwrap(DecisionEngine.tokenComparison(plan: plan, workspace: workspace).first)
        XCTAssertNil(unknown.advanceCap)
        XCTAssertNil(unknown.capExcess)
    }

    func testAvailableFundingIsIncrementalAndDated() throws {
        var value = inputs()
        value.confirmedAdditionalCash = 90_000
        value.confirmedNetRedemptions = 70_000
        let rows = [
            ScenarioFunding(id: "cash", title: "Net cash", amount: 30_000, availability: .available,
                            availableOn: "2026-01-05", status: .documentVerified),
            ScenarioFunding(id: "salary", title: "Salary", amount: 40_000, availability: .available,
                            availableOn: "2026-01-15"),
            ScenarioFunding(id: "fd", title: "Conditional deposit", amount: 50_000, availability: .conditional),
            ScenarioFunding(id: "gross", title: "Gross holding", amount: 60_000, availability: .marketValue),
            ScenarioFunding(id: "reno", title: "Renovation release", amount: 80_000, availability: .available,
                            availableOn: "2026-01-05", purchaseUsable: false),
            ScenarioFunding(id: "unknown", title: "Undated", amount: 20_000, availability: .available)
        ]
        let result = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "case", title: "Case",
            asOf: "2026-01-10", inputs: value, funding: rows))
        XCTAssertEqual(result.availableFunding, 30_000)
        XCTAssertEqual(result.conditionalFunding, 50_000)
        XCTAssertEqual(result.marketValueFunding, 60_000)
        XCTAssertEqual(result.excludedFunding, 140_000)
        XCTAssertEqual(result.spendableCash, 630_000)
        XCTAssertEqual(result.fundingGap, 0)
        XCTAssertTrue(result.warnings.contains { $0.contains("replaced") })
        XCTAssertTrue(result.warnings.contains { $0.contains("restricted") })
    }

    func testLowValuationAndUnknownCostsPreventFullyFunded() throws {
        var value = inputs()
        value.price = 1_340_000
        value.requestedLoan = 1_005_000
        value.bankAcceptedCost = 1_340_000
        value.bankValuation = 1_340_000
        value.sanctionedLoan = 1_005_000
        let full = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "full", title: "Full",
            asOf: "2026-01-10", inputs: value))
        XCTAssertEqual(full.purchase.purchaseLoan, 1_005_000)
        value.bankValuation = 1_200_000
        value.stampDuty = nil
        let low = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "low", title: "Low",
            asOf: "2026-01-10", inputs: value))
        XCTAssertEqual(low.purchase.purchaseLoan, 900_000)
        XCTAssertFalse(low.fullyFunded)
        XCTAssertTrue(low.purchase.missingInputs.contains("stampDuty"))
    }

    func testUnknownCommitmentsKeepAuthoritativeGapUnknownButShowProvisionalAndAffordability() throws {
        var value = inputs()
        value.bankCash = 400_000
        value.otherCommitted = nil
        value.monthlyNetIncome = 200_000
        value.monthlySpending = 50_000
        value.otherMonthlyEMIs = 10_000
        value.monthlySIPs = 20_000
        let rows = [
            ScenarioFunding(id: "ready", title: "Ready", amount: 50_000, availability: .available,
                            availableOn: "2026-01-05", status: .documentVerified),
            ScenarioFunding(id: "holding", title: "Holding", amount: 100_000, availability: .marketValue)
        ]
        let result = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "case", title: "Case",
            asOf: "2026-01-10", inputs: value, funding: rows))
        XCTAssertNil(result.fundingGap)
        XCTAssertEqual(result.provisionalFundingGap, 150_000)
        XCTAssertEqual(result.indicativeGapAfterMarketSales, 50_000)
        XCTAssertEqual(result.monthlySurplus ?? 0, 120_000 - result.purchase.emi, accuracy: 0.01)
        XCTAssertEqual(result.stressMonthlySurplus ?? 0, 120_000 - result.purchase.stressEMI, accuracy: 0.01)
        XCTAssertTrue(result.warnings.contains { $0.contains("excludes unknown other committed") })
        value.monthlySIPs = nil
        let incomplete = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "other", title: "Other",
            asOf: "2026-01-10", inputs: value, funding: rows))
        XCTAssertNil(incomplete.monthlySurplus)
    }

    func testMonthlySurplusRequiresRenovationBorrowingToBeResolved() throws {
        var value = inputs()
        value.monthlyNetIncome = 200_000
        value.monthlySpending = 50_000
        value.otherMonthlyEMIs = 10_000
        value.monthlySIPs = 20_000
        value.renovationBudget = nil
        value.renovationLoan = nil
        let unknown = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "unknown", title: "Unknown",
            asOf: "2026-01-10", inputs: value))
        XCTAssertNil(unknown.monthlySurplus)
        XCTAssertNil(unknown.stressMonthlySurplus)
        value.renovationLoan = 0
        let noLoan = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "no-loan", title: "No loan",
            asOf: "2026-01-10", inputs: value))
        XCTAssertNotNil(noLoan.monthlySurplus)
        value.renovationLoan = nil
        value.renovationBudget = 0
        let noBudget = try DecisionEngine.evaluate(scenario: PurchaseScenario(id: "no-budget", title: "No budget",
            asOf: "2026-01-10", inputs: value))
        XCTAssertNotNil(noBudget.monthlySurplus)
    }

    func testBankUnknownFeesAndRateRemainUnknown() throws {
        var plan = PlanData(); plan.inputs = inputs()
        plan.banks = [BankOffer(id: "a", name: "Bank A", product: "Loan", status: .reported),
                      BankOffer(id: "b", name: "Bank B", product: "Offset", rate: 8, offsetRate: 8.2)]
        let terms = BankDecisionTerms(id: "b-terms", bankID: "b", processingFee: 1_000,
            offsetAvailable: true, expectedAverageOffset: 100_000, quoteStatus: .reported,
            conditions: "Subject to review")
        let result = try DecisionEngine.compareBanks(plan: plan, workspace: DecisionWorkspace(bankTerms: [terms]))
        XCTAssertNil(result[0].emi)
        XCTAssertNil(result[0].upfrontFees)
        XCTAssertEqual(result[0].reportedStatus, .reported)
        XCTAssertNotNil(result[1].offsetEMI)
        XCTAssertNil(result[1].upfrontFees)
        XCTAssertNil(result[1].offsetAnnualNetBenefit)
        XCTAssertEqual(result[1].conditions, "Subject to review")
    }

    func testMeetingSummaryKeepsTokenAndFundingCaveats() throws {
        var plan = PlanData(); plan.inputs = inputs()
        plan.inputs.isPromoterSale = true
        plan.inputs.alreadyPaid = 50_000
        plan.banks = [BankOffer(id: "bank", name: "Bank", product: "Loan", status: .reported)]
        var scenarioInputs = inputs()
        scenarioInputs.stampDuty = nil
        plan.decisionWorkspace = DecisionWorkspace(
            tokenOptions: [TokenOption(id: "token", title: "Requested", amount: 100_000,
                                       refundable: false, refundTerms: "No refund", status: .reported)],
            protections: DecisionWorkspace.empty.protections,
            scenarios: [PurchaseScenario(id: "scenario", title: "Case", asOf: "2026-01-10",
                                         inputs: scenarioInputs)])
        let summary = try DecisionEngine.meetingSummary(plan: plan)
        XCTAssertTrue(summary.contains("₹"))
        XCTAssertTrue(summary.contains("nonrefundable"))
        XCTAssertTrue(summary.contains("No refund"))
        XCTAssertTrue(summary.contains("exceeds the applicable pre-agreement cap"))
        XCTAssertTrue(summary.contains("Unconfirmed protections"))
        XCTAssertTrue(summary.contains("stampDuty"))
        XCTAssertTrue(summary.contains("known-minimum provisional gap"))
        XCTAssertTrue(summary.contains("Upfront fees are incomplete"))
    }

    func testValidationRejectsBadValuesDatesDuplicatesAndReferences() throws {
        let bank = BankOffer(id: "bank", name: "Bank", product: "Loan")
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(tokenOptions: [
            TokenOption(id: "t", title: "T", amount: -1)]), banks: []))
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(tokenOptions: [
            TokenOption(id: "t", title: "T", amount: .infinity)]), banks: []))
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(tokenOptions: [
            TokenOption(id: "t", title: "T"), TokenOption(id: "t", title: "T2")]), banks: []))
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(scenarios: [
            PurchaseScenario(id: "s", title: "Bad", asOf: "2026-02-30")]), banks: []))
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(bankTerms: [
            BankDecisionTerms(id: "terms", bankID: "missing")]), banks: [bank]))
        XCTAssertThrowsError(try DecisionEngine.validate(DecisionWorkspace(protections: [
            DecisionProtection(id: "p", kind: .writtenPrice, confirmed: true)]), banks: []))
    }
}
