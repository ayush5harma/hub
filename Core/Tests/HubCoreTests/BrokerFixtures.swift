import Foundation

// Fictional broker reports in the layouts the two brokers export.

enum BrokerFixture {
    static let tradeHeading: [TestCell] = ["Stock name", "ISIN", "Quantity", "Buy date", "Buy price", "Buy value", "Sell date",
                                                  "Sell price", "Sell value", "Realised P&L", "Remark"]

    static func trade(_ name: String, _ isin: String, bought: String = "02-04-2025", sold: String, pnl: Double) -> [TestCell] {
        [.text(name), .text(isin), 10, .text(bought), 100, 1_000, .text(sold), 110, 1_100, .number(pnl), ""]
    }

    static func groww(_ change: (inout TestRows) -> Void = { _ in }) -> TestRows {
        var rows: TestRows = [
            ["Name", "Example Person"],
            ["Capital Gains Statement for stocks from 01-04-2026 To 24-12-2026"],
            [],
            ["Summary"],
            ["Realised P&L"],
            ["Intraday P&L", -1.20],
            ["Short Term P&L", 5_432.10],
            ["Long Term P&L", 12_345.60],
            [],
            ["Dividends", 1_500.5],
            [],
            ["Intraday trades"],
            tradeHeading,
            trade("EXAMPLE TEXTILES LTD", "INE000A00001", sold: "03-05-2026", pnl: -1.20),
            [],
            ["Short Term trades"],
            tradeHeading,
            trade("EXAMPLE FOODS LIMITED", "INE000A00002", sold: "19-10-2026", pnl: 4_000),
            trade("EXAMPLE GOLD ETF", "INF000A00003", sold: "20-10-2026", pnl: 1_000),
            trade("EXAMPLE FOODS LIMITED", "INE000A00002", sold: "21-11-2026", pnl: 432.10),
            [],
            ["Long Term trades"],
            tradeHeading,
            trade("EXAMPLE MOTORS LIMITED", "INE000A00004", sold: "01-09-2026", pnl: 12_000),
            trade("EXAMPLE NIFTY LIQUID BeES", "INF000A00005", sold: "02-09-2026", pnl: 345.60),
            [],
            ["Buyback trades"],
            tradeHeading,
            [],
            ["Disclaimer:"],
            ["This report is fictional and for a test. It covers no real trades"],
            ["Another sentence about intraday trades"]
        ]
        change(&rows)
        return rows
    }

    private static let client: TestRows = [["Client Name:", "Example Person"], ["Client PAN:", "AAAAA0000A"], ["Tax Year:", "2026-27"], []]

    private static func gains(_ title: String, _ categories: TestRows) -> TestRows {
        client + [
            [.text(title)],
            ["Asset Category", "Sell Value\n(a)", "Buy Value (b)", "Expense (c)", "Disallowed Losses (u/s 94(7)) (d)",
             "Taxable Gains/Losses\n(a -b -c + d)", "ITR Sections"]
        ] + categories
    }

    static var longTerm: TestRows {
        gains("Long Term Capital Gains Summary", [
            ["Equity", 250_000, 190_000, 0, 0, 60_000, "Schedule CG u/s LTCG - 112A"],
            ["Non-Equity (Listed)", 1_000, 900, 0, 0, 100, "..."],
            ["Non-Equity (Others)", 500, 450, 0, 0, 50, "..."],
            ["Buybacks", 0, 0, 0, 0, 0, "..."],
            ["Total", 251_500, 191_350, 0, 0, 60_150]
        ])
    }

    static var shortTerm: TestRows {
        gains("Short Term Capital Gains Summary", [
            ["Equity", 80_000, 90_000, 100, 0, -10_100, "..."],
            ["Non - Equity", 2_000, 1_500, 0, 0, 500, "..."],
            ["Buybacks", 300, 200, 0, 0, 100, "..."],
            ["Total", 82_300, 91_700, 100, 0, -9_500]
        ])
    }

    static var dividend: TestRows {
        client + [
            ["Dividend Summary"],
            ["Particulars", "Amount (₹)", "ITR Section"],
            ["Indian Stocks", 120, "..."],
            ["US Stocks", 2_500.75, "..."],
            ["Mutual Funds", 30, "..."],
            ["Total", 2_650.75],
            [],
            ["Dividends From US Stocks"],
            ["Name of the company", "Date Received", "Exchange Rates (SBI TT Buying Rates)", "Amount", "", "Tax deducted", "", "Broker Name"],
            ["", "", "", "US$", "INR", "US$", "INR", ""],
            ["Example Corp Common Stock", "2026-06-12", 85.10, 1.20, 102.12, 0.30, 25.53, "Drivewealth"],
            ["Sample Holdings Inc", "2026-09-15", 88.00, 27.26, 2_398.63, 6.82, 599.66, "Drivewealth"],
            [],
            ["Dividends From Indian Stocks"],
            ["Name of the company", "Date Received", "Amount"]
        ]
    }

    static func indmoney(longTerm: TestRows = longTerm, shortTerm: TestRows = shortTerm, dividend: TestRows = dividend) -> Data {
        TestWorkbook.make([("LTCG", longTerm), ("STCG", shortTerm), ("F&O", client), ("Dividend", dividend), ("Schedule FA", client)],
                          parts: [1, 3, 2, 4, 5])
    }

    static func changed(_ rows: TestRows, _ change: (inout TestRows) -> Void) -> TestRows {
        var rows = rows
        change(&rows)
        return rows
    }
}
