import Foundation
import Testing
@testable import HubCore

@Suite("Workbooks: every sheet by name")
struct WorkbookSheetsTests {
    private let two: [(name: String, rows: TestRows)] = [("Summary", [["one"]]), ("Gains & Losses", [["two", 2]]), ("Third", [["three"]])]

    @Test("Names follow the workbook's order and relationships, not the part numbers")
    func named() throws {
        let data = TestWorkbook.make(two, parts: [2, 3, 1])
        let sheets = try XLSXReader.sheets(data)
        #expect(sheets.map(\.name) == ["Summary", "Gains & Losses", "Third"])
        #expect(sheets.map { $0.sheet.rows.first?.cells[0] } == [.text("one"), .text("two"), .text("three")])
        #expect(sheets[1].sheet.rows.first?.cells[1] == .number(2))
        #expect(try XLSXReader.firstSheet(data) == sheets[0].sheet, "firstSheet still means the first listed")
    }

    @Test("The savings fixture reads as two sheets, the first one as before")
    func fixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ExampleSavingsStatement.xlsx")
        let data = try Data(contentsOf: url)
        let sheets = try XLSXReader.sheets(data)
        #expect(sheets.count == 2)
        #expect(sheets.first?.sheet == (try XLSXReader.firstSheet(data)))
        #expect(!sheets.contains { $0.name.isEmpty })
    }

    @Test("A zip with no workbook part reads as one sheet, as firstSheet does")
    func bare() throws {
        let data = TestZip.make([.init(name: "xl/worksheets/sheet1.xml", data: Array("<worksheet><sheetData/></worksheet>".utf8))])
        #expect(try XLSXReader.sheets(data).map(\.name) == ["Sheet1"])
    }

    @Test("A listed sheet whose part is not there is a named error, and the caps hold across sheets")
    func refused() throws {
        let missing = TestZip.make([
            .init(name: "xl/workbook.xml", data: Array(#"<workbook><sheets><sheet name="A" r:id="rId1"/></sheets></workbook>"#.utf8)),
            .init(name: "xl/_rels/workbook.xml.rels", data: Array(#"<Relationships><Relationship Id="rId1" Target="worksheets/sheet9.xml"/></Relationships>"#.utf8))
        ])
        #expect(throws: XLSXError.partMissing("worksheet")) { try XLSXReader.sheets(missing) }
        let wide: TestRows = [[.text(String(repeating: "x", count: 40_000))]]
        let big = TestWorkbook.make([("A", wide), ("B", wide), ("C", wide)])
        #expect(throws: XLSXError.unpackedTooLarge) { try XLSXReader.sheets(big, limits: .init(fileBytes: 1 << 20, unpackedBytes: 100_000)) }
        #expect(throws: XLSXError.fileTooLarge) { try XLSXReader.sheets(big, limits: .init(fileBytes: 100, unpackedBytes: 1 << 20)) }
    }
}
