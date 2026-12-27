import Foundation
import XCTest
@testable import HubCore

/// Synthetic statements only: no real card numbers, names or amounts.
final class CardImportTests: XCTestCase {
    private let profiles = [
        CardProfile(id: "axis", productKey: "axis-airtel", nickname: "Axis", network: .mastercard, last4: "1111", cycleEndDay: 11),
        CardProfile(id: "icici", productKey: "amazon-icici", nickname: "Amazon", network: .visa, last4: "2222"),
    ]

    private func row(_ date: String, _ desc: String, _ amount: Double, _ direction: CardTxnDirection = .debit,
                     kind: CardTxnKind = .purchase) -> StatementExtractionTransaction {
        StatementExtractionTransaction(date: date, description: desc, amount: amount, direction: direction, kind: kind,
                                       channel: .online, merchantKey: nil, category: .shopping)
    }

    private func monthly(last4: String = "1111", start: String = "2026-09-12", end: String = "2026-10-11",
                         rows: [StatementExtractionTransaction], opening: Double? = 100, due: Double? = nil) -> StatementExtraction {
        let debits = rows.filter { $0.direction == .debit }.reduce(0) { $0 + $1.amount }
        let credits = rows.filter { $0.direction == .credit }.reduce(0) { $0 + $1.amount }
        return StatementExtraction(issuer: "Test Bank", cardLast4: last4, kind: .monthly, periodStart: start, periodEnd: end,
                                   statementDate: end, dueDate: CardDates.adding(days: 20, to: end),
                                   totals: StatementExtractionTotals(openingBalance: opening, totalDue: due ?? opening.map { $0 + debits - credits }),
                                   transactions: rows)
    }

    // MARK: masking

