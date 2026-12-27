import Foundation
import Testing
@testable import HubCore

private func groww(_ rows: TestRows) throws -> GrowwCapitalGains {
    try BrokerReports.growwCapitalGains(TestWorkbook.make("Sheet1", rows))
}

private func dated(_ values: (String, Double)...) -> [BankDatedAmount] {
    values.map { BankDatedAmount(date: $0.0, amount: $0.1) }
}

@Suite("Broker reports: Groww capital gains")
struct GrowwReportTests {
    @Test("Totals per instrument with their sale dates, a class guess, intraday and dividends")
    func reads() throws {
        let report = try groww(BrokerFixture.groww())
        #expect(report.periodFrom == "2026-04-01" && report.periodTo == "2026-12-24")
        #expect(report.rows == 6)
        #expect(report.dividends == 1_500.5)
        #expect(report.intraday == dated(("2026-05-03", -1.20)))
        #expect(report.shortTerm.map(\.name) == ["EXAMPLE FOODS LIMITED", "EXAMPLE GOLD ETF"])
        #expect(report.shortTerm.map(\.isin) == ["INE000A00002", "INF000A00003"])
        #expect(report.shortTerm.map(\.instrumentClass) == [.equity, .other])
        #expect(report.shortTerm[0].sales == dated(("2026-10-19", 4_000), ("2026-11-21", 432.10)))
        #expect(abs(report.shortTerm[0].gain - 4_432.10) < 0.001)
        #expect(report.longTerm.map(\.instrumentClass) == [.equity, .other])
        #expect(report.longTerm.map(\.gain) == [12_000, 345.60])
    }

    @Test("The class guess goes by the name", arguments: [
        ("Example Gold BeES", BrokerInstrumentClass.other), ("Example Silver ETF", .other), ("LIQUID fund", .other),
        ("Example Gilt 10Y", .other), ("Bharat Bond 2030", .other), ("Example Debt Index", .other), ("Example Steel Ltd", .equity)
    ])
    func guess(name: String, expected: BrokerInstrumentClass) {
        #expect(BrokerReports.instrumentClass(named: name) == expected)
    }

    @Test("A section with no trades and nothing in the summary reads")
    func noTrades() throws {
        let report = try groww(BrokerFixture.groww {
            $0[5] = ["Intraday P&L", 0]
            $0[13] = []
        })
        #expect(report.intraday.isEmpty && report.rows == 5)
    }

    @Test("Each section repeats the heading row, a section may be empty, and nothing after the disclaimer is data")
    func tail() throws {
        let report = try groww(BrokerFixture.groww())
        #expect(report.rows == 6)
        #expect(report.buybackShortTerm.isEmpty && report.buybackLongTerm.isEmpty)
        // Under the disclaimer even a line that looks like a trade is not one.
        let after = try groww(BrokerFixture.groww {
            $0.append(BrokerFixture.trade("EXAMPLE AFTER LTD", "INE000A00009", sold: "soon", pnl: 1))
            $0.append(BrokerFixture.tradeHeading)
        })
        #expect(after == report)
        let none = try groww(BrokerFixture.groww {
            $0[5] = ["Intraday P&L", 0]
            $0[13] = []
        })
        #expect(none.intraday.isEmpty && none.shortTerm.count == 2)
    }

    @Test("Buyback trades are equity of their own, apart from intraday, short or long by how long they were held")
    func buybacks() throws {
        let report = try groww(BrokerFixture.groww {
            $0.insert(contentsOf: [
                BrokerFixture.trade("EXAMPLE GOLD MINES LTD", "INE000A00006", bought: "04-07-2025", sold: "04-07-2026", pnl: 70),
                BrokerFixture.trade("EXAMPLE GOLD MINES LTD", "INE000A00006", bought: "04-07-2025", sold: "05-07-2026", pnl: 30),
                BrokerFixture.trade("EXAMPLE PAINTS LTD", "INE000A00007", bought: "29-02-2024", sold: "01-03-2025", pnl: -5)
            ], at: 28)
        })
        #expect(report.rows == 9)
        // Twelve months to the day is still short term. A share bought back is a share, whatever its name.
        #expect(report.buybackShortTerm.map(\.sales) == [dated(("2026-07-04", 70))])
        #expect(report.buybackLongTerm.map(\.sales) == [dated(("2026-07-05", 30)), dated(("2025-03-01", -5))])
        #expect((report.buybackShortTerm + report.buybackLongTerm).allSatisfy { $0.instrumentClass == .equity })
        #expect(report.intraday.count == 1)
        #expect(report.longTerm.map(\.gain) == [12_000, 345.60])
    }

