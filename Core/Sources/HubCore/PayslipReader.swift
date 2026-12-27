import Foundation

/// The figures of one month's payslip that the tax record keeps.
public struct Payslip: Equatable, Sendable {
    /// "2026-11"
    public let month: String
    public let incomeTax: Double
    public let totalEarnings: Double
    public let totalDeductions: Double
    public let netPay: Double

    public init(month: String, incomeTax: Double, totalEarnings: Double, totalDeductions: Double, netPay: Double) {
        self.month = month
        self.incomeTax = incomeTax
        self.totalEarnings = totalEarnings
        self.totalDeductions = totalDeductions
        self.netPay = netPay
    }
}

/// Reads a payslip's month, income tax and totals. The totals are checked against the net pay, so a figure read
/// from the wrong column shows.
public enum PayslipReader {
    public static func read(pages: [String]) throws -> Payslip {
        guard TaxPDFText.hasTitle(.payslip, pages) else { throw TaxDocumentError.notThisDocument(.payslip) }
        let lines = pages.flatMap(TaxPDFText.lines)
        let text = lines.joined(separator: " ")

        var months: Set<String> = []
        for match in text.matches(of: #/(?i)payslip for the month of ?([a-z]*)[ ,-]*([0-9]*)/#) {
            guard let month = TaxPDFText.month(String(match.1), String(match.2)) else {
                throw TaxDocumentError.unreadable("The payslip's month")
            }
            months.insert(month)
        }
        guard months.count == 1, let month = months.first else { throw TaxDocumentError.conflicting("The payslip's month") }

        guard let earnings = text.firstMatch(of: #/Total Earnings(.*?)Total Deductions/#) else {
            throw TaxDocumentError.missing(text.contains("Total Earnings") ? "Total Deductions" : "Total Earnings")
        }
        // The line carries the master total and then the month's: the month's is the one next to the deductions.
        let totalEarnings = try amount(earnings.1.split(separator: " ").last, "Total Earnings")
        let totalDeductions = try amount(text[earnings.range.upperBound...].split(separator: " ").first { $0 != ":" },
                                         "Total Deductions")

        // Only the table above the totals: a payslip may carry a working of the year's tax below them.
        let table = lines.prefix { !$0.contains("Total Deductions") }
            + lines.filter { $0.contains("Total Deductions") }.prefix(1)
        var taxes: Set<Double> = []
        for line in table {
            for match in line.matches(of: #/(?:^| )INCOME TAX ([^ ]+)/#) where isFigure(match.1) {
                taxes.insert(try amount(match.1, "INCOME TAX"))
            }
        }
        guard let incomeTax = taxes.first else { throw TaxDocumentError.missing("INCOME TAX") }
        guard taxes.count == 1 else { throw TaxDocumentError.conflicting("INCOME TAX") }

        guard let net = text.firstMatch(of: #/Net Pay for the Month/#) else {
            throw TaxDocumentError.missing("Net Pay for the Month")
        }
        let afterNet = text[net.range.upperBound...].split(separator: " ")
        let netPay = try amount(afterNet.first { ![":", "Rs.", "Rs", "INR", "₹"].contains($0) }.map { $0.drop { $0 == "₹" } },
                                "Net Pay for the Month")

        guard abs(totalEarnings - totalDeductions - netPay) <= 1 else {
            throw TaxDocumentError.doesNotAddUp("Total Earnings less Total Deductions is not the Net Pay")
        }
        guard incomeTax <= totalDeductions else {
            throw TaxDocumentError.doesNotAddUp("INCOME TAX is more than Total Deductions")
        }
        return Payslip(month: month, incomeTax: incomeTax, totalEarnings: totalEarnings,
                       totalDeductions: totalDeductions, netPay: netPay)
    }

    /// Meant to be a number, whether or not it parses: the words "INCOME TAX" also head other things.
    private static func isFigure(_ token: Substring) -> Bool {
        token.contains(#/\.[0-9]{2}$/#) || token.wholeMatch(of: #/[0-9,]+/#) != nil
    }

    private static func amount(_ token: Substring?, _ label: String) throws -> Double {
        guard let token, let value = TaxPDFText.amount(String(token), [.western, .indian]) else {
            throw TaxDocumentError.unreadable(label)
        }
        return value
    }
}
