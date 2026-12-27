import Foundation

// The estimate for one tax year. Amounts are rupees, unrounded.

/// One year's rules as data, so a Budget change is a table and not code. India only, new regime only.
/// Rates are fractions.
///
/// The 2026-27 table is NOT a checked one.
/// - Verified against a paper (25 Dec 2026): the slabs with the 4% cess on them, in the plain case where no
///   rebate and no surcharge applies.
/// - Not verified against any paper: everything else. That is the rebate and its marginal relief, the
///   surcharge rates, thresholds, cap and relief, the gains rates and the exemption, how losses and the unused
///   nil band are set off, the foreign tax credit, the advance tax threshold, the instalment dates and shares,
///   and the interest on them, and the standard deduction (the tax estimate is handed a taxable salary that
///   already has it taken off; only the offer check works from a gross figure).
public struct TaxRules: Equatable, Sendable {
    public struct Slab: Equatable, Sendable {
        /// The top of the slab; nil for everything above the one before.
        public var upTo: Double?
        public var rate: Double
    }

    public struct Surcharge: Equatable, Sendable {
        /// Applies when total income is above this.
        public var above: Double
        public var rate: Double
    }

    public struct Instalment: Equatable, Sendable {
        public var month: Int
        public var day: Int
        /// The part of the year's advance tax due by then, counting the earlier instalments.
        public var cumulativeShare: Double
        /// Having paid this part by the date, no interest is charged for it (below `cumulativeShare` for the
        /// first two, which the law lets fall a little short).
        public var shareThatAvoidsInterest: Double
        public var monthsOfInterest: Int
    }

    /// The year the table was written for.
    public var year: String
    /// Taken off a salary before the slabs.
    public var standardDeduction: Double
    /// Ascending, the last open. The first, at nil rate, is the band the gains can borrow.
    public var slabs: [Slab]
    public var shortTermEquityRate: Double
    public var longTermEquityRate: Double
    public var longTermExemption: Double
    public var rebateIncomeLimit: Double
    public var rebateMaximum: Double
    /// Ascending.
    public var surcharges: [Surcharge]
    /// The most surcharge on the tax on equity gains and on dividends.
    public var gainsAndDividendSurchargeCap: Double
    public var cessRate: Double
    /// Below this much for the year, after what is cut at source, no advance tax is due.
    public var advanceTaxThreshold: Double
    /// Simple, on a missed instalment's shortfall.
    public var interestRatePerMonth: Double
    public var instalments: [Instalment]

    /// The table written for `year`, or nil: figures worked out on another year's rules are not shown.
    public static func published(_ year: String) -> TaxRules? { year == newRegime2026.year ? newRegime2026 : nil }

    /// The latest table whatever `year` says. Only for a caller that names the year of the table it wants.
    public static func year(_ year: String) -> TaxRules { newRegime2026 }

    /// What the table is, to be shown beside any figure worked out on it.
    public var label: String { "India, new regime, tax year \(year)" }

    public static func missing(_ year: String) -> String { "No tax rules for \(year)" }

    private static let newRegime2026 = TaxRules(
        year: "2026-27",
        standardDeduction: 75_000,
        slabs: [Slab(upTo: 400_000, rate: 0), Slab(upTo: 800_000, rate: 0.05), Slab(upTo: 1_200_000, rate: 0.10),
                Slab(upTo: 1_600_000, rate: 0.15), Slab(upTo: 2_000_000, rate: 0.20), Slab(upTo: 2_400_000, rate: 0.25),
                Slab(upTo: nil, rate: 0.30)],
        shortTermEquityRate: 0.20, longTermEquityRate: 0.125, longTermExemption: 125_000,
        rebateIncomeLimit: 1_200_000, rebateMaximum: 60_000,
        surcharges: [Surcharge(above: 5_000_000, rate: 0.10), Surcharge(above: 10_000_000, rate: 0.15),
                     Surcharge(above: 20_000_000, rate: 0.25)],
        gainsAndDividendSurchargeCap: 0.15, cessRate: 0.04, advanceTaxThreshold: 10_000, interestRatePerMonth: 0.01,
        instalments: [
            Instalment(month: 6, day: 15, cumulativeShare: 0.15, shareThatAvoidsInterest: 0.12, monthsOfInterest: 3),
            Instalment(month: 9, day: 15, cumulativeShare: 0.45, shareThatAvoidsInterest: 0.36, monthsOfInterest: 3),
            Instalment(month: 12, day: 15, cumulativeShare: 0.75, shareThatAvoidsInterest: 0.75, monthsOfInterest: 3),
            Instalment(month: 3, day: 15, cumulativeShare: 1, shareThatAvoidsInterest: 1, monthsOfInterest: 1),
        ])
}

