import Foundation
import Testing
@testable import HubCore

private func read(_ rows: TestRows, sheet: String = "Sheet1") throws -> BankStatementSummary {
    try BankStatementReader.read(TestWorkbook.make(sheet, rows))
}

private func dated(_ values: (String, Double)...) -> [BankDatedAmount] {
    values.map { BankDatedAmount(date: $0.0, amount: $0.1) }
}

@Suite("Bank statements: SBI")
struct SBIStatementTests {
    @Test("Reads the labels, the rows and every kind of narration, across line breaks inside words")
    func reads() throws {
        let summary = try read(BankFixture.sbi())
        #expect(summary.bank == .sbi)
        #expect(summary.accountLast4 == "2345")
        #expect(summary.periodFrom == "2026-04-01" && summary.periodTo == "2026-12-25")
        #expect(summary.closingBalance == 140_612)
        #expect(summary.rows == 7)
        #expect(summary.savingsInterest == dated(("2026-06-25", 2_535)))
        #expect(summary.depositInterest == dated(("2026-06-30", 1_764)))
        #expect(summary.taxPayments == dated(("2026-07-07", 25_000), ("2026-09-14", 15_000)))
        #expect(summary.dividends == dated(("2026-09-20", 450)))
    }

    @Test("A password-protected statement reads once opened")
    func protected() throws {
        let locked = TestOfficeEncryptor.encrypt(TestWorkbook.make("Sheet1", BankFixture.sbi()), password: "Fictional-1")
        #expect(throws: XLSXError.encrypted) { try BankStatementReader.read(locked) }
        #expect(try BankStatementReader.read(OfficeCrypto.decrypt(locked, password: "Fictional-1")).rows == 7)
    }

    @Test("An overdrawn balance is negative, and the Excel escape for a line break is a line break")
    func overdrawn() throws {
        let summary = try read(BankFixture.sbi {
            $0[6] = ["25/06/2026", "INTERES_x000D_\nT CREDIT", "", "", "2535.00", "122535.00CR"]
            $0[12] = ["01/10/2026", "DEP TFR NEFT", "", "", "56363.00", "1,40,612.00CR"]
            $0.insert(["02/10/2026", "WDL TFR", "", "141000.00", "", "388.00DR"], at: 13)
            $0[17] = ["1,20,000.00CR", "4", "4", "1,81,500.00", "61,112.00", "388.00DR"]
        })
        #expect(summary.closingBalance == -388)
        #expect(summary.savingsInterest == dated(("2026-06-25", 2_535)))
    }

    @Test("A statement that does not hold together is refused with a named error", arguments: [
        "account", "period", "summary", "date", "amount", "break", "brought", "closing", "debits", "credits", "drCount", "crCount",
        "blankSummaryValue"
    ])
    func refused(_ name: String) {
        let expected: BankStatementError
        let rows: TestRows
        switch name {
        case "account": rows = BankFixture.sbi { $0[2] = [] }; expected = .missing("account number")
        case "period": rows = BankFixture.sbi { $0[3] = ["Statement From  :  soon"] }; expected = .missing("statement period")
        case "summary": rows = BankFixture.sbi { $0[15] = [] }; expected = .missing("statement summary")
        case "date": rows = BankFixture.sbi { $0[8] = ["07-07", "CBDT", "", "25000.00", "", "99299.00"] }
            expected = .unreadable(row: 9, column: "date")
        case "amount": rows = BankFixture.sbi { $0[8] = ["07/07/2026", "CBDT", "", "25000.00", "", "about"] }
            expected = .unreadable(row: 9, column: "balance")
        case "break": rows = BankFixture.sbi { $0[7] = ["30/06/2026", "x", "", "", "1764.00", "124300.00"] }
            expected = .balanceBreak(row: 8)
        case "brought": rows = BankFixture.sbi { $0[16] = ["1,00,000.00CR", "3", "4", "40,500.00", "61,112.00", "1,40,612.00CR"] }
            expected = .balanceBreak(row: 7)
        case "closing": rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "3", "4", "40,500.00", "61,112.00", "1,40,000.00CR"] }
            expected = .closingMismatch
        case "debits": rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "3", "4", "40,000.00", "61,112.00", "1,40,612.00CR"] }
            expected = .totalsMismatch("debits")
        case "credits": rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "3", "4", "40,500.00", "61,000.00", "1,40,612.00CR"] }
            expected = .totalsMismatch("credits")
        case "drCount": rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "2", "4", "40,500.00", "61,112.00", "1,40,612.00CR"] }
            expected = .countMismatch("debits")
        case "crCount": rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "3", "5", "40,500.00", "61,112.00", "1,40,612.00CR"] }
            expected = .countMismatch("credits")
        default: rows = BankFixture.sbi { $0[16] = ["1,20,000.00CR", "3", "4", "", "61,112.00", "1,40,612.00CR"] }
            expected = .missing("statement summary")
        }
        #expect(throws: expected) { try read(rows) }
    }
}

