import Foundation
import Testing
@testable import HubCore

// The loan statement reader on the fictional fixture (scripts/make_loan_statement_fixture.py) and on sheets
// built here, so each broken shape is exactly the one named.

let loanFixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/ExampleLoanStatement.xlsx")

/// A statement in the export's layout. Rows are (date, description, debit, credit, balance) as the bank
/// prints them; the header lines and headings can be swapped out to break one thing at a time.
enum LoanSheet {
    typealias Row = (String, String, String, String, String)

    static let header = [
        "Example Bank\nEXAMPLE TOWN.", "Account Number: 1234567890", "Product Type: ExampleHome Ln",
        "Statement Date :Thu Dec 24 00:55:19 IST 2026", "Cleared Balance: 3000001.000",
        "STATEMENT OF ACCOUNT from 25/09/2026 to 24/12/2026"
    ]
    static let headings = ["Post Date", "Value\nDate", "Branch\nCode", "Cheque\nNumber", "Transaction Description", "Debit",
                           "Credit", "Balance"]

    static func make(_ rows: [Row], header: [String] = header, headings: [String] = headings,
                     footer: [String] = ["* Statement Downloaded By Someone on 24/12/2026", "END OF STATEMENT - from Internet Banking."])
        -> XLSXWorksheet {
        var all: [XLSXWorksheet.Row] = []
        func add(_ cells: [Int: String]) {
            all.append(XLSXWorksheet.Row(number: all.count + 1, cells: cells.mapValues(XLSXCell.text)))
        }
        for line in header { add([0: line]) }
        add(Dictionary(uniqueKeysWithValues: headings.enumerated().map { ($0.offset + 1, $0.element) }))
        for row in rows { add([1: row.0, 2: row.0, 3: "100", 4: " ", 5: row.1, 6: row.2, 7: row.3, 8: row.4]) }
        add([:])
        for line in footer { add([1: line]) }
        return XLSXWorksheet(rows: all)
    }

    static func parse(_ rows: [Row], header: [String] = header) throws -> LoanStatement {
        try LoanStatementParser.parse(make(rows, header: header))
    }
}

private func kinds(_ statement: LoanStatement) -> [LoanStatementEntry.Kind] { statement.entries.map(\.kind) }

