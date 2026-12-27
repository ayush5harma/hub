import Foundation
import Testing
@testable import HubCore

/// The loan account from a bank statement (fictional figures): plans saved before it still load, bad
/// entries are refused, and the summary splits applied interest into paid and unpaid.
@Suite("Home loan account")
struct HomeLoanAccountTests {
    private func account(_ entries: [HomeLoanInterestEntry]? = nil) -> HomeLoanAccount {
        HomeLoanAccount(asOf: "2026-03-31", outstanding: 3_012_345.67, source: "Fictional statement",
                        interest: entries ?? [
                            HomeLoanInterestEntry(id: "i1", appliedOn: "2026-01-31", amount: 9_876.54, paidOn: "2026-02-03"),
                            HomeLoanInterestEntry(id: "i2", appliedOn: "2026-02-28", amount: 20_123.45),
                            HomeLoanInterestEntry(id: "i3", appliedOn: "2026-03-31", amount: 21_000, note: "Fictional"),
                        ])
    }

    private func status(_ account: HomeLoanAccount? = nil) -> HomeStatus {
        var status = HomeStatusFixtures.status()
        status.loan?.account = account
        return status
    }

    @Test("a loan saved before the account existed decodes without it and encodes without the key")
    func oldPlans() throws {
        let loan = HomeStatusFixtures.loan()
        let encoded = try JSONEncoder().encode(loan)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("account"))
        let decoded = try JSONDecoder().decode(HomeLoanStatus.self, from: encoded)
        #expect(decoded.account == nil)

        var withAccount = loan
        withAccount.account = account()
        let back = try JSONDecoder().decode(HomeLoanStatus.self, from: JSONEncoder().encode(withAccount))
        #expect(back.account == account())
        let entry = try JSONDecoder().decode(HomeLoanInterestEntry.self,
                                             from: Data(#"{"id":"x","appliedOn":"2026-01-31","amount":1}"#.utf8))
        #expect(entry.paidOn == nil && entry.note == nil && !entry.isPaid)
    }

    @Test("the summary adds applied, paid and unpaid interest; released stays the drawn total")
    func sums() {
        let summary = HomeStatusSummary(status: status(account()), payments: [], today: "2026-04-01")
        #expect(summary.interestApplied == 50_999.99)
        #expect(summary.interestPaid == 9_876.54)
        #expect(summary.interestUnpaid == 41_123.45)
        #expect(summary.drawnTotal == 3_000_000)
        let none = HomeStatusSummary(status: status(nil), payments: [], today: "2026-04-01")
        #expect(none.interestApplied == nil && none.interestPaid == nil && none.interestUnpaid == nil)
        let empty = HomeStatusSummary(status: status(account([])), payments: [], today: "2026-04-01")
        #expect(empty.interestApplied == 0 && empty.interestUnpaid == 0)
    }

    @Test("validation refuses bad dates, amounts, ids and a payment before the interest was applied")
    func validation() throws {
        var plan = PlanData()
        plan.homeStatus = status(account())
        #expect(throws: Never.self) { try PlanValidation.validate(plan) }
        let bad: [(HomeLoanAccount) -> HomeLoanAccount] = [
            { var a = $0; a.asOf = "2026-02-30"; return a },
            { var a = $0; a.outstanding = -1; return a },
            { var a = $0; a.outstanding = .infinity; return a },
            { var a = $0; a.interest[0].id = " "; return a },
            { var a = $0; a.interest[1].id = "i1"; return a },
            { var a = $0; a.interest[0].appliedOn = ""; return a },
            { var a = $0; a.interest[0].amount = -0.01; return a },
            { var a = $0; a.interest[0].amount = .nan; return a },
            { var a = $0; a.interest[0].paidOn = "2026-01-30"; return a },
            { var a = $0; a.interest[0].paidOn = "31-01-2026"; return a },
        ]
        for (index, edit) in bad.enumerated() {
            var broken = plan
            broken.homeStatus = status(edit(account()))
            #expect(throws: FinanceError.self, "case \(index)") { try PlanValidation.validate(broken) }
        }
        var sameDay = plan
        sameDay.homeStatus = status({ var a = account(); a.interest[1].paidOn = "2026-02-28"; return a }())
        #expect(throws: Never.self) { try PlanValidation.validate(sameDay) }
    }

    @Test("saving an entry adds or replaces it in date order and leaves the statement's balance alone")
    func saving() {
        let start = status(account())
        let paid = start.savingInterestEntry(HomeLoanInterestEntry(id: "i2", appliedOn: "2026-02-28", amount: 20_123.45, paidOn: "2026-03-02"))
        #expect(paid.loan?.account?.interest.first { $0.id == "i2" }?.paidOn == "2026-03-02")
        #expect(paid.loan?.account?.outstanding == 3_012_345.67)
        #expect(paid.loan?.account?.asOf == "2026-03-31")

        let added = start.savingInterestEntry(HomeLoanInterestEntry(id: "i0", appliedOn: "2025-12-31", amount: 1_500))
        #expect(added.loan?.account?.interest.map(\.id) == ["i0", "i1", "i2", "i3"])

        #expect(start.savingInterestEntry(HomeLoanInterestEntry(id: "i2", appliedOn: "2026-02-28", amount: 1, paidOn: "2026-02-01")) == start)
        #expect(start.savingInterestEntry(HomeLoanInterestEntry(id: "i2", appliedOn: "2026-02-31", amount: 1)) == start)
        #expect(start.savingInterestEntry(HomeLoanInterestEntry(id: "i2", appliedOn: "2026-02-28", amount: -5)) == start)
        #expect(status(nil).savingInterestEntry(HomeLoanInterestEntry(id: "n", appliedOn: "2026-02-28", amount: 5)) == status(nil))

        let removed = start.removingInterestEntry(id: "i2")
        #expect(removed.loan?.account?.interest.map(\.id) == ["i1", "i3"])
        #expect(start.removingInterestEntry(id: "missing") == start)
    }
}
