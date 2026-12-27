import XCTest
@testable import HubCore

final class FinanceEngineTests: XCTestCase {
    func testZeroRateEMIAndInvalidPrincipal() throws {
        XCTAssertEqual(try FinanceEngine.emi(principal: 120_000, annualRate: 0, years: 1), 10_000)
        XCTAssertThrowsError(try FinanceEngine.emi(principal: -.infinity, annualRate: 0, years: 1))
    }

    func testPurchaseLedgerTDSAndTokenAreNotExtraCosts() throws {
        var input = PurchaseInputs()
        input.price = 10_000_000
        input.requestedLoan = 8_000_000
        input.bankAcceptedCost = 9_000_000
        input.bankValuation = 8_000_000
        input.sanctionedLoan = 7_000_000
        input.stampValue = 11_000_000
        input.stampDuty = 500_000
        input.registrationFee = 100_000
        input.gst = 0
        input.otherFees = 0
        input.mortgageCharges = 0
        input.renovationBudget = 200_000
        input.renovationLoan = 300_000
        input.renovationRate = 8
        input.renovationYears = 5
        input.alreadyPaid = 900_000
        input.tokenRequested = 200_000
        input.isPromoterSale = true
        input.sellerResident = true
        input.bankCash = 2_000_000
        input.emergencyReserve = 100_000
        input.operatingReserve = 100_000
        input.taxReserve = 100_000
        input.otherCommitted = 100_000
        input.cardDues = 0
        let result = try FinanceEngine.purchase(input)
        XCTAssertEqual(result.ltvLimit, 6_000_000)
        XCTAssertEqual(result.purchaseLoan, 6_000_000)
        XCTAssertEqual(result.knownAcquisitionCost, 10_800_000)
        XCTAssertEqual(result.remainingCashRequired, 3_900_000)
        XCTAssertEqual(result.spendableCash, 1_600_000)
        XCTAssertEqual(result.fundingGap, 2_300_000)
        XCTAssertEqual(result.maximumPreAgreementAdvance, 1_000_000)
        XCTAssertEqual(result.tokenExcess, 100_000)
        XCTAssertEqual(result.tdsEstimate, 110_000)
        XCTAssertNotNil(result.renovationEMI)
        XCTAssertTrue(result.warnings.contains { $0.contains("does not reduce required cash") })
    }

    func testUnknownCostsAndReservesRemainUnknown() throws {
        var input = PurchaseInputs()
        input.price = 10_000_000
        input.requestedLoan = 7_500_000
        input.annualRate = 8
        input.offsetRate = 8
        let result = try FinanceEngine.purchase(input)
        XCTAssertTrue(result.missingInputs.contains("stampDuty"))
        XCTAssertTrue(result.missingInputs.contains("bankValuation"))
        XCTAssertNil(result.spendableCash)
        XCTAssertNil(result.fundingGap)
        XCTAssertNil(result.tdsEstimate)
        XCTAssertTrue(result.warnings.contains { $0.contains("known minimums") })
    }

    func testNegotiatedPriceReducesLTVEvenWithHigherBankValues() throws {
        var input = PurchaseInputs()
        input.price = 6_000_000
        input.requestedLoan = 7_500_000
        input.annualRate = 8
        input.bankAcceptedCost = 10_000_000
        input.bankValuation = 10_000_000
        input.sanctionedLoan = 10_000_000
        let result = try FinanceEngine.purchase(input)
        XCTAssertEqual(result.ltvLimit, 4_500_000)
        XCTAssertEqual(result.purchaseLoan, 4_500_000)
    }

    func testRegulatoryPriceCeilingAppliesWhileBankValuationIsUnknown() throws {
        var input = PurchaseInputs()
        input.price = 10_000_000
        input.requestedLoan = 9_000_000
        input.bankAcceptedCost = 8_000_000
        input.sanctionedLoan = 9_000_000
        let result = try FinanceEngine.purchase(input)
        XCTAssertNil(result.ltvLimit)
        XCTAssertEqual(result.purchaseLoan, 6_000_000) // Known bank cost is the lower base.
        XCTAssertTrue(result.missingInputs.contains("bankValuation"))
        input.bankAcceptedCost = nil
        XCTAssertEqual(try FinanceEngine.purchase(input).purchaseLoan, 7_500_000)
    }

