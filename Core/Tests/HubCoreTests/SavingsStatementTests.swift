import Compression
import Foundation
import Testing
@testable import HubCore

// The statement reader on the fictional fixture (scripts/make_statement_fixture.py) and on zips built here,
// so each broken shape is exactly the one named.

private let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/ExampleSavingsStatement.xlsx")
private let exampleSlabs = HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [
    HeldMoneySlab(upTo: 100_000, ratePercent: 3.65), HeldMoneySlab(upTo: nil, ratePercent: 7.3)
])

/// Writes a zip the way the cases need it: deflated or stored, sizes in a trailing data descriptor, a
/// declared size that lies, an encryption flag.
enum TestZip {
    struct Entry {
        var name: String
        var data: [UInt8]
        var deflate = true
        var descriptor = false
        var declaredSize: Int?
        var encrypted = false
    }

    struct Writer {
        var bytes: [UInt8] = []
        mutating func u16(_ values: Int...) { for v in values { bytes += [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] } }
        mutating func u32(_ values: Int...) { for v in values { bytes += (0..<4).map { UInt8(v >> (8 * $0) & 0xFF) } } }
    }

    static func make(_ entries: [Entry]) -> Data {
        var out = Writer(), central = Writer()
        for entry in entries {
            let crc = Int(XLSXReader.crc32(entry.data))
            let packed = entry.deflate ? deflate(entry.data) : entry.data
            let size = entry.declaredSize ?? entry.data.count
            let flags = (entry.descriptor ? 8 : 0) | (entry.encrypted ? 1 : 0)
            let method = entry.deflate ? 8 : 0
            let offset = out.bytes.count
            let name = Array(entry.name.utf8)
            out.u32(0x0403_4B50); out.u16(20, flags, method, 0, 0x21)
            if entry.descriptor { out.u32(0, 0, 0) } else { out.u32(crc, packed.count, size) }
            out.u16(name.count, 0); out.bytes += name + packed
            if entry.descriptor { out.u32(0x0807_4B50, crc, packed.count, size) }
            central.u32(0x0201_4B50); central.u16(20, 20, flags, method, 0, 0x21); central.u32(crc, packed.count, size)
            central.u16(name.count, 0, 0, 0, 0); central.u32(0, offset); central.bytes += name
        }
        let directory = out.bytes.count
        out.bytes += central.bytes
        out.u32(0x0605_4B50); out.u16(0, 0, entries.count, entries.count); out.u32(central.bytes.count, directory); out.u16(0)
        return Data(out.bytes)
    }

    static func deflate(_ data: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: data.count + 1_024)
        let count = compression_encode_buffer(&out, out.count, data, data.count, nil, COMPRESSION_ZLIB)
        return Array(out[..<count])
    }
}

private let sheetXML = Array("""
    <?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\
    <row r="1"><c r="A1" t="inlineStr"><is><t>Hello</t></is></c><c r="C1"><v>42.5</v></c><c r="D1" t="str"><f>A1</f><v>Worked</v></c></row>\
    <row r="3"><c r="B3" t="s"><v>0</v></c><c r="C3" t="s"><v>1</v></c><c r="D3" t="n"><v>7</v></c></row>\
    </sheetData></worksheet>
    """.utf8)
private let sharedXML = Array("""
    <?xml version="1.0" encoding="UTF-8"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
    <si><t>Shared</t></si><si><r><t>Rich </t></r><r><t>text</t></r><rPh><t>reading</t></rPh></si></sst>
    """.utf8)
private let expectedRows = [
    XLSXWorksheet.Row(number: 1, cells: [0: .text("Hello"), 2: .number(42.5), 3: .text("Worked")]),
    XLSXWorksheet.Row(number: 3, cells: [1: .text("Shared"), 2: .text("Rich text"), 3: .number(7)])
]