    @Test("A title this reader does not know is refused, whether or not its rows would change a total", arguments: [
        "named", "otherwiseNamed", "first", "noHeading", "buybackBuyDate"
    ])
    func unknownSection(_ name: String) {
        let row = BrokerFixture.trade("EXAMPLE OTHER LTD", "INE000A00008", sold: "01-09-2026", pnl: 0)
        let expected: BrokerReportError
        let rows: TestRows
        switch name {
        case "named": rows = BrokerFixture.groww { $0.insert(contentsOf: [["Unlisted trades"], BrokerFixture.tradeHeading, row], at: 25) }
            expected = .unreadable(sheet: "Sheet1", row: 26, column: "section title")
        case "otherwiseNamed": rows = BrokerFixture.groww { $0.insert(contentsOf: [["Rights entitlements"], BrokerFixture.tradeHeading, row], at: 25) }
            expected = .unreadable(sheet: "Sheet1", row: 27, column: "section title")
        case "first": rows = BrokerFixture.groww { $0.insert(contentsOf: [["Bond redemptions"], BrokerFixture.tradeHeading, row], at: 11) }
            expected = .unreadable(sheet: "Sheet1", row: 13, column: "section title")
        case "noHeading": rows = BrokerFixture.groww { $0.insert(row, at: 27); $0[27 + 1] = [] }
            expected = .unreadable(sheet: "Sheet1", row: 28, column: "column headings")
        default: rows = BrokerFixture.groww {
                $0.insert(BrokerFixture.trade("EXAMPLE PAINTS LTD", "INE000A00007", bought: "", sold: "01-03-2026", pnl: 5), at: 28)
            }
            expected = .unreadable(sheet: "Sheet1", row: 29, column: "buy date")
        }
        #expect(throws: expected) { try groww(rows) }
    }

    @Test("A section that does not add up to its summary figure, or cannot be read, is refused", arguments: [
        "shortSum", "longSum", "missingSection", "period", "summary", "sellDate", "pnl", "name", "otherFile"
    ])
    func refused(_ name: String) {
        let expected: BrokerReportError
        let rows: TestRows
        switch name {
        case "shortSum": rows = BrokerFixture.groww { $0[6] = ["Short Term P&L", 5_433.20] }; expected = .sumMismatch("short term trades")
        case "longSum": rows = BrokerFixture.groww { $0[24] = [] }; expected = .sumMismatch("long term trades")
        case "missingSection": rows = BrokerFixture.groww { $0.removeSubrange(21...24) }; expected = .sumMismatch("long term trades")
        case "period": rows = BrokerFixture.groww { $0[1] = ["Capital Gains Statement for stocks"] }; expected = .missing("statement period")
        case "summary": rows = BrokerFixture.groww { $0[7] = [] }; expected = .missing("Long Term P&L")
        case "sellDate": rows = BrokerFixture.groww { $0[17][6] = "soon" }
            expected = .unreadable(sheet: "Sheet1", row: 18, column: "sell date")
        case "pnl": rows = BrokerFixture.groww { $0[17][9] = "" }
            expected = .unreadable(sheet: "Sheet1", row: 18, column: "realised P&L")
        case "name": rows = BrokerFixture.groww { $0[17][0] = "" }
            expected = .unreadable(sheet: "Sheet1", row: 18, column: "stock name")
        default: rows = [["Holdings statement"]]; expected = .notThisReport
        }
        #expect(throws: expected) { try groww(rows) }
    }

    @Test("A rupee of rounding between the rows and the summary is allowed")
    func rounding() throws {
        #expect(try groww(BrokerFixture.groww { $0[6] = ["Short Term P&L", 5_433] }).rows == 6)
    }
}

