import Foundation
@testable import HubCore

// Fictional workbooks built in code, on the zip writer of SavingsStatementTests. Every name, number and
// amount in them is invented.

/// One cell of a built sheet: text (inline, line breaks kept), a number, or nothing.
enum TestCell: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByNilLiteral {
    case text(String)
    case number(Double)
    case empty

    init(stringLiteral value: String) { self = .text(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(nilLiteral: ()) { self = .empty }
}

typealias TestRows = [[TestCell]]

enum TestWorkbook {
    /// The sheets in workbook order, each kept in the part whose number is given (part numbers do not follow
    /// sheet order in every real report); 1, 2, 3 ... when `parts` is nil.
    static func make(_ sheets: [(name: String, rows: TestRows)], parts: [Int]? = nil, deflate: Bool = true) -> Data {
        let numbers = parts ?? Array(1...sheets.count)
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let listed = sheets.enumerated().map { index, sheet in
            "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }.joined()
        let related = numbers.enumerated().map { index, number in
            "<Relationship Id=\"rId\(index + 1)\" Type=\"\(relationships)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
        }.joined()
        var entries = [
            TestZip.Entry(name: "xl/workbook.xml",
                          data: Array("<workbook xmlns=\"\(ns)\" xmlns:r=\"\(relationships)\"><sheets>\(listed)</sheets></workbook>".utf8),
                          deflate: deflate),
            TestZip.Entry(name: "xl/_rels/workbook.xml.rels", data: Array("<Relationships>\(related)</Relationships>".utf8),
                          deflate: deflate)
        ]
        for (index, sheet) in sheets.enumerated() {
            entries.append(TestZip.Entry(name: "xl/worksheets/sheet\(numbers[index]).xml", data: Array(xml(sheet.rows).utf8),
                                         deflate: deflate))
        }
        return TestZip.make(entries)
    }

    static func make(_ name: String, _ rows: TestRows) -> Data { make([(name, rows)]) }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func xml(_ rows: TestRows) -> String {
        var out = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (index, row) in rows.enumerated() {
            out += "<row r=\"\(index + 1)\">"
            for (column, cell) in row.enumerated() {
                let reference = "\(letters(column))\(index + 1)"
                switch cell {
                case .text(let text): out += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(text))</t></is></c>"
                case .number(let number): out += "<c r=\"\(reference)\"><v>\(number)</v></c>"
                case .empty: break
                }
            }
            out += "</row>"
        }
        return out + "</sheetData></worksheet>"
    }

    private static func letters(_ column: Int) -> String {
        column < 26 ? String(UnicodeScalar(UInt8(65 + column))) : letters(column / 26 - 1) + letters(column % 26)
    }
}
