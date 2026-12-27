import Foundation

/// How a gain is taxed: listed equity and equity funds at the equity rates, everything else at slab rates.
public enum BrokerInstrumentClass: String, Codable, Sendable { case equity, other }

/// One instrument's realised gain over a term, by the day of each sale.
public struct BrokerInstrumentGain: Equatable, Sendable {
    public let name: String
    public let isin: String
    /// A guess from the name, for the owner to flip before saving.
    public var instrumentClass: BrokerInstrumentClass
    /// Realised profit (negative for a loss) on each sale date, in the report's order.
    public let sales: [BankDatedAmount]
    public var gain: Double { sales.reduce(0) { $0 + $1.amount } }

    public init(name: String, isin: String, instrumentClass: BrokerInstrumentClass, sales: [BankDatedAmount]) {
        self.name = name; self.isin = isin; self.instrumentClass = instrumentClass; self.sales = sales
    }
}

public struct GrowwCapitalGains: Equatable, Sendable {
    public let periodFrom: String, periodTo: String
    public var shortTerm: [BrokerInstrumentGain]
    public var longTerm: [BrokerInstrumentGain]
    /// Shares bought back by their company: equity, held apart because the summary has no figure for them.
    /// Long term when held more than twelve months.
    public var buybackShortTerm: [BrokerInstrumentGain]
    public var buybackLongTerm: [BrokerInstrumentGain]
    /// Intraday results by day. Not capital gains: speculative business income, taxed at slab rates.
    public let intraday: [BankDatedAmount]
    /// The summary's figure; the report gives no dates for it.
    public let dividends: Double
    /// Trades read.
    public let rows: Int
}

public struct INDmoneyTaxReport: Equatable, Sendable {
    /// "2026-27".
    public let taxYear: String
    /// Taxable gains, negative for a loss. Buybacks count as equity.
    public let equityShortTerm: Double, otherShortTerm: Double, equityLongTerm: Double, otherLongTerm: Double
    public let indianStockDividends: Double, mutualFundDividends: Double
    /// In rupees, as the report converts them.
    public let usDividends: [BankDatedAmount], usTaxWithheld: [BankDatedAmount]
    public var indianDividends: Double { indianStockDividends + mutualFundDividends }
}

public enum BrokerReportError: Error, Equatable, LocalizedError {
    case notThisReport
    case missing(String)
    case unreadable(sheet: String, row: Int, column: String)
    /// What does not add up to the report's own figure.
    case sumMismatch(String)
    case yearsDiffer

    public var errorDescription: String? {
        switch self {
        case .notThisReport: "This is not the broker report this app reads."
        case .missing(let what): "The report's \(what) could not be found."
        case .unreadable(let sheet, let row, let column): "Sheet \(sheet), row \(row): the \(column) could not be read."
        case .sumMismatch(let what): "The \(what) do not add up to the report's total. Nothing was saved."
        case .yearsDiffer: "The report's sheets name different tax years."
        }
    }
}

/// Reads the two broker reports: Groww's capital gains statement for stocks and
/// INDmoney's consolidated tax report. Columns are found by their headings. Each set of rows that the report
/// totals must add up to that figure within a rupee, or nothing is returned. Names and PAN on the reports are
/// not read.
public enum BrokerReports {
    private static let tolerance = 1.0 + 1e-6

    /// Gold, silver, liquid, gilt, bond and debt funds are listed like shares but not taxed like them.
    public static func instrumentClass(named name: String) -> BrokerInstrumentClass {
        let upper = name.uppercased()
        return ["GOLD", "SILVER", "LIQUID", "GILT", "BOND", "DEBT"].contains { upper.contains($0) } ? .other : .equity
    }

    // MARK: Groww

    /// The sections of the Groww statement. The summary gives no figure for buybacks.
    private static let sections: [(title: String, summary: String?, name: String)] = [
        ("intradaytrades", "Intraday P&L", "intraday trades"), ("shorttermtrades", "Short Term P&L", "short term trades"),
        ("longtermtrades", "Long Term P&L", "long term trades"), ("buybacktrades", nil, "buyback trades")
    ]
    private static let buyback = 3