@Suite("Loan statement: the reader")
struct LoanStatementParserTests {
    @Test("the fixture reads: last four only, period, date, final balance and every movement")
    func fixture() throws {
        let statement = try LoanStatementParser.parse(Data(contentsOf: loanFixtureURL))
        #expect(statement.accountLast4 == "7890")
        #expect(statement.statementDate == "2026-11-30")
        #expect(statement.periodFrom == "2026-09-22" && statement.periodTo == "2026-11-30")
        #expect(statement.outstanding == 4_708_949.49)
        #expect(statement.unpaidCharges == 0)
        #expect(statement.memoRows == 3, "the sanction, the repeated charge and the charge demand")
        #expect(kinds(statement) == [.charge, .charge, .charge, .chargesPaid, .release, .interest, .payment, .interest,
                                     .release, .payment, .interest])
        #expect(statement.entries.filter { $0.kind == .release }.map(\.amount) == [4_000_000, 700_000])
        #expect(statement.entries.filter { $0.kind == .release }.map(\.date) == ["2026-09-29", "2026-11-10"])
        #expect(statement.entries.filter { $0.kind == .interest }.map(\.amount) == [1_841.10, 28_536.99, 30_412.50])
        #expect(statement.entries.filter { $0.kind == .payment }.map(\.amount) == [1_841.10, 50_000])
        #expect(statement.entries.filter { $0.kind == .charge }.map(\.amount) == [1_350, 243, 200], "printed twice, counted once")
        #expect(statement.monthsWithoutInterest.isEmpty)
        let text = String(describing: statement)
        #expect(!text.contains("EXAMPLE") && !text.contains("1234567890"), "no name, address or full account number is kept")
    }

    @Test("a statement that opens mid-loan takes its opening balance from the first row")
    func midLoan() throws {
        let statement = try LoanSheet.parse([
            ("29/09/2026", "TO TRF UPI", " 1,00,000.00", " ", " 42,25,000.00 DR"),
            ("30/09/2026", "INTEREST", " 2,526.00", " ", " 42,27,526.00 DR"),
            ("03/10/2026", "BY TRANSFER", " ", " 2,526.00", " 42,25,000.00 DR")
        ])
        #expect(kinds(statement) == [.release, .interest, .payment])
        #expect(statement.outstanding == 4_225_000 && statement.memoRows == 0)
        // Opening with a payment works the same way.
        let paying = try LoanSheet.parse([("03/10/2026", "BY TRANSFER", " ", " 5,000.00", " 41,25,000.00 DR")])
        #expect(kinds(paying) == [.payment])
    }

    @Test("a balance that does not follow names the row and its date, and no amounts")
    func balanceBreak() {
        let rows: [LoanSheet.Row] = [
            ("29/09/2026", "TO TRF UPI", " 41,25,000.00", " ", " 41,25,000.00 DR"),
            ("31/10/2026", "INTEREST", " 2,526.00", " ", " 41,27,000.00 DR")
        ]
        #expect(throws: LoanStatementError.balanceBreak(row: 9, date: "2026-10-31")) { try LoanSheet.parse(rows) }
        let words = LoanStatementError.balanceBreak(row: 9, date: "2026-10-31").localizedDescription
        #expect(words.contains("9") && words.contains("31 Oct 2026") && !words.contains("41,2"), "\(words)")
    }

    @Test("interest and charges are told apart by their words; any other debit is a release")
    func classification() throws {
        var owed = 1_000_000.0
        let words = ["PART PERIOD INTEREST", "INT", "Documentation Charges", "GST", "PENAL CHARG", "CERSAI FEE", "NESL",
                     "INTERIOR WORKS", "TO TRF BUILDER"]
        let rows: [LoanSheet.Row] = words.map { description in
            owed += 100
            return ("02/10/2026", description, " 100.00", " ", String(format: " %.2f DR", owed))
        }
        #expect(kinds(try LoanSheet.parse(rows)) == [.interest, .interest, .charge, .charge, .charge, .charge, .charge,
                                                     .release, .release])
    }

    @Test("a payment pays unpaid charges first; what is left of it is the repayment")
    func chargesFirst() throws {
        let statement = try LoanSheet.parse([
            ("29/09/2026", "TO TRF UPI", " 1,00,000.00", " ", " 1,00,000.00 DR"),
            ("02/10/2026", "INSPECTION CHARGES", " 500.00", " ", " 1,00,500.00 DR"),
            ("03/10/2026", "BY TRANSFER", " ", " 2,500.00", " 98,000.00 DR"),
            ("05/10/2026", "GST", " 90.00", " ", " 98,090.00 DR")
        ])
        #expect(kinds(statement) == [.release, .charge, .payment, .charge])
        let payment = statement.entries[2]
        #expect(payment.amount == 2_500 && payment.toCharges == 500)
        #expect(statement.unpaidCharges == 90)
    }

    @Test("interest reversed by a credit is netted against that interest, not counted as a payment")
    func reversal() throws {
        let statement = try LoanSheet.parse([
            ("29/09/2026", "TO TRF UPI", " 1,00,000.00", " ", " 1,00,000.00 DR"),
            ("30/09/2026", "INTEREST", " 700.00", " ", " 1,00,700.00 DR"),
            ("01/10/2026", "INT REVERSAL", " ", " 200.00", " 1,00,500.00 DR"),
            ("02/10/2026", "BY TRANSFER INT", " ", " 500.00", " 1,00,000.00 DR")
        ])
        #expect(kinds(statement) == [.release, .interest, .payment], "a transfer in is a payment whatever its remark says")
        #expect(statement.entries[1].amount == 500)
        #expect(statement.reversedBeforeStatement == 0)
        let orphan = try LoanSheet.parse([("01/10/2026", "INTEREST REVERSED", " ", " 200.00", " 1,00,500.00 DR")])
        #expect(orphan.entries.isEmpty && orphan.reversedBeforeStatement == 200)
    }

    @Test("months the statement covers in full, with money owed throughout and no interest line, are listed")
    func missingInterest() throws {
        let statement = try LoanSheet.parse([
            ("29/09/2026", "TO TRF UPI", " 1,00,000.00", " ", " 1,00,000.00 DR"),
            ("31/10/2026", "INTEREST", " 700.00", " ", " 1,00,700.00 DR")
        ])
        // September is only partly in the statement (from the 25th) and December has not ended.
        #expect(statement.monthsWithoutInterest == ["2026-11"])
        let paidOff = try LoanSheet.parse([
            ("29/09/2026", "TO TRF UPI", " 1,00,000.00", " ", " 1,00,000.00 DR"),
            ("15/10/2026", "BY TRANSFER", " ", " 1,00,000.00", " 0.00 CR")
        ])
        #expect(paidOff.monthsWithoutInterest.isEmpty, "nothing owed all month, so no interest is expected")
    }

    @Test("each broken shape is its own error")
    func errors() {
        let one: [LoanSheet.Row] = [("29/09/2026", "TO TRF UPI", " 100.00", " ", " 100.00 DR")]
        func throwsError(_ expected: LoanStatementError, _ sheet: XLSXWorksheet, _ comment: Comment) {
            #expect(throws: expected, comment) { try LoanStatementParser.parse(sheet) }
        }
        var savings = LoanSheet.headings
        savings[0] = "Transaction Date"
        throwsError(.unknownLayout, LoanSheet.make(one, headings: savings), "other headings")
        throwsError(.unknownLayout, XLSXWorksheet(rows: []), "an empty sheet")
        throwsError(.noRows, LoanSheet.make([]), "no rows")
        throwsError(.notALoan, LoanSheet.make([("29/09/2026", "SALARY", " ", " 100.00", " 100.00 CR"),
                                               ("30/09/2026", "ATM", " 50.00", " ", " 50.00 CR")]), "nothing is ever owed")
        throwsError(.statementDateMissing, LoanSheet.make(one, header: LoanSheet.header.filter { !$0.hasPrefix("Statement Date") }), "date")
        throwsError(.periodMissing, LoanSheet.make(one, header: LoanSheet.header.filter { !$0.hasPrefix("STATEMENT OF") }), "period")
        throwsError(.periodMissing, LoanSheet.make(one, header: LoanSheet.header.dropLast() + ["STATEMENT OF ACCOUNT from 24/12/2026 to 25/09/2026"]), "backwards")
        throwsError(.outsidePeriod(row: 8, date: "2026-01-29"), LoanSheet.make([("29/01/2026", "TO TRF", " 100.00", " ", " 100.00 DR")]), "outside")
        throwsError(.unreadable(row: 8, column: "post date"), LoanSheet.make([("31/11/2026", "TO TRF", " 100.00", " ", " 100.00 DR")]), "no such day")
        throwsError(.unreadable(row: 8, column: "balance"), LoanSheet.make([("29/09/2026", "TO TRF", " 100.00", " ", " 100.00")]), "no DR or CR")
        throwsError(.unreadable(row: 8, column: "debit"), LoanSheet.make([("29/09/2026", "TO TRF", " one", " ", " 100.00 DR")]), "debit")
        throwsError(.unreadable(row: 8, column: "credit"), LoanSheet.make([("29/09/2026", "TO TRF", " ", " -5.00", " 100.00 DR")]), "credit")
    }

    @Test("a file that is not a workbook is the reader's error")
    func notAWorkbook() {
        #expect(throws: XLSXError.notAWorkbook) { try LoanStatementParser.parse(Data("not a zip".utf8)) }
    }
}
