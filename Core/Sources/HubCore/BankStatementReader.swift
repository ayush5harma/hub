import Foundation

/// A dated sum read from a bank statement or a broker's report.
public struct BankDatedAmount: Equatable, Sendable {
    /// yyyy-MM-dd.
    public var date: String
    public var amount: Double
    public init(date: String, amount: Double) {
        self.date = date; self.amount = amount
    }
}

public enum BankName: String, Codable, Sendable { case sbi, idfcFirst, indusInd }

/// What the tax working takes from a statement. Payees and particulars are not carried over, and of the account
/// number only the last four digits.
public struct BankStatementSummary: Equatable, Sendable {
    public let bank: BankName
    public let accountLast4: String
    public let periodFrom: String, periodTo: String
    public let closingBalance: Double
    public let savingsInterest: [BankDatedAmount]
    /// Gross of any tax the bank kept back.
    public let depositInterest: [BankDatedAmount]
    public let taxPayments: [BankDatedAmount]
    /// Best effort, from SBI's company dividend mandates only.
    public let dividends: [BankDatedAmount]
    public let rows: Int
    /// The tax the bank kept back from deposit interest, the owner's own credit. IndusInd only: its narration
    /// is the one that states it.
    public let depositTaxWithheld: [BankDatedAmount]
    /// IDFC FIRST only: the statement as the held-money working reads it, so one file is read once and both
    /// agree. It holds payees, so it is used and never stored.
    public let savingsStatement: SavingsStatement?

    public init(bank: BankName, accountLast4: String, periodFrom: String, periodTo: String, closingBalance: Double,
                savingsInterest: [BankDatedAmount], depositInterest: [BankDatedAmount], taxPayments: [BankDatedAmount],
                dividends: [BankDatedAmount], rows: Int, depositTaxWithheld: [BankDatedAmount] = [],
                savingsStatement: SavingsStatement? = nil) {
        self.bank = bank; self.accountLast4 = accountLast4; self.periodFrom = periodFrom; self.periodTo = periodTo
        self.closingBalance = closingBalance; self.savingsInterest = savingsInterest; self.depositInterest = depositInterest
        self.taxPayments = taxPayments; self.dividends = dividends; self.rows = rows
        self.depositTaxWithheld = depositTaxWithheld; self.savingsStatement = savingsStatement
    }
}

/// Why an SBI or IndusInd statement, or a file that is neither of the three, was refused. An IDFC FIRST
/// statement that does not hold together throws `SavingsStatementError`.
public enum BankStatementError: Error, Equatable, LocalizedError {
    case unknownBank
    case missing(String)
    /// The spreadsheet's row number and the column that could not be read.
    case unreadable(row: Int, column: String)
    case balanceBreak(row: Int)
    case closingMismatch
    /// "debits" or "credits".
    case totalsMismatch(String)
    case countMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .unknownBank: "This is not a statement from SBI, IDFC FIRST or IndusInd that this app can read."
        case .missing(let what): "The statement's \(what) could not be found."
        case .unreadable(let row, let column): "Row \(row): the \(column) could not be read."
        case .balanceBreak(let row): "Row \(row): the balance does not follow from the row before. Nothing was saved."
        case .closingMismatch: "The last balance is not the statement's closing balance. Nothing was saved."
        case .totalsMismatch(let what): "The \(what) do not add up to the statement's total. Nothing was saved."
        case .countMismatch(let what): "The number of \(what) is not the count the statement gives. Nothing was saved."
        }
    }
}

/// Reads the statements of the three banks Hub knows. The bank is told from the
/// column headings, never the file name. Every row's balance must follow from the row before; a statement that
/// states totals must agree with them. A failure is a named error and there is no partial result.
public enum BankStatementReader {
    public static func read(_ data: Data) throws -> BankStatementSummary {
        guard let found = recognise(try XLSXReader.sheets(data)) else { throw BankStatementError.unknownBank }
        return switch found.bank {
        case .idfcFirst: try idfc(found.sheet)
        case .indusInd: try indusInd(found.sheet, header: found.header)
        case .sbi: try sbi(found.sheet, header: found.header)
        }
    }

