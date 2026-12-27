import Foundation

/// Reads the Annual Information Statement, which the app has already opened with its password. The parts on tax
/// deducted, specified transactions (interest only) and payment of taxes are read, each known by its title: a
/// form renumbers them from one year to the next. PDFKit breaks its rows wherever a cell or a page
/// ends, so a row is gathered until it has everything it needs, and every other line of those parts has to be
/// accounted for: a row that was dropped would understate a figure without a word.
public enum AnnualInformationStatementReader {
    typealias Statement = AnnualInformationStatement

    /// `expecting` is the tax year of the record the figures are for; a statement for another is refused.
    public static func read(pages: [String], expecting taxYear: String? = nil) throws -> AnnualInformationStatement {
        guard TaxPDFText.hasTitle(.annualInformationStatement, pages) else {
            throw TaxDocumentError.notThisDocument(.annualInformationStatement)
        }
        let first = TaxPDFText.lines(pages[0]).joined(separator: " ")
        guard let printed = first.firstMatch(of: #/Tax Year ?(?:\(T\.Y\.\))? ?:? ?(20[0-9]{2}-[0-9]{2})/#),
              let year = TaxPDFText.taxYear(String(printed.1)) else { throw TaxDocumentError.missing("The tax year") }
        if let taxYear, taxYear != year { throw TaxDocumentError.wrongTaxYear(expected: taxYear, found: year) }
        let sections = try sections(pages)
        guard sections.keys.contains(where: { $0 != .general }) else { throw TaxDocumentError.missing("Part B of the statement") }

        // A part that is absent has no lines, so its label is never printed.
        let section = { (part: Part) in sections[part] ?? Section(label: "", lines: []) }
        let tax = try deductions(section(.taxDeducted))
        let interest = try interest(section(.transactions))
        let challans = try challans(section(.payments))
        let counted = { (payment: Statement.Payment) in
            payment.financialYear == year && (payment.minorHead == .advanceTax || payment.minorHead == .selfAssessment)
        }
        return Statement(
            taxYear: year, salary: tax.salary, dividends: tax.dividends, otherDeductions: tax.other,
            savingsInterest: interest.savings, depositInterest: interest.deposit, otherInterest: interest.other,
            payments: challans.payments.filter(counted), paymentsNotCounted: challans.payments.filter { !counted($0) },
            paymentParts: sections[.payments] == nil ? 0 : 1, propertyTax: tax.property + challans.property,
            unreadCodes: interest.unread)
    }

    // MARK: Pages and parts

    struct Line {
        let page: Int
        let text: String
    }

    /// What a part holds, by the words of its title. Those not read are still named, so that a part with a title
    /// not in this list is noticed.
    private enum Part: CaseIterable {
        case general, taxDeducted, transactions, payments, refunds, otherInformation

        var titleWords: String {
            switch self {
            case .general: "general information"
            case .taxDeducted: "tax deducted or collected"
            case .transactions: "specified financial transaction"
            case .payments: "payment of taxes"
            case .refunds: "demand and refund"
            case .otherInformation: "any other information"
            }
        }
    }

    struct Section {
        /// "Part B3", as this statement numbers it, for errors.
        let label: String
        var lines: [Line]
    }

    /// The lines of each part, in order, without page furniture. A part heading repeated at a page break does not
    /// start the part again, so a table runs on across it. A part whose title is not known is refused: passing it
    /// over could leave out what it holds.
    private static func sections(_ pages: [String]) throws -> [Part: Section] {
        var sections: [Part: Section] = [:]
        var current: Part?
        for (index, page) in pages.enumerated() {
            var lines = TaxPDFText.lines(page)
            if index > 0 { removePageHeader(&lines) }
            for text in lines where text.wholeMatch(of: #/(?i)page [0-9]+ of [0-9]+/#) == nil
                && !text.contains(#/(?i)^download id ?:/#) {
                if let heading = text.wholeMatch(of: #/Part ?([AB][0-9]?) ?(?:[-–—:] ?(.*))?/#) {
                    let label = "Part \(heading.1)"
                    let title = heading.2?.lowercased() ?? ""
                    guard let part = Part.allCases.first(where: { title.contains($0.titleWords) }) else {
                        throw TaxDocumentError.unreadable("The title of \(label)")
                    }
                    current = part
                    if sections[part] == nil { sections[part] = Section(label: label, lines: []) }
                } else if let current {
                    sections[current]?.lines.append(Line(page: index + 1, text: text))
                }
            }
        }
        return sections
    }

    /// Later pages open with "PAN Name Tax Year (T.Y.)" and the owner's own values, on one line or several.
    private static func removePageHeader(_ lines: inout [String]) {
        guard let header = lines.prefix(3).firstIndex(where: { $0.hasPrefix("PAN Name Tax Year") }) else { return }
        let endsInYear = { (line: String) in line.contains(#/20[0-9]{2}-[0-9]{2}$/#) }
        let end = endsInYear(lines[header]) ? header : lines.indices.dropFirst(header + 1).prefix(3).first { endsInYear(lines[$0]) }
        lines.removeSubrange(header...(end ?? header))
    }

    // MARK: Tables

    struct Item {
        enum Kind {
            /// A table's column headings; `summary` for the table of sources, not for a table of their rows.
            case header(summary: Bool)
            case text(String)
        }

        let page: Int
        let kind: Kind
    }

    private static let headerWords: Set<String> = [
        "A", "ACCOUNT", "AMOUNT", "B", "BSR", "C", "CESS", "CHALLAN", "CODE", "COLLECTED", "COUNT", "CREDIT", "CREDITED",
        "D", "DATE", "DEBIT", "DEBITED", "DEDUCTED", "DEPOSIT", "DEPOSITED", "DESCRIPTION", "DIVIDEND", "EDUCATION",
        "FINANCIAL", "HEAD", "IDENTIFICATION", "INFORMATION", "INTEREST", "MAJOR", "MINOR", "NO", "NUMBER", "OF", "ON",
        "OTHERS", "PAID", "PAYMENT", "QUARTER", "RECEIPT", "RECEIVED", "REPORTED", "SERIAL", "SOURCE", "SR", "STATUS",
        "SURCHARGE", "TAX", "TCS", "TDS", "TOTAL", "TYPE", "YEAR"
    ]

    /// Headings wrap over several lines, all capitals and no figures.
    static func items(_ lines: [Line]) -> [Item] {
        var items: [Item] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            if line.text.contains(#/(?i)^no (transactions?|records?|data)\b/#) { continue }
            if line.text.contains(#/^Note ?[-–—:]/#) {
                while index < lines.count, isNoteText(lines[index].text) { index += 1 }
                continue
            }
            guard line.text.contains(#/(?i)^sr\.? ?no\b/#) else {
                items.append(Item(page: line.page, kind: .text(line.text)))
                continue
            }
            var header = line.text
            while index < lines.count, isHeaderWords(lines[index].text) {
                header += " " + lines[index].text
                index += 1
            }
            // Whole words: "ACCOUNT", in a table of rows, holds the letters of "COUNT".
            let summary = header.split { !$0.isLetter }.contains { $0.uppercased() == "COUNT" }
            items.append(Item(page: line.page, kind: .header(summary: summary)))
        }
        return items
    }

    /// A note's later lines are sentences. Anything that could be a row or hold a figure ends the note, so that
    /// a note cannot swallow one.
    private static func isNoteText(_ text: String) -> Bool {
        text.split { !$0.isLetter }.contains { $0.allSatisfy(\.isLowercase) }
            && !text.contains(#/^[0-9]+ |^SFT-|SFT-016|[0-9],[0-9]{2}|(?:Active|Inactive)$/#)
    }

    private static func isHeaderWords(_ text: String) -> Bool {
        let words = text.split { !$0.isLetter }
        return !words.isEmpty && !text.contains(where: \.isNumber) && words.allSatisfy { headerWords.contains(String($0)) }
    }

    /// A section's title ("Salary", "Interest from deposit") or a closing note: no figures, and only more of the
    /// same before the next table, the next source or the end of the part.
    static func isTitle(_ items: [Item], at index: Int) -> Bool {
        for item in items[index...] {
            guard case .text(let text) = item.kind else { return true }
            if isSummaryStart(text) { return true }
            if text.contains(where: \.isNumber) { return false }
        }
        return true
    }

    // MARK: Sources

    static func isSummaryStart(_ text: String) -> Bool {
        text.contains(#/^[0-9]+ (?:TDS|TCS|SFT|EXC)-/#)
    }

    static func code(_ text: String) -> String {
        text.firstMatch(of: #/^[0-9]+ ([A-Z]{3}-[0-9A-Za-z.]+(?:\([^)\[]*\))?)/#).map { String($0.1) } ?? ""
    }

    struct Source {
        let page: Int
        let code: String
        /// Everything before the name, lower case.
        let description: String
        let name: String
        let amount: Double
    }

    /// nil while the row still lacks its source's identifier, its count or its amount: they may be on later lines.
    static func source(_ row: String, page: Int, part: String) throws -> Source? {
        // "(MUMB12345D)" or "(AAAAA1234A.AB123)", which may wrap inside the brackets. It ends the name and is
        // never kept.
        let identifiers = row.matches(of: #/\(([A-Z0-9][A-Z0-9. ]*[A-Z0-9])\)/#).filter { match in
            let letters = match.1.filter { $0 != " " }
            return letters.count >= 10 && letters.contains(where: \.isNumber) && letters.contains(where: \.isLetter)
        }
        guard let identifier = identifiers.last else { return nil }
        var rest = row
        rest.replaceSubrange(identifier.range, with: " ")

        var words = rest.split(separator: " ").map(String.init)
        let pairs = words.indices.dropFirst(2).dropLast().filter {
            words[$0].wholeMatch(of: #/[0-9]{1,5}/#) != nil && TaxPDFText.amount(words[$0 + 1], [.indian]) != nil
        }
        guard let pair = pairs.first else { return nil }
        let unattributed = TaxDocumentError.unattributed(part: part, page: page)
        guard pairs.count == 1, let amount = TaxPDFText.amount(words[pair + 1], [.indian]) else { throw unattributed }
        words.removeSubrange(pair...(pair + 1))
        rest = words.joined(separator: " ")

        guard let end = descriptionEnd(rest) else { throw unattributed }
        let name = rest[end...].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw unattributed }
        return Source(page: page, code: code(row), description: rest[..<end].lowercased(), name: name, amount: amount)
    }

    /// The statement's descriptions end with "(Section ...)", brackets and all, or for interest with the kind of
    /// account; the source's name is what follows.
    private static func descriptionEnd(_ row: String) -> String.Index? {
        if let interest = row.firstMatch(of: #/\(SFT-016\) ?[-–—] ?(?:Savings|Term Deposit|Recurring Deposit|Others?)/#) {
            return interest.range.upperBound
        }
        guard let section = row.range(of: "(Section") else { return nil }
        var depth = 0
        for index in row[section.lowerBound...].indices {
            if row[index] == "(" { depth += 1 }
            if row[index] == ")" {
                depth -= 1
                if depth == 0 { return row.index(after: index) }
            }
        }
        return nil
    }

    /// No row of this statement runs to more lines than this (a challan whose head lists every kind of tax takes
    /// sixteen); a longer gathering has swallowed something else.
    static let longestRow = 30
}