public struct TaxEstimate: Equatable, Sendable {
    public let salaryIncome: Double
    /// Slab-rate lines: what has arrived, and what is still expected by March.
    public let otherToDate: Double, otherExpected: Double
    /// Gains taxed at their own rates, for the year after losses are set off; never negative.
    public let equityShortTerm: Double, equityLongTerm: Double, longTermExempt: Double
    public let otherLongTerm: Double
    /// Exempt long-term gains included: they count for the 50 L line.
    public let totalIncome: Double
    /// `slabTax` is after the rebate; `surcharge` is before marginal relief, which is taken off apart, so
    /// totalTax = slabTax + gainsTax + surcharge - marginalRelief + cess.
    public let slabTax: Double, gainsTax: Double, surcharge: Double, marginalRelief: Double, cess: Double
    public let totalTax: Double
    public let payrollTax: Double
    /// Tax paid outside payroll, plus the foreign tax credit.
    public let otherCredits: Double
    /// Never below zero; `refundDue` carries the other side.
    public let leftToPay: Double
    public let refundDue: Double
    public let instalments: [TaxInstalment]
    public let nextAction: TaxNextAction?
    /// Interest the missed instalments have cost so far: an estimate (the department's own working uses the
    /// figures on the return), and not part of `totalTax`.
    public let interestSoFar: Double
    public let warnings: [TaxWarning]
}

public struct TaxInstalment: Equatable, Identifiable, Sendable {
    public let dueDate: String
    public let cumulativeShare: Double
    /// Due by this date, the earlier instalments included.
    public let amountDue: Double
    /// Advance and self-assessment tax paid on or before the date.
    public let paidByThen: Double
    /// Less than a rupee counts as none: payroll's figure is in whole rupees.
    public let shortfall: Double
    public var id: String { dueDate }
}

/// What to pay, and when.
public struct TaxNextAction: Equatable, Sendable {
    public enum Timing: Equatable, Sendable {
        /// An instalment's date has passed with this still unpaid: pay now.
        case overdue(since: String)
        case dueBy(String)
        /// Too little for advance tax: paid when the return is filed.
        case withReturn
    }

    public let amount: Double
    public let timing: Timing
    public init(amount: Double, timing: Timing) {
        self.amount = amount; self.timing = timing
    }
}

public enum TaxWarning: Equatable, Sendable {
    case noSalaryFigure
    /// `days` since the end of the statement's month.
    case salaryStale(asOfMonth: String, days: Int)
    case lineStale(id: String, label: String, through: String, days: Int)
    case oldRegime
    /// Payroll's tax on the salary is not what the rules give on it.
    case payrollDiffers(payroll: Double, engine: Double)
    case nearSurchargeThreshold(threshold: Double, above: Double)
}

/// The rest-of-year figure a line can be given.
public enum TaxProjection {
    private static let windowDays = 92

    /// For an interest line: the daily average of the 92 days to `through`, times the days left to `yearEnd`.
    /// A quarter is the window so that a bank paying quarterly is neither missed nor counted twice. Nil when
    /// a date cannot be read.
    public static func expectedMore(entries: [TaxDatedAmount], through: String, yearEnd: String) -> Double? {
        guard let last = HeldDay.number(through), let end = HeldDay.number(yearEnd) else { return nil }
        let recent = entries.reduce(0) { total, entry in
            guard let day = HeldDay.number(entry.date), day <= last, day > last - windowDays else { return total }
            return total + entry.amount
        }
        return max(recent, 0) / Double(windowDays) * Double(max(end - last, 0))
    }

    /// Gains and dividends are not expected to repeat, so only interest is carried forward.
    public static func expectedMore(for kind: TaxLineKind, entries: [TaxDatedAmount], through: String, yearEnd: String) -> Double? {
        switch kind {
        case .savingsInterest, .depositInterest, .otherInterest:
            expectedMore(entries: entries, through: through, yearEnd: yearEnd)
        case .dividend, .foreignDividend, .equityShortTerm, .equityLongTerm, .otherGains, .otherLongTerm, .other:
            0
        }
    }
}

public enum TaxEngine {
    static let salaryStaleDays = 60
    static let lineStaleDays = 45
    static let payrollToleranceRupees = 10.0
    static let thresholdBandRupees = 100_000.0

