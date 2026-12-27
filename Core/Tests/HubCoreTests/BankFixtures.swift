import Foundation

// Fictional statements in the three banks' layouts. Accounts, payees and amounts are invented; the layouts and
// narration shapes are the banks' own, with line breaks inside cells where the banks wrap.

enum BankFixture {
    /// SBI: oldest first, label and value in one cell, a summary block at the end. Opening 1,20,000; closing
    /// 1,40,612 after 4 credits of 61,112 and 3 debits of 40,500.
    static func sbi(_ change: (inout TestRows) -> Void = { _ in }) -> TestRows {
        var rows: TestRows = [
            ["State Bank of India"],
            ["Account Name  :  Mr. Example Person"],
            ["Account Number  :  00000012345"],
            ["Statement From  :  01-04-2026  to  25-12-2026"],
            [],
            ["Date", "Details", "Ref No/Cheque No", "Debit", "Credit", "Balance"],
            ["25/06/2026", "INTERES\nT CREDIT--", "", "", "2535.00", "122535.00"],
            ["30/06/2026", "DEP TFR\nINT TRF FRM 0000009\n9999 TO 00000012345 ", "TRANSFER", "", "1,764.00", "124299.00"],
            ["07/07/2026", "DEBIT-ATM CBDT EXAMPL\nE", "", "25000.00", "", "99299.00"],
            ["14/09/2026", "INB Central Board of D\nirect T--", "", "15000.00", "", "84299.00"],
            ["20/09/2026", "DEP TFR ACHCr EXAMPLE0001 EXAMPLE INDUS DI\nV 2026", "", "", "450.00", "84749.00"],
            ["21/09/2026", "WDL TFR UPI/EXAMPLE SHOP INTEREST", "", "500.00", "", "84249.00"],
            ["01/10/2026", "DEP TFR NEFT EXAMPLE EMPLOYER", "", "", "56363.00", "1,40,612.00"],
            [],
            ["Statement Summary : 01-04-2026  To  25-12-2026"],
            ["Brought Forward (₹)", "Dr Count", "Cr Count", "Total Debits (₹)", "Total Credits (₹)", "Closing Balance (₹)"],
            ["1,20,000.00CR", "3", "4", "40,500.00", "61,112.00", "1,40,612.00CR"],
            [],
            ["**This is a computer generated statement and does not require a signature."]
        ]
        change(&rows)
        return rows
    }

    /// IndusInd: newest first, no stated closing balance.
    static func indusInd(_ change: (inout TestRows) -> Void = { _ in }) -> TestRows {
        var rows: TestRows = [
            ["Account Number", "100000012345"],
            ["Customer Name", "Example Person"],
            ["Transaction From", "01 December 2025 TO 25 December 2026"],
            [],
            ["Sr.no", "Date", "Type", "Description", "Debit", "Credit", "Balance"],
            [1, "2026-10-18", "Debit", "IB CBDT TAX PAYMENT EXAMPLE", 5000, "", 49_418.0],
            [2, "2026-10-01", "Credit", "100000012345:Int.Pd:01-07-2026 to\n30-09-2026", "", 654, 54_418.0],
            [3, "2026-09-12", "Credit", "Int:1764.00 and TA\nX:176.00.[300000098765]", "", 1588, 53_764.0],
            [4, "2026-04-02", "Credit", "NEFT EXAMPLE REFUND", "-", "2,176.00", "52,176.00"]
        ]
        change(&rows)
        return rows
    }

    /// IDFC FIRST: the layout SavingsStatementParser reads.
    static func idfc(_ change: (inout TestRows) -> Void = { _ in }) -> TestRows {
        var rows: TestRows = [
            ["ACCOUNT NUMBER", 10_099_912_345],
            ["STATEMENT PERIOD", "01-Apr-2026 TO 25-Dec-2026"],
            [],
            ["Opening Balance", "Total Debit", "Total Credit", "Closing Balance"],
            [10_000, 3_000, 250, 7_250],
            [],
            ["Transaction Date", "Value Date", "Particulars", "Cheque No.", "Debit", "Credit", "Balance"],
            ["30-Apr-2026", "30-Apr-2026", "MONTHLY SAVINGS INTERE\nST CREDIT", "", "", 100, 10_100],
            ["15-Jun-2026", "15-Jun-2026", "IMPS/CBDT/EXAMPLE", "", 3_000, "", 7_100],
            ["31-Jul-2026", "31-Jul-2026", "MONTHLY INTEREST CREDIT", "", "", 150, 7_250]
        ]
        change(&rows)
        return rows
    }
}
