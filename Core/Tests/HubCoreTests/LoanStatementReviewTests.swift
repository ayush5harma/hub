import Foundation
import Testing
@testable import HubCore

// What an uploaded statement changes in a loan Hub already has. All figures are fictional.

/// The demo loan's account before any upload (scripts/make_demo_rich_seed.py, unshifted): one draw
/// released, a second not confirmed, September's interest paid and October's not.
private func demoLoan() -> HomeLoanStatus {
    HomeLoanStatus(
        lender: "Example Bank A", scheme: "Fictional", sanctionedOn: "2026-09-22", sanctionedAmount: 7_500_000, annualRate: 8.4,
        rateBasis: "", tenureMonths: 240, moratoriumMonths: 12, emi: 71_480, firstEMIDate: "2027-10-11",
        draws: [
            HomeDraw(id: "draw-1", plannedDate: "2026-09-28", amount: 4_000_000, status: .drawn, drawnOn: "2026-09-29"),
            HomeDraw(id: "draw-2", plannedDate: "2026-11-05", amount: 700_000, status: .unconfirmed),
            HomeDraw(id: "draw-3", plannedDate: "2026-11-28", amount: 1_000_000)
        ],
        account: HomeLoanAccount(asOf: "2026-10-31", outstanding: 4_028_536.99, source: "Fictional loan account statement",
                                 interest: [
                                    HomeLoanInterestEntry(id: "interest-1", appliedOn: "2026-09-30", amount: 1_841.10, paidOn: "2026-10-03"),
                                    HomeLoanInterestEntry(id: "interest-2", appliedOn: "2026-10-31", amount: 28_536.99)
                                 ]))
}

private func fixture() throws -> LoanStatement {
    try LoanStatementParser.parse(Data(contentsOf: loanFixtureURL))
}

private func statement(_ rows: [LoanSheet.Row], last4: String = "7890", downloaded: String = "Thu Dec 24 00:55:19 IST 2026",
                       period: String = "from 25/09/2026 to 24/12/2026") throws -> LoanStatement {
    try LoanSheet.parse(rows, header: ["Account Number: 000000\(last4)", "Statement Date :\(downloaded)",
                                       "STATEMENT OF ACCOUNT \(period)"])
}

