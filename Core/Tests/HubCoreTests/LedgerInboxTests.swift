import Testing
import Foundation
@testable import HubCore

/// Suggestions from assistants: nothing in the plan changes until the owner accepts one.
@Suite struct LedgerInboxTests {
    static func row(_ id: String, title: String = "Electricity bill", date: String = "2027-01-05",
                    link: String = "https://example.com/bill") -> LedgerInboxRow {
        LedgerInboxRow(id: id, addedOn: "2026-12-26", addedBy: "Duet", kind: "bill", title: title, date: date,
                       amount: "Rs 2,340", detail: "From the board email", link: link, row: 2)
    }
    static func plan(_ rows: [LedgerInboxRow]) -> PlanData {
        var plan = PlanData()
        plan.ledger = LedgerMerge.apply(LedgerMergeTests.answer([], inbox: rows), to: [], state: LedgerState(), at: "t").state
        return plan
    }

    @Test func rowsBecomeSuggestionsAndChangeNothing() {
        let plan = Self.plan([Self.row("aa11"), Self.row("aa11"), Self.row("bb22", title: "  "), Self.row("not an id!")])
        #expect(plan.ledger?.suggestions.map(\.id) == ["aa11"])
        #expect(plan.tasks.isEmpty)
        #expect(plan.ledger?.suggestions.first?.url?.absoluteString == "https://example.com/bill")
    }

    @Test func onlyWebLinksCanBeOpened() {
        for link in ["javascript:alert(1)", "file:///etc/hosts", "tel:100", "hub://settings", "not a link", ""] {
            #expect(Self.plan([Self.row("aa11", link: link)]).ledger?.suggestions.first?.url == nil, "\(link)")
        }
    }

    @Test func acceptingMakesAnOpenToDoAndOwesTheSheetAnAnswer() throws {
        var plan = Self.plan([Self.row("aa11")])
        plan.acceptSuggestion("aa11")
        let task = try #require(plan.tasks.first)
        #expect(task.id == "todo-ledger-aa11" && task.title == "Electricity bill" && task.dueDate == "2027-01-05")
        #expect(task.isOpen && !task.required && task.link == nil)
        #expect(task.notes == "Amount: Rs 2,340\nFrom the board email\nhttps://example.com/bill\nAdded by Duet through the shared ledger.")
        #expect(plan.ledger?.decisions == ["aa11": .taken])
        #expect(plan.ledger?.suggestions.isEmpty == true)
        plan.acceptSuggestion("aa11")
        #expect(plan.tasks.count == 1)
        try PlanValidation.validate(plan)
    }

    @Test func aDateThatCannotBeReadIsKeptAsTextNotAsADueDate() {
        var plan = Self.plan([Self.row("aa11", date: "early January")])
        plan.acceptSuggestion("aa11")
        #expect(plan.tasks.first?.dueDate == "")
        #expect(plan.tasks.first?.notes.hasPrefix("Date as written: early January\n") == true)
    }

    @Test func decliningAddsNothingAndTheRowIsNotOfferedAgainWhileItWaits() {
        var plan = Self.plan([Self.row("aa11"), Self.row("bb22")])
        plan.declineSuggestion("aa11")
        #expect(plan.tasks.isEmpty && plan.ledger?.decisions == ["aa11": .declined])
        // The sheet has not heard yet and sends the row again.
        let state = plan.ledger!
        let still = LedgerMerge.apply(LedgerMergeTests.answer([], inbox: [Self.row("aa11"), Self.row("bb22")]), to: [],
                                      state: state, at: "t").state
        #expect(still.suggestions.map(\.id) == ["bb22"] && still.decisions == ["aa11": .declined])
        #expect(still.handled == [LedgerHandled(id: "aa11", status: .declined)])
        // Once the row is gone from the answer, there is nothing left to say.
        let done = LedgerMerge.apply(LedgerMergeTests.answer([], inbox: [Self.row("bb22")]), to: [], state: state, at: "t").state
        #expect(done.decisions.isEmpty)
    }
}