@Suite("Broker reports: INDmoney consolidated tax report")
struct INDmoneyReportTests {
    @Test("Gains split equity and other, Indian dividends, and US dividends and tax as dated rupees")
    func reads() throws {
        let report = try BrokerReports.indmoneyTaxReport(BrokerFixture.indmoney())
        #expect(report.taxYear == "2026-27")
        #expect(report.equityLongTerm == 60_000 && report.otherLongTerm == 150)
        // Buybacks of shares count as equity.
        #expect(report.equityShortTerm == -10_000 && report.otherShortTerm == 500)
        #expect(report.indianStockDividends == 120 && report.mutualFundDividends == 30 && report.indianDividends == 150)
        #expect(report.usDividends == dated(("2026-06-12", 102.12), ("2026-09-15", 2_398.63)))
        #expect(report.usTaxWithheld == dated(("2026-06-12", 25.53), ("2026-09-15", 599.66)))
    }

    @Test("A year with no US dividends needs no table")
    func noUSDividends() throws {
        let report = try BrokerReports.indmoneyTaxReport(BrokerFixture.indmoney(dividend: BrokerFixture.changed(BrokerFixture.dividend) {
            $0[7] = ["US Stocks", 0]
            $0[9] = ["Total", 150]
            $0.removeSubrange(11...)
        }))
        #expect(report.usDividends.isEmpty && report.usTaxWithheld.isEmpty && report.indianDividends == 150)
    }

    @Test("Totals that do not add up, missing parts and two different years are refused", arguments: [
        "longTotal", "shortBuyTotal", "dividendTotal", "usTable", "usRow", "noTable", "noTotal", "noSheet", "years", "category",
        "usDate", "otherFile"
    ])
    func refused(_ name: String) {
        typealias Fixture = BrokerFixture
        let expected: BrokerReportError
        let data: Data
        switch name {
        case "longTotal": data = Fixture.indmoney(longTerm: Fixture.changed(Fixture.longTerm) { $0[10][5] = 60_000 })
            expected = .sumMismatch("long term gains")
        case "shortBuyTotal": data = Fixture.indmoney(shortTerm: Fixture.changed(Fixture.shortTerm) { $0[9][2] = 91_000 })
            expected = .sumMismatch("short term gains")
        case "dividendTotal": data = Fixture.indmoney(dividend: Fixture.changed(Fixture.dividend) { $0[9] = ["Total", 2_600] })
            expected = .sumMismatch("dividends")
        case "usTable": data = Fixture.indmoney(dividend: Fixture.changed(Fixture.dividend) { $0[15] = [] })
            expected = .sumMismatch("US dividends")
        case "usRow": data = Fixture.indmoney(dividend: Fixture.changed(Fixture.dividend) { $0[14][4] = "about" })
            expected = .unreadable(sheet: "Dividend", row: 15, column: "dividend in rupees")
        case "noTable": data = Fixture.indmoney(dividend: Fixture.changed(Fixture.dividend) { $0.removeSubrange(11...) })
            expected = .missing("US dividend table")
        case "noTotal": data = Fixture.indmoney(longTerm: Fixture.changed(Fixture.longTerm) { $0.removeLast() })
            expected = .missing("Total row")
        case "noSheet": data = TestWorkbook.make([("LTCG", Fixture.longTerm), ("Dividend", Fixture.dividend)])
            expected = .missing("STCG sheet")
        case "years": data = Fixture.indmoney(shortTerm: Fixture.changed(Fixture.shortTerm) { $0[2] = ["Tax Year:", "2025-26"] })
            expected = .yearsDiffer
        case "category": data = Fixture.indmoney(longTerm: Fixture.changed(Fixture.longTerm) { $0[9] = ["Virtual assets", 1, 0, 0, 0, 1] })
            expected = .unreadable(sheet: "LTCG", row: 10, column: "asset category")
        case "usDate": data = Fixture.indmoney(dividend: Fixture.changed(Fixture.dividend) { $0[14][1] = "June" })
            expected = .unreadable(sheet: "Dividend", row: 15, column: "date received")
        default: data = TestWorkbook.make("Sheet1", [["Holdings"]]); expected = .notThisReport
        }
        #expect(throws: expected) { try BrokerReports.indmoneyTaxReport(data) }
    }
}