    func testReserveDeficitIsIncludedInFundingGap() throws {
        var input = PurchaseInputs()
        input.price = 1_000_000
        input.requestedLoan = 0
        input.bankCash = 100_000
        input.cardDues = 50_000
        input.emergencyReserve = 100_000
        input.operatingReserve = 100_000
        input.taxReserve = 0
        input.otherCommitted = 0
        input.alreadyPaid = 0
        let result = try FinanceEngine.purchase(input)
        XCTAssertEqual(result.spendableCash, 0)
        XCTAssertEqual(result.remainingCashRequired, 1_000_000)
        XCTAssertEqual(result.fundingGap, 1_150_000)
        XCTAssertTrue(result.warnings.contains { $0.contains("deficit") })
    }

    func testPriorPaymentsCannotExceedCompleteAcquisitionCost() throws {
        var input = PurchaseInputs()
        input.price = 1_000_000
        input.stampDuty = 0
        input.registrationFee = 0
        input.gst = 0
        input.otherFees = 0
        input.mortgageCharges = 0
        input.renovationBudget = 0
        input.alreadyPaid = 1_000_001
        XCTAssertThrowsError(try FinanceEngine.purchase(input))
        input.stampDuty = nil
        let partial = try FinanceEngine.purchase(input)
        XCTAssertTrue(partial.warnings.contains { $0.contains("payment allocation") })
    }

    func testOffsetPremiumOpportunityYieldAndPrincipalCap() throws {
        let result = try FinanceEngine.offset(principal: 1_000_000, standardRate: 7,
            offsetRate: 8, parkedBalance: 500_000, alternativeAfterTaxYield: 4, annualFees: 1_000)
        XCTAssertEqual(result.annualInterestSaving, 30_000)
        XCTAssertEqual(result.annualNetBenefit, 9_000)
        XCTAssertEqual(result.breakEvenBalance, 275_000)
        let capped = try FinanceEngine.offset(principal: 1_000_000, standardRate: 7,
            offsetRate: 8, parkedBalance: 1_200_000, alternativeAfterTaxYield: 4, annualFees: 0)
        XCTAssertEqual(capped.effectiveParkedBalance, 1_000_000)
        XCTAssertEqual(capped.annualNetBenefit, 22_000)
        XCTAssertFalse(capped.warnings.isEmpty)
        let impossible = try FinanceEngine.offset(principal: 1_000_000, standardRate: 7,
            offsetRate: 8, parkedBalance: 0, alternativeAfterTaxYield: 9, annualFees: 0)
        XCTAssertNil(impossible.breakEvenBalance)
        let beneficialAtZero = try FinanceEngine.offset(principal: 1_000_000, standardRate: 8,
            offsetRate: 7, parkedBalance: 0, alternativeAfterTaxYield: 9, annualFees: 0)
        XCTAssertEqual(beneficialAtZero.breakEvenBalance, 0)
    }

