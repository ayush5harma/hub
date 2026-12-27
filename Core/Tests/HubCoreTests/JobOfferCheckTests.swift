import Foundation
import Testing
@testable import HubCore

// An offer worked by hand against TaxEngine's 2026-27 table: nil to 4 L, 5% to 8 L, 10% to 12 L, 15% to 16 L,
// 20% to 20 L, 25% to 24 L, 30% above; no tax up to 12 L; surcharge 10% above 50 L with marginal relief;
// cess 4%; standard deduction 75,000. Every figure here is invented.

private let current = JobCurrentPackage(fixedAnnual: 2_400_000, monthlyInHand: 150_000,
                                        paybackAmount: 200_000, paybackUntil: "2027-03-31")
private let profile = JobSearchProfile(officeExtraAnnual: 300_000)

private func estimate(_ offer: JobOfferCheck, current now: JobCurrentPackage? = current,
                      profile wanted: JobSearchProfile = profile) -> JobOfferEstimate {
    offer.estimate(current: now, profile: wanted, today: "2026-12-27")
}

private func near(_ value: Double?, _ expected: Double) -> Bool {
    value.map { abs($0 - expected) < 0.5 } ?? false
}

@Suite("Job switch: checking an offer")
struct JobOfferCheckTests {
    /// Fixed 30,00,000 with 2,16,000 of employer PF and NPS inside it, so 27,84,000 is paid as salary.
    /// Taxable: 27,84,000 - 75,000 = 27,09,000. Slabs: 20,000 + 40,000 + 60,000 + 80,000 + 1,00,000 = 3,00,000
    /// up to 24 L, then 30% of 3,09,000 = 92,700; 3,92,700, with 4% cess 4,08,408.
    /// In hand: (27,84,000 - 2,16,000 employee PF - 4,08,408) / 12 = 1,79,966.
    /// With a joining bonus of 2,00,000: taxable 29,09,000, tax (3,00,000 + 1,52,700) x 1.04 = 4,70,808, so the
    /// bonus costs 62,400 of tax and leaves 1,37,600.
    @Test("A worked offer: taxable salary, the year's tax, pay in hand and the change from now")
    func worked() {
        let result = estimate(JobOfferCheck(fixedAnnual: 3_000_000, employerRetirementAnnual: 216_000,
                                            employeePFAnnual: 216_000, joiningBonus: 200_000, workMode: .remote,
                                            lastWorkingDay: "2027-03-31"))
        #expect(result.taxableSalary == 2_909_000)
        #expect(near(result.incomeTax, 470_808))
        #expect(near(result.monthlyInHand, 179_966))
        #expect(near(result.changeInHand, 29_966))
        #expect(near(result.joiningBonusAfterTax, 137_600))
        #expect(result.paybackApplies == true && result.paybackOwed == 200_000)
        #expect(result.extraNeededForOffice == nil, "Only an office role needs the extra")
    }

    @Test("Without a joining bonus the year's tax is the tax on the salary")
    func noBonus() {
        let result = estimate(JobOfferCheck(fixedAnnual: 3_000_000, employerRetirementAnnual: 216_000, employeePFAnnual: 216_000))
        #expect(result.taxableSalary == 2_709_000)
        #expect(near(result.incomeTax, 408_408))
        #expect(result.joiningBonusAfterTax == nil)
    }

    /// Taxable 12,00,000 is within the rebate, so no tax. Taxable 51,00,000: 3,00,000 + 30% of 27,00,000 =
    /// 11,10,000, surcharge 1,11,000; at 50 L the tax is 10,80,000, so it is held to 10,80,000 + 1,00,000 =
    /// 11,80,000, and with cess 12,27,200. Both are TaxEngine.taxOnSalaryAlone's own answers.
    @Test("The rebate and the surcharge's marginal relief come from the tax engine")
    func engine() {
        let small = estimate(JobOfferCheck(fixedAnnual: 1_275_000))
        #expect(small.taxableSalary == 1_200_000 && small.incomeTax == 0)
        #expect(near(small.monthlyInHand, 106_250))
        let large = estimate(JobOfferCheck(fixedAnnual: 5_175_000))
        #expect(large.taxableSalary == 5_100_000 && near(large.incomeTax, 1_227_200))
        #expect(near(large.incomeTax, TaxEngine.taxOnSalaryAlone(5_100_000, rules: .year("2026-27"))))
        #expect(estimate(JobOfferCheck(fixedAnnual: 50_000)).taxableSalary == 0)
    }