@Suite("Held money: the xlsx reader")
struct XLSXReaderTests {
    @Test("The fixture's first sheet reads with shared strings, text dates and numbers")
    func fixture() throws {
        let sheet = try XLSXReader.firstSheet(Data(contentsOf: fixtureURL))
        let header = try #require(sheet.rows.first { $0.number == 22 })
        #expect(header.cells[0] == .text("Transaction Date"))
        let first = try #require(sheet.rows.first { $0.number == 23 })
        #expect(first.cells[0] == .text("03-Apr-2026"))
        #expect(first.cells[4] == .number(2_450))
        #expect(first.cells[5] == nil)
        let total = try #require(sheet.rows.first { $0.cells[1] == .text("Total") })
        #expect(total.cells[0] == nil && total.cells[6] == nil, "the footer's Total row has no date and no balance")
        #expect(!sheet.rows.contains { $0.cells.values.contains(.text("Interest on savings is credited monthly.")) },
                "the notes sheet is not read")
    }

    @Test("A part written with a data descriptor, a stored part, rich and inline strings")
    func dataDescriptor() throws {
        let zip = TestZip.make([
            .init(name: "xl/sharedStrings.xml", data: sharedXML, deflate: false),
            .init(name: "xl/worksheets/sheet1.xml", data: sheetXML, descriptor: true)
        ])
        #expect(try XLSXReader.firstSheet(zip).rows == expectedRows)
    }

    @Test("Damaged, encrypted or non-workbook input is a named error", arguments: [
        "text", "truncated", "flippedStored", "garbageDeflate", "encrypted", "badIndex", "notXML"
    ])
    func corrupted(_ name: String) throws {
        let input: Data
        let expected: XLSXError
        switch name {
        case "text":
            input = Data(String(repeating: "not a workbook ", count: 50).utf8)
            expected = .notAWorkbook
        case "truncated":
            let whole = try Data(contentsOf: fixtureURL)
            input = whole.prefix(whole.count / 2)
            expected = .notAWorkbook
        case "flippedStored":
            var bytes = [UInt8](TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: sheetXML, deflate: false)]))
            bytes[100] ^= 0x20
            input = Data(bytes)
            expected = .damaged("xl/worksheets/sheet1.xml")
        case "garbageDeflate":
            var bytes = [UInt8](TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: sheetXML)]))
            let start = 30 + "xl/worksheets/sheet1.xml".utf8.count
            for i in start..<(start + 40) { bytes[i] = 0xFF }
            input = Data(bytes)
            expected = .damaged("xl/worksheets/sheet1.xml")
        case "encrypted":
            input = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: sheetXML, encrypted: true)])
            expected = .encrypted
        case "badIndex":
            input = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: sheetXML)])
            expected = .damaged("shared strings")
        default:
            input = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: Array("<worksheet><row>".utf8))])
            expected = .unreadableXML("worksheet")
        }
        #expect(throws: expected) { try XLSXReader.firstSheet(input) }
    }

    @Test("A file over the size cap, a part that would unpack past the cap, and one that inflates past its stated size")
    func caps() throws {
        #expect(throws: XLSXError.fileTooLarge) {
            try XLSXReader.firstSheet(Data(contentsOf: fixtureURL), limits: .init(fileBytes: 1_000, unpackedBytes: 1 << 20))
        }
        let zeros = [UInt8](repeating: 0x30, count: 200_000)
        let bomb = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: zeros)])
        #expect(bomb.count < 2_000, "200 KB of one byte packs small")
        #expect(throws: XLSXError.unpackedTooLarge) { try XLSXReader.firstSheet(bomb, limits: .init(fileBytes: 1 << 20, unpackedBytes: 100_000)) }
        let lying = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: zeros, declaredSize: 1_000)])
        #expect(throws: XLSXError.damaged("xl/worksheets/sheet1.xml")) { try XLSXReader.firstSheet(lying) }
        // The cap is across parts: 60 KB of shared strings leaves too little for a 60 KB sheet.
        let padded = { (xml: [UInt8]) in xml + [UInt8](repeating: 0x20, count: 60_000 - xml.count) }
        let two = TestZip.make([.init(name: "xl/sharedStrings.xml", data: padded(sharedXML)),
                                .init(name: "xl/worksheets/sheet1.xml", data: padded(sheetXML))])
        #expect(throws: XLSXError.unpackedTooLarge) { try XLSXReader.firstSheet(two, limits: .init(fileBytes: 1 << 20, unpackedBytes: 100_000)) }
        #expect(try XLSXReader.firstSheet(two).rows == expectedRows)
    }

    /// A worksheet whose sheetData is `rows`, packed alone.
    private func sheet(_ rows: String) -> Data {
        TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: Array("<worksheet><sheetData>\(rows)</sheetData></worksheet>".utf8))])
    }

    @Test("Cell references past column XFD and row numbers past 1,048,576 are a damaged file, not a crash", arguments: [
        "longReference", "pastXFD", "rowAtIntMax", "rowPastLast", "rowAfterLast"
    ])
    func outOfRange(_ name: String) {
        let rows = switch name {
        // 14 letters overflowed the column's arithmetic (review, Dec 2026).
        case "longReference": #"<row r="1"><c r="AAAAAAAAAAAAAA1"><v>1</v></c></row>"#
        case "pastXFD": #"<row r="1"><c r="XFE1"><v>1</v></c></row>"#
        // The next row without a number was this one plus one, which trapped.
        case "rowAtIntMax": #"<row r="9223372036854775807"/><row><c><v>1</v></c></row>"#
        case "rowPastLast": #"<row r="1048577"><c><v>1</v></c></row>"#
        default: #"<row r="1048576"/><row><c><v>1</v></c></row>"#
        }
        #expect(throws: XLSXError.damaged("worksheet")) { try XLSXReader.firstSheet(sheet(rows)) }
    }

    @Test("A part that declares a document type is refused before it is parsed, in any case or encoding", arguments: [
        "worksheet", "sharedStrings", "lowercase", "utf16"
    ])
    func documentType(_ name: String) {
        // Entities need a DOCTYPE; a workbook never has one, and its entities could expand past the unpacked cap.
        let doctype = #"<?xml version="1.0"?><!DOCTYPE worksheet [<!ENTITY a "aaaaaaaaaa">]><worksheet><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>&a;</t></is></c></row></sheetData></worksheet>"#
        let input: Data, part: String
        switch name {
        case "sharedStrings":
            input = TestZip.make([.init(name: "xl/sharedStrings.xml", data: Array(#"<?xml version="1.0"?><!DOCTYPE sst><sst><si><t>x</t></si><si><t>y</t></si></sst>"#.utf8)),
                                  .init(name: "xl/worksheets/sheet1.xml", data: sheetXML)])
            part = "shared strings"
        case "lowercase":
            input = sheet(#"<row r="1"/>"#.replacingOccurrences(of: "<row", with: "<!doctype x><row"))
            part = "worksheet"
        case "utf16":
            input = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: [0xFF, 0xFE] + Array(doctype.replacingOccurrences(of: "<?xml version=\"1.0\"?>", with: "").data(using: .utf16LittleEndian)!))])
            part = "worksheet"
        default:
            input = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: Array(doctype.utf8))])
            part = "worksheet"
        }
        #expect(throws: XLSXError.unreadableXML(part)) { try XLSXReader.firstSheet(input) }
    }

    @Test("The last cell a workbook can have reads")
    func lastCell() throws {
        let read = try XLSXReader.firstSheet(sheet(#"<row r="1048576"><c r="XFD1048576"><v>5</v></c></row>"#))
        #expect(read.rows == [XLSXWorksheet.Row(number: 1_048_576, cells: [16_383: .number(5)])])
    }
}

// MARK: Parser

private typealias Cells = [Int: XLSXCell]

/// A small statement laid out in another column order than the fixture, to show columns are found by name.
private func smallSheet(_ change: (inout [Int: Cells]) -> Void = { _ in }) -> XLSXWorksheet {
    var rows: [Int: Cells] = [
        1: [0: .text("ACCOUNT NUMBER : XXXXXXXX9876")],
        2: [0: .text("STATEMENT PERIOD"), 1: .text("01-Jan-2027 TO 31-Jan-2027")],
        4: [0: .text("Opening Balance"), 1: .text("Total Debit"), 2: .text("Total Credit"), 3: .text("Closing Balance")],
        5: [0: .text("1,000.00"), 1: .number(100), 2: .number(50), 3: .number(950)],
        7: [0: .text("Transaction  Date"), 1: .text("Particulars"), 2: .text("Value Date"), 3: .text("Debit"), 4: .text("Credit"),
            5: .text("Balance (INR)")],
        8: [0: .number(Double(HeldDay.number("2027-01-05")! + 25_569)), 1: .text("UPI/EXAMPLE"), 2: .text("05/01/2027"),
            3: .number(100), 5: .number(900)],
        9: [0: .text("20-Jan-2027"), 1: .text("Interest Credit"), 2: .text("20-Jan-2027"), 4: .number(50), 5: .number(950)]
    ]
    change(&rows)
    return XLSXWorksheet(rows: rows.keys.sorted().map { XLSXWorksheet.Row(number: $0, cells: rows[$0]!) })
}

/// The block the bank writes under the transactions (measured 7 Dec 2026), in the small sheet's columns:
/// "Total" and the counts' labels in the Value Date column, the debit total with float noise.
private func footer(_ rows: inout [Int: Cells]) {
    rows[12] = [2: .text("Total"), 3: .number(100.000000002), 4: .number(50)]
    rows[14] = [2: .text("Total number of Debits"), 3: .number(1)]
    rows[15] = [2: .text("Total number of Credits"), 3: .number(1)]
    rows[17] = [3: .text("End of the Statement")]
}

@Suite("Held money: the statement parser")
struct SavingsStatementParserTests {
    @Test("The fixture reads, checks out and keeps value-dated balances and its interest credits")
    func fixture() throws {
        let statement = try SavingsStatementParser.parse(Data(contentsOf: fixtureURL))
        #expect(statement.accountLast4 == "0042")
        #expect(statement.periodFrom == "2026-04-01" && statement.periodTo == "2026-06-20")
        #expect(statement.transactionCount == 12)
        #expect(statement.openingBalance == 250_000 && statement.closingBalance == 402_500.04)
        #expect(statement.interestCredits == [HeldMoneyCredit(date: "2026-04-30", amount: 1_588),
                                              HeldMoneyCredit(date: "2026-06-01", amount: 1_697)])
        #expect(statement.balances.first == HeldMoneyBalance(date: "2026-04-01", balance: 250_000))
        #expect(statement.balances.count == 13)
        // The cheque posted on 10 May is valued on the 12th.
        #expect(!statement.balances.contains { $0.date == "2026-05-10" })
        #expect(statement.balances.contains(HeldMoneyBalance(date: "2026-05-12", balance: 332_903.44)))
        #expect(statement.balances.last == HeldMoneyBalance(date: "2026-06-18", balance: 402_500.04))
    }

    @Test("Imported and kept, the fixture reconciles: its credits were made by the same rule")
    func endToEnd() throws {
        let kept = try SavingsStatementParser.parse(Data(contentsOf: fixtureURL)).kept(heldFrom: "2026-04-10", importedOn: "2026-06-21")
        let entry = HeldMoney(id: "held-fixture", person: "Example Person", accountLabel: "Example savings", accountLast4: "0042",
                              principal: 100_000, heldFrom: "2026-04-10", taxRatePercent: 0, rateTables: [exampleSlabs], statement: kept)
        try HeldMoneyEngine.validate([entry])
        let result = HeldMoneyEngine.settlement(entry, payOn: "2026-06-20")
        #expect(result.months.map(\.source) == [.credited, .credited, .accrued])
        for month in result.months.prefix(2) { #expect(abs((month.scale ?? 0) - 1) < 0.001) }
        #expect(result.warnings.isEmpty)
    }

    @Test("Only the held-from month on is kept, starting from the balance then in force")
    func keptWindow() throws {
        let statement = try SavingsStatementParser.parse(Data(contentsOf: fixtureURL))
        let kept = try statement.kept(heldFrom: "2026-05-15", importedOn: "2026-06-21")
        #expect(kept.periodFrom == "2026-05-01" && kept.periodTo == "2026-06-20" && kept.importedOn == "2026-06-21")
        #expect(kept.balances.first == HeldMoneyBalance(date: "2026-05-01", balance: 342_903.44))
        #expect(kept.interestCredits == [HeldMoneyCredit(date: "2026-06-01", amount: 1_697)])
        #expect(throws: SavingsStatementError.endsBeforeHeldFrom) { try statement.kept(heldFrom: "2026-07-01", importedOn: "2026-07-02") }
    }

    @Test("A small statement in another column order, text amounts and a date serial")
    func smallStatement() throws {
        let statement = try SavingsStatementParser.parse(smallSheet())
        #expect(statement.accountLast4 == "9876")
        #expect(statement.periodFrom == "2027-01-01" && statement.periodTo == "2027-01-31")
        #expect(statement.balances == [HeldMoneyBalance(date: "2027-01-01", balance: 1_000), HeldMoneyBalance(date: "2027-01-05", balance: 900),
                                       HeldMoneyBalance(date: "2027-01-20", balance: 950)])
        #expect(statement.interestCredits == [HeldMoneyCredit(date: "2027-01-20", amount: 50)])
    }

    @Test("Dates read only with a day of 1-31, a known month and a year from 1900 to 2100")
    func dates() {
        #expect(SavingsStatementParser.day("01-Apr-2026") == HeldDay.number("2026-04-01"))
        #expect(SavingsStatementParser.day("01/04/2026") == HeldDay.number("2026-04-01"))
        // %02d kept the low 32 bits of the day: 4294967297 read as 1 April (review, Dec 2026).
        for text in ["4294967297-Apr-2026", "01-4294967300-2026", "00-Apr-2026", "32-Jan-2026", "01-13-2026", "01-Foo-2026",
                     "01-Apr-1899", "01-Apr-2101", "31-Apr-2026"] {
            #expect(SavingsStatementParser.day(text) == nil, "\(text)")
        }
    }

    @Test("The footer under the transactions ends the table and its totals and counts are checked")
    func footerAccepted() throws {
        let statement = try SavingsStatementParser.parse(smallSheet(footer))
        #expect(statement.transactionCount == 2)
        #expect(statement.balances.last == HeldMoneyBalance(date: "2027-01-20", balance: 950))
        // Counts written as text read the same.
        #expect(try SavingsStatementParser.parse(smallSheet { footer(&$0); $0[14]?[3] = .text("1") }).transactionCount == 2)
    }

    @Test("A statement that does not hold together is refused with a named error", arguments: [
        "header", "column", "period", "totals", "valueDate", "break", "closing", "debits", "credits",
        "footerDebitTotal", "footerCreditTotal", "footerDebitCount", "footerCreditCount", "datelessBalance", "totalsAtLastRow"
    ])
    func refused(_ name: String) {
        let expected: SavingsStatementError
        let sheet: XLSXWorksheet
        switch name {
        case "header": sheet = smallSheet { $0[7]?[2] = nil }; expected = .headerMissing
        case "column": sheet = smallSheet { $0[7]?[4] = nil }; expected = .columnMissing("Credit")
        case "period": sheet = smallSheet { $0[2] = nil }; expected = .periodMissing
        case "totals": sheet = smallSheet { $0[5] = nil }; expected = .totalsMissing
        case "valueDate": sheet = smallSheet { $0[8]?[2] = .text("05-Jxx-2027") }; expected = .unreadable(row: 8, column: "value date")
        case "break": sheet = smallSheet { $0[9]?[5] = .number(951) }; expected = .balanceBreak(row: 9)
        case "closing": sheet = smallSheet { $0[5]?[3] = .number(960) }; expected = .closingMismatch
        case "debits": sheet = smallSheet { $0[5]?[1] = .number(90) }; expected = .totalsMismatch("debits")
        case "credits": sheet = smallSheet { $0[5]?[2] = .number(55) }; expected = .totalsMismatch("credits")
        case "footerDebitTotal": sheet = smallSheet { footer(&$0); $0[12]?[3] = .number(100.02) }; expected = .footerTotalMismatch("debits")
        case "footerCreditTotal": sheet = smallSheet { footer(&$0); $0[12]?[4] = nil }; expected = .footerTotalMismatch("credits")
        case "footerDebitCount": sheet = smallSheet { footer(&$0); $0[14]?[3] = .number(2) }; expected = .footerCountMismatch("debits")
        case "footerCreditCount": sheet = smallSheet { footer(&$0); $0[15]?[3] = .text("one") }; expected = .footerCountMismatch("credits")
        // The totals' labels on the last row a sheet could number: the row under them does not exist (and
        // working it out trapped, review Dec 2026).
        case "totalsAtLastRow":
            sheet = XLSXWorksheet(rows: smallSheet().rows.map { $0.number == 4 ? XLSXWorksheet.Row(number: Int.max, cells: $0.cells) : $0 })
            expected = .totalsMissing
        // After the transactions, a row with no date but a balance is a transaction whose date is unreadable.
        default: sheet = smallSheet { footer(&$0); $0[10] = [1: .text("UPI/EXAMPLE"), 3: .number(10), 5: .number(940)] }
            expected = .unreadable(row: 10, column: "transaction date")
        }
        #expect(throws: expected) { try SavingsStatementParser.parse(sheet) }
    }
}