    /// The first row that is one of the three banks' column headings, on whichever sheet it is.
    static func recognise(_ sheets: [(name: String, sheet: XLSXWorksheet)]) -> (bank: BankName, sheet: XLSXWorksheet, header: Int)? {
        for (_, sheet) in sheets {
            for (index, row) in sheet.rows.enumerated() {
                let keys = Set(row.cells.values.map(SheetText.key))
                func has(_ prefixes: String...) -> Bool { prefixes.allSatisfy { prefix in keys.contains { $0.hasPrefix(prefix) } } }
                if has("transactiondate", "valuedate", "balance") { return (.idfcFirst, sheet, index) }
                if has("srno", "description", "balance"), keys.contains("date") { return (.indusInd, sheet, index) }
                if has("details", "debit", "credit", "balance"), keys.contains("date") { return (.sbi, sheet, index) }
            }
        }
        return nil
    }

    // MARK: IDFC FIRST

    /// `SavingsStatementParser` reads and checks it, as it does for held money.
    private static func idfc(_ sheet: XLSXWorksheet) throws -> BankStatementSummary {
        let statement = try SavingsStatementParser.parse(sheet)
        guard let last4 = statement.accountLast4 else { throw BankStatementError.missing("account number") }
        return BankStatementSummary(
            bank: .idfcFirst, accountLast4: last4, periodFrom: statement.periodFrom, periodTo: statement.periodTo,
            closingBalance: statement.closingBalance,
            savingsInterest: dated(statement.lines.filter(\.isInterest).map { ($0.value, $0.credit) }),
            depositInterest: [],
            taxPayments: dated(statement.lines.filter { isTaxPayment($0.words, debit: $0.debit) }.map { ($0.posted, $0.debit) }),
            dividends: [], rows: statement.transactionCount, savingsStatement: statement)
    }

    // MARK: SBI

    private static func sbi(_ sheet: XLSXWorksheet, header: Int) throws -> BankStatementSummary {
        let columns = try Columns(sheet.rows[header], words: "details")
        let above = sheet.rows[..<header]
        let last4 = try accountLast4(above)
        let period = try period(above, label: "statementfrom")

        let below = sheet.rows[(header + 1)...]
        guard let labels = below.firstIndex(where: { row in
            let keys = row.cells.values.map(SheetText.key)
            return keys.contains { $0.hasPrefix("broughtforward") } && keys.contains { $0.hasPrefix("closingbalance") }
        }) else { throw BankStatementError.missing("statement summary") }
        let summary = try summaryBlock(sheet.rows, labels: labels)
        // "Statement Summary" heads the block, above its labels.
        let end = below.firstIndex { row in row.cells.values.contains { SheetText.key($0).hasPrefix("statementsummary") } } ?? labels

        let lines = try table(sheet.rows[(header + 1)..<max(header + 1, min(end, labels))], columns: columns)
        try chain(lines, from: summary.opening)
        guard abs((lines.last?.balance ?? summary.opening) - summary.closing) <= SavingsStatementParser.tolerance else {
            throw BankStatementError.closingMismatch
        }
        for (name, amounts, total, count) in [("debits", lines.map(\.debit), summary.debits, summary.debitCount),
                                              ("credits", lines.map(\.credit), summary.credits, summary.creditCount)] {
            guard abs(amounts.reduce(0, +) - total) <= SavingsStatementParser.tolerance else { throw BankStatementError.totalsMismatch(name) }
            guard amounts.filter({ $0 > 0 }).count == count else { throw BankStatementError.countMismatch(name) }
        }

        func credits(_ matches: (String) -> Bool) -> [BankDatedAmount] {
            dated(lines.filter { $0.credit > 0 && matches($0.words) }.map { ($0.day, $0.credit) })
        }
        return BankStatementSummary(
            bank: .sbi, accountLast4: last4, periodFrom: period.from, periodTo: period.to, closingBalance: summary.closing,
            savingsInterest: credits { $0.contains("INTERESTCREDIT") },
            depositInterest: credits { $0.contains("DEPTFRINTTRFFRM") },
            taxPayments: dated(lines.filter { isTaxPayment($0.words, debit: $0.debit) }.map { ($0.day, $0.debit) }),
            dividends: credits { $0.contains("ACHCR") && $0.contains("DIV") },
            rows: lines.count)
    }

