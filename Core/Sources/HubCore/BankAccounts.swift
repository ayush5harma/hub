import Foundation

/// One bank account's balance, from its statement or typed by hand. Of the account number only the last four
/// digits are kept.
public struct BankAccount: Codable, Equatable, Identifiable, Sendable {
    /// "sbi-1234".
    public var id: String
    /// The name shown.
    public var bank: String
    public var last4: String?
    public var balance: Double
    public var asOf: String
    /// False when typed by hand.
    public var fromStatement: Bool
    public init(id: String, bank: String, last4: String? = nil, balance: Double, asOf: String, fromStatement: Bool) {
        self.id = id; self.bank = bank; self.last4 = last4; self.balance = balance; self.asOf = asOf
        self.fromStatement = fromStatement
    }
}

/// What a bank statement says about its account's balance.
public struct BankAccountUpdate: Equatable, Sendable {
    public var bank: BankName
    public var last4: String
    public var balance: Double
    /// The statement's last day.
    public var asOf: String
    public init(bank: BankName, last4: String, balance: Double, asOf: String) {
        self.bank = bank; self.last4 = last4; self.balance = balance; self.asOf = asOf
    }

    public var id: String { "\(bank.shortID)-\(last4)" }
    public var name: String { bank.title }
}

extension BankName {
    /// The bank's part of an account's id.
    var shortID: String {
        switch self {
        case .sbi: "sbi"
        case .idfcFirst: "idfc"
        case .indusInd: "indusind"
        }
    }

    public var title: String {
        switch self {
        case .sbi: "SBI"
        case .idfcFirst: "IDFC FIRST"
        case .indusInd: "IndusInd"
        }
    }
}

/// The one bank total the rest of the app reads, worked out from the accounts.
public struct BankCashTotal: Equatable, Sendable {
    public var bankCash: Double
    public var asOf: String
    public init(bankCash: Double, asOf: String) {
        self.bankCash = bankCash; self.asOf = asOf
    }
}

extension FinanceWorkspace {
    /// The workspace with a statement's balance in its account. An account already listed changes only when the
    /// statement is newer than what is stored, so an old file never puts an old balance back. `bankCash` and
    /// `asOf` are not touched: see `accountsTotal`.
    public func applying(_ update: BankAccountUpdate) -> FinanceWorkspace {
        var next = self
        var list = accounts ?? []
        if let index = list.firstIndex(where: { $0.id == update.id }) {
            // Dates are yyyy-MM-dd, which order as text.
            guard update.asOf > list[index].asOf else { return self }
            // The owner's own name for the account stays.
            list[index].balance = update.balance
            list[index].asOf = update.asOf
            list[index].fromStatement = true
        } else {
            list.append(BankAccount(id: update.id, bank: update.name, last4: update.last4, balance: update.balance,
                                    asOf: update.asOf, fromStatement: true))
        }
        next.accounts = list
        return next
    }

    /// The sum of the listed accounts, dated by the OLDEST of them, so the total never claims to be fresher
    /// than its stalest part. Nil when no account is listed, and then `bankCash` stands as typed. The sum holds
    /// only the accounts listed, so the app shows it beside the typed total before writing it there.
    public var accountsTotal: BankCashTotal? {
        guard let accounts, let oldest = accounts.map(\.asOf).min() else { return nil }
        return BankCashTotal(bankCash: accounts.reduce(0) { $0 + $1.balance }, asOf: oldest)
    }
}

extension BankAccount {
    /// Reached from PlanValidation through HubValidation, as the tax record's check is.
    static func validate(_ accounts: [BankAccount]) throws {
        guard Set(accounts.map(\.id)).count == accounts.count, accounts.allSatisfy({ account in
            !account.id.isEmpty && HeldDay.number(account.asOf) != nil
                && account.balance.isFinite && account.balance >= 0 && account.balance <= 1e12
        }) else { throw FinanceError.invalidInput("Bank account") }
    }
}
