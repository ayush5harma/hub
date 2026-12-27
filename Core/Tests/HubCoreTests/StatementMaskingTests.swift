import XCTest
@testable import HubCore

/// What is taken out of statement text before it is sent, beyond card numbers: the screen names each kind,
/// so each has its own case here. All values are invented.
final class StatementMaskingTests: XCTestCase {
    func testPANsAreMaskedAlsoInsideAGSTNumber() {
        for (input, expected) in [
            ("PAN ABCDE1234F on file", "PAN [PAN] on file"),
            ("PAN:abcde1234f.", "PAN:[PAN]."),
            ("PAN XXXXX1234X", "PAN [PAN]"),
            ("GSTIN 29ABCDE1234F1Z5", "GSTIN [PAN]"),
        ] {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
        for text in ["Ref PU016182IU57MVGF7278", "Code ABCDE12345", "Code ABCD1234F", "XABCDE1234F"] {
            XCTAssertEqual(maskStatementText(text, terms: []), text, text)
        }
    }

    func testEmailAddressesAreMaskedBeforeTheTermsSoNoDomainIsLeft() {
        XCTAssertEqual(maskStatementText("Sent to jane.q+cards@mail.example.co.in.", terms: []), "Sent to [EMAIL].")
        XCTAssertEqual(maskStatementText("jane@example.com", terms: ["Jane"]), "[EMAIL]")
        XCTAssertEqual(maskStatementText("UPI merchant@okbank paid", terms: []), "UPI merchant@okbank paid", "a UPI id has no dot after the @")
    }

    func testRunsOfNineOrMoreDigitsKeepOnlyTheLastFour() {
        for (input, expected) in [
            ("A/c 123456789", "A/c XXXX6789"),
            ("Mobile +919876543210", "Mobile +XXXX3210"),
            ("UPI/412345678901/SHOP", "UPI/XXXX8901/SHOP"),
            ("IMPS123456789012", "IMPSXXXX9012"),
            ("Account XXXXXXX123456789 closed", "Account XXXXXXXXXXX6789 closed"),
            ("Ref 123456789012.", "Ref XXXX9012."),
        ] {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
        // Eight digits are dates and short references; a long whole number with paise is an amount.
        for text in ["Dates 22082026 22092026", "Limit 123456789.00", "Paid 1234567890.50 today", "Amount 1,23,45,678.90"] {
            XCTAssertEqual(maskStatementText(text, terms: []), text, text)
        }
    }

    func testEachKindIsCountedAndAnAlreadyMaskedNumberIsNot() {
        let text = """
        Jane Q Doe jane@example.com PAN ABCDE1234F
        Card 4111 1111 1111 1111 and XXXX XXXX XXXX 2222
        Account 123456789012
        """
        let masked = maskStatement(text, terms: ["Jane Q Doe"])
        XCTAssertEqual(masked.terms, 1)
        XCTAssertEqual(masked.emails, 1)
        XCTAssertEqual(masked.pans, 1)
        XCTAssertEqual(masked.cardNumbers, 1)
        XCTAssertEqual(masked.longNumbers, 1)
        XCTAssertEqual(masked.text, """
        [MASKED] [EMAIL] PAN [PAN]
        Card XXXX XXXX XXXX 1111 and XXXX XXXX XXXX 2222
        Account XXXX9012
        """)
        XCTAssertEqual(masked.summary, "1 name or address match, 1 card number, 1 e-mail address, 1 PAN and 1 long number masked")
    }

    func testTheSummaryNamesTermsAndCardsEvenWhenNoneAndOtherKindsOnlyWhenFound() {
        XCTAssertEqual(maskStatement("nothing here", terms: []).summary, "0 name or address matches and 0 card numbers masked")
        XCTAssertEqual(maskStatement("a@example.com b@example.com 4111111111111111", terms: []).summary,
                       "0 name or address matches, 1 card number and 2 e-mail addresses masked")
    }
}
