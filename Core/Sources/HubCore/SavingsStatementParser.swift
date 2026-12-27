import Foundation

public enum SavingsStatementError: Error, Equatable, LocalizedError {
    case headerMissing
    case columnMissing(String)
    case periodMissing
    case totalsMissing
    /// The spreadsheet's row number and the column that could not be read.
    case unreadable(row: Int, column: String)
    case balanceBreak(row: Int)
    case closingMismatch
    case totalsMismatch(String)
    /// "debits" or "credits": the Total row under the transactions disagrees with the rows.
    case footerTotalMismatch(String)
    /// "debits" or "credits": the count under the transactions disagrees with the rows.
    case footerCountMismatch(String)
    case endsBeforeHeldFrom
    case gap(after: String, next: String)

    public var errorDescription: String? {
        switch self {
        case .headerMissing: "No row with the headings Transaction Date, Value Date and Balance. Is this the savings account statement?"
        case .columnMissing(let name): "The statement has no \(name) column."
        case .periodMissing: "The statement period could not be read."
        case .totalsMissing: "The opening balance, total debit, total credit and closing balance could not be found."
        case .unreadable(let row, let column): "Row \(row): the \(column) could not be read."
        case .balanceBreak(let row): "Row \(row): the balance does not follow from the row before. Nothing was saved."
        case .closingMismatch: "The last balance is not the statement's closing balance. Nothing was saved."
        case .totalsMismatch(let what): "The \(what) do not add up to the statement's total. Nothing was saved."
        case .footerTotalMismatch(let what): "The \(what) do not add up to the Total row under the transactions. Nothing was saved."
        case .footerCountMismatch(let what): "The number of \(what) is not the count under the transactions. Nothing was saved."
        case .endsBeforeHeldFrom: "The statement ends before the money came in."
        case .gap(let after, let next):
            "There is a gap between the statements: one ends \(after) and the other starts \(next). Import the statement for the days between."
        }
    }
}

/// A savings account statement as read and checked, before only the held-money window is kept.
public struct SavingsStatement: Equatable, Sendable {
    public let accountLast4: String?
    public let periodFrom: String
    public let periodTo: String
    public let openingBalance: Double
    public let closingBalance: Double
    public let totalDebit: Double
    public let totalCredit: Double
    public let transactionCount: Int
    /// By value date.
    public let interestCredits: [HeldMoneyCredit]
    /// The value-dated closing balance from `periodFrom` and on each later date it changed.
    public let balances: [HeldMoneyBalance]
    /// Every transaction, for the tax working's other narrations; never stored (it holds payees).
    let lines: [Line]

    struct Line: Equatable, Sendable {
        let row: Int
        /// Days since 1970: when the bank posted it, and the value date.
        let posted: Int, value: Int
        let debit: Double, credit: Double, balance: Double
        /// The particulars as `SheetText.compact` writes them.
        let words: String
        var isInterest: Bool { credit > 0 && words.contains("INTERESTCREDIT") }
    }

    /// What an entry keeps: from the first day of the held-from month (or the statement's start, if later) to
    /// the statement's end, starting with the balance in force on that first day. Particulars and payees are
    /// not carried over.
    public func kept(heldFrom: String, importedOn: String) throws -> HeldMoneyStatement {
        guard let held = HeldDay.number(heldFrom), let from = HeldDay.number(periodFrom), let to = HeldDay.number(periodTo) else {
            throw SavingsStatementError.periodMissing
        }
        let windowStart = HeldDay.monthStart(held)
        guard to >= windowStart else { throw SavingsStatementError.endsBeforeHeldFrom }
        let first = max(from, windowStart)
        let day = { (text: String) in HeldDay.number(text) ?? .min }
        let inForce = balances.last { day($0.date) <= first }?.balance ?? openingBalance
        return HeldMoneyStatement(
            importedOn: importedOn, periodFrom: HeldDay.text(first), periodTo: periodTo, accountLast4: accountLast4,
            balances: [HeldMoneyBalance(date: HeldDay.text(first), balance: inForce)] + balances.filter { day($0.date) > first },
            interestCredits: interestCredits.filter { day($0.date) >= first })
    }
}

/// Reads the savings statement the owner's bank exports as .xlsx. Columns are found
/// by their headings, never by position, and the whole statement is checked before anything is returned:
/// every balance follows from the one before within a paisa, the last is the closing balance, and the debits
/// and credits add up to the stated totals, and to the Total row and counts under the table when the bank
/// writes them. A failure is a named error; there is no partial result.
public enum SavingsStatementParser {
    static let tolerance = 0.01 + 1e-6

