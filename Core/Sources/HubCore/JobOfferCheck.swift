import Foundation

/// An offer being weighed: what it would mean in hand and what leaving for it would cost. The tax is
/// TaxEngine's, on the salary alone under India's new regime, so it says nothing about any other income.
public struct JobOfferCheck: Equatable, Sendable {
    /// The offer's fixed pay a year, any employer PF and NPS inside it included.
    public var fixedAnnual: Double?
    /// Employer PF plus NPS inside the fixed pay: not paid as salary, and assumed within the tax-free limits.
    public var employerRetirementAnnual: Double
    /// Cut from the salary; the new regime gives no deduction for it.
    public var employeePFAnnual: Double
    public var joiningBonus: Double
    public var workMode: JobWorkMode
    public var lastWorkingDay: String?

    public init(fixedAnnual: Double? = nil, employerRetirementAnnual: Double = 0, employeePFAnnual: Double = 0,
                joiningBonus: Double = 0, workMode: JobWorkMode = .remote, lastWorkingDay: String? = nil) {
        self.fixedAnnual = fixedAnnual; self.employerRetirementAnnual = employerRetirementAnnual
        self.employeePFAnnual = employeePFAnnual; self.joiningBonus = joiningBonus
        self.workMode = workMode; self.lastWorkingDay = lastWorkingDay
    }

    /// Without `rules` the table of `today`'s tax year is used; a year with none leaves every tax figure
    /// unknown and names the year in `missingRulesYear`.
    public func estimate(current: JobCurrentPackage?, profile: JobSearchProfile, rules: TaxRules? = nil,
                         today: String = HealthEngine.dateString(Date())) -> JobOfferEstimate {
        var result = JobOfferEstimate()
        let year = TaxPage.taxYear(containing: today)
        let table = rules ?? year.flatMap(TaxRules.published)
        if table == nil { result.missingRulesYear = year }
        let others = [employerRetirementAnnual, employeePFAnnual, joiningBonus]
        if let rules = table, let fixed = fixedAnnual, fixed.isFinite, fixed >= 0,
           others.allSatisfy({ $0.isFinite && $0 >= 0 }), employerRetirementAnnual <= fixed {
            let salary = fixed - employerRetirementAnnual
            func taxable(_ gross: Double) -> Double { max(gross - rules.standardDeduction, 0) }
            func tax(_ gross: Double) -> Double { TaxEngine.taxOnSalaryAlone(taxable(gross), rules: rules) }
            result.taxableSalary = taxable(salary + joiningBonus)
            result.incomeTax = tax(salary + joiningBonus)
            // The joining bonus comes once, so the month's figure leaves it and its tax out.
            let monthly = (salary - employeePFAnnual - tax(salary)) / 12
            if monthly >= 0 {
                result.monthlyInHand = monthly
                result.changeInHand = current?.monthlyInHand.map { monthly - $0 }
            }
            if joiningBonus > 0 { result.joiningBonusAfterTax = joiningBonus - (tax(salary + joiningBonus) - tax(salary)) }
        }
        if let day = lastWorkingDay.flatMap(HeldDay.number), let until = current?.paybackUntil.flatMap(HeldDay.number) {
            let applies = day <= until
            result.paybackApplies = applies
            result.paybackOwed = applies ? current?.paybackAmount : 0
        }
        if workMode == .office { result.extraNeededForOffice = profile.officeExtraAnnual }
        return result
    }
}

/// Rupees, unrounded; nil wherever an input it needs is not known.
public struct JobOfferEstimate: Equatable, Sendable {
    /// The year's taxable salary, the joining bonus included.
    public var taxableSalary: Double?
    /// The year's income tax on it, cess included.
    public var incomeTax: Double?
    public var monthlyInHand: Double?
    /// Against what comes in hand now.
    public var changeInHand: Double?
    public var joiningBonusAfterTax: Double?
    public var paybackApplies: Bool?
    public var paybackOwed: Double?
    public var extraNeededForOffice: Double?
    /// The tax year that has no rules, when that is why the tax figures are unknown.
    public var missingRulesYear: String?
}
