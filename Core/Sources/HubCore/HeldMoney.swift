import Foundation

/// Money that belongs to someone else but sits in one of the app user's savings accounts:
/// they can ask for it at any time, and HeldMoneyEngine works out what to pay them, interest and tax included,
/// from the bank's slab rates and the account's statement.
///
/// Only what the working needs is kept: the person's name as the owner types it, the account's label and last
/// four digits, and the statement's dated balances and interest credits. Particulars, payees and the full
/// account number are never stored.
public struct HeldMoney: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var person: String
    public var accountLabel: String
    public var accountLast4: String?
    /// The amount they put in, in rupees.
    public var principal: Double
    public var heldFrom: String
    /// The holder's marginal rate on interest, in percent: the holder pays tax on all of the account's interest.
    public var taxRatePercent: Double
    /// Sorted by `effectiveFrom`; the table in force on a day applies to that day.
    public var rateTables: [HeldMoneyRateTable]
    public var payments: [HeldMoneyPayment]
    public var statement: HeldMoneyStatement?
    public var note: String?
    /// The day it is to be given back, when one is set; it then shows among the to-dos.
    public var returnBy: String?

    public init(id: String, person: String, accountLabel: String, accountLast4: String? = nil, principal: Double,
                heldFrom: String, taxRatePercent: Double, rateTables: [HeldMoneyRateTable] = [],
                payments: [HeldMoneyPayment] = [], statement: HeldMoneyStatement? = nil, note: String? = nil,
                returnBy: String? = nil) {
        self.id = id; self.person = person; self.accountLabel = accountLabel; self.accountLast4 = accountLast4
        self.principal = principal; self.heldFrom = heldFrom; self.taxRatePercent = taxRatePercent
        self.rateTables = rateTables; self.payments = payments; self.statement = statement; self.note = note
        self.returnBy = returnBy
    }

    private enum CodingKeys: String, CodingKey {
        case id, person, accountLabel, accountLast4, principal, heldFrom, taxRatePercent, rateTables, payments, statement, note, returnBy
    }

    /// The lists may be left out of an entry written by hand or by a data group; they read as empty.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        person = try c.decode(String.self, forKey: .person)
        accountLabel = try c.decode(String.self, forKey: .accountLabel)
        accountLast4 = try c.decodeIfPresent(String.self, forKey: .accountLast4)
        principal = try c.decode(Double.self, forKey: .principal)
        heldFrom = try c.decode(String.self, forKey: .heldFrom)
        taxRatePercent = try c.decode(Double.self, forKey: .taxRatePercent)
        rateTables = try c.decodeIfPresent([HeldMoneyRateTable].self, forKey: .rateTables) ?? []
        payments = try c.decodeIfPresent([HeldMoneyPayment].self, forKey: .payments) ?? []
        statement = try c.decodeIfPresent(HeldMoneyStatement.self, forKey: .statement)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        returnBy = try c.decodeIfPresent(String.self, forKey: .returnBy)
    }
}

/// The bank's interest slabs from one date on.
public struct HeldMoneyRateTable: Codable, Equatable, Sendable {
    public var effectiveFrom: String
    /// Ascending; each slab covers the balance above the previous slab's `upTo` up to its own, and the last is
    /// open (`upTo` nil).
    public var slabs: [HeldMoneySlab]
    public init(effectiveFrom: String, slabs: [HeldMoneySlab]) {
        self.effectiveFrom = effectiveFrom; self.slabs = slabs
    }
}

public struct HeldMoneySlab: Codable, Equatable, Sendable {
    /// The top of the slab in rupees; nil for everything above the previous slab.
    public var upTo: Double?
    public var ratePercent: Double
    public init(upTo: Double?, ratePercent: Double) {
        self.upTo = upTo; self.ratePercent = ratePercent
    }
}

public struct HeldMoneyPayment: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var date: String
    public var amount: Double
    public var note: String?
    public init(id: String, date: String, amount: Double, note: String? = nil) {
        self.id = id; self.date = date; self.amount = amount; self.note = note
    }
}

/// What the engine keeps of a bank statement: the value-dated closing balance on each date it changed (plus
/// the balance in force on the first kept date) and the interest credits, from the first day of the held-from
/// month to the statement's end.
public struct HeldMoneyStatement: Codable, Equatable, Sendable {
    public var importedOn: String
    public var periodFrom: String
    public var periodTo: String
    public var accountLast4: String?
    public var balances: [HeldMoneyBalance]
    public var interestCredits: [HeldMoneyCredit]
    public init(importedOn: String, periodFrom: String, periodTo: String, accountLast4: String? = nil,
                balances: [HeldMoneyBalance], interestCredits: [HeldMoneyCredit]) {
        self.importedOn = importedOn; self.periodFrom = periodFrom; self.periodTo = periodTo
        self.accountLast4 = accountLast4; self.balances = balances; self.interestCredits = interestCredits
    }
}

public struct HeldMoneyBalance: Codable, Equatable, Sendable {
    public var date: String
    public var balance: Double
    public init(date: String, balance: Double) {
        self.date = date; self.balance = balance
    }
}

public struct HeldMoneyCredit: Codable, Equatable, Sendable {
    public var date: String
    public var amount: Double
    public init(date: String, amount: Double) {
        self.date = date; self.amount = amount
    }
}

/// Calendar days as whole numbers (days since 1970-01-01, proleptic Gregorian), so the engine steps a day at a
/// time with integer arithmetic instead of a Calendar: a statement's date is a day, not an instant, and has no
/// time zone to go wrong in. Howard Hinnant's days-from-civil algorithms.
enum HeldDay {
    static func number(_ text: String) -> Int? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let number = days(year: year, month: month, day: day)
        // 30 February and the like come back as another date.
        guard civil(number) == (year, month, day) else { return nil }
        return number
    }

    static func text(_ number: Int) -> String {
        let (year, month, day) = civil(number)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func monthKey(_ number: Int) -> String {
        let (year, month, _) = civil(number)
        return String(format: "%04d-%02d", year, month)
    }

    static func monthStart(_ number: Int) -> Int {
        let (year, month, _) = civil(number)
        return days(year: year, month: month, day: 1)
    }

    static func monthEnd(_ number: Int) -> Int {
        let (year, month, _) = civil(number)
        return month == 12 ? days(year: year + 1, month: 1, day: 1) - 1 : days(year: year, month: month + 1, day: 1) - 1
    }

    private static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func civil(_ number: Int) -> (Int, Int, Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}