    public static func parse(_ data: Data) throws -> SavingsStatement {
        try parse(XLSXReader.firstSheet(data))
    }

    static func parse(_ sheet: XLSXWorksheet) throws -> SavingsStatement {
        guard let headerIndex = sheet.rows.firstIndex(where: { row in
            let names = row.cells.values.compactMap(heading)
            return ["transaction date", "value date", "balance"].allSatisfy { wanted in names.contains { $0.hasPrefix(wanted) } }
        }) else { throw SavingsStatementError.headerMissing }
        let header = sheet.rows[headerIndex]
        func column(_ name: String, _ prefixes: [String]) throws -> Int {
            let match = header.cells.filter { _, cell in heading(cell).map { text in prefixes.contains { text.hasPrefix($0) } } ?? false }
            guard let index = match.keys.min() else { throw SavingsStatementError.columnMissing(name) }
            return index
        }
        let posted = try column("Transaction Date", ["transaction date"])
        let valued = try column("Value Date", ["value date"])
        let particulars = try column("Particulars", ["particulars", "description", "narration"])
        let debitColumn = try column("Debit", ["debit", "withdrawal"])
        let creditColumn = try column("Credit", ["credit", "deposit"])
        let balanceColumn = try column("Balance", ["balance"])

        let above = Array(sheet.rows[..<headerIndex])
        let period = try statementPeriod(sheet.rows)
        let totals = try totalsBlock(sheet.rows)
        let last4 = labelled(above, "account number").flatMap { text -> String? in
            let digits = text.filter(\.isASCII).filter(\.isNumber)
            return digits.count >= 4 ? String(digits.suffix(4)) : nil
        }

        var lines: [SavingsStatement.Line] = []
        var footer: [XLSXWorksheet.Row] = []
        for index in (headerIndex + 1)..<sheet.rows.count {
            let row = sheet.rows[index]
            guard let postedDay = day(row.cells[posted]) else {
                if !lines.isEmpty, isEmpty(row.cells[balanceColumn]) {
                    // The bank's export (measured 7 Dec 2026) writes under the last transaction two empty rows,
                    // a "Total" row with the debit and credit totals but no balance, the two counts and "End of
                    // the Statement". A row with no date and no balance ends the table, whatever else it
                    // carries; one with a balance is a transaction whose date could not be read.
                    footer = Array(sheet.rows[index...])
                    break
                }
                if lines.isEmpty, [debitColumn, creditColumn, balanceColumn].allSatisfy({ isEmpty(row.cells[$0]) }) { continue }
                throw SavingsStatementError.unreadable(row: row.number, column: "transaction date")
            }
            guard let value = day(row.cells[valued]) else { throw SavingsStatementError.unreadable(row: row.number, column: "value date") }
            guard let debit = amount(row.cells[debitColumn], emptyAs: 0) else { throw SavingsStatementError.unreadable(row: row.number, column: "debit") }
            guard let credit = amount(row.cells[creditColumn], emptyAs: 0) else { throw SavingsStatementError.unreadable(row: row.number, column: "credit") }
            guard let balance = amount(row.cells[balanceColumn], emptyAs: nil) else {
                throw SavingsStatementError.unreadable(row: row.number, column: "balance")
            }
            lines.append(SavingsStatement.Line(row: row.number, posted: postedDay, value: value, debit: debit, credit: credit,
                                               balance: balance, words: SheetText.compact(row.cells[particulars])))
        }

        var previous = totals.opening
        for line in lines {
            guard abs(previous - line.debit + line.credit - line.balance) <= tolerance else {
                throw SavingsStatementError.balanceBreak(row: line.row)
            }
            previous = line.balance
        }
        guard abs(previous - totals.closing) <= tolerance else { throw SavingsStatementError.closingMismatch }
        guard abs(lines.reduce(0) { $0 + $1.debit } - totals.debit) <= tolerance else { throw SavingsStatementError.totalsMismatch("debits") }
        guard abs(lines.reduce(0) { $0 + $1.credit } - totals.credit) <= tolerance else { throw SavingsStatementError.totalsMismatch("credits") }
        try checkFooter(footer, debits: lines.map(\.debit), credits: lines.map(\.credit), debitColumn: debitColumn, creditColumn: creditColumn)

        // Interest is earned on the value-dated balance, so the kept balances follow value dates: an entry
        // valued before the period counts from its first day.
        var net: [Int: Double] = [:]
        for line in lines { net[max(line.value, period.from), default: 0] += line.credit - line.debit }
        var running = totals.opening
        var balances: [HeldMoneyBalance] = []
        for day in net.keys.sorted() {
            running = ((running + net[day]!) * 100).rounded() / 100
            if day == period.from || abs(net[day]!) > 1e-9 { balances.append(HeldMoneyBalance(date: HeldDay.text(day), balance: running)) }
        }
        if balances.first?.date != HeldDay.text(period.from) {
            balances.insert(HeldMoneyBalance(date: HeldDay.text(period.from), balance: totals.opening), at: 0)
        }
        return SavingsStatement(
            accountLast4: last4, periodFrom: HeldDay.text(period.from), periodTo: HeldDay.text(period.to),
            openingBalance: totals.opening, closingBalance: totals.closing, totalDebit: totals.debit, totalCredit: totals.credit,
            transactionCount: lines.count,
            interestCredits: lines.filter(\.isInterest).map { HeldMoneyCredit(date: HeldDay.text($0.value), amount: $0.credit) },
            balances: balances, lines: lines)
    }

