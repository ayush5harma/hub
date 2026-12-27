import Foundation

/// The kinds of tax PDF that Hub reads.
public enum DetectedDocument: String, Equatable, Sendable, CaseIterable {
    case payrollStatement, payslip, annualInformationStatement

    /// The words of the title line, lower case. The documents are told apart by these alone: a file name says
    /// nothing reliable.
    var title: String {
        switch self {
        case .payrollStatement: "income tax computation for the tax year"
        case .payslip: "payslip for the month of"
        case .annualInformationStatement: "annual information statement"
        }
    }

    var spoken: String {
        switch self {
        case .payrollStatement: "the payroll's Income Tax Computation statement"
        case .payslip: "a payslip"
        case .annualInformationStatement: "the Annual Information Statement"
        }
    }
}

/// Why a PDF was refused. A refusal saves nothing. No case carries an amount, a name or a line of the file, so a
/// message can be shown or logged without giving a figure away.
public enum TaxDocumentError: Error, Equatable, LocalizedError {
    case notThisDocument(DetectedDocument)
    /// The label or table that was looked for.
    case missing(String)
    case unreadable(String)
    case conflicting(String)
    /// The check that failed, as a sentence without its full stop.
    case doesNotAddUp(String)
    case wrongTaxYear(expected: String, found: String)
    case noRulesForTaxYear(String)
    /// A line of the named part, on the numbered page, that belongs to no row.
    case unattributed(part: String, page: Int)

    public var errorDescription: String? {
        let text = switch self {
        case .notThisDocument(let kind): "This is not \(kind.spoken): its title was not found on the first page."
        case .missing(let what): "\(what) was not found."
        case .unreadable(let what): "\(what) could not be read."
        case .conflicting(let what): "\(what) appears more than once with different figures."
        case .doesNotAddUp(let what): "\(what)."
        case .wrongTaxYear(let expected, let found): "This statement is for tax year \(found), but Hub is working on \(expected)."
        case .noRulesForTaxYear(let year): "Hub has no tax rules for tax year \(year) yet."
        case .unattributed(let part, let page): "\(part), page \(page): a line could not be matched to any row."
        }
        return text + " Nothing was saved."
    }
}

/// One figure from a tax document, under the name of who paid it or what it was paid as.
public struct TaxDocumentAmount: Equatable, Sendable {
    public let source: String
    public let amount: Double
    /// yyyy-MM-dd, when the document dates the figure.
    public let date: String?

    public init(source: String, amount: Double, date: String? = nil) {
        self.source = source
        self.amount = amount
        self.date = date
    }
}

public enum TaxDocumentDetector {
    /// nil when the first page has none of the titles, or more than one. Only the first page counts: a later one
    /// may mention another document.
    public static func kind(ofPDFText pages: [String]) -> DetectedDocument? {
        let found = DetectedDocument.allCases.filter { TaxPDFText.hasTitle($0, pages) }
        return found.count == 1 ? found[0] : nil
    }
}

/// What the three readers share. The text is PDFKit's: cells of a table come joined by spaces, wrapped or out of
/// order, so nothing here depends on columns lining up.
enum TaxPDFText {
    enum Grouping { case western, indian }

    /// The page's lines with runs of spaces collapsed and blank lines dropped.
    static func lines(_ page: String) -> [String] {
        page.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    static func hasTitle(_ kind: DetectedDocument, _ pages: [String]) -> Bool {
        guard let first = pages.first else { return false }
        return lines(first).contains { $0.lowercased().contains(kind.title) }
    }

    /// Digits, with no sign, in the groupings named or in none. A token that is anything else is not an amount:
    /// reading it as zero would understate a figure without saying so.
    static func amount(_ token: String, _ groupings: [Grouping]) -> Double? {
        let plain = #/[0-9]+(\.[0-9]{1,2})?/#
        let western = #/[0-9]{1,3}(,[0-9]{3})+(\.[0-9]{1,2})?/#
        let indian = #/[0-9]{1,2}(,[0-9]{2})*,[0-9]{3}(\.[0-9]{1,2})?/#
        guard token.wholeMatch(of: plain) != nil
                || (groupings.contains(.western) && token.wholeMatch(of: western) != nil)
                || (groupings.contains(.indian) && token.wholeMatch(of: indian) != nil),
              let value = Double(token.replacingOccurrences(of: ",", with: "")), value < 1e12 else { return nil }
        return value
    }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                                 "october", "november", "december"]

    /// ("Nov", "2026") or ("November", "2026") -> "2026-11".
    static func month(_ name: String, _ year: String) -> String? {
        let word = name.lowercased()
        guard let index = months.firstIndex(where: { $0 == word || $0.prefix(3) == word }),
              let number = Int(year), (2000...2100).contains(number) else { return nil }
        return String(format: "%04d-%02d", number, index + 1)
    }

    /// "30/09/2026" -> "2026-09-30", for days that exist.
    static func day(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: #/([0-9]{2})/([0-9]{2})/([0-9]{4})/#) else { return nil }
        let day = "\(match.3)-\(match.2)-\(match.1)"
        return HeldDay.number(day) == nil ? nil : day
    }

    /// "2026-2027" or "2026-27" -> "2026-27"; the second year must follow the first.
    static func taxYear(_ text: String) -> String? {
        guard let match = text.wholeMatch(of: #/(20[0-9]{2})-((?:20)?[0-9]{2})/#), let first = Int(match.1) else { return nil }
        let second = String(match.2.suffix(2))
        let next = first + 1
        guard second == String(format: "%02d", next % 100), match.2.count == 2 || Int(match.2) == next else { return nil }
        return "\(first)-\(second)"
    }
}