@Suite("Bank statements: IndusInd")
struct IndusIndStatementTests {
    @Test("Reads newest-first rows, interest of both kinds (gross) and a tax payment")
    func reads() throws {
        let summary = try read(BankFixture.indusInd(), sheet: "FullStatementReport_2026-12-25")
        #expect(summary.bank == .indusInd)
        #expect(summary.accountLast4 == "2345")
        #expect(summary.periodFrom == "2025-12-01" && summary.periodTo == "2026-12-25")
        #expect(summary.closingBalance == 49_418)
        #expect(summary.rows == 4)
        #expect(summary.savingsInterest == dated(("2026-10-01", 654)))
        // The narration's figure, before the tax the bank kept back.
        #expect(summary.depositInterest == dated(("2026-09-12", 1_764)))
        #expect(summary.depositTaxWithheld == dated(("2026-09-12", 176)))
        #expect(summary.taxPayments == dated(("2026-10-18", 5_000)))
        #expect(summary.dividends.isEmpty)
    }

    @Test("A statement that does not hold together is refused", arguments: [
        "account", "period", "noRows", "break", "oldestFirst", "date", "interest", "withheld"
    ])
    func refused(_ name: String) {
        let expected: BankStatementError
        let rows: TestRows
        switch name {
        case "account": rows = BankFixture.indusInd { $0[0] = [] }; expected = .missing("account number")
        case "period": rows = BankFixture.indusInd { $0[2] = [] }; expected = .missing("statement period")
        case "noRows": rows = BankFixture.indusInd { $0.removeLast(4) }; expected = .missing("transactions")
        case "break": rows = BankFixture.indusInd { $0[6] = [2, "2026-10-01", "Credit", "x", "", 655, 54_418] }
            expected = .balanceBreak(row: 7)
        case "oldestFirst": rows = BankFixture.indusInd { $0[5...8].reverse() }; expected = .balanceBreak(row: 8)
        case "date": rows = BankFixture.indusInd { $0[6] = [2, "soon", "Credit", "x", "", 654, 54_418] }
            expected = .unreadable(row: 7, column: "date")
        case "withheld": rows = BankFixture.indusInd { $0[7] = [3, "2026-09-12", "Credit", "Int:1764.00 and TAX:soon.[3]", "", 1588, 53_764] }
            expected = .unreadable(row: 8, column: "description")
        default: rows = BankFixture.indusInd { $0[7] = [3, "2026-09-12", "Credit", "Int:about and TAX:0.00.[3]", "", 1588, 53_764] }
            expected = .unreadable(row: 8, column: "description")
        }
        #expect(throws: expected) { try read(rows) }
    }
}

@Suite("Bank statements: IDFC FIRST and recognition")
struct IDFCStatementTests {
    @Test("Reads through the savings parser: interest across a line break, a tax payment, a numeric account")
    func reads() throws {
        let summary = try read(BankFixture.idfc(), sheet: "Account Statement")
        #expect(summary.bank == .idfcFirst)
        #expect(summary.accountLast4 == "2345")
        #expect(summary.periodFrom == "2026-04-01" && summary.periodTo == "2026-12-25")
        #expect(summary.closingBalance == 7_250)
        #expect(summary.rows == 3)
        #expect(summary.savingsInterest == dated(("2026-04-30", 100), ("2026-07-31", 150)))
        #expect(summary.taxPayments == dated(("2026-06-15", 3_000)))
        #expect(summary.depositInterest.isEmpty && summary.dividends.isEmpty)
        // The held-money working sees the same credits, and gets the very statement the summary was made from.
        let statement = try SavingsStatementParser.parse(TestWorkbook.make("Account Statement", BankFixture.idfc()))
        #expect(summary.savingsStatement == statement)
        #expect(try read(BankFixture.sbi()).savingsStatement == nil)
        #expect(statement.accountLast4 == "2345")
        #expect(statement.interestCredits.map(\.amount) == [100, 150])
    }

    @Test("The savings fixture reads as it does for held money, and its refusals are the parser's")
    func fixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ExampleSavingsStatement.xlsx")
        let summary = try BankStatementReader.read(Data(contentsOf: url))
        #expect(summary.bank == .idfcFirst && summary.accountLast4 == "0042" && summary.rows == 12)
        #expect(summary.savingsInterest == dated(("2026-04-30", 1_588), ("2026-06-01", 1_697)))
        #expect(throws: SavingsStatementError.closingMismatch) { try read(BankFixture.idfc { $0[4] = [10_000, 3_000, 250, 7_000] }) }
        #expect(throws: BankStatementError.missing("account number")) { try read(BankFixture.idfc { $0[0] = [] }) }
    }

    @Test("The bank is told from the columns, on whichever sheet they are; anything else is not a statement")
    func recognition() throws {
        let data = TestWorkbook.make([("Notes", [["Read me"]]), ("x", BankFixture.sbi())])
        #expect(try BankStatementReader.read(data).bank == .sbi)
        #expect(throws: BankStatementError.unknownBank) { try read([["Date", "Narration", "Amount"]]) }
        #expect(throws: XLSXError.notAWorkbook) { try BankStatementReader.read(Data("Date,Balance".utf8)) }
    }
}