    private struct Summary {
        let opening: Double, debitCount: Int, creditCount: Int, debits: Double, credits: Double, closing: Double
    }

    /// The labels in one row and the values in the next filled one, matched in order: merged cells can leave a
    /// value a column away from its label.
    private static func summaryBlock(_ rows: [XLSXWorksheet.Row], labels: Int) throws -> Summary {
        let missing = BankStatementError.missing("statement summary")
        func filled(_ row: XLSXWorksheet.Row) -> [XLSXCell] {
            row.cells.keys.sorted().compactMap { row.cells[$0] }.filter { !SheetText.flat($0).isEmpty }
        }
        let names = filled(rows[labels]).map(SheetText.key)
        guard let values = rows[(labels + 1)...].lazy.map(filled).first(where: { !$0.isEmpty }), values.count == names.count else {
            throw missing
        }
        func value(_ label: String) throws -> Double {
            guard let index = names.firstIndex(where: { $0.hasPrefix(label) }), let amount = SheetText.amount(values[index], emptyAs: nil) else {
                throw missing
            }
            return amount
        }
        func count(_ label: String) throws -> Int {
            guard let count = Int(exactly: try value(label)) else { throw missing }
            return count
        }
        return Summary(opening: try value("broughtforward"), debitCount: try count("drcount"), creditCount: try count("crcount"),
                       debits: try value("totaldebits"), credits: try value("totalcredits"), closing: try value("closingbalance"))
    }

    // MARK: IndusInd