    func testMaskingCardNumberFormats() {
        let cases: [(String, String)] = [
            ("Card No 5123XXXXXXXX0001 Statement", "Card No XXXX XXXX XXXX 0001 Statement"),
            ("Card 4111 11XX XXXX 0002 Amount 1250.00", "Card XXXX XXXX XXXX 0002 Amount 1250.00"),
            ("XXXX XXXX XXXX 0003", "XXXX XXXX XXXX 0003"),
            ("ending XX0003 only", "ending XX0003 only"),
            ("4111-1111-1111-1111", "XXXX XXXX XXXX 1111"),
            ("4111********1234,", "XXXX XXXX XXXX 1234,"),
            ("3056 930902 5904", "XXXX XXXX XXXX 5904"),
            ("4111111111111111", "XXXX XXXX XXXX 1111"),
            ("4111 11XX XXXX 0002 1250", "XXXX XXXX XXXX 0002 1250"),
            ("5555555555554444 due", "XXXX XXXX XXXX 4444 due"),
            ("Amex 378282246310005.", "Amex XXXX XXXX XXXX 0005."),
            ("Paid 1250 4111 1111 1111 1111 today", "Paid 1250 XXXX XXXX XXXX 1111 today"),
            ("1234 56XX XXXX", "1234 56XX XXXX"),
            // Separators PDF text has produced: runs of spaces, tabs, no-break spaces, line breaks, dots.
            ("4111  1111  1111  1111", "XXXX XXXX XXXX 1111"),
            ("4111\t1111\t1111\t1111", "XXXX XXXX XXXX 1111"),
            ("4111\u{00A0}1111\u{00A0}1111\u{00A0}1111", "XXXX XXXX XXXX 1111"),
            ("Card\n4111\n1111\n1111\n1111\nend", "Card\nXXXX XXXX XXXX 1111\nend"),
            ("4111.1111.1111.1111", "XXXX XXXX XXXX 1111"),
            ("4111 - 1111 - 1111 - 1111", "XXXX XXXX XXXX 1111"),
            ("5123  XXXX\u{00A0}XXXX\n0001", "XXXX XXXX XXXX 0001"),
            ("XXXX XXXX XX12 3456", "XXXX XXXX XXXX 3456"),
            // A reference before a full number: masking only the first Luhn reading left 12 card digits.
            ("Ref 100000 4111 1111 1111 1111", "Ref XXXX XXXX XXXX 1111"),
            // Two numbers on consecutive lines: each is masked, keeping its own last 4.
            ("XXXX XXXX XXXX 1234\nXXXX XXXX XXXX 5678", "XXXX XXXX XXXX 1234\nXXXX XXXX XXXX 5678"),
            ("4111 1111 1111 1111\n5105 1051 0510 5100", "XXXX XXXX XXXX 1111\nXXXX XXXX XXXX 5100"),
            // When a reading across both also passes Luhn, they are masked as one: a last 4 is lost, no digit shown.
            ("4111 1111 1111 1111\n3782 822463 10005", "XXXX XXXX XXXX 0005"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
    }

    /// Justified PDF text pads the gaps between the groups of a number; four spaces went through unmasked.
    func testWideGapsBetweenGroupsAreMasked() {
        let cases: [(String, String)] = [
            ("Card 4111    1111 1111 1111 end", "Card XXXX XXXX XXXX 1111 end"),
            ("Card 4111" + String(repeating: " ", count: 8) + "1111" + String(repeating: " ", count: 8) + "1111" +
             String(repeating: " ", count: 8) + "1111 end", "Card XXXX XXXX XXXX 1111 end"),
            ("Card 4111 \t\u{00A0}  1111\t\t\t\t1111\u{00A0}\u{00A0}\u{00A0}\u{00A0}\u{00A0}1111", "Card XXXX XXXX XXXX 1111"),
            ("Card 4111 11XX     XXXX     0002 Amount 1250.00", "Card XXXX XXXX XXXX 0002 Amount 1250.00"),
            ("Amex 3782      822463      10005", "Amex XXXX XXXX XXXX 0005"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
    }

    /// Random synthetic cards beside random reference numbers and amounts, with a fixed seed: no
    /// combination may leave any of the card's first twelve digits in the text.
    func testNoCardDigitsSurviveBesideReferencesOrAmounts() {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
        func digits(_ count: Int) -> String { String((0..<count).map { _ in Character(String(next(10))) }) }
        func card() -> String {
            let body = digits(15)
            return (0...9).map { body + String($0) }.first(where: passesLuhn)!
        }
        let separators = [" ", "  ", "-", "\u{00A0}", " \n", "."]
        for _ in 0..<500 {
            let number = card()
            let groups = stride(from: 0, to: 16, by: 4).map { Array(number)[$0..<$0 + 4] }.map { String($0) }
            let printed = groups.joined(separator: separators[next(separators.count)])
            let last4 = String(number.suffix(4))
            let reference = digits(4 + next(3))
            let lead = maskStatementText("Ref \(reference) \(printed) ok", terms: [])
            XCTAssertTrue([("Ref \(reference) XXXX XXXX XXXX \(last4) ok"), "Ref XXXX XXXX XXXX \(last4) ok"].contains(lead),
                          "\(reference) \(number) -> \(lead)")
            let amount = digits(4 + next(3))
            let trail = maskStatementText("\(printed) \(amount) ok", terms: [])
            XCTAssertTrue(["XXXX XXXX XXXX \(last4) \(amount) ok", "XXXX XXXX XXXX \(amount.suffix(4)) ok"].contains(trail),
                          "\(number) \(amount) -> \(trail)")
            // A second card on the next line: no group of either card's first twelve digits may remain.
            let other = card()
            let pair = maskStatementText(printed + "\n" + stride(from: 0, to: 16, by: 4).map { String(Array(other)[$0..<$0 + 4]) }
                .joined(separator: " "), terms: [])
            let left = pair.split(whereSeparator: { $0.isWhitespace }).filter { $0 != "XXXX" }.map(String.init)
            XCTAssertTrue(left.allSatisfy { [last4, String(other.suffix(4))].contains($0) } && left.count <= 2, "\(number) \(other) -> \(pair)")
        }
    }

    /// A card printed across two or three lines is still one number.
    func testACardSplitAcrossLinesIsMasked() {
        let cases: [(String, String)] = [
            ("Card 4111 1111\n1111 1111 end", "Card XXXX XXXX XXXX 1111 end"),
            ("Card 4111 1111 1111\r\n1111", "Card XXXX XXXX XXXX 1111"),
            ("Amex 3782\n822463\n10005", "Amex XXXX XXXX XXXX 0005"),
            ("Diners 3056\n930902\n5904", "Diners XXXX XXXX XXXX 5904"),
            ("Maestro 6759 6498 2643\n8453 235", "Maestro XXXX XXXX XXXX 3235"),
            ("Maestro 6759 6498 2643 8453 235", "Maestro XXXX XXXX XXXX 3235"),
            ("Card 4111 11XX\nXXXX 0002", "Card XXXX XXXX XXXX 0002"),
            ("Card 4111  \n  1111  \n  1111  \n  1111", "Card XXXX XXXX XXXX 1111"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
    }

    /// Plain numbers one per line (invoice numbers, amounts without separators) are not a card number:
    /// a run across line breaks counts only when its groups are shaped like a card (4-4-4-4, 4-6-5,
    /// 4-6-4, 4-4-4-4-3) or it holds X or *. Joining any lines that passed Luhn masked 641 of 1000
    /// random 12-line columns, which can make a statement look short.
    func testAColumnOfPlainNumbersIsNotMaskedAsACardNumber() {
        for column in [["56000", "123456", "4800", "9900", "10250", "7100", "345678"],
                       ["20260915", "12500", "4800", "2026", "7100"]] {
            let text = column.joined(separator: "\n")
            XCTAssertEqual(maskStatementText(text, terms: []), text, text)
        }
        let shapes = [[4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3]]
        var state: UInt64 = 0xD1B54A32D192ED03
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
        var columns = 0, shapeFree = 0
        for _ in 0..<1000 {
            let lengths = (0..<12).map { _ in 4 + next(3) }
            let lines = lengths.map { n in String((0..<n).map { _ in Character(String(next(10))) }) }
            columns += 1
            // Only a column holding no card-shaped stretch of lines is certain not to be a card.
            let holdsShape = shapes.contains { s in
                lengths.indices.dropLast(s.count - 1).contains { Array(lengths[$0..<$0 + s.count]) == s }
            }
            guard !holdsShape else { continue }
            shapeFree += 1
            let text = lines.joined(separator: "\n")
            XCTAssertEqual(maskStatementText(text, terms: []), text, text)
        }
        XCTAssertGreaterThan(shapeFree, 100, "the random columns must include plenty without a card shape (of \(columns))")
    }

    func testMaskingLeavesNonCardNumbersAlone() {
        let untouched = [
            "Ref 1234 5678 9012 3456",                   // grouped, failing Luhn
            "Total 1,250 4111 1111 1111 1112",          // amount then a Luhn-failing run
            "Dates 22082026 22092026",                   // two 8-digit groups
            "Ref PU016182IU57MVGF7278",
            "Amount 1,23,456.78 on 2026-10-11",
            "Mobile 98765XXXXX",
        ]
        for text in untouched { XCTAssertEqual(maskStatementText(text, terms: []), text, text) }
    }

    /// Not card numbers, so no "XXXX XXXX XXXX", but nine or more digits in a row still lose all but four.
    func testLongNumbersThatAreNotCardsKeepOnlyTheLastFour() {
        for (input, expected) in [
            ("Account 12345678901234567890123 opened", "Account XXXX0123 opened"),   // 23 digits
            ("Ref 202609150001234567890 ok", "Ref XXXX7890 ok"),                    // 21 digits
            ("Txn ref 1234567890123456 posted", "Txn ref XXXX3456 posted"),          // 16 digits failing Luhn
            ("4111111111111112", "XXXX1112"),                                        // one digit off a card
            ("Ref 123456789012", "Ref XXXX9012"),
        ] {
            XCTAssertEqual(maskStatementText(input, terms: []), expected, input)
        }
    }

    func testMaskTermsAreCaseInsensitiveWhitespaceTolerantAndLongestFirst() {
        let text = "Dear JANE   DOE,\nJane Q Doe\n12 Example Road, Testville\nJANE"
        let masked = maskStatementText(text, terms: ["Jane", "jane q doe", "Jane Doe", "12 example road", "  "])
        XCTAssertEqual(masked, "Dear [MASKED],\n[MASKED]\n[MASKED], Testville\n[MASKED]")
    }

    // MARK: mapping

    func testMappingMatchesCardByLast4AndBuildsStableIds() throws {
        let ex = monthly(rows: [row("2026-09-15", "AMAZON  pay", 500), row("2026-09-15", "Amazon Pay", 500),
                                row("2026-09-20", "REFUND amazon", 100, .credit, kind: .refund)])
        let result = try CardImporter.importStatement(ex, into: CardsWorkspace(profiles: profiles), importedAt: "2026-10-12T00:00:00Z", model: "sonnet")
        XCTAssertEqual(result.statement.cardId, "axis")
        XCTAssertEqual(result.statement.id, "axis-monthly-2026-10-11")
        XCTAssertEqual(result.added.count, 3)
        XCTAssertEqual(Set(result.added.map(\.id)).count, 3, "identical rows differ by ordinal")
        XCTAssertTrue(result.added.allSatisfy { $0.statementId == result.statement.id && $0.provenance == .statement })
        let again = try CardImporter.importStatement(ex, into: CardsWorkspace(profiles: profiles), importedAt: "later", model: nil)
        XCTAssertEqual(again.added.map(\.id), result.added.map(\.id), "ids are stable across imports")
        XCTAssertEqual(CardImporter.normalisedDescription("  AMAZON  pay "), "amazon pay")
    }

    func testMappingRejectsUnknownOrAmbiguousCardsAndBadRows() {
        let ws = CardsWorkspace(profiles: profiles)
        XCTAssertThrowsError(try CardImporter.importStatement(monthly(last4: "9999", rows: []), into: ws, importedAt: "", model: nil)) {
            XCTAssertEqual($0 as? CardImportError, .noMatchingCard("9999"))
        }
        let twin = CardsWorkspace(profiles: profiles + [CardProfile(id: "twin", productKey: "x", nickname: "T", last4: "1111")])
        XCTAssertThrowsError(try CardImporter.importStatement(monthly(rows: []), into: twin, importedAt: "", model: nil)) {
            XCTAssertEqual($0 as? CardImportError, .ambiguousCard("1111"))
        }
        XCTAssertNoThrow(try CardImporter.importStatement(monthly(rows: []), into: twin, cardId: "twin", importedAt: "", model: nil))
        XCTAssertThrowsError(try CardImporter.importStatement(monthly(rows: [row("2026-13-01", "x", 1)]), into: ws, importedAt: "", model: nil))
        XCTAssertThrowsError(try CardImporter.importStatement(monthly(rows: [row("2026-10-01", "x", -1)]), into: ws, importedAt: "", model: nil))
    }

    func testReimportReplacesStatementAndKeepsOwnerEdits() throws {
        let ex = monthly(rows: [row("2026-09-15", "Shop", 500), row("2026-09-16", "Other", 200)])
        var ws = try CardImporter.importStatement(ex, into: CardsWorkspace(profiles: profiles), importedAt: "1", model: nil).workspace
        let editedId = ws.transactions[0].id
        ws.transactions[0].category = .electronics
        ws.transactions[0].ownerEdited = true
        let result = try CardImporter.importStatement(ex, into: ws, importedAt: "2", model: nil)
        XCTAssertTrue(result.replacedStatement)
        XCTAssertEqual(result.workspace.statements.count, 1)
        XCTAssertEqual(result.workspace.statements[0].importedAt, "2")
        XCTAssertEqual(result.workspace.transactions.count, 2)
        XCTAssertEqual(result.workspace.transactions.first { $0.id == editedId }?.category, .electronics)
    }

    /// Two extraction runs of one statement can read its dates differently, which changes the derived
    /// id; the second run must still replace the first rather than add a second statement.
    func testAReextractionWithDifferentDatesReplacesTheSameStatement() throws {
        let rows = [row("2026-09-15", "Shop", 500), row("2026-09-16", "Other", 200)]
        var first = monthly(rows: rows)
        first.rewardLines = [CardRewardLine(kind: .cashback, label: "Cashback", amount: 7, unit: .inr)]
        let ws = try CardImporter.importStatement(first, into: CardsWorkspace(profiles: profiles), importedAt: "1", model: nil).workspace
        let original = try XCTUnwrap(ws.statements.first)

        var dueOnly = first
        dueOnly.periodStart = nil; dueOnly.periodEnd = nil; dueOnly.statementDate = nil
        var shifted = first
        shifted.periodStart = "2026-09-13"; shifted.periodEnd = "2026-10-12"; shifted.statementDate = "2026-10-12"; shifted.dueDate = "2026-11-01"
        var statementDateOnly = first
        statementDateOnly.periodStart = nil; statementDateOnly.periodEnd = "2026-10-09"; statementDateOnly.dueDate = nil
        for (what, again) in [("same due date", dueOnly), ("period read a day late", shifted), ("same statement date", statementDateOnly)] {
            XCTAssertNotEqual(CardImporter.statementId(cardId: "axis", extraction: again), original.id, what)
            let r = try CardImporter.importStatement(again, into: ws, importedAt: "2", model: nil)
            XCTAssertTrue(r.replacedStatement, what)
            XCTAssertEqual(r.workspace.statements.map(\.id), [original.id], what)
            XCTAssertEqual(r.workspace.statements.flatMap(\.rewardLines).count, 1, "credits are not doubled: \(what)")
            XCTAssertEqual(r.workspace.transactions.count, 2, "rows are not doubled: \(what)")
        }

        // The next month's statement shares only the boundary day and stays a statement of its own.
        let next = monthly(start: "2026-10-11", end: "2026-11-11", rows: [row("2026-10-20", "Next", 20)])
        let r = try CardImporter.importStatement(next, into: ws, importedAt: "3", model: nil)
        XCTAssertFalse(r.replacedStatement)
        XCTAssertEqual(r.workspace.statements.count, 2)
        // An annual statement over the same months is never taken for the monthly one.
        let annual = StatementExtraction(cardLast4: "1111", kind: .annual, periodStart: "2026-04-01", periodEnd: "2027-03-31",
                                         transactions: [row("2026-08-01", "Before", 100)])
        XCTAssertNil(CardImporter.earlierImport(of: annual, cardId: "axis", in: ws.statements))
    }

    /// An extraction whose kind could not be read shares a statement or due date with a statement of
    /// another kind by coincidence as easily as by being its re-extraction: it replaces that statement
    /// only when the periods overlap too, so an unreadable extraction cannot swap out an annual or
    /// monthly statement and its rows.
    func testAnUnknownKindExtractionReplacesAnotherKindOnlyWhenThePeriodsOverlap() throws {
        let rows = [row("2026-09-15", "Shop", 500)]
        let monthlyEx = monthly(rows: rows)
        let annualEx = StatementExtraction(cardLast4: "1111", kind: .annual, periodStart: "2026-04-01", periodEnd: "2027-03-31",
                                           statementDate: "2027-03-31", dueDate: "2027-04-20", transactions: [row("2026-08-01", "Before", 100)])
        var ws = try CardImporter.importStatement(monthlyEx, into: CardsWorkspace(profiles: profiles), importedAt: "1", model: nil).workspace
        ws = try CardImporter.importStatement(annualEx, into: ws, importedAt: "1", model: nil).workspace
        let monthlyId = try XCTUnwrap(ws.statements.first { $0.kind == .monthly }).id
        let annualId = try XCTUnwrap(ws.statements.first { $0.kind == .annual }).id

        func unknown(from ex: StatementExtraction, start: String?, end: String?) -> StatementExtraction {
            var u = ex
            u.kind = .unknown; u.periodStart = start; u.periodEnd = end
            return u
        }
        func earlier(_ ex: StatementExtraction) -> String? { CardImporter.earlierImport(of: ex, cardId: "axis", in: ws.statements)?.id }

        // The same statement date and due date as the monthly statement, but no period or one elsewhere.
        XCTAssertNil(earlier(unknown(from: monthlyEx, start: nil, end: nil)), "no period")
        XCTAssertNil(earlier(unknown(from: monthlyEx, start: "2025-04-01", end: "2025-04-30")), "period elsewhere")
        XCTAssertNil(earlier(unknown(from: annualEx, start: nil, end: nil)), "annual, no period")
        XCTAssertNil(earlier(unknown(from: annualEx, start: "2028-04-01", end: "2028-04-30")), "annual, period elsewhere")
        // Overlapping periods and a shared date: the same statement read again.
        XCTAssertEqual(earlier(unknown(from: monthlyEx, start: "2026-09-13", end: "2026-10-12")), monthlyId)
        XCTAssertEqual(earlier(unknown(from: annualEx, start: "2026-04-01", end: "2027-03-31")), annualId)
        // Of the same kind a shared date is still enough on its own.
        var dueOnly = monthlyEx
        dueOnly.periodStart = nil; dueOnly.periodEnd = nil; dueOnly.statementDate = nil
        XCTAssertEqual(earlier(dueOnly), monthlyId)
        // Refused as a replacement, it imports as a statement of its own beside the others.
        var other = unknown(from: monthlyEx, start: nil, end: nil)
        other.transactions = [row("2026-09-17", "Other", 20)]
        let alone = try CardImporter.importStatement(other, into: ws, importedAt: "2", model: nil)
        XCTAssertFalse(alone.replacedStatement)
        XCTAssertEqual(alone.workspace.statements.count, 3)
        XCTAssertEqual(alone.workspace.transactions.count, ws.transactions.count + 1)
    }

    func testAnnualAndMonthlyOverlapNeverDoubleCounts() throws {
        let annual = StatementExtraction(cardLast4: "1111", kind: .annual, periodStart: "2026-04-01", periodEnd: "2027-03-31",
                                         transactions: [row("2026-08-01", "Before", 100), row("2026-09-15", "Shop", 500),
                                                        row("2026-10-20", "After", 300)])
        // Monthly first, then annual: the annual row inside the monthly period is skipped.
        var ws = try CardImporter.importStatement(monthly(rows: [row("2026-09-15", "Shop", 500)]),
                                                  into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil).workspace
        let a = try CardImporter.importStatement(annual, into: ws, importedAt: "", model: nil)
        XCTAssertEqual(a.skippedCoveredByMonthly, 1)
        XCTAssertEqual(a.workspace.transactions.map(\.date).sorted(), ["2026-08-01", "2026-09-15", "2026-10-20"])
        XCTAssertEqual(a.workspace.transactions.filter { $0.date == "2026-09-15" }.first?.statementId, "axis-monthly-2026-10-11")
        // Annual first, then monthly: the monthly statement takes over the dates it covers.
        ws = try CardImporter.importStatement(annual, into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil).workspace
        let m = try CardImporter.importStatement(monthly(rows: [row("2026-09-15", "SHOP", 500), row("2026-09-30", "New", 50)]),
                                                 into: ws, importedAt: "", model: nil)
        XCTAssertEqual(m.removedAnnualRows, 1)
        XCTAssertEqual(m.workspace.transactions.count, 4)
        XCTAssertEqual(m.workspace.transactions.filter { $0.date >= "2026-09-12" && $0.date <= "2026-10-11" }.map(\.statementId),
                       ["axis-monthly-2026-10-11", "axis-monthly-2026-10-11"])
    }

    func testSameRowsFromAnotherMonthlyStatementAreSkipped() throws {
        let first = monthly(rows: [row("2026-10-11", "Edge", 80)])
        let ws = try CardImporter.importStatement(first, into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil).workspace
        let second = monthly(start: "2026-10-11", end: "2026-11-11", rows: [row("2026-10-11", "Edge", 80), row("2026-10-20", "Next", 20)])
        let r = try CardImporter.importStatement(second, into: ws, importedAt: "", model: nil)
        XCTAssertEqual(r.skippedDuplicates, 1)
        XCTAssertEqual(r.workspace.transactions.count, 2)
    }

    // MARK: paidVia

    func testPaidViaIsMappedDecodedAndInferredForAirtelThanks() throws {
        let json = #"""
        {"date": "2026-09-14", "description": "x", "amount": 10, "paidVia": "some-new-app"}
        """#
        let decoded = try JSONDecoder().decode(StatementExtractionTransaction.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.paidVia, .unknown, "an unknown route string decodes to the fallback")

        var given = row("2026-09-13", "AMAZON PAY BILL", 300)
        given.paidVia = .amazonPay
        var airtel = row("2026-09-14", "AIRTEL  PAYMENTS BANK  MUMBAI", 1_650)
        airtel.category = .other
        var utility = row("2026-09-15", "Airtel Thanks electricity", 900)
        utility.category = .utilities
        var dth = row("2026-09-16", "AIRTEL PAYMENTS BANK", 400)
        dth.merchantKey = "Airtel"
        dth.category = .entertainment
        let payment = row("2026-09-17", "PAYMENT VIA AIRTEL PAYMENTS BANK", 5_000, .credit, kind: .payment)
        let plain = row("2026-09-18", "Shop", 200)
        let ex = monthly(rows: [given, airtel, utility, dth, payment, plain])
        let rows = try CardImporter.importStatement(ex, into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil).added
        func find(_ date: String) -> CardTransaction? { rows.first { $0.date == date } }
        XCTAssertEqual(find("2026-09-13")?.paidVia, .amazonPay, "the extraction's own paidVia is kept")
        XCTAssertEqual(find("2026-09-14")?.paidVia, .airtelThanks)
        XCTAssertEqual(find("2026-09-14")?.category, .telecom)
        XCTAssertEqual(find("2026-09-14")?.merchantKey, "airtel")
        XCTAssertEqual(find("2026-09-15")?.paidVia, .airtelThanks)
        XCTAssertEqual(find("2026-09-15")?.category, .utilities, "utilities stay utilities")
        XCTAssertNil(find("2026-09-15")?.merchantKey)
        XCTAssertEqual(find("2026-09-16")?.category, .telecom)
        XCTAssertEqual(find("2026-09-16")?.merchantKey, "airtel")
        XCTAssertNil(find("2026-09-17")?.paidVia, "a card payment is not a bill paid via Airtel Thanks")
        XCTAssertEqual(find("2026-09-17")?.category, .shopping)
        XCTAssertNil(find("2026-09-18")?.paidVia)

        // The inferred route earns the Airtel rule.
        let r = RewardsEngine.expectedRewards(cycle: CardCycle(start: "2026-09-12", end: "2026-10-11", statementId: nil, estimated: false),
                                              transactions: rows, profile: profiles[0], ruleSet: CardFixtures.axis)
        XCTAssertEqual(r.rules.first { $0.ruleId == "airtel" }?.netSpendINR, 2_050)
        XCTAssertEqual(r.rules.first { $0.ruleId == "utility" }?.netSpendINR, 900)
    }

    func testOwnerPaidViaEditSurvivesReimport() throws {
        let ex = monthly(rows: [row("2026-09-14", "AIRTEL PAYMENTS BANK", 1_650)])
        var ws = try CardImporter.importStatement(ex, into: CardsWorkspace(profiles: profiles), importedAt: "1", model: nil).workspace
        XCTAssertEqual(ws.transactions[0].paidVia, .airtelThanks)
        ws.transactions[0].paidVia = .cardDirect
        ws.transactions[0].ownerEdited = true
        let again = try CardImporter.importStatement(ex, into: ws, importedAt: "2", model: nil).workspace
        XCTAssertEqual(again.transactions.map(\.paidVia), [.cardDirect])
    }

    // MARK: manual rows

    func testStatementSupersedesMatchingManualRowsOnly() throws {
        var ws = CardsWorkspace(profiles: profiles)
        let preload = CardImporter.manualTransaction(cardId: "axis", date: "2026-09-14", description: "Expected charge",
                                                     category: .travel, amountINR: 1234.40, note: "preloaded")
        let farAway = CardImporter.manualTransaction(cardId: "axis", date: "2026-09-25", description: "Other", amountINR: 999)
        let otherCard = CardImporter.manualTransaction(cardId: "icici", date: "2026-09-16", description: "Same amount", amountINR: 1234)
        ws.transactions = [preload, farAway, otherCard]
        XCTAssertTrue(preload.isProvisional)
        XCTAssertTrue(preload.id.hasPrefix("manual-"))
        let ex = monthly(rows: [row("2026-09-16", "TRAVEL CO", 1234.00), row("2026-09-20", "Other", 999, .credit, kind: .refund)])
        let r = try CardImporter.importStatement(ex, into: ws, importedAt: "", model: nil)
        XCTAssertEqual(r.supersededManual.map(\.id), [preload.id])
        let ids = Set(r.workspace.transactions.map(\.id))
        XCTAssertFalse(ids.contains(preload.id))
        XCTAssertTrue(ids.contains(farAway.id), "a manual row more than 3 days from any statement row stays")
        XCTAssertTrue(ids.contains(otherCard.id), "a manual row on another card stays")
        XCTAssertEqual(r.workspace.transactions.filter { $0.cardId == "axis" && $0.amountINR.rounded() == 1234 }.count, 1)
        XCTAssertEqual(r.workspace.transactions.first { $0.description == "TRAVEL CO" }?.note, "preloaded")
    }

    func testASupersededOrDeletedSeedItemStaysGoneOnTheNextLaunchButANewSeedProfileIsAdded() throws {
        let preload = CardImporter.manualTransaction(cardId: "axis", date: "2026-09-14", description: "Expected charge", amountINR: 1234)
        let seed = CardsSeed(profiles: profiles, maskTerms: ["Synthetic Name", "1 Example Road"], transactions: [preload])
        var ws = CardsWorkspace().seeded(with: seed)
        XCTAssertEqual(ws.transactions.map(\.id), [preload.id])
        ws = try CardImporter.importStatement(monthly(rows: [row("2026-09-16", "TRAVEL CO", 1234)]), into: ws, importedAt: "", model: nil).workspace
        ws.maskTerms.removeAll { $0 == "1 Example Road" }

        var later = seed
        later.profiles.append(CardProfile(id: "kiwi", productKey: "kiwi-neon", nickname: "Kiwi", last4: "3333"))
        later.maskTerms.append("Another Synthetic Name")
        let relaunched = ws.seeded(with: later)
        XCTAssertFalse(relaunched.transactions.contains { $0.id == preload.id }, "a superseded provisional row is not seeded again")
        XCTAssertEqual(relaunched.transactions.filter { $0.amountINR == 1234 }.count, 1, "the charge counts once")
        XCTAssertEqual(relaunched.maskTerms, ["Synthetic Name", "Another Synthetic Name"], "a deleted term stays deleted, a new one is added")
        XCTAssertEqual(relaunched.profiles.map(\.id), ["axis", "icici", "kiwi"], "a profile new in the seed is added")
        XCTAssertEqual(relaunched.seeded(with: later), relaunched, "seeding again changes nothing")
    }

    func testAFileSavedBeforeTheSeedRecordMigratesWithoutResurrectingRows() throws {
        let preload = CardImporter.manualTransaction(cardId: "axis", date: "2026-09-14", description: "Expected charge", amountINR: 1234)
        let seed = CardsSeed(profiles: profiles, maskTerms: ["Synthetic Name"], transactions: [preload])
        // The old app merged the whole seed every launch; this file lost the row to an import since.
        var legacy = try CardImporter.importStatement(monthly(rows: [row("2026-09-16", "TRAVEL CO", 1234)]),
                                                      into: CardsWorkspace().seeded(with: seed), importedAt: "", model: nil).workspace
        legacy.seededIds = nil
        let json = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("seededIds"))
        let decoded = try JSONDecoder().decode(CardsWorkspace.self, from: json)
        XCTAssertNil(decoded.seededIds)

        var later = seed
        later.profiles.append(CardProfile(id: "kiwi", productKey: "kiwi-neon", nickname: "Kiwi", last4: "3333"))
        let migrated = decoded.seeded(with: later)
        XCTAssertFalse(migrated.transactions.contains { $0.id == preload.id })
        XCTAssertEqual(migrated.profiles.map(\.id), ["axis", "icici", "kiwi"])
        XCTAssertEqual(migrated.seededIds?.profiles, ["axis", "icici", "kiwi"])
        XCTAssertEqual(migrated.seededIds?.transactions.contains(preload.id), true)
        XCTAssertEqual(migrated.seededIds?.maskTerms, ["synthetic name"])
    }

    func testManualIdsMatchThePersonalSeedGenerator() {
        // A cards seed written outside the app computes the same id for this synthetic row, so seeding twice
        // or entering the same charge on the phone never makes a second copy.
        let row = CardImporter.manualTransaction(cardId: "c1", date: "2026-11-10", description: "  Example   Shop ", amountINR: 2499.5)
        XCTAssertEqual(row.id, "manual-c5d45ce816f84ea5")
    }

    // MARK: reconciliation

    func testReconciliationArithmetic() {
        let ok = CardImporter.reconcile(opening: 1000, debits: 2500.55, credits: 1200.25, printed: 2300.30)
        XCTAssertEqual(ok.status, .ok)
        XCTAssertEqual(ok.computedINR ?? 0, 2300.30, accuracy: 0.0001)
        XCTAssertEqual(ok.differenceINR, 0)
        let off = CardImporter.reconcile(opening: 1000, debits: 2500.55, credits: 1200.25, printed: 2300.32)
        XCTAssertEqual(off.status, .mismatch)
        XCTAssertEqual(off.differenceINR, -0.02)
        let credit = CardImporter.reconcile(opening: -500, debits: 100, credits: 0, printed: -400)
        XCTAssertEqual(credit.status, .ok, "credit balances are negative")
        XCTAssertEqual(CardImporter.reconcile(opening: nil, debits: 10, credits: 0, printed: 10).status, .notApplicable)
        XCTAssertEqual(CardImporter.reconcile(opening: 0, debits: 10, credits: 0, printed: nil).status, .notApplicable)
    }

    func testUnsignedCreditBalancesReconcileWithSignsCorrected() throws {
        func ex(opening: Double, due: Double, rows: [StatementExtractionTransaction]) -> StatementExtraction {
            monthly(rows: rows, opening: opening, due: due)
        }
        let purchase = row("2026-09-15", "Shop", 100)
        let refundish = row("2026-09-16", "Payment", 700, .credit, kind: .payment)
        let ws = CardsWorkspace(profiles: profiles)
        // Both printed "Cr": -500 + 100 = -400.
        let both = try CardImporter.importStatement(ex(opening: 500, due: 400, rows: [purchase]), into: ws, importedAt: "", model: nil).statement
        XCTAssertEqual(both.reconciliation.status, .ok)
        XCTAssertTrue(both.reconciliation.signsCorrected)
        XCTAssertEqual(both.reconciliation.summary, "balanced (signs corrected)")
        XCTAssertEqual(both.totals.openingBalance, -500)
        XCTAssertEqual(both.totals.totalDue, -400)
        XCTAssertEqual(both.notes.last, "Reconciled after reading the opening balance and total due as a credit balance (Cr).")
        // Opening only: -1,000 + 1,500 = 500.
        let opening = CardImporter.reconcile(ex(opening: 1_000, due: 500, rows: [row("2026-09-15", "Shop", 1_500)]))
        XCTAssertEqual(opening.status, .ok)
        XCTAssertEqual(opening.openingINR, -1_000)
        XCTAssertEqual(opening.printedINR, 500)
        // Total due only: 200 + 100 - 700 = -400.
        let due = try CardImporter.importStatement(ex(opening: 200, due: 400, rows: [purchase, refundish]), into: ws, importedAt: "", model: nil).statement
        XCTAssertTrue(due.reconciliation.signsCorrected)
        XCTAssertEqual(due.totals.openingBalance, 200)
        XCTAssertEqual(due.totals.totalDue, -400)
        XCTAssertEqual(due.notes.last, "Reconciled after reading the total due as a credit balance (Cr).")
        // A statement that balances as printed is not touched; one that balances no way stays a mismatch.
        let plain = CardImporter.reconcile(ex(opening: 500, due: 600, rows: [purchase]))
        XCTAssertFalse(plain.signsCorrected)
        XCTAssertEqual(plain.summary, "balanced")
        let off = try CardImporter.importStatement(ex(opening: 500, due: 123, rows: [purchase]), into: ws, importedAt: "", model: nil).statement
        XCTAssertEqual(off.reconciliation.status, .mismatch)
        XCTAssertFalse(off.reconciliation.signsCorrected)
        XCTAssertEqual(off.totals.openingBalance, 500)
        XCTAssertTrue(off.notes.isEmpty)
        // Already-negative values are never flipped to positive.
        XCTAssertEqual(CardImporter.reconcile(ex(opening: -500, due: -600, rows: [purchase])).status, .mismatch)
        // Old cards.json without the flag still decodes.
        let old = #"{"status": "ok", "debitsINR": 1, "creditsINR": 0}"#
        XCTAssertFalse(try JSONDecoder().decode(CardReconciliation.self, from: Data(old.utf8)).signsCorrected)
    }

    func testImportedStatementCarriesReconciliation() throws {
        let rows = [row("2026-09-15", "Shop", 500.10), row("2026-09-20", "Payment", 100, .credit, kind: .payment)]
        let good = try CardImporter.importStatement(monthly(rows: rows, opening: 100), into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil)
        XCTAssertEqual(good.statement.reconciliation.status, .ok)
        let bad = try CardImporter.importStatement(monthly(rows: rows, opening: 100, due: 600), into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil)
        XCTAssertEqual(bad.statement.reconciliation.status, .mismatch)
        let annual = StatementExtraction(cardLast4: "2222", kind: .annual, transactions: rows)
        XCTAssertEqual(try CardImporter.importStatement(annual, into: CardsWorkspace(profiles: profiles), importedAt: "", model: nil)
            .statement.reconciliation.status, .notApplicable)
    }
}