    @Test("Every output that depends on a missing input is nil")
    func missing() {
        let none = estimate(JobOfferCheck(fixedAnnual: nil), current: nil, profile: JobSearchProfile())
        #expect(none.taxableSalary == nil && none.incomeTax == nil && none.monthlyInHand == nil)
        #expect(none.changeInHand == nil && none.joiningBonusAfterTax == nil)
        #expect(none.paybackApplies == nil && none.paybackOwed == nil && none.extraNeededForOffice == nil)

        let offer = JobOfferCheck(fixedAnnual: 3_000_000, workMode: .office)
        #expect(estimate(offer, current: nil).monthlyInHand != nil)
        #expect(estimate(offer, current: nil).changeInHand == nil)
        #expect(estimate(offer, current: JobCurrentPackage(fixedAnnual: 2_400_000)).changeInHand == nil)
        #expect(estimate(offer).paybackApplies == nil, "No last working day yet")
        #expect(estimate(offer).extraNeededForOffice == 300_000)
        #expect(estimate(offer, profile: JobSearchProfile()).extraNeededForOffice == nil)
    }

    @Test("Figures that cannot be true give no estimate rather than a wrong one")
    func impossible() {
        for offer in [JobOfferCheck(fixedAnnual: -1), JobOfferCheck(fixedAnnual: 100, employerRetirementAnnual: 200),
                      JobOfferCheck(fixedAnnual: 100, employeePFAnnual: -1), JobOfferCheck(fixedAnnual: 100, joiningBonus: -1),
                      JobOfferCheck(fixedAnnual: .infinity)] {
            let result = estimate(offer)
            #expect(result.taxableSalary == nil && result.incomeTax == nil && result.monthlyInHand == nil)
        }
        // Employee PF above what is left after tax would put the pay in hand below zero.
        #expect(estimate(JobOfferCheck(fixedAnnual: 1_000_000, employeePFAnnual: 2_000_000)).monthlyInHand == nil)
    }

    @Test("The payback is owed on the date itself and not the day after")
    func payback() {
        func result(_ day: String, _ package: JobCurrentPackage) -> JobOfferEstimate {
            estimate(JobOfferCheck(fixedAnnual: nil, lastWorkingDay: day), current: package)
        }
        #expect(result("2027-03-30", current).paybackOwed == 200_000)
        #expect(result("2027-03-31", current).paybackApplies == true)
        #expect(result("2027-04-01", current).paybackApplies == false)
        #expect(result("2027-04-01", current).paybackOwed == 0)
        var unknownAmount = current
        unknownAmount.paybackAmount = nil
        #expect(result("2027-03-01", unknownAmount).paybackApplies == true)
        #expect(result("2027-03-01", unknownAmount).paybackOwed == nil)
        var unknownDate = current
        unknownDate.paybackUntil = nil
        #expect(result("2027-03-01", unknownDate).paybackApplies == nil)
        #expect(result("2027-02-30", current).paybackApplies == nil, "Not a real day")
    }

    @Test("Amounts read as whole rupees, as held money does")
    func words() {
        #expect(JobSwitchText.rupees(179_966.2) == HeldMoneyText.rupees(179_966.2))
        #expect(JobSwitchText.rupees(179_966.2) == "₹1,79,966")
        #expect(JobSwitchText.lakh(3_250_000) == "₹32.5 lakh")
        #expect(JobSwitchText.payback(current) == "A last working day on or before 31 Mar 2027 means ₹2,00,000 is owed.")
        #expect(JobSwitchText.payback(JobCurrentPackage(paybackUntil: "2027-03-31"))
                == "A last working day on or before 31 Mar 2027 means a payback is owed. Its amount is not set.")
        #expect(JobSwitchText.payback(JobCurrentPackage(paybackAmount: 1)) == nil)
        #expect(JobLeadStatus.allCases.map(JobSwitchText.status) == ["New", "Shortlisted", "Applied", "Interviewing", "Offer", "Rejected", "Skipped"])
        #expect(JobWorkMode.allCases.map(JobSwitchText.mode) == ["Remote", "Hybrid", "Office", "Work mode not stated"])
    }
}