    private struct Trade {
        let name: String, isin: String, sale: BankDatedAmount
        /// Set for a buyback, whose term the report does not say.
        var longTerm = false
    }

    /// The sheet that carries the Groww statement's title, which is how the file is told.
    static func growwSheet(_ sheets: [(name: String, sheet: XLSXWorksheet)]) -> (name: String, sheet: XLSXWorksheet)? {
        sheets.first { sheet in
            sheet.sheet.rows.contains { row in
                row.cells.values.contains { SheetText.key($0).hasPrefix("capitalgainsstatementforstocks") }
            }
        }
    }

    public static func growwCapitalGains(_ data: Data) throws -> GrowwCapitalGains {
        let title = "capitalgainsstatementforstocks"
        guard let found = growwSheet(try XLSXReader.sheets(data)) else { throw BrokerReportError.notThisReport }
        let rows = found.sheet.rows

        let heading = rows.lazy.flatMap { $0.cells.values }.first { SheetText.key($0).hasPrefix(title) }
        let words = SheetText.flat(heading).split(separator: " ")
        guard let start = words.firstIndex(where: { $0.lowercased() == "from" }),
              let to = words[start...].firstIndex(where: { $0.lowercased() == "to" }),
              let from = SheetText.day(words[(start + 1)..<to].joined(separator: " ")),
              let end = SheetText.day(words[(to + 1)...].joined(separator: " ")), from <= end else {
            throw BrokerReportError.missing("statement period")
        }

        /// The row's filled cells, left to right.
        func filled(_ row: XLSXWorksheet.Row) -> [XLSXCell] {
            row.cells.keys.sorted().compactMap { row.cells[$0] }.filter { !SheetText.isBlank($0) }
        }
        func section(_ row: XLSXWorksheet.Row) -> Int? {
            guard let first = filled(row).first else { return nil }
            return sections.firstIndex { $0.title == SheetText.key(first) }
        }
        let above = rows.prefix { section($0) == nil }
        func figure(_ label: String) throws -> Double {
            let key = SheetText.key(.text(label))
            guard let amount = SheetText.labelled(above, key).flatMap({ SheetText.amount(.text($0), emptyAs: nil) }) else {
                throw BrokerReportError.missing(label)
            }
            return amount
        }
        let summaries = try sections.map { try $0.summary.map(figure) }
        let dividends = try figure("Dividends")

        var trades = sections.map { _ in [Trade]() }
        var current: Int?
        var columns: (name: Int, isin: Int, bought: Int, sold: Int, pnl: Int)?
        for row in rows {
            let cells = filled(row)
            guard let first = cells.first else { continue }
            let key = SheetText.key(first)
            func unreadable(_ column: String) -> BrokerReportError { .unreadable(sheet: found.name, row: row.number, column: column) }
            // Everything from the disclaimer on is prose.
            if cells.count == 1, key.hasPrefix("disclaimer") { break }
            if let next = section(row) {
                current = next
                columns = nil
                continue
            }
            // Every section has one heading row. A second one, or one before the first section, means a title
            // this reader does not know, whose rows would be counted as something else.
            if key == "stockname" {
                guard current != nil, columns == nil else { throw unreadable("section title") }
                func column(_ key: String) -> Int? { row.cells.filter { SheetText.key($0.value).hasPrefix(key) }.keys.min() }
                guard let name = column("stockname"), let isin = column("isin"), let bought = column("buydate"),
                      let sold = column("selldate"), let pnl = column("realisedpl") else { throw unreadable("column headings") }
                columns = (name, isin, bought, sold, pnl)
                continue
            }
            guard let current else { continue }
            // Such a title may have no rows under it.
            if cells.count == 1, key.hasSuffix("trades") { throw unreadable("section title") }
            guard let columns else {
                if cells.count > 1 { throw unreadable("column headings") }
                continue
            }
            // A row with none of these is text around the table.
            guard [columns.isin, columns.sold, columns.pnl].contains(where: { !SheetText.isBlank(row.cells[$0]) }) else { continue }
            let name = SheetText.flat(row.cells[columns.name])
            guard !name.isEmpty else { throw unreadable("stock name") }
            guard let day = SheetText.day(row.cells[columns.sold]) else { throw unreadable("sell date") }
            guard let pnl = SheetText.amount(row.cells[columns.pnl], emptyAs: nil) else { throw unreadable("realised P&L") }
            var trade = Trade(name: name, isin: SheetText.flat(row.cells[columns.isin]),
                              sale: BankDatedAmount(date: HeldDay.text(day), amount: pnl))
            if current == buyback {
                guard let bought = SheetText.day(row.cells[columns.bought]) else { throw unreadable("buy date") }
                trade.longTerm = heldOverAYear(bought: bought, sold: day)
            }
            trades[current].append(trade)
        }
        // This also catches a section that is missing or renamed.
        for (index, section) in sections.enumerated() {
            guard let stated = summaries[index] else { continue }
            guard abs(trades[index].reduce(0) { $0 + $1.sale.amount } - stated) <= tolerance else {
                throw BrokerReportError.sumMismatch(section.name)
            }
        }
        return GrowwCapitalGains(periodFrom: HeldDay.text(from), periodTo: HeldDay.text(end),
                                 shortTerm: instruments(trades[1]), longTerm: instruments(trades[2]),
                                 buybackShortTerm: instruments(trades[buyback].filter { !$0.longTerm }, as: .equity),
                                 buybackLongTerm: instruments(trades[buyback].filter(\.longTerm), as: .equity),
                                 intraday: trades[0].map(\.sale), dividends: dividends, rows: trades.reduce(0) { $0 + $1.count })
    }