@Suite("Held money: joining statements")
struct HeldMoneyStatementMergeTests {
    private func statement(_ from: String, _ to: String, _ balances: [(String, Double)], _ credits: [(String, Double)] = [],
                           imported: String = "2026-08-01") -> HeldMoneyStatement {
        HeldMoneyStatement(importedOn: imported, periodFrom: from, periodTo: to, accountLast4: "0042",
                           balances: balances.map { HeldMoneyBalance(date: $0.0, balance: $0.1) },
                           interestCredits: credits.map { HeldMoneyCredit(date: $0.0, amount: $0.1) })
    }

    @Test("A newer statement extends the kept one and wins on the dates both cover")
    func extends() throws {
        let old = statement("2026-04-01", "2026-06-20", [("2026-04-01", 1_000), ("2026-05-10", 2_000), ("2026-06-10", 3_000)],
                            [("2026-04-30", 5), ("2026-06-01", 6)])
        let newer = statement("2026-06-01", "2026-07-31", [("2026-06-01", 2_006), ("2026-06-12", 3_006), ("2026-07-15", 2_500)],
                              [("2026-06-01", 6.5), ("2026-07-01", 7)], imported: "2026-08-02")
        let merged = try old.merged(with: newer)
        #expect(merged.periodFrom == "2026-04-01" && merged.periodTo == "2026-07-31" && merged.importedOn == "2026-08-02")
        #expect(merged.balances.map(\.date) == ["2026-04-01", "2026-05-10", "2026-06-01", "2026-06-12", "2026-07-15"])
        #expect(merged.interestCredits == [HeldMoneyCredit(date: "2026-04-30", amount: 5), HeldMoneyCredit(date: "2026-06-01", amount: 6.5),
                                           HeldMoneyCredit(date: "2026-07-01", amount: 7)])
        var entry = HeldMoney(id: "h", person: "Example Person", accountLabel: "Example savings", principal: 500, heldFrom: "2026-04-01",
                              taxRatePercent: 0, statement: merged)
        try HeldMoneyEngine.validate([entry])
        // An earlier statement imported after a later one joins at the front.
        entry.statement = try statement("2026-06-21", "2026-07-31", [("2026-06-21", 1)]).merged(with: old)
        #expect(entry.statement?.periodFrom == "2026-04-01" && entry.statement?.periodTo == "2026-07-31")
        try HeldMoneyEngine.validate([entry])
    }

    @Test("A newer statement inside the kept one replaces only its own days")
    func inside() throws {
        let old = statement("2026-04-01", "2026-06-20", [("2026-04-01", 1_000), ("2026-04-20", 1_500), ("2026-05-10", 2_000)])
        let newer = statement("2026-04-01", "2026-04-30", [("2026-04-01", 1_000), ("2026-04-21", 1_400)])
        let merged = try old.merged(with: newer)
        #expect(merged.balances == [HeldMoneyBalance(date: "2026-04-01", balance: 1_000), HeldMoneyBalance(date: "2026-04-21", balance: 1_400),
                                    HeldMoneyBalance(date: "2026-05-01", balance: 1_500), HeldMoneyBalance(date: "2026-05-10", balance: 2_000)])
        #expect(merged.periodTo == "2026-06-20")
    }

    @Test("Days left uncovered between statements are refused")
    func gap() throws {
        let old = statement("2026-04-01", "2026-06-20", [("2026-04-01", 1_000)])
        #expect(throws: SavingsStatementError.gap(after: "2026-06-20", next: "2026-06-22")) {
            try old.merged(with: statement("2026-06-22", "2026-07-31", [("2026-06-22", 1_000)]))
        }
        #expect(try old.merged(with: statement("2026-06-21", "2026-07-31", [("2026-06-21", 1_000)])).periodTo == "2026-07-31")
        #expect(throws: SavingsStatementError.gap(after: "2026-03-30", next: "2026-04-01")) {
            try old.merged(with: statement("2026-03-01", "2026-03-30", [("2026-03-01", 900)]))
        }
    }
}
