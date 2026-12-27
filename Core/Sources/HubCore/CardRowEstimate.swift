import Foundation

/// What an import found when it compared the extraction's row count with the statement text's own.
/// A model run once returned 107 of an annual statement's 125 rows (two blocks of nine missing) and,
/// as annual statements print no totals, nothing else could catch it.
public struct CardRowCheck: Equatable, Sendable {
    /// An estimate below this is too small to judge a shortfall by: a few missed date tokens would
    /// flag a short statement.
    public static let minimumEstimate = 5

    /// Rows in the extraction.
    public let extracted: Int
    /// Rows the raw text suggests (see `estimatedTransactionRows`).
    public let estimated: Int

    public init(extracted: Int, estimated: Int) {
        self.extracted = extracted
        self.estimated = estimated
    }

    /// The extraction has fewer than 90% of the estimated rows. Integer arithmetic: 0.9 times a count
    /// is not exact in floating point, and a count exactly at the line must not flag.
    public var looksShort: Bool {
        estimated >= Self.minimumEstimate && extracted * 10 < estimated * 9
    }
}

private let monthAbbreviations = "jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec"

/// A transaction date as the supported issuers print it: "04-APR-25" (ICICI), "11 Oct '26" (Axis),
/// "22 Sep 26" (IDFC) and "dd/mm/yyyy" or "dd-mm-yyyy" (YES and others). A date glued to a longer
/// word, number, slash or dash ("22/Sep/2026", "REF-12-04-2026") is not one, and a day and month
/// followed by an amount ("22 Sep 26.50") is not one either.
private let dateTokenPattern = try! NSRegularExpression(pattern: """
    (?<![\\w/.\\-])(?:\
    \\d{1,2}-(?:\(monthAbbreviations))-(?:\\d{4}|\\d{2})(?!\\w)\
    |\\d{1,2}\\s+(?:\(monthAbbreviations))[a-z]{0,6}\\.?\\s*'?\\s*(?:\\d{4}|\\d{2})(?![\\d.,])\
    |(?:0?[1-9]|[12]\\d|3[01])[/-](?:0?[1-9]|1[0-2])[/-](?:19|20)\\d{2}(?!\\d))
    """, options: [.caseInsensitive])

/// The header of the transaction table, found on the text with all whitespace removed because some
/// extractions split words across lines ("D", "a", "te Tra", "nsa", "ction Det", "ails"). "Date" and
/// "transaction details" (or description, particulars, narration) close together, in either order:
/// ICICI, Axis, IDFC and YES head their tables "Date ... Transaction Details", and one ICICI extraction
/// reads "Transaction Details ... Card Number : Date". "update" is not "date".
private let tableHeaderPattern: NSRegularExpression = {
    let name = "(?:transaction(?:details|description|particulars)|particulars|narration|description)"
    let date = "(?<!up)date"
    return try! NSRegularExpression(pattern: "\(date).{0,24}?\(name)|\(name).{0,60}?\(date)")
}()

/// Lines whose dates belong to the statement, not to a transaction.
private let headerDateWords = ["period", "due date", "payment due", "statement date", "bill date", "billing date"]

/// The text after one of these is the statement's small print, whose dates are not transactions.
private let endOfTableMarkers = ["end of the statement", "end of statement", "end of transaction"]

/// An estimate of how many transaction rows a statement's raw text prints, from its date tokens, or
/// nil when no transaction table header is found. Only tokens after the first header count (statement,
/// period and due dates sit above it), tokens on lines that name a period, due date or statement date
/// are left out, and so is a "date TO date" range. Counting stops at an "end of the statement" line.
/// Dates are counted anywhere on a line, not only at its start, because YES prints its dates in a
/// column stream of their own. Pure: a heuristic for a warning, not a parser.
public func estimatedTransactionRows(in text: String) -> Int? {
    let lines = text.components(separatedBy: .newlines)
    var collapsed = "", lineStarts: [Int] = []
    for line in lines {
        lineStarts.append(collapsed.utf16.count)
        collapsed += line.lowercased().filter { !$0.isWhitespace }
    }
    guard let header = tableHeaderPattern.firstMatch(in: collapsed, range: NSRange(collapsed.startIndex..., in: collapsed)),
          let firstRow = lineStarts.lastIndex(where: { $0 < header.range.upperBound }).map({ $0 + 1 }) else { return nil }
    var count = 0
    for line in lines.dropFirst(firstRow) {
        let lower = line.lowercased()
        if endOfTableMarkers.contains(where: lower.contains) { break }
        if headerDateWords.contains(where: lower.contains) { continue }
        count += dateTokenCount(in: line)
    }
    return count
}

/// Date tokens on one line, minus those that form a "date TO date" (or "date - date") range.
private func dateTokenCount(in line: String) -> Int {
    let matches = dateTokenPattern.matches(in: line, range: NSRange(line.startIndex..., in: line))
    var count = matches.count, i = 0
    while i + 1 < matches.count {
        let between = (Range(NSRange(location: matches[i].range.upperBound,
                                     length: matches[i + 1].range.location - matches[i].range.upperBound), in: line))
            .map { line[$0].trimmingCharacters(in: .whitespaces).lowercased() }
        if let between, ["to", "-", "\u{2013}", "\u{2014}"].contains(between) { count -= 2; i += 2 } else { i += 1 }
    }
    return count
}