    /// Sold later than the same date a year after it was bought (28 February for a 29 February).
    private static func heldOverAYear(bought: Int, sold: Int) -> Bool {
        let text = HeldDay.text(bought)
        guard let year = Int(text.prefix(4)),
              let anniversary = HeldDay.number("\(year + 1)\(text.dropFirst(4))") ?? HeldDay.number("\(year + 1)-02-28") else {
            return false
        }
        return sold > anniversary
    }

    /// One entry per instrument, in the order first sold. `known` is the class where it needs no guess.
    private static func instruments(_ trades: [Trade], as known: BrokerInstrumentClass? = nil) -> [BrokerInstrumentGain] {
        var order: [[String]] = []
        var sales: [[String]: [BankDatedAmount]] = [:]
        for trade in trades {
            let key = [trade.name, trade.isin]
            if sales[key] == nil { order.append(key) }
            sales[key, default: []].append(trade.sale)
        }
        return order.map { key in
            BrokerInstrumentGain(name: key[0], isin: key[1], instrumentClass: known ?? instrumentClass(named: key[0]),
                                 sales: sales[key] ?? [])
        }
    }

    // MARK: INDmoney

    public static func indmoneyTaxReport(_ data: Data) throws -> INDmoneyTaxReport {
        let sheets = try XLSXReader.sheets(data)
        func find(_ name: String) -> XLSXWorksheet? {
            sheets.first { SheetText.key(.text($0.name)) == name.lowercased() }?.sheet
        }
        let wanted = ["LTCG", "STCG", "Dividend"]
        guard wanted.contains(where: { find($0) != nil }) else { throw BrokerReportError.notThisReport }
        let found = try wanted.map { name in
            guard let sheet = find(name) else { throw BrokerReportError.missing("\(name) sheet") }
            return sheet
        }
        let years = try found.map { sheet in
            guard let year = SheetText.labelled(sheet.rows, "taxyear"), isTaxYear(year) else { throw BrokerReportError.missing("tax year") }
            return year
        }
        guard Set(years).count == 1 else { throw BrokerReportError.yearsDiffer }

        let long = try gains(found[0], name: "LTCG", title: "longtermcapitalgainssummary", what: "long term gains")
        let short = try gains(found[1], name: "STCG", title: "shorttermcapitalgainssummary", what: "short term gains")
        let dividend = found[2]
        let summary = try dividendSummary(dividend)
        let us = try usDividends(dividend, stated: summary.us)
        return INDmoneyTaxReport(
            taxYear: years[0], equityShortTerm: short.equity, otherShortTerm: short.other,
            equityLongTerm: long.equity, otherLongTerm: long.other,
            indianStockDividends: summary.indian, mutualFundDividends: summary.funds,
            usDividends: us.dividends, usTaxWithheld: us.tax)
    }

