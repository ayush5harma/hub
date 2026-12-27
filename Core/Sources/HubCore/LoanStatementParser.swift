import Foundation

public enum LoanStatementError: Error, Equatable, LocalizedError {
    case unknownLayout
    case notALoan
    case statementDateMissing
    case periodMissing
    case noRows
    /// The spreadsheet's row number and the column that could not be read.
    case unreadable(row: Int, column: String)
    case outsidePeriod(row: Int, date: String)
    case balanceBreak(row: Int, date: String)
    /// The last four digits Hub has, and the statement's.
    case otherAccount(expected: String, found: String)
    case olderThanHub
    case noLoan

    public var errorDescription: String? {
        switch self {
        case .unknownLayout: "No row with the headings Post Date, Transaction Description, Debit, Credit and Balance. Is this the loan account statement?"
        case .notALoan: "No row in this statement shows money owed. Is it the loan account statement, not another account's?"
        case .statementDateMissing: "The statement's date could not be read."
        case .periodMissing: "The statement period could not be read."
        case .noRows: "The statement has no transactions."
        case .unreadable(let row, let column): "Row \(row): the \(column) could not be read."
        case .outsidePeriod(let row, let date): "Row \(row): \(LoanStatementText.day(date)) is outside the statement period."
        case .balanceBreak(let row, let date):
            "Row \(row) (\(LoanStatementText.day(date))): the balance does not follow from the row before. Nothing was saved."
        case .otherAccount(let expected, let found):
            "This statement is for the account ending \(found), but Hub's loan account ends \(expected). Nothing was saved."
        case .olderThanHub: "This statement is older than what Hub has. Nothing was saved."
        case .noLoan: "No loan sanction is recorded in this plan."
        }
    }
}

/// One movement of the loan account. Memos and repeated lines are not movements and have no entry.
public struct LoanStatementEntry: Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// Money the bank released.
        case release
        case interest
        case charge
        /// A credit that went wholly to charges; not a repayment of the loan.
        case chargesPaid
        /// A credit towards interest or the loan.
        case payment
    }

    /// The spreadsheet's row number.
    public let row: Int
    public let date: String
    public let kind: Kind
    public let amount: Double
    /// For a payment, the part of `amount` that paid charges still owed.
    public let toCharges: Double
}

/// A loan account statement as read and checked. It carries no name, address, description or full account
/// number: the account is its last four digits, and each movement its date, kind and amount.
public struct LoanStatement: Equatable, Sendable {
    public let accountLast4: String?
    public let statementDate: String
    public let periodFrom: String
    public let periodTo: String
    /// The last row's balance: owed when positive, in credit when negative.
    public let outstanding: Double
    /// Charges in that balance that no credit has paid yet.
    public let unpaidCharges: Double
    public let entries: [LoanStatementEntry]
    /// Rows that did not move the balance.
    public let memoRows: Int
    /// Interest taken back by a credit with no interest line before it in this statement.
    public let reversedBeforeStatement: Double
    /// "yyyy-MM" of each month the statement covers whole, with money owed all of it and no interest line.
    public let monthsWithoutInterest: [String]
}

/// Words Core writes about a loan statement.
enum LoanStatementText {
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    /// "2026-09-29" -> "29 Sep 2026"; anything else unchanged.
    static func day(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return ymd }
        return "\(parts[2]) \(months[parts[1] - 1].prefix(3)) \(parts[0])"
    }

    /// "2026-11" (or a day in it) -> "November 2026".
    static func month(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 2, (1...12).contains(parts[1]) else { return ymd }
        return "\(months[parts[1] - 1]) \(parts[0])"
    }
}

/// Reads the loan account statement the owner's bank exports as .xlsx (layout measured on a real export,
/// 24 Dec 2026: every cell a string, the header block in column A, the table from column B). Columns are
/// found by their headings. The printed balance is the truth: each row must move it by its debit, by its
/// credit, or not at all (the sanction memo, a charge printed twice, a charge demand), and only rows that
/// move it count. The header's "Cleared Balance" is the undrawn part of the sanction and is not read.
/// A failure is a named error; there is no partial result.
public enum LoanStatementParser {
    public static func parse(_ data: Data) throws -> LoanStatement {
        try parse(XLSXReader.firstSheet(data))
    }

    private struct Line {
        let row: Int
        let day: Int
        let words: String
        /// All in paise, so balances are compared exactly. `balance` is positive when owed.
        let debit: Int
        let credit: Int
        let balance: Int
    }

