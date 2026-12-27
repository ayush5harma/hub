import Foundation

/// The payroll's own working of the year's tax.
public struct PayrollTaxStatement: Equatable, Sendable {
    public enum Regime: String, Equatable, Sendable { case new, old }

    /// "2026-27"
    public let taxYear: String
    /// "2026-11"
    public let asOfMonth: String
    public let regime: Regime
    /// M
    public let taxableIncome: Double
    /// N
    public let totalTax: Double
    /// O
    public let taxPaidToDate: Double
    /// Q
    public let annualBalance: Double?
    public let monthlyInstalment: Double?
    /// The number of monthly instalments line S spreads the rest of the year's tax over.
    public let instalmentsLeft: Int?
    /// The payroll's tax is not what Hub's rules give on the same salary, by more than 10 rupees: the
    /// statement or the rules are off, and the preview should say so. Never set for the old regime, which Hub
    /// does not work out.
    public let payrollDiffers: Bool

    public init(taxYear: String, asOfMonth: String, regime: Regime, taxableIncome: Double, totalTax: Double,
                taxPaidToDate: Double, annualBalance: Double? = nil, monthlyInstalment: Double? = nil,
                instalmentsLeft: Int? = nil, payrollDiffers: Bool = false) {
        self.taxYear = taxYear
        self.asOfMonth = asOfMonth
        self.regime = regime
        self.taxableIncome = taxableIncome
        self.totalTax = totalTax
        self.taxPaidToDate = taxPaidToDate
        self.annualBalance = annualBalance
        self.monthlyInstalment = monthlyInstalment
        self.instalmentsLeft = instalmentsLeft
        self.payrollDiffers = payrollDiffers
    }

    /// Tax cut up to and including the statement's month. "Tax Paid Till Date" can stop a month short, with that
    /// month's deduction on its own line and line S spreading only what is left after it (measured 25 Dec 2026).
    /// So the year's tax less the printed instalments is what has been cut. It is used only when it is the
    /// printed figure plus no more than one instalment;
    /// anything else is not explained by the statement and the printed figure stands.
    public var taxCutThroughMonth: Double {
        guard let monthlyInstalment, let instalmentsLeft, instalmentsLeft > 0 else { return taxPaidToDate }
        let cut = (totalTax - monthlyInstalment * Double(instalmentsLeft)).rounded()
        let extra = cut - taxPaidToDate
        return extra > 1 && extra <= monthlyInstalment + 1 ? cut : taxPaidToDate
    }
}

