import Foundation

// What `networth_holdings` answers, turned into rows. The field names come from the tool's description
// (26 Dec 2026), not from a captured reply, so they are read defensively: unknown fields are ignored, a
// missing one is unknown (never zero), and a reply with no readable row is said to be unreadable.
// Only names and figures are kept: no broker, folio, code or account number.

/// The kinds asked for, in the order they are asked and listed.
public enum IndmoneyAssetType: String, CaseIterable, Identifiable, Sendable {
    case mf = "MF"
    case indStock = "IND_STOCK"
    case usStock = "US_STOCK"
    case bond = "BOND"
    case epf = "EPF"
    case nps = "NPS"
    case fd = "FD"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mf: "Mutual funds"
        case .indStock: "Indian stocks"
        case .usStock: "US stocks"
        case .bond: "Bonds"
        case .epf: "EPF"
        case .nps: "NPS"
        case .fd: "Fixed deposits"
        }
    }
}

public struct IndmoneyRow: Equatable, Identifiable, Sendable {
    public var assetType: IndmoneyAssetType
    public var name: String
    public var valueINR: Double
    public var units: Double?
    public var investedINR: Double?

    public var id: String { assetType.rawValue + "/" + name }

    public init(assetType: IndmoneyAssetType, name: String, valueINR: Double, units: Double? = nil, investedINR: Double? = nil) {
        self.assetType = assetType; self.name = name; self.valueINR = valueINR
        self.units = units; self.investedINR = investedINR
    }
}

/// One kind's answer.
public struct IndmoneyClass: Equatable, Identifiable, Sendable {
    public var assetType: IndmoneyAssetType
    public var rows: [IndmoneyRow]
    /// INDmoney's total, or the rows' sum when every row was read; nil when unknown.
    public var totalINR: Double?
    /// Holdings in the reply whose name or value could not be read.
    public var unreadRows: Int
    /// false: nothing is known about this kind.
    public var readable: Bool

    public var id: String { assetType.rawValue }

    static func unreadable(_ type: IndmoneyAssetType) -> IndmoneyClass {
        IndmoneyClass(assetType: type, rows: [], totalINR: nil, unreadRows: 0, readable: false)
    }
}

public struct IndmoneyHoldings: Equatable, Sendable {
    public var classes: [IndmoneyClass]

    public init(classes: [IndmoneyClass]) { self.classes = classes }

    /// Largest first.
    public var rows: [IndmoneyRow] {
        classes.flatMap(\.rows).sorted { ($1.valueINR, $0.name) < ($0.valueINR, $1.name) }
    }

    /// False when nothing could be shown without pretending the unread kinds are empty.
    var saysSomething: Bool {
        if classes.allSatisfy(\.readable) { return true }
        return classes.contains { $0.readable && (!$0.rows.isEmpty || ($0.totalINR ?? 0) > 0) }
    }

    // MARK: Reading a reply

    private static let nameKeys = ["name", "investment_name", "investment", "display_name", "holding_name",
                                   "instrument_name", "scheme_name", "fund_name", "company_name", "security_name", "stock_name"]
    /// Rupee fields only: the `_usd` fields of US rows are never read, so currencies cannot mix.
    private static let valueKeys = ["market_value", "current_value"]
    private static let investedKeys = ["invested_amount", "invested_value", "invested"]
    private static let unitKeys = ["units", "quantity", "total_units"]

    static func read(_ type: IndmoneyAssetType, result: JSONValue) -> IndmoneyClass {
        guard let payload = payload(result) else { return .unreadable(type) }
        var summaryTotal: Double?
        if case .object(let summary) = payload["asset_summary"] { summaryTotal = amount(summary["total_value"]) }

        guard case .array(let entries) = payload["holdings"] else {
            // A summary on its own still says what is there; anything else says nothing.
            guard let summaryTotal else { return .unreadable(type) }
            return IndmoneyClass(assetType: type, rows: [], totalINR: summaryTotal, unreadRows: 0, readable: true)
        }

        var rows: [IndmoneyRow] = []
        var unread = 0
        for entry in entries {
            guard case .object(let fields) = entry else { unread += 1; continue }
            let value = first(valueKeys, in: fields)
            let units = first(unitKeys, in: fields)
            // Sold out: nothing is held, so there is nothing to list or to miss.
            if value == 0, units == 0 { continue }
            guard let value, value > 0, let name = name(in: fields) else { unread += 1; continue }
            rows.append(IndmoneyRow(assetType: type, name: name, valueINR: value,
                                    units: units.flatMap { $0 > 0 ? $0 : nil },
                                    // Linked brokers often report no cost as 0.
                                    investedINR: first(investedKeys, in: fields).flatMap { $0 > 0 ? $0 : nil }))
        }
        if rows.isEmpty, unread > 0 { return .unreadable(type) }
        // An employer's name is not a fund's or a stock's, so it does not leave this screen or reach it.
        if type == .epf {
            for index in rows.indices { rows[index].name = rows.count == 1 ? "EPF account" : "EPF account \(index + 1)" }
        }
        rows = merged(rows)

        var total = summaryTotal
        if total == nil || (total == 0 && !rows.isEmpty) {
            total = unread == 0 ? rows.reduce(0) { $0 + $1.valueINR } : nil
        }
        return IndmoneyClass(assetType: type, rows: rows, totalINR: total, unreadRows: unread, readable: true)
    }