    /// The tax on a salary with no other income: slab tax, rebate, surcharge with relief, and cess. What a
    /// payroll statement's own figure is checked against.
    public static func taxOnSalaryAlone(_ taxable: Double, rules: TaxRules) -> Double {
        levy(Income(slab: taxable), rules: rules).total
    }

    /// Nil when there are no rules for the record's year.
    public static func estimate(_ record: TaxYearRecord, today: String) -> TaxEstimate? {
        TaxRules.published(record.year).map { estimate(record, rules: $0, today: today) }
    }

    public static func estimate(_ record: TaxYearRecord, rules: TaxRules, today: String) -> TaxEstimate {
        let lines = record.lines.map { line in
            (kind: line.kind, total: line.amount(in: record.year) + (line.expectedMore ?? 0), expected: line.expectedMore ?? 0)
        }
        func total(_ kind: TaxLineKind) -> Double { lines.filter { $0.kind == kind }.reduce(0) { $0 + $1.total } }
        let slabKinds: Set<TaxLineKind> = [.savingsInterest, .depositInterest, .otherInterest, .dividend, .foreignDividend, .other]

        var shortTerm = total(.equityShortTerm), longTerm = total(.equityLongTerm), otherGains = total(.otherGains)
        var otherLongTerm = total(.otherLongTerm)
        setOffLosses(shortTerm: &shortTerm, otherGains: &otherGains, longTerm: &longTerm, otherLongTerm: &otherLongTerm)

        let salary = record.salary?.taxableIncome ?? 0
        // Floored: a loss among the other lines never reduces salary under the new regime.
        let other = max(lines.filter { slabKinds.contains($0.kind) }.reduce(0) { $0 + $1.total } + otherGains, 0)
        let expected = lines.filter { slabKinds.contains($0.kind) || $0.kind == .otherGains }.reduce(0) { $0 + $1.expected }
        let otherExpected = min(max(expected, 0), other)

        let dividends = min(max(total(.dividend) + total(.foreignDividend), 0), salary + other)
        let income = Income(slab: salary + other, dividends: dividends, shortTerm: shortTerm, longTerm: longTerm,
                            otherLongTerm: otherLongTerm)
        let levy = levy(income, rules: rules)
        let totalIncome = income.total

        let payments = record.payments.filter(record.counts)
        func paid(_ kinds: Set<TaxPaymentKind>, by day: String? = nil) -> Double {
            payments.filter { kinds.contains($0.kind) && $0.date <= (day ?? "9999") }.reduce(0) { $0 + $1.amount }
        }
        let challanKinds: Set<TaxPaymentKind> = [.advanceTax, .selfAssessment]
        let challans = paid(challanKinds), elsewhere = paid([.taxDeductedElsewhere])
        // The lower of what was paid abroad and the Indian tax on that income at the average rate.
        let foreignIncome = max(total(.foreignDividend), 0)
        let foreignCredit = totalIncome > 0 ? min(paid([.foreignTax]), levy.total * foreignIncome / totalIncome) : 0

        let payrollTax = record.salary?.taxForYear ?? 0
        let otherCredits = challans + elsewhere + foreignCredit
        let balance = levy.total - payrollTax - otherCredits

        let base = max(levy.total - payrollTax - elsewhere - foreignCredit, 0)
        let advance = base >= rules.advanceTaxThreshold ? base : 0
        var instalments: [TaxInstalment] = [], interest = 0.0
        for (due, rule) in dueDates(rules, year: record.year) {
            let amount = advance * rule.cumulativeShare, byThen = paid(challanKinds, by: due)
            let shortfall = atLeastARupee(amount - byThen)
            instalments.append(TaxInstalment(dueDate: due, cumulativeShare: rule.cumulativeShare, amountDue: amount,
                                             paidByThen: byThen, shortfall: shortfall))
            if due < today, atLeastARupee(advance * rule.shareThatAvoidsInterest - byThen) > 0 {
                interest += shortfall * rules.interestRatePerMonth * Double(rule.monthsOfInterest)
            }
        }

        return TaxEstimate(
            salaryIncome: salary, otherToDate: other - otherExpected, otherExpected: otherExpected,
            equityShortTerm: shortTerm, equityLongTerm: longTerm, longTermExempt: min(longTerm, rules.longTermExemption),
            otherLongTerm: otherLongTerm, totalIncome: totalIncome,
            slabTax: levy.slabTax, gainsTax: levy.gainsTax, surcharge: levy.surcharge,
            marginalRelief: levy.relief, cess: levy.cess, totalTax: levy.total, payrollTax: payrollTax,
            otherCredits: otherCredits, leftToPay: max(balance, 0), refundDue: max(-balance, 0),
            instalments: instalments,
            // With no advance tax due, what is left waits for the return.
            nextAction: advance > 0 ? nextAction(instalments, paid: challans, today: today)
                : atLeastARupee(balance) > 0 ? TaxNextAction(amount: balance, timing: .withReturn) : nil,
            interestSoFar: interest,
            warnings: warnings(record, rules: rules, totalIncome: totalIncome, today: today))
    }