    private static func isTaxYear(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 4 && parts[1].count == 2 && parts.allSatisfy { Int($0) != nil }
    }

    /// The table under `title`: the heading row (the one holding `firstHeading`) and the rows below it up to
    /// "Total", each with its first column's key.
    private static func table(_ sheet: XLSXWorksheet, title: String, firstHeading: String) throws
        -> (header: XLSXWorksheet.Row, label: Int, rows: [(key: String, row: XLSXWorksheet.Row)], total: XLSXWorksheet.Row) {
        guard let start = sheet.rows.firstIndex(where: { row in row.cells.values.contains { SheetText.key($0) == title } }),
              let head = sheet.rows[start...].firstIndex(where: { row in
                  row.cells.values.contains { SheetText.key($0).hasPrefix(firstHeading) }
              }) else { throw BrokerReportError.missing("summary table") }
        let header = sheet.rows[head]
        guard let label = header.cells.filter({ SheetText.key($0.value).hasPrefix(firstHeading) }).keys.min() else {
            throw BrokerReportError.missing("summary table")
        }
        var rows: [(String, XLSXWorksheet.Row)] = []
        for row in sheet.rows[(head + 1)...] {
            let key = SheetText.key(row.cells[label])
            if key == "total" { return (header, label, rows, row) }
            rows.append((key, row))
        }
        throw BrokerReportError.missing("Total row")
    }

    /// The category's side of the equity and other split, or nil for a heading not known here.
    private static func isEquity(_ category: String) -> Bool? {
        if category.hasPrefix("equity") || category.hasPrefix("buyback") { return true }
        return category.hasPrefix("nonequity") ? false : nil
    }

    private static func gains(_ sheet: XLSXWorksheet, name: String, title: String, what: String) throws -> (equity: Double, other: Double) {
        let table = try table(sheet, title: title, firstHeading: "assetcategory")
        // Every money column, so that a row lost or misread shows even when its taxable figure is nil.
        let columns = try ["sellvalue", "buyvalue", "expense", "disallowed", "taxablegains"].map { key in
            guard let column = table.header.cells.filter({ SheetText.key($0.value).contains(key) }).keys.min() else {
                throw BrokerReportError.missing("\(name) columns")
            }
            return column
        }
        func figures(_ row: XLSXWorksheet.Row) throws -> [Double] {
            try columns.map { column in
                guard let amount = SheetText.amount(row.cells[column], emptyAs: 0) else {
                    throw BrokerReportError.unreadable(sheet: name, row: row.number, column: "amount")
                }
                return amount
            }
        }
        var sums = [Double](repeating: 0, count: columns.count)
        var equity = 0.0, other = 0.0
        var seen: Set<Bool> = []
        for (category, row) in table.rows {
            let values = try figures(row)
            guard let side = isEquity(category) else {
                if values.allSatisfy({ $0 == 0 }) { continue }
                throw BrokerReportError.unreadable(sheet: name, row: row.number, column: "asset category")
            }
            sums = zip(sums, values).map(+)
            if side { equity += values[4] } else { other += values[4] }
            seen.insert(side)
        }
        guard seen.count == 2 else { throw BrokerReportError.missing("\(name) equity and non-equity rows") }
        guard !SheetText.isBlank(table.total.cells[columns[4]]),
              zip(sums, try figures(table.total)).allSatisfy({ abs($0 - $1) <= tolerance }) else {
            throw BrokerReportError.sumMismatch(what)
        }
        return (equity, other)
    }