    private static func indusInd(_ sheet: XLSXWorksheet, header: Int) throws -> BankStatementSummary {
        let columns = try Columns(sheet.rows[header], words: "description")
        let above = sheet.rows[..<header]
        let last4 = try accountLast4(above)
        let period = try period(above, label: "transactionfrom")
        // Newest first in the file.
        let lines = Array(try table(sheet.rows[(header + 1)...], columns: columns).reversed())
        // No closing balance is stated: the newest row's is it.
        guard let oldest = lines.first, let newest = lines.last else { throw BankStatementError.missing("transactions") }
        try chain(lines, from: oldest.balance + oldest.debit - oldest.credit)

        var deposits: [(Int, Double)] = [], withheld: [(Int, Double)] = []
        for line in lines where line.credit > 0 {
            // "Int:1764.00 and TAX:0.00.[<deposit account>]": the figure before tax. The credit may be net of it,
            // or carry the deposit's principal too, so it is not the interest.
            guard let start = line.words.range(of: "INT:"), let stop = line.words.range(of: "ANDTAX:"), start.upperBound <= stop.lowerBound else {
                continue
            }
            let figure = line.words[start.upperBound..<stop.lowerBound]
            guard let gross = SheetText.amount(.text(String(figure)), emptyAs: nil), gross >= 0 else {
                throw BankStatementError.unreadable(row: line.row, column: "description")
            }
            deposits.append((line.day, gross))
            // "TAX:176.00.[": the figure ends where the deposit account's bracket begins.
            guard let kept = line.words[stop.upperBound...].prefixMatch(of: #/[0-9][0-9,]*(\.[0-9]{1,2})?/#),
                  let tax = SheetText.amount(.text(String(kept.0)), emptyAs: nil) else {
                throw BankStatementError.unreadable(row: line.row, column: "description")
            }
            if tax > 0 { withheld.append((line.day, tax)) }
        }
        return BankStatementSummary(
            bank: .indusInd, accountLast4: last4, periodFrom: period.from, periodTo: period.to, closingBalance: newest.balance,
            savingsInterest: dated(lines.filter { $0.credit > 0 && $0.words.contains(":INT.PD:") }.map { ($0.day, $0.credit) }),
            depositInterest: dated(deposits),
            taxPayments: dated(lines.filter { isTaxPayment($0.words, debit: $0.debit) }.map { ($0.day, $0.debit) }),
            dividends: [], rows: lines.count, depositTaxWithheld: dated(withheld))
    }

    // MARK: Shared by SBI and IndusInd

    private struct Line {
        let row: Int, day: Int
        let debit: Double, credit: Double, balance: Double
        let words: String
    }

    private struct Columns {
        let date: Int, words: Int, debit: Int, credit: Int, balance: Int

        init(_ header: XLSXWorksheet.Row, words name: String) throws {
            func column(_ prefix: String) throws -> Int {
                guard let index = header.cells.filter({ SheetText.key($0.value).hasPrefix(prefix) }).keys.min() else {
                    throw BankStatementError.missing("\(prefix) column")
                }
                return index
            }
            date = try column("date")
            words = try column(name)
            debit = try column("debit")
            credit = try column("credit")
            balance = try column("balance")
        }
    }

    /// The rows under the heading, in file order. A row with no date and no figures is text around the table
    /// (a blank, a page heading, a notice); one with figures and no date is a transaction that cannot be read.
    private static func table(_ rows: ArraySlice<XLSXWorksheet.Row>, columns: Columns) throws -> [Line] {
        var lines: [Line] = []
        for row in rows {
            guard let day = SheetText.day(row.cells[columns.date]) else {
                let figures = [columns.debit, columns.credit, columns.balance].contains { !SheetText.isBlank(row.cells[$0]) }
                // A heading repeated at a page break has words where the figures go.
                let heading = SheetText.key(row.cells[columns.date]) == "date"
                if figures, !heading { throw BankStatementError.unreadable(row: row.number, column: "date") }
                continue
            }
            func amount(_ column: Int, _ name: String, emptyAs empty: Double?) throws -> Double {
                guard let amount = SheetText.amount(row.cells[column], emptyAs: empty) else {
                    throw BankStatementError.unreadable(row: row.number, column: name)
                }
                return amount
            }
            lines.append(Line(row: row.number, day: day, debit: try amount(columns.debit, "debit", emptyAs: 0),
                              credit: try amount(columns.credit, "credit", emptyAs: 0),
                              balance: try amount(columns.balance, "balance", emptyAs: nil),
                              words: SheetText.compact(row.cells[columns.words])))
        }
        return lines
    }

    /// Oldest first: each balance is the one before, less the debit, plus the credit.
    private static func chain(_ lines: [Line], from opening: Double) throws {
        var previous = opening
        for line in lines {
            guard abs(previous - line.debit + line.credit - line.balance) <= SavingsStatementParser.tolerance else {
                throw BankStatementError.balanceBreak(row: line.row)
            }
            previous = line.balance
        }
    }

    private static func accountLast4(_ rows: ArraySlice<XLSXWorksheet.Row>) throws -> String {
        let digits = SheetText.labelled(rows, "accountnumber")?.filter(\.isASCII).filter(\.isNumber) ?? ""
        guard digits.count >= 4 else { throw BankStatementError.missing("account number") }
        return String(digits.suffix(4))
    }

    /// "01-04-2026 to 25-12-2026", "01 December 2025 TO 25 December 2026".
    private static func period(_ rows: ArraySlice<XLSXWorksheet.Row>, label: String) throws -> (from: String, to: String) {
        guard let words = SheetText.labelled(rows, label)?.split(separator: " "),
              let to = words.firstIndex(where: { $0.lowercased() == "to" }),
              let from = SheetText.day(words[..<to].joined(separator: " ")),
              let end = SheetText.day(words[(to + 1)...].joined(separator: " ")), from <= end else {
            throw BankStatementError.missing("statement period")
        }
        return (HeldDay.text(from), HeldDay.text(end))
    }

    /// Money paid to the government: the income tax department is the only payee these name.
    private static func isTaxPayment(_ words: String, debit: Double) -> Bool {
        debit > 0 && (words.contains("CBDT") || words.contains("CENTRALBOARDOFDIRECTT"))
    }

    private static func dated(_ amounts: [(day: Int, amount: Double)]) -> [BankDatedAmount] {
        amounts.sorted { $0.day < $1.day }.map { BankDatedAmount(date: HeldDay.text($0.day), amount: $0.amount) }
    }
}

/// Cell text and figures as banks and brokers write them. Banks wrap long text inside a cell, breaking words in
/// the middle, so nothing is matched before line breaks are removed.
enum SheetText {
    /// A number cell without the ".0" Swift puts on a whole Double.
    static func plain(_ number: Double) -> String {
        Int(exactly: number).map { String($0) } ?? String(number)
    }

