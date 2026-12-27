import XCTest
@testable import HubCore

/// A year without a table shows no estimate, the table says what it is, and the selling estimate and the
/// offer check take their rates from that one table. Invented figures.
final class TaxRulesTests: XCTestCase {
    func testOnlyTheYearWithATableHasRules() throws {
        let rules = try XCTUnwrap(TaxRules.published("2026-27"))
        XCTAssertEqual(rules.label, "India, new regime, tax year 2026-27")
        for year in ["2025-26", "2027-28", ""] { XCTAssertNil(TaxRules.published(year), year) }
        XCTAssertEqual(TaxRules.missing("2027-28"), "No tax rules for 2027-28")
    }

    func testAYearWithoutRulesGetsNoEstimateAndNoAdvanceFigure() {
        var record = TaxYearRecord(year: "2027-28")
        record.lines = [TaxIncomeLine(id: "l", kind: .savingsInterest, label: "Interest",
                                      entries: [TaxDatedAmount(date: "2027-09-30", amount: 5_000_000)],
                                      source: TaxSource(kind: .manual, importedOn: "2027-12-01"))]
        XCTAssertNil(TaxEngine.estimate(record, today: "2027-12-01"))
        record.year = "2026-27"
        XCTAssertNotNil(TaxEngine.estimate(record, today: "2026-12-01"))
    }

    func testTheSellingEstimateTakesItsRatesFromTheTable() throws {
        var rules = try XCTUnwrap(TaxRules.published("2026-27"))
        let lot = TaxLot(id: "a", instrument: "E", folio: "", acquiredOn: "2026-05-01", units: 10, unitCost: 100,
                         taxClass: .equityOriented, sttPercent: 0)
        func shortTermTax(_ rules: TaxRules, surcharge: Double = 0) throws -> Double {
            try FinanceEngine.fifo(lots: [lot], instrument: "E", folio: "", unitsToSell: 10, saleNAV: 200,
                                   saleDate: "2026-12-01", remainingLTCGAllowance: 0, surchargePercent: surcharge,
                                   slabRatePercent: 30, rules: rules).taxEstimate
        }
        XCTAssertEqual(try shortTermTax(rules), 208, accuracy: 0.001)          // 1,000 x 20% x 1.04
        XCTAssertEqual(try shortTermTax(rules, surcharge: 25), 239.2, accuracy: 0.001)   // capped at 15%
        rules.shortTermEquityRate = 0.25
        rules.cessRate = 0
        XCTAssertEqual(try shortTermTax(rules), 250, accuracy: 0.001)
    }

    func testTheOfferCheckUsesTheCurrentTaxYearAndSaysWhenThereAreNoRules() {
        let offer = JobOfferCheck(fixedAnnual: 2_000_000, joiningBonus: 100_000, workMode: .office)
        let now = JobCurrentPackage(monthlyInHand: 90_000, paybackAmount: 50_000, paybackUntil: "2028-01-01")
        var profile = JobSearchProfile()
        profile.officeExtraAnnual = 120_000
        let known = offer.estimate(current: now, profile: profile, today: "2026-12-27")
        XCTAssertNotNil(known.incomeTax)
        XCTAssertNil(known.missingRulesYear)
        var later = offer
        later.lastWorkingDay = "2027-06-30"
        let unknown = later.estimate(current: now, profile: profile, today: "2027-04-01")
        XCTAssertEqual(unknown.missingRulesYear, "2027-28")
        XCTAssertNil(unknown.incomeTax)
        XCTAssertNil(unknown.taxableSalary)
        XCTAssertNil(unknown.monthlyInHand)
        XCTAssertNil(unknown.joiningBonusAfterTax)
        XCTAssertEqual(unknown.paybackOwed, 50_000, "what needs no tax table still shows")
        XCTAssertEqual(unknown.extraNeededForOffice, 120_000)
    }
}
