import Foundation
import Testing
@testable import HubCore

// The edits the store makes and the words the screen and the shared working show, on invented figures.

private let slabs = HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [
    HeldMoneySlab(upTo: 100_000, ratePercent: 3.65), HeldMoneySlab(upTo: nil, ratePercent: 7.3)
])
private let march = HeldMoneyStatement(importedOn: "2026-04-01", periodFrom: "2026-03-01", periodTo: "2026-03-31", accountLast4: "0042",
                                       balances: [HeldMoneyBalance(date: "2026-03-01", balance: 300_000)], interestCredits: [])
private func example(_ id: String = "held-1") -> HeldMoney {
    HeldMoney(id: id, person: "Example Person", accountLabel: "Example savings", principal: 100_000, heldFrom: "2026-03-01",
              taxRatePercent: 31.2, rateTables: [slabs])
}

@Suite("Held money: edits")
struct HeldMoneyEditTests {
    @Test("Saving adds or replaces by id, and removing the last entry leaves the key absent")
    func entries() {
        var finance = FinanceWorkspace().savingHeldMoney(example())
        finance = finance.savingHeldMoney(example("held-2"))
        var renamed = example()
        renamed.person = "Another Person"
        finance = finance.savingHeldMoney(renamed)
        #expect(finance.heldMoney?.map(\.person) == ["Another Person", "Example Person"])
        #expect(finance.removingHeldMoney(id: "held-1").heldMoney?.map(\.id) == ["held-2"])
        #expect(finance.removingHeldMoney(id: "held-1").removingHeldMoney(id: "held-2").heldMoney == nil)
        #expect(HeldMoney.newID(existing: ["held-1", "held-3"]) == "held-2")
    }

    @Test("Payments stay in date order, replace by id and come off by id")
    func payments() {
        var entry = example()
        entry = entry.recordingPayment(HeldMoneyPayment(id: "b", date: "2026-03-20", amount: 500))
        entry = entry.recordingPayment(HeldMoneyPayment(id: "a", date: "2026-03-10", amount: 200))
        entry = entry.recordingPayment(HeldMoneyPayment(id: "b", date: "2026-03-21", amount: 600))
        #expect(entry.payments.map(\.id) == ["a", "b"] && entry.payments[1].amount == 600)
        #expect(entry.newPaymentID(on: "2026-03-10") == "payment-2026-03-10-1")
        #expect(entry.removingPayment(id: "a").payments.map(\.id) == ["b"])
    }

    @Test("An import joins the kept statement and fills in the last four the entry lacked")
    func importing() throws {
        let first = try example().importing(march)
        #expect(first.statement == march && first.accountLast4 == "0042")
        var april = march
        april.periodFrom = "2026-04-01"; april.periodTo = "2026-04-30"; april.importedOn = "2026-05-01"
        april.balances = [HeldMoneyBalance(date: "2026-04-01", balance: 310_000)]
        let both = try first.importing(april)
        #expect(both.statement?.periodFrom == "2026-03-01" && both.statement?.periodTo == "2026-04-30")
        april.periodFrom = "2026-04-05"
        #expect(throws: SavingsStatementError.self) { try first.importing(april) }
    }
}