/// Reads the payroll's "Income Tax Computation" statement. PDFKit hands its table cells over out of order, with
/// whole columns of figures detached from their labels, so only a figure on the same line as its label is
/// believed. A figure that is not there is a refusal, never a neighbour's.
public enum PayrollTaxStatementReader {
    /// `expecting` is the tax year of the record the figures are for; a statement for another is refused.
    public static func read(pages: [String], expecting taxYear: String? = nil) throws -> PayrollTaxStatement {
        guard TaxPDFText.hasTitle(.payrollStatement, pages) else { throw TaxDocumentError.notThisDocument(.payrollStatement) }
        let lines = pages.flatMap(TaxPDFText.lines)
        let text = lines.joined(separator: " ")

        guard let printed = text.firstMatch(of: #/(?i)for the tax year ([0-9]{4}) ?- ?([0-9]{2,4})/#),
              let year = TaxPDFText.taxYear("\(printed.1)-\(printed.2)") else {
            throw TaxDocumentError.unreadable("The tax year")
        }
        if let taxYear, taxYear != year { throw TaxDocumentError.wrongTaxYear(expected: taxYear, found: year) }
        guard let asOf = text.firstMatch(of: #/(?i)statement as of ([a-z]+)[ ,-]+([0-9]{4})/#) else {
            throw TaxDocumentError.missing("The statement's month")
        }
        guard let month = TaxPDFText.month(String(asOf.1), String(asOf.2)) else {
            throw TaxDocumentError.unreadable("The statement's month")
        }
        guard let stated = text.firstMatch(of: #/(?i)tax regime ?: ?([a-z]+)/#) else {
            throw TaxDocumentError.missing("Tax Regime")
        }
        guard let regime = PayrollTaxStatement.Regime(rawValue: stated.1.lowercased()) else {
            throw TaxDocumentError.unreadable("Tax Regime")
        }

        func required(_ letter: String, _ name: String) throws -> Double {
            guard let value = try figure(letter, name, in: lines) else { throw TaxDocumentError.missing("\(letter)) \(name)") }
            return value
        }
        let income = try required("M", "Taxable Income")
        let tax = try required("N", "Total Tax to be Paid")
        let paid = try required("O", "Tax Paid Till Date")
        let balance = try figure("Q", "Annual Tax Balance", in: lines)
        let (instalment, instalmentsLeft) = try instalment(in: lines)

        guard paid <= tax else { throw TaxDocumentError.doesNotAddUp("Tax Paid Till Date is more than Total Tax to be Paid") }
        if let balance, abs(balance - (tax - paid)) > 1 {
            throw TaxDocumentError.doesNotAddUp("Annual Tax Balance is not Total Tax to be Paid less Tax Paid Till Date")
        }
        var differs = false
        if regime == .new {
            // The engine gives the latest table for a year it has none for; a figure checked against another
            // year's rules would say nothing, so the statement is refused.
            guard let rules = TaxRules.published(year) else { throw TaxDocumentError.noRulesForTaxYear(year) }
            differs = abs(tax - TaxEngine.taxOnSalaryAlone(income, rules: rules)) > TaxEngine.payrollToleranceRupees
        }
        return PayrollTaxStatement(taxYear: year, asOfMonth: month, regime: regime, taxableIncome: income, totalTax: tax,
                                   taxPaidToDate: paid, annualBalance: balance, monthlyInstalment: instalment,
                                   instalmentsLeft: instalmentsLeft, payrollDiffers: differs)
    }

    /// The one amount with two decimals after the label "X) Name" on its own line, before any next "Y)". The
    /// line for O also carries the date and time the statement was made, which have no decimals.
    private static func figure(_ letter: String, _ name: String, in lines: [String]) throws -> Double? {
        let label = "\(letter)) \(name)"
        var found: Set<Double> = []
        for line in lines {
            guard let range = line.range(of: label, options: .caseInsensitive),
                  range.lowerBound == line.startIndex || line[line.index(before: range.lowerBound)] == " " else { continue }
            var rest = String(line[range.upperBound...]).replacing(#/\.{2,}|…/#, with: " ")
            // A label has its words after it; "(I - L)" in a formula does not.
            if let next = rest.firstMatch(of: #/(^| )[A-Z]\) ?[A-Z]/#) { rest = String(rest[..<next.range.lowerBound]) }
            let figures = rest.split(separator: " ").filter { $0.contains(#/[0-9]\S*\.[0-9]{2}$/#) }
            guard figures.count == 1, let value = TaxPDFText.amount(String(figures[0]), [.western]) else {
                throw TaxDocumentError.unreadable(label)
            }
            found.insert(value)
        }
        guard found.count <= 1 else { throw TaxDocumentError.conflicting(label) }
        return found.first
    }

    /// "(in N Installments) ... @Rate of Rs. <amount> per month from <month>" on line S: the monthly amount
    /// and how many months it runs for, or nil when there is none.
    private static func instalment(in lines: [String]) throws -> (Double?, Int?) {
        guard let start = lines.firstIndex(where: { $0.contains("S) Balance Payable") }) else { return (nil, nil) }
        // The sentence is long enough to wrap once.
        let sentence = lines[start...].prefix(2).joined(separator: " ")
        guard sentence.contains("per month") else { return (nil, nil) }
        guard let match = sentence.firstMatch(of: #/Rs\.? ?([^ ]+) per month/#),
              let value = TaxPDFText.amount(String(match.1), [.western]) else {
            throw TaxDocumentError.unreadable("The monthly instalment")
        }
        let count = sentence.firstMatch(of: #/(?i)\(in ([0-9]{1,2}) instal+ments?\)/#).flatMap { Int($0.1) }
        return (value, count)
    }
}