@Suite("Loan statement: what it changes")
struct LoanStatementReviewTests {
    @Test("the fixture over the demo loan: some already recorded, the rest proposed")
    func fixtureOverDemo() throws {
        let review = try LoanStatementReview.make(loan: demoLoan(), statement: fixture())
        #expect(review.alreadyRecorded == 3, "the first draw and two months of interest")
        #expect(review.changes.map(\.kind) == [.balance, .release, .interest, .payment, .payment])
        #expect(review.changes.map(\.text) == [
            "Balance: ₹47,08,949.49 on 30 Nov 2026 (Hub has ₹40,28,536.99 on 31 Oct 2026)",
            "Mark the draw of ₹7,00,000 as drawn on 10 Nov 2026",
            "Add November 2026 interest of ₹30,412.50",
            "Record the payment of ₹1,841.10 on 3 Oct 2026: pays September 2026 interest",
            "Record the payment of ₹50,000 on 20 Nov 2026: pays October 2026 interest, ₹21,463.01 prepaid"
        ])
        #expect(review.notices.isEmpty && !review.olderThanHub && review.hasSomethingToSave)

        let account = try #require(review.loan.account)
        #expect(account.asOf == "2026-11-30" && account.statementTo == "2026-11-30" && account.accountLast4 == "7890")
        #expect(account.outstanding == 4_708_949.49 && account.charges == nil)
        #expect(account.source == "Loan account statement downloaded on 30 Nov 2026")
        #expect(account.interest.map(\.id) == ["interest-1", "interest-2", "interest-2026-11"])
        #expect(account.interest.map(\.paidOn) == ["2026-10-03", "2026-11-20", nil])
        #expect(account.payments?.map(\.id) == ["payment-2026-10-03", "payment-2026-11-20"])
        let draw = review.loan.draws[1]
        #expect(draw.status == .drawn && draw.drawnOn == "2026-11-10")
        #expect(review.loan.draws.count == 3)

        var plan = PlanData()
        plan.homeStatus = HomeStatus(asOf: "2026-11-30", loan: review.loan)
        #expect(throws: Never.self) { try PlanValidation.validate(plan) }
    }

    @Test("the same file twice proposes nothing")
    func twice() throws {
        let first = try LoanStatementReview.make(loan: demoLoan(), statement: fixture())
        let second = try LoanStatementReview.make(loan: first.loan, statement: fixture())
        #expect(second.changes.isEmpty && !second.hasSomethingToSave && second.loan == first.loan)
        #expect(second.alreadyRecorded == 7, "two draws, three months, two payments")
        // A month the owner un-ticked stays as the owner left it: nothing new settles it again.
        var edited = first.loan
        edited.account?.interest[1].paidOn = nil
        let third = try LoanStatementReview.make(loan: edited, statement: fixture())
        #expect(!third.hasSomethingToSave && third.loan.account?.interest[1].paidOn == nil)
    }

    @Test("a loan with no account yet gets one")
    func noAccount() throws {
        var loan = demoLoan()
        loan.account = nil
        let review = try LoanStatementReview.make(loan: loan, statement: fixture())
        #expect(review.changes.first?.text == "Balance: ₹47,08,949.49 on 30 Nov 2026")
        #expect(review.loan.account?.interest.map(\.id) == ["interest-2026-09", "interest-2026-10", "interest-2026-11"])
        #expect(review.loan.account?.interest.map(\.paidOn) == ["2026-10-03", "2026-11-20", nil])
    }

    @Test("a release matches a drawn draw within a rupee and three days, then an open draw, else is new")
    func releases() throws {
        let review = try LoanStatementReview.make(loan: demoLoan(), statement: try statement([
            ("02/10/2026", "TO TRF", " 40,00,000.50", " ", " 40,00,000.50 DR"),
            ("15/10/2026", "TO TRF", " 2,50,000.00", " ", " 42,50,000.50 DR")
        ], downloaded: "Sat Oct 31 10:00:00 IST 2026", period: "from 25/09/2026 to 31/10/2026"))
        #expect(review.alreadyRecorded == 1)
        #expect(review.loan.draws.map(\.id) == ["draw-1", "draw-2026-10-15", "draw-2", "draw-3"], "added in date order")
        let added = review.loan.draws[1]
        #expect(added.status == .drawn && added.drawnOn == "2026-10-15" && added.amount == 250_000)
        #expect(review.changes.contains { $0.text == "Add a draw of ₹2,50,000 released on 15 Oct 2026" })

        // Four days apart is another release, not the one recorded.
        let late = try LoanStatementReview.make(loan: demoLoan(), statement: try statement(
            [("03/10/2026", "TO TRF", " 40,00,000.00", " ", " 40,00,000.00 DR")],
            downloaded: "Sat Oct 31 10:00:00 IST 2026", period: "from 25/09/2026 to 31/10/2026"))
        #expect(late.alreadyRecorded == 0 && late.loan.draws.count == 4)
    }

    @Test("interest with another amount for the same month takes the statement's, keeping the owner's record")
    func interestAmount() throws {
        var loan = demoLoan()
        loan.account?.interest[0].note = "Paid at the branch"
        let review = try LoanStatementReview.make(loan: loan, statement: try statement([
            ("30/09/2026", "INTEREST", " 1,900.00", " ", " 40,01,900.00 DR")
        ], downloaded: "Sat Oct 31 10:00:00 IST 2026", period: "from 30/09/2026 to 31/10/2026"))
        let row = try #require(review.loan.account?.interest.first)
        #expect(row.id == "interest-1" && row.amount == 1_900 && row.paidOn == "2026-10-03" && row.note == "Paid at the branch")
        #expect(review.changes.contains { $0.text == "September 2026 interest: ₹1,841.10 becomes ₹1,900" })
    }

    @Test("a later statement of only recent months leaves older rows alone")
    func recentMonths() throws {
        let review = try LoanStatementReview.make(loan: demoLoan(), statement: try statement([
            ("30/11/2026", "INTEREST", " 28,000.00", " ", " 40,56,536.99 DR")
        ], period: "from 01/11/2026 to 24/12/2026"))
        let interest = try #require(review.loan.account?.interest)
        #expect(Array(interest.prefix(2)) == demoLoan().account?.interest)
        #expect(interest.count == 3)
        #expect(review.loan.draws == demoLoan().draws)
        // The period ends before the download day, and the balance is as of the period's end.
        #expect(review.loan.account?.asOf == "2026-12-24")
    }

    @Test("a payment settles unpaid interest oldest first; a month already marked paid in the period absorbs its own money")
    func allocation() {
        let interest = [
            HomeLoanInterestEntry(id: "old", appliedOn: "2026-06-30", amount: 500, paidOn: "2026-07-02"),
            HomeLoanInterestEntry(id: "a", appliedOn: "2026-09-30", amount: 1_000, paidOn: "2026-10-03"),
            HomeLoanInterestEntry(id: "b", appliedOn: "2026-10-31", amount: 2_000),
            HomeLoanInterestEntry(id: "c", appliedOn: "2026-11-30", amount: 3_000)
        ]
        let payments = [
            HomeLoanPayment(id: "p2", paidOn: "2026-11-05", amount: 1_500),
            HomeLoanPayment(id: "p1", paidOn: "2026-10-03", amount: 1_000),
            HomeLoanPayment(id: "p3", paidOn: "2026-12-02", amount: 9_000, charges: 100)
        ]
        let result = HomeLoanPaymentAllocation(payments: payments, interest: interest)
        #expect(result.covered == ["a": 1_000, "b": 2_000, "c": 3_000], "June was paid before these payments began")
        #expect(result.settledBy == ["a": "p1", "b": "p3", "c": "p3"], "p2 alone covers only part of October")
        #expect(result.prepaid == ["p1": 0, "p2": 0, "p3": 5_400])
        #expect(result.prepaidTotal == 5_400)
        // Alone, p2 starts after September was ticked, so all of it goes to October and completes nothing.
        let partial = HomeLoanPaymentAllocation(payments: [payments[0]], interest: interest)
        #expect(partial.covered == ["b": 1_500] && partial.settledBy.isEmpty)
        // Interest applied after the payment's day cannot have been paid by it.
        let early = HomeLoanPaymentAllocation(payments: [HomeLoanPayment(id: "p", paidOn: "2026-10-30", amount: 700)],
                                              interest: [interest[2]])
        #expect(early.covered.isEmpty && early.prepaidTotal == 700)
    }

    @Test("a part payment leaves the month unpaid until the rest arrives, in a later statement")
    func partPayment() throws {
        let first = try LoanStatementReview.make(loan: demoLoan(), statement: try statement([
            ("05/11/2026", "BY TRANSFER", " ", " 20,000.00", " 40,08,536.99 DR")
        ], downloaded: "Tue Nov 10 10:00:00 IST 2026", period: "from 01/11/2026 to 10/11/2026"))
        #expect(first.loan.account?.interest[1].paidOn == nil)
        #expect(first.changes.contains { $0.text == "Record the payment of ₹20,000 on 5 Nov 2026: ₹20,000 towards October 2026 interest" })
        let plan = HomeStatusSummary(status: HomeStatus(asOf: "2026-11-10", loan: first.loan), payments: [], today: "2026-11-10")
        #expect(plan.interestUnpaid == 8_536.99 && plan.interestPaid == 21_841.10)

        let second = try LoanStatementReview.make(loan: first.loan, statement: try statement([
            ("15/11/2026", "BY TRANSFER", " ", " 10,000.00", " 39,98,536.99 DR")
        ], downloaded: "Fri Nov 20 10:00:00 IST 2026", period: "from 11/11/2026 to 20/11/2026"))
        #expect(second.loan.account?.interest[1].paidOn == "2026-11-15")
        #expect(second.changes.contains { $0.text.hasSuffix("pays October 2026 interest, ₹1,463.01 prepaid") }, "\(second.changes)")
    }

    @Test("another account is refused")
    func otherAccount() throws {
        var loan = demoLoan()
        loan.account?.accountLast4 = "1111"
        #expect(throws: LoanStatementError.otherAccount(expected: "1111", found: "7890")) {
            try LoanStatementReview.make(loan: loan, statement: fixture())
        }
    }

    @Test("a statement older than what Hub has proposes nothing")
    func older() throws {
        var loan = demoLoan()
        loan.account?.asOf = "2026-12-01"
        let review = try LoanStatementReview.make(loan: loan, statement: fixture())
        #expect(review.olderThanHub && !review.hasSomethingToSave && review.changes.isEmpty && review.loan == loan)
        #expect(review.notices == ["This statement is of 30 Nov 2026, older than what Hub has (1 Dec 2026), so it cannot be saved."])
        var covered = demoLoan()
        covered.account?.statementTo = "2026-12-05"
        #expect(try LoanStatementReview.make(loan: covered, statement: fixture()).olderThanHub)
    }

    @Test("the same figures on a newer date change only the date")
    func dateOnly() throws {
        let first = try LoanStatementReview.make(loan: demoLoan(), statement: fixture())
        var newer = try fixture()
        newer = LoanStatement(accountLast4: newer.accountLast4, statementDate: "2026-12-10", periodFrom: newer.periodFrom,
                              periodTo: "2026-12-10", outstanding: newer.outstanding, unpaidCharges: 0, entries: newer.entries,
                              memoRows: 0, reversedBeforeStatement: 0, monthsWithoutInterest: [])
        let review = try LoanStatementReview.make(loan: first.loan, statement: newer)
        #expect(review.changes.isEmpty && review.hasSomethingToSave && review.isNewerDateOnly)
    }

    @Test("notices say what the statement does not show")
    func notices() throws {
        var statement = try fixture()
        statement = LoanStatement(accountLast4: nil, statementDate: statement.statementDate, periodFrom: statement.periodFrom,
                                  periodTo: statement.periodTo, outstanding: -12, unpaidCharges: 0, entries: [], memoRows: 0,
                                  reversedBeforeStatement: 200, monthsWithoutInterest: ["2026-11"])
        var loan = demoLoan()
        loan.account?.accountLast4 = "7890"
        let review = try LoanStatementReview.make(loan: loan, statement: statement)
        #expect(review.notices == [
            "The statement shows no interest for November 2026.",
            "₹200 of interest was taken back for a month before this statement. Check that month.",
            "The statement ends ₹12 in credit; Hub records the balance as zero.",
            "The statement shows no account number, so Hub could not check that it is the same account."
        ])
        #expect(review.loan.account?.outstanding == 0 && review.loan.account?.accountLast4 == "7890")
    }

    @Test("payments and the new account fields are optional, survive a round trip and are validated")
    func codingAndValidation() throws {
        let plain = try JSONEncoder().encode(demoLoan())
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("payments") && !text.contains("accountLast4") && !text.contains("statementTo") && !text.contains("charges"))
        let saved = try LoanStatementReview.make(loan: demoLoan(), statement: fixture()).loan
        #expect(try JSONDecoder().decode(HomeLoanStatus.self, from: JSONEncoder().encode(saved)) == saved)

        let bad: [(inout HomeLoanAccount) -> Void] = [
            { $0.payments = [HomeLoanPayment(id: " ", paidOn: "2026-10-03", amount: 1)] },
            { $0.payments = [HomeLoanPayment(id: "p", paidOn: "2026-10-03", amount: 1), HomeLoanPayment(id: "p", paidOn: "2026-10-04", amount: 1)] },
            { $0.payments = [HomeLoanPayment(id: "p", paidOn: "2026-02-30", amount: 1)] },
            { $0.payments = [HomeLoanPayment(id: "p", paidOn: "2026-10-03", amount: -1)] },
            { $0.payments = [HomeLoanPayment(id: "p", paidOn: "2026-10-03", amount: 1, charges: .nan)] },
            { $0.charges = -1 },
            { $0.statementTo = "31-10-2026" }
        ]
        for (index, edit) in bad.enumerated() {
            var loan = demoLoan()
            var account = try #require(loan.account)
            edit(&account)
            loan.account = account
            var plan = PlanData()
            plan.homeStatus = HomeStatus(asOf: "2026-11-30", loan: loan)
            #expect(throws: FinanceError.self, "case \(index)") { try PlanValidation.validate(plan) }
        }
    }

    @Test("unpaid charges are kept beside the balance so the parts still add up")
    func charges() throws {
        let review = try LoanStatementReview.make(loan: demoLoan(), statement: try statement([
            ("01/11/2026", "INSPECTION CHARGES", " 500.00", " ", " 40,29,036.99 DR")
        ], period: "from 01/11/2026 to 24/12/2026"))
        #expect(review.loan.account?.charges == 500)
        #expect(review.changes.first?.text.hasSuffix(", including ₹500 of charges not yet paid") == true, "\(review.changes)")
    }
}