    private static func dividendSummary(_ sheet: XLSXWorksheet) throws -> (indian: Double, us: Double, funds: Double) {
        let table = try table(sheet, title: "dividendsummary", firstHeading: "particulars")
        guard let column = table.header.cells.filter({ SheetText.key($0.value).hasPrefix("amount") }).keys.min() else {
            throw BrokerReportError.missing("dividend amount column")
        }
        func figure(_ row: XLSXWorksheet.Row) throws -> Double {
            guard let amount = SheetText.amount(row.cells[column], emptyAs: nil) else {
                throw BrokerReportError.unreadable(sheet: "Dividend", row: row.number, column: "amount")
            }
            return amount
        }
        var values: [String: Double] = [:]
        for (key, row) in table.rows where !key.isEmpty || !SheetText.isBlank(row.cells[column]) {
            let value = try figure(row)
            guard ["indianstocks", "usstocks", "mutualfunds"].contains(key) || value == 0 else {
                throw BrokerReportError.unreadable(sheet: "Dividend", row: row.number, column: "particulars")
            }
            values[key, default: 0] += value
        }
        guard let indian = values["indianstocks"], let us = values["usstocks"], let funds = values["mutualfunds"] else {
            throw BrokerReportError.missing("dividend rows")
        }
        guard abs(values.values.reduce(0, +) - (try figure(table.total))) <= tolerance else {
            throw BrokerReportError.sumMismatch("dividends")
        }
        return (indian, us, funds)
    }

    /// The "Dividends From US Stocks" table: two heading rows, the second splitting "Amount" and "Tax
    /// deducted" into dollars and rupees. Its rupee amounts must add up to the summary's US figure.
    private static func usDividends(_ sheet: XLSXWorksheet, stated: Double) throws
        -> (dividends: [BankDatedAmount], tax: [BankDatedAmount]) {
        let missing = BrokerReportError.missing("US dividend table")
        guard let start = sheet.rows.firstIndex(where: { row in
            row.cells.values.contains { SheetText.key($0) == "dividendsfromusstocks" }
        }) else {
            guard abs(stated) <= tolerance else { throw missing }
            return ([], [])
        }
        guard let head = sheet.rows[start...].firstIndex(where: { row in
            row.cells.values.contains { SheetText.key($0) == "datereceived" }
        }), head + 1 < sheet.rows.count else { throw missing }
        func column(_ row: XLSXWorksheet.Row, _ key: String, from first: Int = 0) -> Int? {
            row.cells.filter { $0.key >= first && SheetText.key($0.value) == key }.keys.min()
        }
        let header = sheet.rows[head], units = sheet.rows[head + 1]
        guard let date = column(header, "datereceived"), let amountGroup = column(header, "amount"),
              let taxGroup = column(header, "taxdeducted"), let amountColumn = column(units, "inr", from: amountGroup),
              let taxColumn = column(units, "inr", from: taxGroup), amountColumn < taxGroup else { throw missing }

        var dividends: [BankDatedAmount] = [], tax: [BankDatedAmount] = []
        for row in sheet.rows[(head + 2)...] {
            if row.cells.values.allSatisfy({ SheetText.isBlank($0) }) { continue }
            func unreadable(_ column: String) -> BrokerReportError { .unreadable(sheet: "Dividend", row: row.number, column: column) }
            guard let day = SheetText.day(row.cells[date]) else {
                // The next block's title, or a total under this one.
                let figures = [amountColumn, taxColumn].contains { !SheetText.isBlank(row.cells[$0]) }
                let total = row.cells.values.contains { SheetText.key($0) == "total" }
                if !figures || total { break }
                throw unreadable("date received")
            }
            guard let amount = SheetText.amount(row.cells[amountColumn], emptyAs: nil) else { throw unreadable("dividend in rupees") }
            guard let withheld = SheetText.amount(row.cells[taxColumn], emptyAs: 0) else { throw unreadable("tax in rupees") }
            dividends.append(BankDatedAmount(date: HeldDay.text(day), amount: amount))
            if withheld != 0 { tax.append(BankDatedAmount(date: HeldDay.text(day), amount: withheld)) }
        }
        guard abs(dividends.reduce(0) { $0 + $1.amount } - stated) <= tolerance else {
            throw BrokerReportError.sumMismatch("US dividends")
        }
        return (dividends, tax)
    }
}