    /// Line breaks (also Excel's `_x000D_` escape for them) removed, runs of spaces made one, ends trimmed.
    static func flat(_ text: String) -> String {
        var joined = text.replacingOccurrences(of: "_x000D_", with: "\n").replacingOccurrences(of: "_x000A_", with: "\n")
        joined.unicodeScalars.removeAll { CharacterSet.newlines.contains($0) }
        return joined.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func flat(_ cell: XLSXCell?) -> String {
        switch cell {
        case .text(let text): flat(text)
        case .number(let number): plain(number)
        case nil: ""
        }
    }

    /// For matching narrations: capitals with every space gone, as a line break may or may not have replaced one.
    static func compact(_ cell: XLSXCell?) -> String {
        flat(cell).uppercased().filter { !$0.isWhitespace }
    }

    /// For matching headings and labels: lowercase letters and digits only.
    static func key(_ cell: XLSXCell?) -> String {
        flat(cell).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func isBlank(_ cell: XLSXCell?) -> Bool { ["", "-"].contains(flat(cell)) }

    /// "1,20,000.00CR", "2535.00", "388.00DR" (overdrawn, so negative) or a number cell; `emptyAs` for an empty
    /// cell or a dash (nil makes that unreadable).
    static func amount(_ cell: XLSXCell?, emptyAs empty: Double?) -> Double? {
        if case .number(let number) = cell { return number.isFinite ? number : nil }
        if isBlank(cell) { return empty }
        var text = compact(cell).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₹", with: "")
            .replacingOccurrences(of: "INR", with: "").replacingOccurrences(of: "−", with: "-")
        var sign = 1.0
        if text.hasSuffix("CR") {
            text.removeLast(2)
        } else if text.hasSuffix("DR") {
            text.removeLast(2)
            sign = -1
        }
        return Double(text).flatMap { $0.isFinite ? sign * $0 : nil }
    }

    /// Days since 1970 from "25/06/2026", "01-Apr-2026", "2026-10-18", "01 December 2025" or a date serial.
    static func day(_ text: String) -> Int? {
        HeldDay.number(text) ?? SavingsStatementParser.day(text)
    }

    static func day(_ cell: XLSXCell?) -> Int? {
        if case .number = cell { return SavingsStatementParser.day(cell) }
        return day(flat(cell))
    }

    /// The value of a label (given as `key` writes it): after a colon in the same cell, else the next filled
    /// cell to its right.
    static func labelled(_ rows: some Sequence<XLSXWorksheet.Row>, _ label: String) -> String? {
        for row in rows {
            for column in row.cells.keys.sorted() where key(row.cells[column]).hasPrefix(label) {
                let found = flat(row.cells[column])
                if let colon = found.firstIndex(of: ":") {
                    let rest = found[found.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { return rest }
                }
                if let next = row.cells.keys.sorted().first(where: { $0 > column && !flat(row.cells[$0]).isEmpty }) {
                    return flat(row.cells[next])
                }
            }
        }
        return nil
    }
}