@Suite("Held money: words")
struct HeldMoneyWordsTests {
    @Test("Dates, months, presets and every warning read as plain sentences")
    func words() {
        #expect(HeldMoneyText.date("2026-12-06") == "6 Dec 2026")
        #expect(HeldMoneyText.month("2026-04") == "Apr 2026")
        #expect(HeldMoneyText.otherPresets(than: 31.2) == [34.32])
        #expect(HeldMoneyText.otherPresets(than: 30).count == 2)
        #expect(HeldMoneyText.percent(34.32) == "34.32%" && HeldMoneyText.percent(30) == "30%")
        let warnings: [HeldMoneyWarning] = [
            .statementMissing, .statementStartsAfterHeldFrom("2026-03-10"), .estimatedDays(count: 1, after: "2026-03-15"),
            .shortfall(days: ["2026-03-05", "2026-03-07"]), .modelMismatch(month: "2026-03", credited: 1_560, modelled: 1_550),
            .creditIgnored("2026-05-20"), .payDateBeforeHeldFrom, .rateTableMissing, .rateTableStartsAfterHeldFrom("2026-03-16"), .overpaid(49_999.6)
        ]
        for warning in warnings {
            let text = HeldMoneyText.warning(warning)
            #expect(text.hasSuffix(".") && !text.contains("—") && !text.contains("2026-"), "\(warning)")
        }
        #expect(HeldMoneyText.warning(.estimatedDays(count: 1, after: "2026-03-15")).hasPrefix("1 day after"))
        #expect(HeldMoneyText.warning(.overpaid(49_999.6)).contains("₹50,000"))
        // Intended: the money is hers from the start, so a pay date before it came in still returns all of it.
        #expect(HeldMoneyText.warning(.payDateBeforeHeldFrom)
                == "The pay date is before the money came in, so there is no interest yet: the whole amount held is still theirs and is paid back in full.")
        #expect(HeldMoneyText.shareNote(.payDateBeforeHeldFrom)
                == "The pay date is before the money came in, so the whole amount held is paid back in full, with no interest.")
        #expect(HeldMoneyText.howItWorks.count == 10 && HeldMoneyText.rulesInBrief.count == 5)
    }

    @Test("The shared working names the person, the split and the months, and shows the account by its last four only")
    func shareText() throws {
        var entry = try example().importing(march)
        entry = entry.recordingPayment(HeldMoneyPayment(id: "p", date: "2026-03-05", amount: 1_000))
        let text = HeldMoneyText.shareText(HeldMoneyEngine.settlement(entry, payOn: "2026-03-11"))
        #expect(text.hasPrefix("What to pay Example Person on 11 Mar 2026"))
        #expect(text.contains("Held in Example savings ending 0042 since 1 Mar 2026"))
        #expect(text.contains("Amount held: ₹1,00,000"))
        #expect(text.contains("Tax at 31.2%: −₹52"))
        #expect(text.contains("Already paid: −₹1,000"))
        #expect(text.contains("Mar 2026: 10 days"))
        #expect(text.contains("5. Days run from"))
        #expect(!text.contains("—"))
    }

    @Test("The shared working says nothing about the whole account: its notes carry no rupee figure")
    func shareTextKeepsTheAccountPrivate() throws {
        // A credit of 1,560 on 1 April against a model of 1,550 on a balance of 3,00,000: each of these would let the
        // reader work out the holder's balance. Her own figures (1,00,000 and her interest) are hers to see.
        var entry = example()
        entry.statement = HeldMoneyStatement(importedOn: "2026-04-05", periodFrom: "2026-03-01", periodTo: "2026-04-01", accountLast4: "0042",
                                             balances: [HeldMoneyBalance(date: "2026-03-01", balance: 300_000),
                                                        HeldMoneyBalance(date: "2026-04-01", balance: 301_560)],
                                             interestCredits: [HeldMoneyCredit(date: "2026-04-01", amount: 1_560)])
        let settlement = HeldMoneyEngine.settlement(entry, payOn: "2026-04-05")
        #expect(settlement.warnings.contains { if case .modelMismatch = $0 { true } else { false } }, "the case under test")
        let text = HeldMoneyText.shareText(settlement)
        for figure in ["1,560", "1,550", "3,00,000", "3,01,560", "1560", "1550", "300000"] {
            #expect(!text.contains(figure), "the shared working shows \(figure)")
        }
        #expect(text.contains("- Mar 2026 is an estimate until the bank's rates are confirmed."))
        #expect(text.contains("- 3 days after the statement are estimated."))
        let notes = try #require(text.components(separatedBy: "Notes:").last?.components(separatedBy: "How it is worked out:").first)
        #expect(!notes.contains("₹"), "no rupee figure in the notes: \(notes)")
        // Every warning has a shared sentence without a figure.
        let warnings: [HeldMoneyWarning] = [
            .statementMissing, .statementStartsAfterHeldFrom("2026-03-10"), .estimatedDays(count: 1, after: "2026-03-15"),
            .shortfall(days: ["2026-03-05", "2026-03-07"]), .modelMismatch(month: "2026-03", credited: 1_560, modelled: 1_550),
            .creditIgnored("2026-05-20"), .payDateBeforeHeldFrom, .rateTableMissing, .rateTableStartsAfterHeldFrom("2026-03-16"),
            .overpaid(49_999.6)
        ]
        for warning in warnings {
            let note = HeldMoneyText.shareNote(warning)
            #expect(note.hasSuffix(".") && !note.contains("₹") && !note.contains("2026-") && !note.contains("balance"), "\(warning): \(note)")
        }
    }
}