    /// The object holding `holdings` or `asset_summary`, from the structured content or the text, however wrapped.
    private static func payload(_ result: JSONValue) -> [String: JSONValue]? {
        guard case .object(let result) = result else { return nil }
        var candidates: [JSONValue] = []
        if let structured = result["structuredContent"] { candidates.append(structured) }
        if case .array(let content) = result["content"] {
            for case .object(let block) in content where block["type"] == .string("text") {
                if let text = block["text"] { candidates.append(text) }
            }
        }
        func unwrap(_ value: JSONValue, depth: Int) -> [String: JSONValue]? {
            guard depth < 4 else { return nil }
            switch value {
            case .object(let object):
                if object["holdings"] != nil || object["asset_summary"] != nil { return object }
                return ["result", "data"].lazy.compactMap { object[$0].flatMap { unwrap($0, depth: depth + 1) } }.first
            case .string(let text):
                guard let decoded = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), case .object = decoded else { return nil }
                return unwrap(decoded, depth: depth + 1)
            default:
                return nil
            }
        }
        return candidates.lazy.compactMap { unwrap($0, depth: 0) }.first
    }

    /// A finite figure of zero or more, from a number or a string such as "1,00,000.00".
    private static func amount(_ value: JSONValue?) -> Double? {
        let number: Double?
        switch value {
        case .number(let value): number = value
        case .string(let text):
            let plain = text.filter { !",₹ ".contains($0) }
            number = plain.allSatisfy { "0123456789.".contains($0) } ? Double(plain) : nil
        default: number = nil
        }
        guard let number, number.isFinite, number >= 0 else { return nil }
        return number
    }

    private static func first(_ keys: [String], in fields: [String: JSONValue]) -> Double? {
        keys.lazy.compactMap { amount(fields[$0]) }.first
    }

    private static func name(in fields: [String: JSONValue]) -> String? {
        for key in nameKeys {
            guard case .string(let raw) = fields[key] else { continue }
            let name = clean(raw)
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// One plain line with account, card, folio and tax numbers taken out. Years such as "2023-24" stay.
    private static func clean(_ raw: String) -> String {
        let flat = raw.map { $0.isNewline || $0 == "|" || $0.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .control }) ? " " : $0 }
        let masked = String(flat)
            .replacing(/\d{4}[ -]\d{4}[ -]\d{4}([ -]\d{4})?/, with: " ")
            .split(whereSeparator: \.isWhitespace)
            .filter { word in
                word.firstMatch(of: /\d{6,}|[Xx*]{2,}\d+|[A-Z]{5}\d{4}[A-Z]|@/) == nil
            }
            .joined(separator: " ")
        return String(masked.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// The same holding with two brokers becomes one row: listed twice under one name, an update would
    /// likely take one of the two figures for the whole.
    private static func merged(_ rows: [IndmoneyRow]) -> [IndmoneyRow] {
        var order: [String] = []
        var byName: [String: IndmoneyRow] = [:]
        for row in rows {
            guard var held = byName[row.name] else { byName[row.name] = row; order.append(row.name); continue }
            held.valueINR += row.valueINR
            held.units = held.units.flatMap { units in row.units.map { units + $0 } }
            held.investedINR = held.investedINR.flatMap { invested in row.investedINR.map { invested + $0 } }
            byName[row.name] = held
        }
        return order.compactMap { byName[$0] }
    }

    // MARK: The digest

    /// The limit of the app's update preview, counted as the hub counts it (UTF-16 units).
    static let digestLimit = 8_000

    /// Plain text for the update preview: each kind's total, then one line per holding, largest first.
    /// `asOf` is yyyy-MM-dd.
    public func digest(asOf: String) -> String {
        var lines = ["Holdings read from INDmoney on \(HeldMoneyText.date(asOf)). All amounts are in rupees."]
        for held in classes {
            if !held.readable {
                lines.append("\(held.assetType.title): could not be read, so nothing is known about them.")
            } else if let total = held.totalINR, total > 0 || !held.rows.isEmpty {
                let missed = held.unreadRows == 0 ? "" : " (\(Self.holdings(held.unreadRows)) could not be read)"
                lines.append("Total \(held.assetType.title): \(HeldMoneyText.rupees(total))\(missed)")
            } else if held.unreadRows > 0 {
                lines.append("Total \(held.assetType.title): not known (\(Self.holdings(held.unreadRows)) could not be read)")
            }
        }
        let rows = rows
        guard !rows.isEmpty else { return lines.joined(separator: "\n") }
        lines.append("Each holding, largest first:")

        var length = lines.reduce(0) { $0 + $1.utf16.count + 1 }
        // Room kept for the "... n more" line.
        let reserve = 80
        for (index, row) in rows.enumerated() {
            let line = Self.line(row)
            let isLast = index == rows.count - 1
            guard length + line.utf16.count + (isLast ? 0 : reserve) <= Self.digestLimit else {
                let rest = rows[index...]
                lines.append("... \(rest.count) more, worth \(HeldMoneyText.rupees(rest.reduce(0) { $0 + $1.valueINR })) together, not listed")
                break
            }
            lines.append(line)
            length += line.utf16.count + 1
        }
        return lines.joined(separator: "\n")
    }

    private static func holdings(_ count: Int) -> String { "\(count) holding\(count == 1 ? "" : "s")" }

    private static func line(_ row: IndmoneyRow) -> String {
        var parts = [row.assetType.title, row.name, "value \(HeldMoneyText.rupees(row.valueINR))"]
        if let invested = row.investedINR { parts.append("invested \(HeldMoneyText.rupees(invested))") }
        if let units = row.units { parts.append("units \(unitsText(units))") }
        return parts.joined(separator: " | ")
    }

    public static func unitsText(_ units: Double) -> String {
        units.formatted(.number.precision(.fractionLength(0...4)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
