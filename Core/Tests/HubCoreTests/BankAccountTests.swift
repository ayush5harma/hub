import Foundation
import Testing
@testable import HubCore

// Bank balances kept per account. Every bank figure here is invented.

private func update(_ balance: Double = 40_000, asOf: String = "2026-12-25", bank: BankName = .sbi,
                    last4: String = "2345") -> BankAccountUpdate {
    BankAccountUpdate(bank: bank, last4: last4, balance: balance, asOf: asOf)
}

private func account(_ id: String, _ balance: Double, _ asOf: String, fromStatement: Bool = true) -> BankAccount {
    BankAccount(id: id, bank: "Example Bank", balance: balance, asOf: asOf, fromStatement: fromStatement)
}

@Suite("Bank accounts")
struct BankAccountTests {
    @Test("An account is known by its bank and last four digits")
    func naming() {
        #expect(update().id == "sbi-2345" && update().name == "SBI")
        #expect(update(bank: .idfcFirst).id == "idfc-2345" && update(bank: .idfcFirst).name == "IDFC FIRST")
        #expect(update(bank: .indusInd).id == "indusind-2345" && update(bank: .indusInd).name == "IndusInd")
    }

    @Test("A statement adds its account, and replaces it only when it is newer")
    func applying() {
        var workspace = FinanceWorkspace()
        workspace = workspace.applying(update(40_000, asOf: "2026-11-30"))
        #expect(workspace.accounts == [BankAccount(id: "sbi-2345", bank: "SBI", last4: "2345", balance: 40_000,
                                                   asOf: "2026-11-30", fromStatement: true)])
        #expect(workspace.applying(update(1, asOf: "2026-10-31")) == workspace, "older")
        #expect(workspace.applying(update(1, asOf: "2026-11-30")) == workspace, "no newer")
        #expect(workspace.applying(update(55_000)).accounts?.map(\.balance) == [55_000])
        #expect(workspace.applying(update(9_000, bank: .indusInd)).accounts?.map(\.id) == ["sbi-2345", "indusind-2345"])
    }

    @Test("A newer statement replaces a balance typed by hand")
    func overHand() {
        var workspace = FinanceWorkspace()
        workspace.accounts = [BankAccount(id: "sbi-2345", bank: "My SBI", last4: "2345", balance: 5, asOf: "2026-12-01",
                                          fromStatement: false)]
        let next = workspace.applying(update(40_000))
        // The owner's own name for the account is kept.
        #expect(next.accounts == [BankAccount(id: "sbi-2345", bank: "My SBI", last4: "2345", balance: 40_000,
                                              asOf: "2026-12-25", fromStatement: true)])
    }

    @Test("The total is the sum, dated by the stalest account")
    func total() {
        var workspace = FinanceWorkspace()
        workspace.bankCash = 123
        workspace.asOf = "2026-01-01"
        #expect(workspace.accountsTotal == nil, "no list: the typed total stands")
        workspace.accounts = []
        #expect(workspace.accountsTotal == nil)
        workspace.accounts = [account("a", 40_000, "2026-12-25"), account("b", 2_500.5, "2026-10-01", fromStatement: false)]
        #expect(workspace.accountsTotal == BankCashTotal(bankCash: 42_500.5, asOf: "2026-10-01"))
        #expect(workspace.bankCash == 123 && workspace.asOf == "2026-01-01", "asking changes nothing")
    }

    @Test("A plan saved before accounts existed decodes, and none is written for it")
    func coding() throws {
        let older = try JSONEncoder().encode(FinanceWorkspace())
        #expect(!String(decoding: older, as: UTF8.self).contains("accounts"))
        #expect(try JSONDecoder().decode(FinanceWorkspace.self, from: older).accounts == nil)
        var workspace = FinanceWorkspace()
        workspace.accounts = [account("a", 1, "2026-12-25")]
        #expect(try JSONDecoder().decode(FinanceWorkspace.self, from: JSONEncoder().encode(workspace)) == workspace)
    }

    @Test("Validation refuses unreadable dates, negative balances and repeated ids")
    func validation() throws {
        var workspace = FinanceWorkspace()
        workspace.accounts = [account("a", 0, "2026-12-25")]
        try HubValidation.validate(workspace)
        for bad in [[account("a", -1, "2026-12-25")], [account("a", .infinity, "2026-12-25")], [account("a", 1, "25-12-2026")],
                    [account("a", 1, "")], [account("", 1, "2026-12-25")],
                    [account("a", 1, "2026-12-25"), account("a", 2, "2026-12-25")]] {
            workspace.accounts = bad
            #expect(throws: FinanceError.self) { try HubValidation.validate(workspace) }
        }
    }
}