    func testPartialFIFOAnniversaryExitLoadAndTax() throws {
        let first = TaxLot(id: "first", instrument: "Equity", folio: "A", acquiredOn: "2025-01-01",
            units: 10, unitCost: 50, exitLoadPercent: 1, exitLoadDays: 364, sttPercent: 0.001)
        let second = TaxLot(id: "second", instrument: "Equity", folio: "A", acquiredOn: "2025-06-01",
            units: 10, unitCost: 80, exitLoadPercent: 0, exitLoadDays: 365, sttPercent: 0.001)
        let ignored = TaxLot(id: "other", instrument: "Equity", folio: "B", acquiredOn: "2020-01-01",
            units: 100, unitCost: 1)
        let result = try FinanceEngine.fifo(lots: [second, ignored, first], instrument: "Equity", folio: "A",
            unitsToSell: 15, saleNAV: 100, saleDate: "2026-01-01", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(result.consumedLots, ["first", "second"])
        XCTAssertEqual(result.grossProceeds, 1_500)
        XCTAssertEqual(result.costBasis, 900)
        XCTAssertEqual(result.exitLoad, 0) // 365 elapsed days exceed the entered 364-day window.
        XCTAssertEqual(result.shortTermGain, 600) // Anniversary day is still short term.
        XCTAssertEqual(result.longTermGain, 0)
        XCTAssertEqual(result.stt, 0.015, accuracy: 0.000001)
        XCTAssertEqual(result.taxBeforeCess, 120)
        XCTAssertEqual(result.cess, 4.8)
        XCTAssertEqual(result.netProceeds, 1_375.185, accuracy: 0.000001)
    }

    func testExitLoadAndDayAfterAnniversaryIsLongTerm() throws {
        let old = TaxLot(id: "old", instrument: "E", acquiredOn: "2025-01-01", units: 1, unitCost: 50,
                         sttPercent: 0.001)
        let recent = TaxLot(id: "recent", instrument: "E", acquiredOn: "2026-01-01", units: 1,
            unitCost: 50, exitLoadPercent: 1, exitLoadDays: 30, sttPercent: 0.001)
        let result = try FinanceEngine.fifo(lots: [recent, old], instrument: "E", folio: "",
            unitsToSell: 2, saleNAV: 100, saleDate: "2026-01-02", remainingLTCGAllowance: 20,
            surchargePercent: 20, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(result.exitLoad, 1)
        XCTAssertEqual(result.longTermGain, 50)
        XCTAssertEqual(result.shortTermGain, 49)
        XCTAssertEqual(result.taxBeforeCess, (30 * 0.125 + 49 * 0.2) * 1.15, accuracy: 0.000001)
    }

    func testExitLoadInclusiveDayAndLeapYearAnniversary() throws {
        let lot = TaxLot(id: "leap", instrument: "E", acquiredOn: "2024-02-29", units: 2,
            unitCost: 50, exitLoadPercent: 1, exitLoadDays: 365, sttPercent: 0.001)
        let onAnniversary = try FinanceEngine.fifo(lots: [lot], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2025-02-28", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(onAnniversary.exitLoad, 1)
        XCTAssertEqual(onAnniversary.shortTermGain, 49) // Exit load reduces the gain and tax base.
        XCTAssertEqual(onAnniversary.taxBeforeCess, 9.8)
        let after = try FinanceEngine.fifo(lots: [lot], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2025-03-01", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(after.exitLoad, 0)
        XCTAssertEqual(after.longTermGain, 50)
    }

    func testExitLoadAppliesOnElapsedDayFifteenButNotSixteen() throws {
        let lot = TaxLot(id: "window", instrument: "E", acquiredOn: "2025-10-05", units: 1,
                         unitCost: 50, exitLoadPercent: 1, exitLoadDays: 15, sttPercent: 0.001)
        let atFifteen = try FinanceEngine.fifo(lots: [lot], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2025-10-20", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(atFifteen.exitLoad, 1)
        XCTAssertEqual(atFifteen.shortTermGain, 49)
        XCTAssertTrue(atFifteen.warnings.contains { $0.contains("AMC calendar-month window") })
        let atSixteen = try FinanceEngine.fifo(lots: [lot], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2025-10-21", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(atSixteen.exitLoad, 0)
        XCTAssertEqual(atSixteen.shortTermGain, 50)
    }

    func testFIFORejectsUnverifiedAndMalformedLots() throws {
        let pending = TaxLot(instrument: "E", acquiredOn: "2025-01-01", units: 1, unitCost: 50,
                             taxClass: .unverified)
        XCTAssertThrowsError(try FinanceEngine.fifo(lots: [pending], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2026-01-01", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27")))
        let valid = TaxLot(instrument: "E", acquiredOn: "2025-01-01", units: 1,
                           unitCost: 50, sttPercent: 0.001)
        XCTAssertThrowsError(try FinanceEngine.fifo(lots: [valid], instrument: "E", folio: "",
            unitsToSell: 2, saleNAV: 100, saleDate: "2026-01-01", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27")))
        XCTAssertThrowsError(try FinanceEngine.fifo(lots: [valid], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2026-02-30", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27")))
    }

    func testLotSpecificSTTAndMissingRateRejection() throws {
        let fund = TaxLot(id: "fund", instrument: "E", acquiredOn: "2025-01-01", units: 1,
                          unitCost: 50, sttPercent: 0.001)
        let stock = TaxLot(id: "stock", instrument: "E", acquiredOn: "2025-02-01", units: 1,
                           unitCost: 50, sttPercent: 0.1)
        let result = try FinanceEngine.fifo(lots: [stock, fund], instrument: "E", folio: "",
            unitsToSell: 2, saleNAV: 100, saleDate: "2026-02-02", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(result.stt, 0.101, accuracy: 0.000001)
        XCTAssertTrue(result.warnings.contains { $0.contains("eligible transaction") })
        XCTAssertTrue(result.warnings.contains { $0.contains("before exit load") })
        let missing = TaxLot(instrument: "E", acquiredOn: "2025-01-01", units: 1, unitCost: 50)
        XCTAssertThrowsError(try FinanceEngine.fifo(lots: [missing], instrument: "E", folio: "",
            unitsToSell: 1, saleNAV: 100, saleDate: "2026-01-01", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27")))
    }

    func testPerLotLossWarnsEvenWhenAggregateGainIsZero() throws {
        let loss = TaxLot(id: "loss", instrument: "E", acquiredOn: "2025-01-01", units: 1,
                          unitCost: 150, sttPercent: 0.001)
        let gain = TaxLot(id: "gain", instrument: "E", acquiredOn: "2025-02-01", units: 1,
                          unitCost: 50, sttPercent: 0.001)
        let result = try FinanceEngine.fifo(lots: [gain, loss], instrument: "E", folio: "",
            unitsToSell: 2, saleNAV: 100, saleDate: "2026-02-02", remainingLTCGAllowance: 0,
            surchargePercent: 0, slabRatePercent: 30, rules: TaxRules.year("2026-27"))
        XCTAssertEqual(result.longTermGain, 0)
        XCTAssertEqual(result.taxBeforeCess, 6.25)
        XCTAssertTrue(result.warnings.contains { $0.contains("same tax class") })
    }

    func testImportValidationRejectsSchemaDateAmountURLAndDuplicateIDs() throws {
        var plan = PlanData()
        try PlanValidation.validate(plan)
        plan.schemaVersion = 99
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.schemaVersion = PlanData.currentSchemaVersion
        plan.asOf = "2026-02-30"
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.asOf = "2026-10-16"
        plan.inputs.stampDuty = -1
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.inputs.stampDuty = nil
        plan.mapURL = "http://example.com"
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.mapURL = "https://example.com"
        plan.banks = [BankOffer(id: "same", name: "A", product: "Loan"),
                      BankOffer(id: "same", name: "B", product: "Loan")]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.banks = [BankOffer(id: "rate", name: "A", product: "Loan", rate: 101)]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.banks = [BankOffer(id: "offset", name: "A", product: "Loan", offsetRate: 101)]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.banks = []
        plan.lots = [TaxLot(instrument: "E", acquiredOn: "2025-01-01", units: 1,
                            unitCost: 50, sttPercent: 101)]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
        plan.lots = [TaxLot(instrument: "E", acquiredOn: "2025-01-01", units: 1, unitCost: 50)]
        XCTAssertThrowsError(try PlanValidation.validate(plan))
    }
}