    // MARK: Cells

    private static func heading(_ cell: XLSXCell) -> String? {
        guard case .text(let text) = cell else { return nil }
        return text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func text(_ cell: XLSXCell?) -> String? {
        switch cell {
        case .text(let text): text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An account number kept as a number cell must not read as "10099912345.0": its last four digits would
        // come out one place off.
        case .number(let number): SheetText.plain(number)
        case nil: nil
        }
    }

    private static func isEmpty(_ cell: XLSXCell?) -> Bool { (text(cell) ?? "").isEmpty }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "01-Apr-2026" as the bank writes it; "01/04/2026" and an Excel date serial are read too.
    static func day(_ cell: XLSXCell?) -> Int? {
        switch cell {
        case .number(let serial) where serial >= 1 && serial < 2_958_466:
            // Serial 25,569 is 1 January 1970.
            return Int(serial.rounded(.down)) - 25_569
        case .text(let text):
            return day(text)
        default:
            return nil
        }
    }

    static func day(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(whereSeparator: { "-/ ".contains($0) })
        guard parts.count == 3, let dayNumber = Int(parts[0]), let year = Int(parts[2]), parts[2].count == 4 else { return nil }
        let month = Int(parts[1]) ?? months.firstIndex(of: parts[1].prefix(3).lowercased()).map { $0 + 1 }
        // Bounded before formatting: %02d keeps an Int's low 32 bits, so 4294967297 read as day 1. HeldDay then
        // refuses a day the month does not have.
        guard let month, (1...12).contains(month), (1...31).contains(dayNumber), (1900...2100).contains(year) else { return nil }
        return HeldDay.number(String(format: "%04d-%02d-%02d", year, month, dayNumber))
    }

    /// A number cell, or text such as "1,234.50"; `emptyAs` for an empty cell (nil makes it unreadable).
    private static func amount(_ cell: XLSXCell?, emptyAs empty: Double?) -> Double? {
        switch cell {
        case .number(let number): return number.isFinite ? number : nil
        case .text(let text):
            let cleaned = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₹", with: "")
                .replacingOccurrences(of: "INR", with: "").trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty || cleaned == "-" { return empty }
            return Double(cleaned).flatMap { $0.isFinite ? $0 : nil }
        case nil: return empty
        }
    }

    // MARK: Blocks around the table

    /// The block under the transactions, when the bank writes one: a "Total" row with the debit and credit
    /// totals (with float noise, such as 12345.340000002), then "Total number of Debits" and "Total number of
    /// Credits". Each figure present must agree with the rows read; an absent one is not required.
    private static func checkFooter(_ rows: [XLSXWorksheet.Row], debits: [Double], credits: [Double],
                                    debitColumn: Int, creditColumn: Int) throws {
        let sides: [(name: String, column: Int, amounts: [Double])] = [("debits", debitColumn, debits), ("credits", creditColumn, credits)]
        if let total = rows.first(where: { row in row.cells.values.contains { ["total", "total:"].contains(heading($0) ?? "") } }) {
            for side in sides {
                guard let stated = amount(total.cells[side.column], emptyAs: 0),
                      abs(stated - side.amounts.reduce(0, +)) <= tolerance else {
                    throw SavingsStatementError.footerTotalMismatch(side.name)
                }
            }
        }
        for side in sides {
            guard let stated = labelled(rows, "total number of \(side.name)") else { continue }
            guard Double(stated) == Double(side.amounts.filter { $0 > 0 }.count) else {
                throw SavingsStatementError.footerCountMismatch(side.name)
            }
        }
    }

    /// The value of a "LABEL" cell: after a colon in the same cell, else the next filled cell to its right.
    private static func labelled(_ rows: [XLSXWorksheet.Row], _ label: String) -> String? {
        for row in rows {
            for column in row.cells.keys.sorted() {
                guard let found = text(row.cells[column]), found.lowercased().hasPrefix(label) else { continue }
                if let colon = found.firstIndex(of: ":") {
                    let rest = found[found.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { return rest }
                }
                if let next = row.cells.keys.sorted().first(where: { $0 > column && !isEmpty(row.cells[$0]) }) {
                    return text(row.cells[next])
                }
            }
        }
        return nil
    }

    private static func statementPeriod(_ rows: [XLSXWorksheet.Row]) throws -> (from: Int, to: Int) {
        guard let text = labelled(rows, "statement period") else { throw SavingsStatementError.periodMissing }
        let parts = text.components(separatedBy: " ").filter { !$0.isEmpty }
        guard let to = parts.firstIndex(where: { $0.lowercased() == "to" }),
              let from = day(parts[..<to].joined(separator: " ")), let end = day(parts[(to + 1)...].joined(separator: " ")),
              from <= end else { throw SavingsStatementError.periodMissing }
        return (from, end)
    }

    /// "Opening Balance / Total Debit / Total Credit / Closing Balance" labels in one row, values in the next.
    private static func totalsBlock(_ rows: [XLSXWorksheet.Row]) throws -> (opening: Double, debit: Double, credit: Double, closing: Double) {
        let labels = ["opening balance", "total debit", "total credit", "closing balance"]
        for (index, row) in rows.enumerated() where index + 1 < rows.count {
            var columns: [Int] = []
            for label in labels {
                guard let column = row.cells.first(where: { heading($0.value)?.hasPrefix(label) ?? false })?.key else { break }
                columns.append(column)
            }
            guard columns.count == labels.count else { continue }
            let values = rows[index + 1]
            // The reader numbers rows up to 1,048,576, but a worksheet built any other way could hold Int.max.
            guard row.number < Int.max, values.number == row.number + 1 else { throw SavingsStatementError.totalsMissing }
            let amounts = columns.compactMap { amount(values.cells[$0], emptyAs: nil) }
            guard amounts.count == labels.count else { throw SavingsStatementError.totalsMissing }
            return (amounts[0], amounts[1], amounts[2], amounts[3])
        }
        throw SavingsStatementError.totalsMissing
    }
}

extension HeldMoneyStatement {
    /// A later import joined to what is kept: the newer statement wins on the dates both cover, and either
    /// may extend the other at its start or end. Statements that leave days between them uncovered are
    /// refused, since those days' balances would be guessed.
    public func merged(with newer: HeldMoneyStatement) throws -> HeldMoneyStatement {
        guard let a = HeldDay.number(periodFrom), let b = HeldDay.number(periodTo),
              let c = HeldDay.number(newer.periodFrom), let d = HeldDay.number(newer.periodTo) else {
            throw SavingsStatementError.periodMissing
        }
        if c > b + 1 { throw SavingsStatementError.gap(after: periodTo, next: newer.periodFrom) }
        if a > d + 1 { throw SavingsStatementError.gap(after: newer.periodTo, next: periodFrom) }
        let day = { (text: String) in HeldDay.number(text) ?? .min }
        var kept = balances.filter { day($0.date) < c } + newer.balances
        if d < b {
            // This statement runs on past the newer one: its days after the newer end continue from the
            // balance in force on the first of them.
            if let inForce = balances.last(where: { day($0.date) <= d + 1 }) {
                kept.append(HeldMoneyBalance(date: HeldDay.text(d + 1), balance: inForce.balance))
            }
            kept += balances.filter { day($0.date) > d + 1 }
        }
        let credits = (interestCredits.filter { day($0.date) < c || day($0.date) > d } + newer.interestCredits)
            .sorted { day($0.date) < day($1.date) }
        return HeldMoneyStatement(
            importedOn: newer.importedOn, periodFrom: HeldDay.text(min(a, c)), periodTo: HeldDay.text(max(b, d)),
            accountLast4: newer.accountLast4 ?? accountLast4,
            balances: kept.sorted { day($0.date) < day($1.date) }, interestCredits: credits)
    }
}