    // MARK: The levy

    private struct Income {
        /// Salary and every slab-rate line.
        var slab: Double
        /// The part of `slab` that is dividends: only the surcharge tells it apart.
        var dividends = 0.0
        /// Gains at their own rates, none negative. `longTerm` is equity's, before the exemption.
        var shortTerm = 0.0, longTerm = 0.0, otherLongTerm = 0.0
        var total: Double { slab + shortTerm + longTerm + otherLongTerm }
    }

    private struct Levy {
        let slabTax: Double, gainsTax: Double, surcharge: Double, relief: Double, cess: Double
        /// Tax and surcharge after relief, before cess: what a surcharge threshold's cap is built on.
        var beforeCess: Double { slabTax + gainsTax + surcharge - relief }
        var total: Double { beforeCess + cess }
    }

    /// `threshold` is set when working out the tax at a surcharge line: the surcharge is then chosen as for an
    /// income of exactly that, so that parts which do not add back to it in floating point cannot pick the band
    /// above and recurse for ever.
    private static func levy(_ income: Income, rules: TaxRules, threshold: Double? = nil) -> Levy {
        let slab = max(income.slab, 0), shortTerm = income.shortTerm, longTerm = income.longTerm
        let totalIncome = income.total

        // The nil band slab income leaves unused goes against the gains, the dearer short-term first. The two
        // long-term kinds share a rate, so their order changes nothing.
        let nilBand = rules.slabs.first.flatMap { $0.rate == 0 ? $0.upTo : nil } ?? 0
        let unused = max(nilBand - slab, 0)
        let longAfterExemption = longTerm - min(longTerm, rules.longTermExemption)
        let taxedShort = max(shortTerm - unused, 0)
        let longTaxable = longAfterExemption + income.otherLongTerm
        let taxedLong = max(longTaxable - (unused - (shortTerm - taxedShort)), 0)
        let gainsTax = taxedShort * rules.shortTermEquityRate + taxedLong * rules.longTermEquityRate

        var lower = 0.0, slabTax = 0.0
        for band in rules.slabs where slab > lower {
            let upper = band.upTo ?? .infinity
            slabTax += (min(slab, upper) - lower) * band.rate
            lower = upper
        }
        var relief = 0.0
        if totalIncome <= rules.rebateIncomeLimit {
            slabTax -= min(slabTax, rules.rebateMaximum)
        } else {
            // Just above the limit, the tax on slab income is no more than the income above it.
            relief = max(slabTax - (totalIncome - rules.rebateIncomeLimit), 0)
        }

        var surcharge = 0.0
        if let band = rules.surcharges.last(where: { (threshold ?? totalIncome) > $0.above }) {
            // The tax on dividends is their share of the slab tax, at its average rate.
            let dividendTax = slab > 0 ? (slabTax - relief) * min(income.dividends, slab) / slab : 0
            surcharge = (slabTax - relief - dividendTax) * band.rate
                + (dividendTax + gainsTax) * min(band.rate, rules.gainsAndDividendSurchargeCap)
            // Marginal relief: no more than the tax at the threshold plus the income above it. The income at
            // the threshold is this one with the excess taken off slab income first, then the other long-term
            // gains, then equity's long-term and short-term.
            var left = totalIncome - band.above
            func less(_ part: Double) -> Double {
                let kept = max(part - left, 0)
                left -= part - kept
                return kept
            }
            let excess = left
            var there = income
            there.slab = less(slab)
            there.dividends = min(income.dividends, there.slab)
            there.otherLongTerm = less(income.otherLongTerm)
            there.longTerm = less(longTerm)
            there.shortTerm = less(shortTerm)
            let atLine = levy(there, rules: rules, threshold: band.above)
            relief += max(slabTax - relief + gainsTax + surcharge - (atLine.beforeCess + excess), 0)
        }
        let cess = (slabTax + gainsTax + surcharge - relief) * rules.cessRate
        return Levy(slabTax: slabTax, gainsTax: gainsTax, surcharge: surcharge, relief: relief, cess: cess)
    }

