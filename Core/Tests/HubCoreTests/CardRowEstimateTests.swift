import Foundation
import XCTest
@testable import HubCore

/// Synthetic statement text only, shaped like the layouts the issuers print: no real names, numbers
/// or amounts.
final class CardRowEstimateTests: XCTestCase {
    func testIciciDashedMonthDates() {
        let text = """
        Statement Period
        01/04/2025 TO 31/03/2026
        TRANSACTION DETAILS
        Card Number : Date Ref. Number Transaction Details Currency International amount Amount
        04-APR-25 11111111111111111111111 SHOP ONE MUMBAI IN 0.00 100.00
        05-APR-25 AA000000AAAAAAAA0001 BBPS Payment Received 0.00 -100.00
        18-MAY-25 11111111111111111111112 SHOP TWO HTTPS://EXAMPLE.IN
        MUMBAI
        0.00 250.00
        09-JUN-25 11111111111111111111113 FOREIGN SHOP USD 12.00 1,000.00
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 4, "a row wrapped over three lines is still one date")
    }

    func testIciciHeaderWithTheDateAfterTheTransactionDetailsWords() {
        let text = """
        Statement Period
        01/04/2025 TO 31/03/2026
        TRANSACTION DETAILS
        Ser. Number Transaction Details Currency International
        amount Card Number : Date Amount
        04-APR-25 111 SHOP ONE 0.00 100.00
        05-APR-25 112 SHOP TWO 0.00 -100.00
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 2)
    }

    func testAxisDayMonthQuoteYearDatesAndAHeaderSplitAcrossLines() {
        let text = """
        Payment Due Date
        02 Dec '26
        Selected Statement Month
        Nov 2026
        End of Summary
        D
        a
        te Tra
        nsa
        ction Det
        ails Amount (INR) Debit/Credit
        11 Oct '26 SHOP ONE,CITY ₹ 100.00 Debit
        12 Oct '26 SHOP TWO,CITY ₹ 1,200.00 Debit
        13 Oct '26
        PAYMENT RECEIVED
        ₹ 500.00 Credit
        **End of Transaction Summary**
        Offers valid till 31 Dec '26
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 3, "the due date is above the header, the offer below the end marker")
    }

    func testIdfcDayMonthShortYearDates() {
        let text = """
        Credit Card Statement
        23/Aug/2026 - 22/Sep/2026
        Statement Period
        23/Aug/2026 - 22/Sep/2026
        YOUR TRANSACTIONS
        Transaction
        Date
        Transaction Details
        EMI
        Amount
        23 Aug 26 SHOP ONE, CITY 1,000.00 DR
        24 Aug 26 SHOP TWO, CITY
        500.00 DR
        25 Aug 26 PAYMENT RECEIVED 1,500.00 CR
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 3)
    }

    func testYesDatesInAColumnStreamOfTheirOwnAreCountedAnywhereOnALine() {
        let text = """
        Statement for TEST BANK Card Number 4111XXXXXXXX1111
        Statement Period:
        11/09/2026 To 10/10/2026
        Statement Date : 11/10/2026
        Payment Due Date: 31/10/2026
        Statement Details
        Date Transaction Details Merchant Category Amount (Rs.)
        12/09/2026 UPI_ONE Ref No: AA1 13/09/2026 UPI_TWO Ref No: AA2 14/09/2026 UPI_THREE Ref No: AA3
        100.00 Dr
        250.00 Dr
        75.00 Cr
        15/09/2026 UPI_FOUR Ref No: AA4
        20.00 Dr
        ------------------End of the Statement------------------
        Customers' liability policy dated 06/07/2026 applies.
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 4)
    }

    func testDashedNumericDates() {
        let text = """
        Date Transaction Description Amount
        12-09-2026 SHOP ONE 100.00
        13-09-2026 SHOP TWO 200.00
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 2)
    }

    func testStatementPeriodDueAndStatementDatesAfterTheHeaderAreLeftOut() {
        // A page break repeats the header and the statement's own dates between rows.
        let text = """
        Date Transaction Details Amount
        12/09/2026 SHOP ONE 100.00
        Statement Period: 11/09/2026 To 10/10/2026
        Payment Due Date: 31/10/2026
        Statement Date : 11/10/2026
        11/09/2026 TO 10/10/2026
        13/09/2026 SHOP TWO 200.00
        Date Transaction Details Amount
        14/09/2026 SHOP THREE 300.00
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 3)
    }

    func testNothingBeforeTheFirstHeaderCounts() {
        let text = """
        Opening balance as on 01/09/2026
        Statement Date : 11/10/2026
        Date Transaction Details Amount
        12/09/2026 SHOP ONE 100.00
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 1)
    }

    func testNoTransactionTableHeaderGivesNil() {
        XCTAssertNil(estimatedTransactionRows(in: ""))
        XCTAssertNil(estimatedTransactionRows(in: "Statement Date : 11/10/2026\nTotal due 100.00\n12/09/2026 looks like a row"))
        XCTAssertNil(estimatedTransactionRows(in: "Please update your transaction details in the app 12/09/2026"),
                     "\"update\" is not \"date\"")
    }

    func testAHeaderWithNoRowsEstimatesZero() {
        XCTAssertEqual(estimatedTransactionRows(in: "Date Transaction Details Amount\nNo transactions this cycle"), 0)
    }

    func testTokensGluedToOtherDigitsOrAmountsAreNotDates() {
        let text = """
        Date Transaction Details Amount
        REF-12-09-2026 SHOP 100.00
        22/Sep/2026 SHOP 100.00
        22 Sep 26.50 SHOP
        """
        XCTAssertEqual(estimatedTransactionRows(in: text), 0)
    }

    func testRowCheckThresholdIsNinetyPercentOfAnEstimateOfAtLeastFive() {
        XCTAssertTrue(CardRowCheck(extracted: 107, estimated: 125).looksShort, "the annual statement that lost two blocks of nine")
        XCTAssertTrue(CardRowCheck(extracted: 8, estimated: 10).looksShort)
        XCTAssertFalse(CardRowCheck(extracted: 9, estimated: 10).looksShort, "exactly 90% is not short")
        XCTAssertFalse(CardRowCheck(extracted: 125, estimated: 125).looksShort)
        XCTAssertFalse(CardRowCheck(extracted: 130, estimated: 125).looksShort, "more rows than dates is not short")
        XCTAssertTrue(CardRowCheck(extracted: 4, estimated: 5).looksShort)
        XCTAssertFalse(CardRowCheck(extracted: 0, estimated: 4).looksShort, "an estimate under 5 is too small to judge")
        XCTAssertFalse(CardRowCheck(extracted: 0, estimated: 0).looksShort)
        XCTAssertTrue(CardRowCheck(extracted: 0, estimated: 5).looksShort)
    }

    // MARK: import

    private func rows(_ count: Int) -> [StatementExtractionTransaction] {
        (0..<count).map { $0 + 1 }.map {
            StatementExtractionTransaction(date: String(format: "2026-09-%02d", $0), description: "Shop \($0)", amount: 10,
                                           direction: .debit, kind: .purchase, channel: .online, merchantKey: nil, category: .shopping)
        }
    }

    func testImportCarriesTheRowCheckOnlyWhenGivenAnEstimate() throws {
        let ws = CardsWorkspace(profiles: [CardProfile(id: "axis", productKey: "axis-airtel", nickname: "Axis", network: .mastercard,
                                                      last4: "1111", cycleEndDay: 11)])
        func run(rows count: Int, estimate: Int?) throws -> CardRowCheck? {
            let ex = StatementExtraction(issuer: "Test Bank", cardLast4: "1111", kind: .annual, transactions: rows(count))
            return try CardImporter.importStatement(ex, into: ws, importedAt: "", model: nil, estimatedRows: estimate).rowCheck
        }
        XCTAssertNil(try run(rows: 3, estimate: nil), "existing callers get no check")
        XCTAssertEqual(try run(rows: 12, estimate: 20), CardRowCheck(extracted: 12, estimated: 20))
        XCTAssertEqual(try run(rows: 12, estimate: 20)?.looksShort, true)
        XCTAssertEqual(try run(rows: 20, estimate: 20)?.looksShort, false)
        XCTAssertEqual(try run(rows: 0, estimate: 3)?.looksShort, false, "estimate below 5")
    }
}
