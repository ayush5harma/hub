import Foundation
import Testing
@testable import HubCore

/// "Record it as paid": the record, the bill leaving every schedule, and older files without it.
@Suite struct CardPaymentTests {
    private let axis = CardProfile(id: "axis", productKey: "p", nickname: "Axis", statementDay: 12, dueOffsetDays: 20)

    private func statement(_ date: String, due: String, total: Double = 3_293) -> CardStatement {
        CardStatement(id: "axis-\(date)", cardId: "axis", kind: .monthly, statementDate: date, dueDate: due,
                      totals: CardStatementTotals(totalDue: total), importedAt: "",
                      reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
    }

    private func bills(_ workspace: CardsWorkspace, today: String) -> [String] {
        TodoList.items(home: nil, tasks: [], repairs: [], finance: FinanceWorkspace(), health: nil, cards: workspace,
                       today: today, days: 60)
            .filter { $0.kind == .cardDue }.map(\.date)
    }

    private func workspace(_ statements: [CardStatement] = []) -> CardsWorkspace {
        CardsWorkspace(profiles: [axis], statements: statements)
    }

    private func recording(_ workspace: CardsWorkspace, today: String, paidOn: String? = nil, amount: Double? = 3_293) throws -> CardsWorkspace {
        let bill = try #require(CardSchedule.payableBill(for: workspace.profiles[0], statements: workspace.statements, today: today))
        return try workspace.recordingPayment(of: bill, paidOn: paidOn ?? today, amountINR: amount, id: "pay-\(bill.date)")
    }

    @Test("a recorded bill leaves the one to-do list the screens call")
    func leavesTheList() throws {
        let before = workspace([statement("2026-11-12", due: "2026-12-02")])
        func listed(_ cards: CardsWorkspace) -> [String] {
            TodoList.items(plan: PlanData(), cards: cards, today: "2026-12-05").filter { $0.kind == .cardDue }.map(\.date)
        }
        #expect(listed(before).contains("2026-12-02"))
        #expect(!listed(try recording(before, today: "2026-12-05")).contains("2026-12-02"))
    }

    @Test("a card bill typed into the balances is on the list until the dues are read as none")
    func typedDues() {
        var finance = FinanceWorkspace()
        finance.cards = [FinanceCard(id: "typed", name: "Typed card", outstanding: 24_000, dueDate: "2026-12-02")]
        func listed(_ finance: FinanceWorkspace) -> [OverdueItem] {
            var plan = PlanData()
            plan.financeWorkspace = finance
            return TodoList.items(plan: plan, cards: CardsWorkspace(), today: "2026-12-05")
        }
        let item = listed(finance).first
        #expect(item?.id == "cardDue:\(TodoList.typedCardPrefix)typed")
        #expect(item?.title == "Typed card bill" && item?.amount == 24_000 && item?.isLate(on: "2026-12-05") == true)
        finance.cardDues = 0
        finance.asOf = "2026-12-03"
        #expect(listed(finance).isEmpty)
    }

    @Test("an overdue statement bill leaves the to-do list and the schedule once recorded")
    func overdue() throws {
        let before = workspace([statement("2026-11-12", due: "2026-12-02")])
        #expect(bills(before, today: "2026-12-05").first == "2026-12-02")
        let after = try recording(before, today: "2026-12-05")
        #expect(after.profiles[0].billPayments == [CardBillPayment(id: "pay-2026-12-02", statementClosed: "2026-11-12",
                                                                   dueDate: "2026-12-02", paidOn: "2026-12-05", amountINR: 3_293)])
        #expect(!bills(after, today: "2026-12-05").contains("2026-12-02"))
        #expect(CardSchedule.overdueBill(for: after.profiles[0], statements: after.statements, today: "2026-12-05") == nil)
        #expect(CardSchedule.payableBill(for: after.profiles[0], statements: after.statements, today: "2026-12-05") == nil,
                "nothing else has been billed")
    }

    @Test("a bill worked out from the card's days can be recorded, and the next one follows")
    func estimated() throws {
        let before = workspace()
        let after = try recording(before, today: "2026-12-25", amount: nil)
        #expect(after.profiles[0].billPayments?.first?.dueDate == "2027-01-01")
        #expect(after.profiles[0].billPayments?.first?.amountINR == nil)
        #expect(CardSchedule.upcoming(after, today: "2026-12-25").map(\.date) == ["2027-01-12", "2027-02-01"])
        // The paper for the paid cycle, dated two days after the card's usual day, is paid too.
        var imported = after
        imported.statements = [statement("2026-12-14", due: "2027-01-03")]
        #expect(!CardSchedule.upcoming(imported, today: "2026-12-25").contains { $0.date == "2027-01-03" })
    }

    @Test("a bill closing today, once recorded, is not offered again")
    func closingToday() throws {
        let after = try recording(workspace([statement("2026-12-12", due: "2027-01-01")]), today: "2026-12-12")
        #expect(CardSchedule.next(for: after.profiles[0], statements: after.statements, today: "2026-12-12").map(\.date)
            .allSatisfy { $0 != "2027-01-01" })
        #expect(CardSchedule.next(for: after.profiles[0], statements: [], today: "2026-12-12").map(\.date).contains("2027-02-01"))
    }

    @Test("a payment for one cycle leaves the next one to pay")
    func nextCycle() throws {
        let paid = try recording(workspace([statement("2026-11-12", due: "2026-12-02")]), today: "2026-11-20")
        var later = paid
        later.statements.append(statement("2026-12-12", due: "2027-01-01", total: 500))
        #expect(bills(later, today: "2026-12-20") == ["2027-01-01"])
    }

    @Test("no bill is payable before its statement closes, or for a card with no days")
    func nothingPayable() {
        #expect(CardSchedule.payableBill(for: axis, statements: [statement("2026-11-12", due: "2026-12-02", total: 0)],
                                         today: "2026-11-20") == nil, "nothing owed on it")
        let bare = CardProfile(id: "x", productKey: "p", nickname: "X")
        #expect(CardSchedule.payableBill(for: bare, statements: [], today: "2026-11-20") == nil)
    }

    @Test("a bad date or amount is refused, and removing a record brings the bill back")
    func refusedAndRemoved() throws {
        let before = workspace([statement("2026-11-12", due: "2026-12-02")])
        let bill = try #require(CardSchedule.payableBill(for: axis, statements: before.statements, today: "2026-11-20"))
        #expect(throws: SetupProblem.date) { try before.recordingPayment(of: bill, paidOn: "soon", amountINR: 1, id: "a") }
        #expect(throws: SetupProblem.paymentAmount) { try before.recordingPayment(of: bill, paidOn: "2026-11-20", amountINR: -1, id: "a") }
        let after = try recording(before, today: "2026-11-20")
        try CardsValidation.validate(after)
        #expect(after.removingPayment(id: "pay-2026-12-02", cardId: "axis") == before)
    }

    @Test("a cards file saved before payments were recorded still loads, and writes no new key")
    func olderFile() throws {
        let old = Data(#"{"schemaVersion":1,"profiles":[{"id":"axis","productKey":"p","nickname":"Axis","statementDay":12}]}"#.utf8)
        let loaded = try JSONDecoder().decode(CardsWorkspace.self, from: old)
        #expect(loaded.profiles[0].billPayments == nil)
        #expect(!String(decoding: try JSONEncoder().encode(loaded), as: UTF8.self).contains("billPayments"))
    }
}