    /// Long-term losses come off long-term gains only, of either kind, and are netted first. A short-term loss
    /// then comes off the other short-term gains and after them the long-term ones, those with nothing exempt
    /// first. `otherGains` counts as short-term: it is taxed at slab rates, and a capital loss never reduces
    /// salary or interest. What is left of a loss is dropped: carrying it to later years is not modelled.
    private static func setOffLosses(shortTerm: inout Double, otherGains: inout Double,
                                     longTerm: inout Double, otherLongTerm: inout Double) {
        func take(_ loss: inout Double, from gain: inout Double) {
            let used = min(loss, max(gain, 0))
            gain -= used
            loss -= used
        }
        var equityLoss = max(-longTerm, 0), otherLoss = max(-otherLongTerm, 0)
        longTerm = max(longTerm, 0)
        otherLongTerm = max(otherLongTerm, 0)
        take(&equityLoss, from: &otherLongTerm)
        take(&otherLoss, from: &longTerm)

        var shortLoss = max(-shortTerm, 0)
        shortTerm = max(shortTerm, 0)
        take(&shortLoss, from: &otherGains)
        take(&shortLoss, from: &otherLongTerm)
        take(&shortLoss, from: &longTerm)
        var slabLoss = max(-otherGains, 0)
        otherGains = max(otherGains, 0)
        take(&slabLoss, from: &shortTerm)
        take(&slabLoss, from: &otherLongTerm)
        take(&slabLoss, from: &longTerm)
    }

    // MARK: Instalments

    private static func atLeastARupee(_ amount: Double) -> Double { amount >= 1 ? amount : 0 }

    private static func dueDates(_ rules: TaxRules, year: String) -> [(String, TaxRules.Instalment)] {
        guard let start = TaxYearSpan.start(year), let first = Int(start.prefix(4)) else { return [] }
        return rules.instalments.map { rule in
            (String(format: "%04d-%02d-%02d", rule.month >= 4 ? first : first + 1, rule.month, rule.day), rule)
        }
    }

    /// Whatever the latest passed instalment still lacks is due now; otherwise the next one not yet covered.
    /// Both are measured against everything paid to date, so a late payment clears the request even though the
    /// instalment's own shortfall stands. A due date is not passed until the day after it.
    private static func nextAction(_ instalments: [TaxInstalment], paid: Double, today: String) -> TaxNextAction? {
        if let missed = instalments.last(where: { $0.dueDate < today }), atLeastARupee(missed.amountDue - paid) > 0 {
            return TaxNextAction(amount: missed.amountDue - paid, timing: .overdue(since: missed.dueDate))
        }
        return instalments.first { $0.dueDate >= today && atLeastARupee($0.amountDue - paid) > 0 }
            .map { TaxNextAction(amount: $0.amountDue - paid, timing: .dueBy($0.dueDate)) }
    }

    // MARK: Warnings

    private static func warnings(_ record: TaxYearRecord, rules: TaxRules, totalIncome: Double, today: String) -> [TaxWarning] {
        var warnings: [TaxWarning] = []
        if record.regime == .old { warnings.append(.oldRegime) }

        // Age is measured no further than the year's end: a figure that runs to it is complete, not stale.
        let asked = [today, TaxYearSpan.end(record.year)].compactMap { $0 }.min().flatMap(HeldDay.number)
        if let salary = record.salary {
            if let asked, let month = HeldDay.number(salary.asOfMonth + "-01"),
               asked - HeldDay.monthEnd(month) > salaryStaleDays {
                warnings.append(.salaryStale(asOfMonth: salary.asOfMonth, days: asked - HeldDay.monthEnd(month)))
            }
            // Old-regime payroll tax is not comparable with these rules.
            let ours = taxOnSalaryAlone(salary.taxableIncome, rules: rules)
            if record.regime == .new, abs(salary.taxForYear - ours) > payrollToleranceRupees {
                warnings.append(.payrollDiffers(payroll: salary.taxForYear, engine: ours))
            }
        } else {
            warnings.append(.noSalaryFigure)
        }
        for line in record.lines {
            guard let asked, let through = line.through, let day = HeldDay.number(through), asked - day > lineStaleDays else { continue }
            warnings.append(.lineStale(id: line.id, label: line.label, through: through, days: asked - day))
        }
        for band in rules.surcharges where totalIncome > band.above && totalIncome - band.above <= thresholdBandRupees {
            warnings.append(.nearSurchargeThreshold(threshold: band.above, above: totalIncome - band.above))
        }
        return warnings
    }
}