    static func parse(_ sheet: XLSXWorksheet) throws -> LoanStatement {
        guard let headerIndex = sheet.rows.firstIndex(where: { row in
            let names = Set(row.cells.values.map(heading))
            return ["post date", "debit", "credit", "balance"].allSatisfy(names.contains)
                && names.contains { $0.contains("description") }
        }) else { throw LoanStatementError.unknownLayout }
        let header = sheet.rows[headerIndex]
        func column(_ matches: (String) -> Bool) throws -> Int {
            guard let index = header.cells.filter({ matches(heading($0.value)) }).keys.min() else {
                throw LoanStatementError.unknownLayout
            }
            return index
        }
        let dateColumn = try column { $0 == "post date" }
        let wordsColumn = try column { $0.contains("description") }
        let debitColumn = try column { $0 == "debit" }
        let creditColumn = try column { $0 == "credit" }
        let balanceColumn = try column { $0 == "balance" }

        // The header block, one line each: a cell may hold several (bank, branch, address).
        let above = sheet.rows[..<headerIndex].flatMap { row in
            row.cells.sorted { $0.key < $1.key }.flatMap { text($0.value).split(whereSeparator: \.isNewline) }
        }.map { $0.trimmingCharacters(in: .whitespaces) }
        func labelled(_ label: String) -> String? { above.first { $0.lowercased().hasPrefix(label) } }
        let last4 = labelled("account number").flatMap { line -> String? in
            let digits = line.filter { $0.isASCII && $0.isNumber }
            return digits.count >= 4 ? String(digits.suffix(4)) : nil
        }
        guard let statementDay = labelled("statement date").flatMap(statementDate) else {
            throw LoanStatementError.statementDateMissing
        }
        guard let period = labelled("statement of account").flatMap(statementPeriod) else {
            throw LoanStatementError.periodMissing
        }

        var lines: [Line] = []
        for row in sheet.rows[(headerIndex + 1)...] {
            let cell = { (column: Int) in row.cells[column].map(text)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let posted = cell(dateColumn)
            if posted.lowercased() == "post date" { continue }
            guard let day = SavingsStatementParser.day(posted) else {
                // The footer and the spacer rows carry no figures; a row with any is a transaction whose
                // date could not be read, and dropping it would change the totals.
                if [debitColumn, creditColumn, balanceColumn].allSatisfy({ cell($0).isEmpty }) { continue }
                throw LoanStatementError.unreadable(row: row.number, column: "post date")
            }
            guard period.from...period.to ~= day else {
                throw LoanStatementError.outsidePeriod(row: row.number, date: HeldDay.text(day))
            }
            guard let debit = paise(cell(debitColumn)) else { throw LoanStatementError.unreadable(row: row.number, column: "debit") }
            guard let credit = paise(cell(creditColumn)) else { throw LoanStatementError.unreadable(row: row.number, column: "credit") }
            guard let balance = owed(cell(balanceColumn)) else { throw LoanStatementError.unreadable(row: row.number, column: "balance") }
            lines.append(Line(row: row.number, day: day, words: cell(wordsColumn).uppercased(), debit: debit, credit: credit,
                              balance: balance))
        }
        guard !lines.isEmpty else { throw LoanStatementError.noRows }

        var opening = 0
        var previous: Int?
        var movements: [(line: Line, change: Int)] = []
        var memoRows = 0
        for line in lines {
            let before = previous ?? openingBalance(line)
            if previous == nil { opening = before }
            previous = line.balance
            let change = line.balance - before
            if change == 0 {
                memoRows += 1
            } else if (line.credit == 0 && change == line.debit) || (line.debit == 0 && change == -line.credit) {
                movements.append((line, change))
            } else {
                throw LoanStatementError.balanceBreak(row: line.row, date: HeldDay.text(line.day))
            }
        }
        // A savings account in the same layout passes the arithmetic with every balance in credit.
        guard lines.contains(where: { $0.balance > 0 }) else { throw LoanStatementError.notALoan }

        var entries: [LoanStatementEntry] = []
        var chargesOwed = 0, reversedBefore = 0
        func rupees(_ paise: Int) -> Double { Double(paise) / 100 }
        func add(_ line: Line, _ kind: LoanStatementEntry.Kind, _ amount: Int, toCharges: Int = 0) {
            entries.append(LoanStatementEntry(row: line.row, date: HeldDay.text(line.day), kind: kind, amount: rupees(amount),
                                              toCharges: rupees(toCharges)))
        }
        for (line, change) in movements {
            let words = Set(line.words.split { !$0.isLetter }.map(String.init))
            let isInterest = line.words.contains("INTEREST") || words.contains("INT")
            if change > 0 {
                if isInterest {
                    add(line, .interest, change)
                } else if !words.isDisjoint(with: chargeWords) {
                    chargesOwed += change
                    add(line, .charge, change)
                } else {
                    add(line, .release, change)
                }
            } else if isInterest && words.isDisjoint(with: transferWords) {
                // The bank taking interest back, latest first. Money sent in with "int" as its remark says how
                // it came (a transfer), so it stays a payment.
                var left = -change
                for index in entries.indices.reversed() where left > 0 && entries[index].kind == .interest {
                    let amount = Int(saturating: (entries[index].amount * 100).rounded())
                    let taken = min(left, amount)
                    left -= taken
                    let old = entries[index]
                    if taken == amount {
                        entries.remove(at: index)
                    } else {
                        entries[index] = LoanStatementEntry(row: old.row, date: old.date, kind: .interest,
                                                            amount: rupees(amount - taken), toCharges: 0)
                    }
                }
                reversedBefore += left
            } else {
                // Banks apply a credit to charges, then interest, then the loan.
                let credit = -change
                let toCharges = min(credit, chargesOwed)
                chargesOwed -= toCharges
                if toCharges == credit {
                    add(line, .chargesPaid, credit)
                } else {
                    add(line, .payment, credit, toCharges: toCharges)
                }
            }
        }

        let closing = lines[lines.count - 1].balance
        return LoanStatement(
            accountLast4: last4, statementDate: HeldDay.text(statementDay),
            periodFrom: HeldDay.text(period.from), periodTo: HeldDay.text(period.to),
            outstanding: rupees(closing), unpaidCharges: rupees(min(chargesOwed, max(closing, 0))),
            entries: entries, memoRows: memoRows, reversedBeforeStatement: rupees(reversedBefore),
            monthsWithoutInterest: monthsWithoutInterest(lines, opening: opening, from: period.from, to: period.to))
    }

    private static let chargeWords: Set<String> = [
        "CHARGE", "CHARGES", "CHARG", "CHRG", "CHRGS", "CHGS", "GST", "FEE", "FEES", "PENAL", "PENALTY", "CERSAI", "NESL"
    ]
    private static let transferWords: Set<String> = [
        "TRF", "TRANSFER", "UPI", "NEFT", "RTGS", "IMPS", "DEPOSIT", "CASH", "CHQ", "CHEQUE", "ACH", "NACH", "BY"
    ]

    /// What was owed before the first row. A statement may open in the middle of the loan, so this is worked
    /// back from that row; a memo (the sanction, a charge demand) moved nothing.
    private static func openingBalance(_ line: Line) -> Int {
        if line.words.contains("SANCTION") || line.words.contains("DEMAND") { return line.balance }
        let before = line.balance - line.debit + line.credit
        // A debit larger than the balance it left cannot have moved it.
        return before < 0 && line.debit > 0 ? line.balance : before
    }

    private static func monthsWithoutInterest(_ lines: [Line], opening: Int, from: Int, to: Int) -> [String] {
        var missing: [String] = []
        var start = HeldDay.monthStart(from)
        if start < from { start = HeldDay.monthEnd(from) + 1 }
        while HeldDay.monthEnd(start) <= to {
            let end = HeldDay.monthEnd(start)
            let carried = lines.last { $0.day < start }?.balance ?? opening
            let within = lines.filter { $0.day >= start && $0.day <= end }
            let interest = within.contains { line in
                line.debit > 0 && (line.words.contains("INTEREST") || line.words.split { !$0.isLetter }.contains("INT"))
            }
            if carried > 0, within.allSatisfy({ $0.balance > 0 }), !interest { missing.append(HeldDay.monthKey(start)) }
            start = end + 1
        }
        return missing
    }

    // MARK: Cells

    private static func text(_ cell: XLSXCell) -> String {
        switch cell {
        case .text(let text): text
        case .number(let number): String(number)
        }
    }

    private static func heading(_ cell: XLSXCell) -> String {
        text(cell).lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// " 41,25,000.00" in paise; an empty cell is zero. nil for anything else, a negative included.
    private static func paise(_ text: String) -> Int? {
        let cleaned = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty { return 0 }
        // Bounded so that the paise fit an Int and sums of rows cannot overflow.
        guard let value = Double(cleaned), value >= 0, value < 1e12 else { return nil }
        return Int((value * 100).rounded())
    }

    /// "41,25,000.00 DR" is owed, "5.00 CR" is in credit; only zero may come without the suffix.
    private static func owed(_ text: String) -> Int? {
        let upper = text.uppercased()
        let suffix = upper.hasSuffix("DR") ? 1 : upper.hasSuffix("CR") ? -1 : 0
        let figure = suffix == 0 ? upper : String(upper.dropLast(2))
        guard !figure.trimmingCharacters(in: .whitespaces).isEmpty, let value = paise(figure), suffix != 0 || value == 0 else {
            return nil
        }
        return value * suffix
    }

    /// "Statement Date :Thu Dec 24 00:55:19 IST 2026", or a day first date after the colon.
    private static func statementDate(_ line: String) -> Int? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if let day = SavingsStatementParser.day(rest) { return day }
        let words = rest.split(separator: " ").map(String.init)
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let index = words.firstIndex(where: { names.contains($0.lowercased()) }), index + 1 < words.count,
              let year = words.last else { return nil }
        return SavingsStatementParser.day("\(words[index + 1]) \(words[index]) \(year)")
    }

    /// "STATEMENT OF ACCOUNT from 25/09/2026 to 24/12/2026"
    private static func statementPeriod(_ line: String) -> (from: Int, to: Int)? {
        let words = line.split(separator: " ").map(String.init)
        guard let from = words.firstIndex(where: { $0.lowercased() == "from" }), from + 3 < words.count,
              words[from + 2].lowercased() == "to",
              let start = SavingsStatementParser.day(words[from + 1]),
              let end = SavingsStatementParser.day(words[from + 3]), start <= end else { return nil }
        return (start, end)
    }
}
