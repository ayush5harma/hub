import Foundation
import XCTest
@testable import HubCore

final class CardScheduleTests: XCTestCase {
    private func profile(_ id: String, statementDay: Int?, offset: Int?, cycleEndDay: Int? = nil, estimated: Bool = false) -> CardProfile {
        CardProfile(id: id, productKey: "p", nickname: id.capitalized, cycleEndDay: cycleEndDay, statementDay: statementDay,
                    dueOffsetDays: offset, datesEstimated: estimated)
    }

    private func statement(_ card: String, date: String, due: String?, total: Double? = nil) -> CardStatement {
        CardStatement(id: "\(card)-\(date)", cardId: card, kind: .monthly, statementDate: date, dueDate: due,
                      totals: CardStatementTotals(totalDue: total), importedAt: "",
                      reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
    }

    private func dates(_ items: [CardScheduleItem]) -> [String] { items.map { "\($0.kind.rawValue) \($0.date)" } }

    func testProfileDaysAcrossMonthAndYearEnds() {
        XCTAssertEqual(dates(CardSchedule.next(for: profile("axis", statementDay: 12, offset: 20), statements: [], today: "2026-11-15")),
                       ["due 2026-12-02", "statement 2026-12-12"], "the November bill is still to pay")
        XCTAssertEqual(dates(CardSchedule.next(for: profile("kiwi", statementDay: 20, offset: 20), statements: [], today: "2026-12-25")),
                       ["due 2027-01-09", "statement 2027-01-20"])
        XCTAssertEqual(dates(CardSchedule.next(for: profile("x", statementDay: 31, offset: 15), statements: [], today: "2027-02-10")),
                       ["due 2027-02-15", "statement 2027-02-28"])
        XCTAssertEqual(dates(CardSchedule.next(for: profile("x", statementDay: 15, offset: 20), statements: [], today: "2026-11-15")),
                       ["statement 2026-11-15", "due 2026-12-05"], "a statement due today is still upcoming")
        let fromCycle = CardSchedule.next(for: profile("c", statementDay: nil, offset: nil, cycleEndDay: 20), statements: [], today: "2026-11-15")
        XCTAssertEqual(dates(fromCycle), ["statement 2026-11-20"], "no due offset known: no due date is invented")
        XCTAssertTrue(fromCycle[0].estimated)
    }

    func testAStatementBillPastItsDateStaysOverdueUntilTheNextStatementCloses() {
        let axis = profile("axis", statementDay: 12, offset: 20)
        let s = statement("axis", date: "2026-11-12", due: "2026-12-02", total: 3_293)
        func overdue(_ today: String, _ statements: [CardStatement], settled: String? = nil) -> CardScheduleItem? {
            CardSchedule.overdueBill(for: axis, statements: statements, today: today, settledThrough: settled)
        }
        XCTAssertNil(overdue("2026-12-02", [s]), "due today is the next due date, not an overdue one")
        XCTAssertEqual(overdue("2026-12-03", [s])?.date, "2026-12-02")
        XCTAssertEqual(overdue("2026-12-03", [s])?.amountINR, 3_293)
        XCTAssertEqual(overdue("2026-12-11", [s])?.kind, .due)
        XCTAssertNil(overdue("2026-12-12", [s]), "a newer statement has closed: whatever was left is on that one")
        XCTAssertNil(overdue("2026-12-03", [s], settled: "2026-11-30"), "the owner owed nothing after it closed")
        XCTAssertNil(overdue("2026-12-03", [statement("axis", date: "2026-11-12", due: "2026-12-02", total: 0)]))
        XCTAssertNil(overdue("2026-12-03", [statement("axis", date: "2026-11-12", due: "2026-12-02", total: -10)]))
        XCTAssertNil(overdue("2026-12-03", [statement("axis", date: "2026-11-12", due: "2026-12-02")]),
                     "no printed total: nothing is known to be unpaid")
        XCTAssertNil(overdue("2026-12-03", []), "an estimated cycle is never called overdue")
    }

    func testLatestStatementDrivesDatesAndAmount() {
        let axis = profile("axis", statementDay: 12, offset: 20)
        let s = statement("axis", date: "2026-11-12", due: "2026-12-02", total: 3_293)
        let items = CardSchedule.next(for: axis, statements: [s], today: "2026-11-15")
        XCTAssertEqual(dates(items), ["due 2026-12-02", "statement 2026-12-12"])
        XCTAssertEqual(items.first?.amountINR, 3_293)
        XCTAssertFalse(items[0].estimated)

        let bare = profile("idfc", statementDay: nil, offset: nil)
        let old = statement("idfc", date: "2026-10-22", due: "2026-11-06")
        XCTAssertEqual(dates(CardSchedule.next(for: bare, statements: [old], today: "2026-11-15")),
                       ["statement 2026-11-22", "due 2026-12-07"], "day and offset learned from the latest statement")
        let today = statement("idfc", date: "2026-11-15", due: "2026-11-30")
        XCTAssertEqual(dates(CardSchedule.next(for: bare, statements: [old, today], today: "2026-11-15")),
                       ["due 2026-11-30", "statement 2026-12-15"], "an imported statement is not upcoming again")
    }

    func testTheOpenBillComesBeforeTheNextStatementWhenNothingWasImported() {
        let axis = profile("axis", statementDay: 12, offset: 20)
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [], today: "2026-12-25")),
                       ["due 2027-01-01", "statement 2027-01-12"])
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [], today: "2027-01-01")),
                       ["due 2027-01-01", "statement 2027-01-12"], "still due on the day itself")
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [], today: "2027-01-02")),
                       ["statement 2027-01-12", "due 2027-02-01"], "once it has passed, the next bill")
        let estimated = CardSchedule.next(for: profile("hdfc", statementDay: 15, offset: 20, estimated: true), statements: [], today: "2026-12-25")
        XCTAssertEqual(dates(estimated), ["due 2027-01-04", "statement 2027-01-15"])
        XCTAssertTrue(estimated[0].estimated)
    }

    /// Owner, 25 Dec 2026: "all card dues have been paid". With card dues of zero on a day, a bill whose
    /// statement closed on or before that day is settled and is not shown as due.
    func testBillsClosedByTheDayTheOwnerOwedNothingAreSettled() {
        let axis = profile("axis", statementDay: 12, offset: 20)
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [], today: "2026-12-25", settledThrough: "2026-12-25")),
                       ["statement 2027-01-12", "due 2027-02-01"], "the December bill is paid: the next one is February's")
        let december = statement("axis", date: "2026-12-12", due: "2027-01-01", total: 60_973.4)
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [december], today: "2026-12-25", settledThrough: "2026-12-25")),
                       ["statement 2027-01-12", "due 2027-02-01"], "an imported bill that is paid is not due either")
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [december], today: "2026-12-25", settledThrough: "2026-12-11")),
                       ["due 2027-01-01", "statement 2027-01-12"], "a bill that closed after the day he owed nothing is still due")
        let late = profile("late", statementDay: 26, offset: 20)
        XCTAssertEqual(dates(CardSchedule.next(for: late, statements: [], today: "2026-12-27", settledThrough: "2026-12-25")),
                       ["due 2027-01-15", "statement 2027-01-26"], "a statement of 26 Dec is not covered by 25 Dec")
        var workspace = CardsWorkspace(profiles: [axis])
        workspace.settledThrough = "2026-12-25"
        XCTAssertEqual(dates(CardSchedule.upcoming(workspace, today: "2026-12-25")), ["statement 2027-01-12", "due 2027-02-01"])
    }

    func testCardDuesOfZeroOnADayIsTheSettledDay() {
        var finance = FinanceWorkspace()
        XCTAssertNil(finance.cardsSettledThrough, "nothing entered")
        finance.cardDues = 0; finance.asOf = "2026-12-25"
        XCTAssertEqual(finance.cardsSettledThrough, "2026-12-25")
        finance.cardDues = 1_200
        XCTAssertNil(finance.cardsSettledThrough, "something is owed")
        finance.cardDues = 0; finance.asOf = "soon"
        XCTAssertNil(finance.cardsSettledThrough, "no day to go by")
    }

    func testABillNewerThanTheLastImportIsNotSkipped() {
        let axis = profile("axis", statementDay: 12, offset: 20)
        let november = statement("axis", date: "2026-11-12", due: "2026-12-02", total: 3_293)
        let items = CardSchedule.next(for: axis, statements: [november], today: "2026-12-25")
        XCTAssertEqual(dates(items), ["due 2027-01-01", "statement 2027-01-12"])
        XCTAssertNil(items[0].amountINR, "the November total is not the December bill")
        let undated = statement("axis", date: "2026-12-12", due: nil)
        XCTAssertEqual(dates(CardSchedule.next(for: axis, statements: [undated], today: "2026-12-25")),
                       ["due 2027-01-01", "statement 2027-01-12"], "a statement without a printed due date uses the card's days")
    }

    func testDebitAndInactiveCardsHaveNoSchedule() {
        var debit = profile("sbi", statementDay: 1, offset: 1)
        debit.isDebit = true
        var closed = profile("old", statementDay: 1, offset: 1)
        closed.active = false
        XCTAssertTrue(CardSchedule.next(for: debit, statements: [], today: "2026-11-15").isEmpty)
        XCTAssertTrue(CardSchedule.next(for: closed, statements: [], today: "2026-11-15").isEmpty)
    }

    func testRemindersCarryMarkersTitlesAndSkipUnsafeIds() throws {
        let ws = CardsWorkspace(profiles: [profile("axis-airtel", statementDay: 12, offset: 20),
                                           profile("hdfc", statementDay: 15, offset: 20, estimated: true),
                                           profile("bad/id", statementDay: 1, offset: 1)],
                                statements: [statement("axis-airtel", date: "2026-11-12", due: "2026-12-02", total: 3_293.5)])
        let rows = CardSchedule.reminders(ws, today: "2026-11-15")
        XCTAssertFalse(rows.contains { $0.item.cardId == "bad/id" })
        XCTAssertEqual(rows.map(\.date), rows.map(\.date).sorted())
        let due = try XCTUnwrap(rows.first { $0.item.cardId == "axis-airtel" && $0.item.kind == .due })
        XCTAssertEqual(due.marker.absoluteString, "hub://finance/cards/axis-airtel/due/2026-12-02")
        XCTAssertEqual(due.title, "Axis-Airtel payment due · ₹3,293.50")
        XCTAssertEqual(due.time, "09:00")
        XCTAssertEqual(due.due, RoadmapEngine.dueDate(date: "2026-12-02", time: "09:00"))
        XCTAssertTrue(rows.contains { $0.item.cardId == "hdfc" && $0.title.hasSuffix("(estimated)") })
        let parsed = try XCTUnwrap(CardSchedule.parseMarker(due.marker))
        XCTAssertEqual(parsed.cardId, "axis-airtel")
        XCTAssertEqual(parsed.kind, .due)
        XCTAssertEqual(parsed.date, "2026-12-02")
        XCTAssertNil(CardSchedule.parseMarker(URL(string: "hub://finance/roadmap/x")))
        XCTAssertNil(CardSchedule.parseMarker(URL(string: "hub://finance/cards/a/paid/2026-12-02")))
    }
}
