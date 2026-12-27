import Compression
import Foundation

public enum XLSXCell: Equatable, Sendable {
    case text(String)
    case number(Double)
}

public struct XLSXWorksheet: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        /// The spreadsheet's own row number, from 1.
        public let number: Int
        /// By column, from 0 for column A. Empty cells are absent.
        public let cells: [Int: XLSXCell]
    }
    public let rows: [Row]
}

public enum XLSXError: Error, Equatable, LocalizedError {
    case fileTooLarge
    case notAWorkbook
    case encrypted
    case unsupportedCompression(String)
    case unpackedTooLarge
    /// The named part is broken: its sizes, checksum or compressed data do not hold together.
    case damaged(String)
    case partMissing(String)
    case unreadableXML(String)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge: "The file is larger than 10 MB, too large for a bank statement."
        case .notAWorkbook: "The file is not an Excel workbook (.xlsx)."
        case .encrypted: "The workbook is password protected. Save it without a password and import it again."
        case .unsupportedCompression(let part): "The workbook packs \(part) in a way this app cannot read."
        case .unpackedTooLarge: "The workbook unpacks to more than 50 MB, too large for a bank statement."
        case .damaged(let part): "The workbook is damaged (\(part)). Download the statement again."
        case .partMissing(let part): "The workbook has no \(part)."
        case .unreadableXML(let part): "The workbook's \(part) could not be read."
        }
    }
}

/// Reads the first worksheet of an .xlsx file: a zip of XML parts. Only what a bank statement uses is read
/// (stored and deflated entries, shared strings, inline strings, numbers), with no third-party package; the
/// zip is read through its central directory, so entries written with a trailing data descriptor (sizes zero
/// in the local header) read too.
public enum XLSXReader {
    public struct Limits: Sendable {
        public var fileBytes: Int
        public var unpackedBytes: Int
        /// A statement for a year is tens of kilobytes; these stop a hostile or mistaken file early.
        public static let standard = Limits(fileBytes: 10 << 20, unpackedBytes: 50 << 20)
    }

    public static func firstSheet(_ data: Data, limits: Limits = .standard) throws -> XLSXWorksheet {
        guard data.count <= limits.fileBytes else { throw XLSXError.fileTooLarge }
        guard !isEncrypted(data) else { throw XLSXError.encrypted }
        var zip = try Zip([UInt8](data), budget: limits.unpackedBytes)
        let shared = try zip.part("xl/sharedStrings.xml").map { try SharedStrings.parse($0) } ?? []
        let sheet = try firstSheetPath(&zip)
        guard let xml = try zip.part(sheet) else { throw XLSXError.partMissing("worksheet") }
        return try SheetParser.parse(xml, shared: shared)
    }

    /// Every worksheet in the order workbook.xml lists them, each with its name. The part is found through the
    /// workbook's relationships: part numbers do not follow sheet order in every real report. Chart sheets are
    /// left out. The unpacked cap holds across all the parts together.
    public static func sheets(_ data: Data, limits: Limits = .standard) throws -> [(name: String, sheet: XLSXWorksheet)] {
        guard data.count <= limits.fileBytes else { throw XLSXError.fileTooLarge }
        guard !isEncrypted(data) else { throw XLSXError.encrypted }
        var zip = try Zip([UInt8](data), budget: limits.unpackedBytes)
        let shared = try zip.part("xl/sharedStrings.xml").map { try SharedStrings.parse($0) } ?? []
        var read: [(name: String, sheet: XLSXWorksheet)] = []
        for listed in try listing(&zip) {
            guard let xml = try zip.part(listed.path) else { throw XLSXError.partMissing("worksheet") }
            read.append((listed.name, try SheetParser.parse(xml, shared: shared)))
        }
        return read
    }

    /// The first `<sheet>` in workbook.xml, through its relationship; sheet1.xml when either part is absent.
    private static func firstSheetPath(_ zip: inout Zip) throws -> String {
        try listing(&zip).first?.path ?? "xl/worksheets/sheet1.xml"
    }

    /// Far past any report (the longest known has about a dozen sheets); a workbook listing thousands is refused.
    private static let sheetLimit = 200

    private static func listing(_ zip: inout Zip) throws -> [(name: String, path: String)] {
        let fallback = [(name: "Sheet1", path: "xl/worksheets/sheet1.xml")]
        guard let workbook = try zip.part("xl/workbook.xml"), let rels = try zip.part("xl/_rels/workbook.xml.rels") else {
            return fallback
        }
        let sheets = try Elements.collect(workbook, named: "sheet", part: "workbook")
        let relations = try Elements.collect(rels, named: "Relationship", part: "workbook relationships")
        guard sheets.count <= sheetLimit else { throw XLSXError.damaged("workbook") }
        var listed: [(name: String, path: String)] = []
        for (index, sheet) in sheets.enumerated() {
            guard let id = sheet.first(where: { $0.key == "r:id" || $0.key.hasSuffix(":id") })?.value,
                  let relation = relations.first(where: { $0["Id"] == id }), let target = relation["Target"] else { continue }
            if let type = relation["Type"], !type.hasSuffix("/worksheet") { continue }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            listed.append((sheet["name"] ?? "Sheet\(index + 1)", path))
        }
        return listed.isEmpty ? fallback : listed
    }

    // MARK: Zip

    struct Entry {
        let method: Int, flags: Int, crc: UInt32, compressedSize: Int, size: Int, localOffset: Int
    }

    struct Zip {
        let bytes: [UInt8]
        let entries: [String: Entry]
        /// What may still be unpacked, across every part read.
        var budget: Int

        init(_ bytes: [UInt8], budget: Int) throws {
            self.bytes = bytes
            self.budget = budget
            // The end-of-central-directory record is the last 22 bytes plus a comment of up to 65,535.
            guard bytes.count >= 22 else { throw XLSXError.notAWorkbook }
            var end: Int?
            var at = bytes.count - 22
            while at >= max(0, bytes.count - 22 - 65_535) {
                if Self.u32(bytes, at) == 0x0605_4B50 { end = at; break }
                at -= 1
            }
            guard let end else { throw XLSXError.notAWorkbook }
            let count = Self.u16(bytes, end + 10), size = Int(Self.u32(bytes, end + 12)), offset = Int(Self.u32(bytes, end + 16))
            guard offset + size <= end else { throw XLSXError.damaged("directory") }
            var entries: [String: Entry] = [:]
            var p = offset
            for _ in 0..<count {
                guard p + 46 <= end, Self.u32(bytes, p) == 0x0201_4B50 else { throw XLSXError.damaged("directory") }
                let nameLength = Self.u16(bytes, p + 28), extra = Self.u16(bytes, p + 30), comment = Self.u16(bytes, p + 32)
                guard p + 46 + nameLength <= end else { throw XLSXError.damaged("directory") }
                let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
                entries[name] = Entry(method: Self.u16(bytes, p + 10), flags: Self.u16(bytes, p + 8), crc: Self.u32(bytes, p + 16),
                                      compressedSize: Int(Self.u32(bytes, p + 20)), size: Int(Self.u32(bytes, p + 24)),
                                      localOffset: Int(Self.u32(bytes, p + 42)))
                p += 46 + nameLength + extra + comment
            }
            self.entries = entries
        }

        /// The part's bytes, nil when the zip has no such part. Sizes and the checksum come from the central
        /// directory, so the local header's (zero when a data descriptor follows) are never trusted.
        mutating func part(_ name: String) throws -> Data? {
            guard let entry = entries[name] else { return nil }
            guard entry.flags & 1 == 0 else { throw XLSXError.encrypted }
            let local = entry.localOffset
            guard local + 30 <= bytes.count, Self.u32(bytes, local) == 0x0403_4B50 else { throw XLSXError.damaged(name) }
            let start = local + 30 + Self.u16(bytes, local + 26) + Self.u16(bytes, local + 28)
            guard start + entry.compressedSize <= bytes.count else { throw XLSXError.damaged(name) }
            // Checked before inflating: a small file that claims to unpack past the budget is refused unread.
            guard entry.size <= budget else { throw XLSXError.unpackedTooLarge }
            let packed = bytes[start..<(start + entry.compressedSize)]
            let out: [UInt8]
            switch entry.method {
            case 0: out = Array(packed)
            case 8: out = try XLSXReader.inflate(packed, limit: entry.size, part: name)
            default: throw XLSXError.unsupportedCompression(name)
            }
            guard out.count == entry.size, XLSXReader.crc32(out) == entry.crc else { throw XLSXError.damaged(name) }
            budget -= out.count
            return Data(out)
        }

        static func u16(_ b: [UInt8], _ at: Int) -> Int {
            guard at >= 0, at + 2 <= b.count else { return -1 }
            return Int(b[at]) | Int(b[at + 1]) << 8
        }

        static func u32(_ b: [UInt8], _ at: Int) -> UInt32 {
            guard at >= 0, at + 4 <= b.count else { return 0 }
            return UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
        }
    }

    /// Raw DEFLATE (Compression's ZLIB is RFC 1951 without a header, as zip stores it), streamed so that an
    /// entry which inflates past its stated size is stopped at the first chunk beyond it, not unpacked whole.
    static func inflate(_ input: ArraySlice<UInt8>, limit: Int, part: String) throws -> [UInt8] {
        guard !input.isEmpty else { throw XLSXError.damaged(part) }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw XLSXError.damaged(part)
        }
        defer { compression_stream_destroy(stream) }
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var output: [UInt8] = []
        return try input.withUnsafeBufferPointer { source in
            stream.pointee.src_ptr = source.baseAddress!
            stream.pointee.src_size = source.count
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let before = stream.pointee.src_size
                let status = compression_stream_process(stream, Int32(bitPattern: COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                output.append(contentsOf: UnsafeBufferPointer(start: buffer, count: produced))
                guard output.count <= limit else { throw XLSXError.damaged(part) }
                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK where produced > 0 || stream.pointee.src_size < before: continue
                default: throw XLSXError.damaged(part)
                }
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in bytes { c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    // MARK: XML

    /// An element name without its namespace prefix: writers other than Excel may write `x:row`.
    fileprivate static func local(_ name: String) -> Substring {
        name.split(separator: ":").last ?? Substring(name)
    }

    fileprivate static func run(_ data: Data, _ delegate: XMLParserDelegate, part: String) throws {
        // A workbook part never declares a document type, and only a DOCTYPE can declare the entities whose
        // expansion would get round the unpacked cap; refused before XMLParser sees the part.
        guard !declaresDocumentType(data) else { throw XLSXError.unreadableXML(part) }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw XLSXError.unreadableXML(part) }
    }

    /// "<!DOCTYPE" in any letter case, with NUL bytes skipped so a UTF-16 part is caught as well.
    static func declaresDocumentType(_ data: Data) -> Bool {
        let target = Array("<!doctype".utf8)
        var matched = 0
        for byte in data where byte != 0 {
            let lower = (0x41...0x5A).contains(byte) ? byte | 0x20 : byte
            if lower == target[matched] {
                matched += 1
                if matched == target.count { return true }
            } else {
                matched = lower == target[0] ? 1 : 0
            }
        }
        return false
    }

    /// The attributes of every element with a given name.
    final class Elements: NSObject, XMLParserDelegate {
        let name: String
        var found: [[String: String]] = []
        init(_ name: String) { self.name = name }

        static func collect(_ data: Data, named name: String, part: String) throws -> [[String: String]] {
            let collector = Elements(name)
            try XLSXReader.run(data, collector, part: part)
            return collector.found
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            if XLSXReader.local(elementName) == name { found.append(attributes) }
        }
    }

    private final class SharedStrings: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = "", inText = false, phonetic = 0

        static func parse(_ data: Data) throws -> [String] {
            let parser = SharedStrings()
            try XLSXReader.run(data, parser, part: "shared strings")
            return parser.strings
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            switch XLSXReader.local(elementName) {
            case "si": current = ""
            case "t": inText = true
            // Phonetic guides (East Asian readings) are not part of the cell's text.
            case "rPh": phonetic += 1
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch XLSXReader.local(elementName) {
            case "si": strings.append(current)
            case "t": inText = false
            case "rPh": phonetic -= 1
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText, phonetic == 0 { current += string }
        }
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        let shared: [String]
        var rows: [XLSXWorksheet.Row] = []
        var badIndex = false
        /// A row or column past the sheet's limits (1,048,576 rows, 16,384 columns, XFD): beyond them the
        /// numbers mean nothing, and unchecked they overflowed (a 14-letter reference) or trapped on the row
        /// after one numbered Int.max (review, Dec 2026).
        var outOfRange = false
        static let lastRow = 1_048_576, columns = 16_384
        private var rowNumber = 0, column = -1, type = "", value = "", inline = ""
        private var cells: [Int: XLSXCell] = [:]
        private var inValue = false, inInlineText = false

        init(shared: [String]) { self.shared = shared }

        static func parse(_ data: Data, shared: [String]) throws -> XLSXWorksheet {
            let parser = SheetParser(shared: shared)
            var failure: Error?
            do { try XLSXReader.run(data, parser, part: "worksheet") } catch { failure = error }
            // The parse was stopped on purpose: the reason is the range, not the XML.
            guard !parser.outOfRange else { throw XLSXError.damaged("worksheet") }
            if let failure { throw failure }
            guard !parser.badIndex else { throw XLSXError.damaged("shared strings") }
            return XLSXWorksheet(rows: parser.rows)
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            switch XLSXReader.local(elementName) {
            case "row":
                // rowNumber never exceeds lastRow, so the + 1 cannot overflow.
                let number = attributes["r"].map { Int($0) ?? 0 } ?? rowNumber + 1
                guard (1...Self.lastRow).contains(number) else { return stop(parser) }
                rowNumber = number
                cells = [:]
                column = -1
            case "c":
                let next = attributes["r"].map(Self.column) ?? .some(column + 1)
                guard let next, next < Self.columns else { return stop(parser) }
                column = next
                type = attributes["t"] ?? "n"
                value = ""
                inline = ""
            case "v": inValue = true
            case "t": inInlineText = true
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch XLSXReader.local(elementName) {
            case "v": inValue = false
            case "t": inInlineText = false
            case "c":
                if let cell = cell() { cells[column] = cell }
            case "row":
                rows.append(XLSXWorksheet.Row(number: rowNumber, cells: cells))
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inValue { value += string } else if inInlineText { inline += string }
        }

        private func cell() -> XLSXCell? {
            switch type {
            case "s":
                guard let index = Int(value.trimmingCharacters(in: .whitespaces)) else { return nil }
                guard shared.indices.contains(index) else { badIndex = true; return nil }
                return .text(shared[index])
            case "inlineStr": return .text(inline)
            case "str", "e", "d": return value.isEmpty ? nil : .text(value)
            // "nan" and "inf" read as Doubles; no cell of a real statement holds one.
            default: return Double(value.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? .number($0) : nil }
            }
        }

        private func stop(_ parser: XMLParser) {
            outOfRange = true
            parser.abortParsing()
        }

        /// "B23" -> 1; nil past three letters, where the arithmetic would overflow long before a real column.
        /// A reference with no letters is nil too, and so is a column past XFD by the caller's check.
        static func column(_ reference: String) -> Int? {
            let letters = reference.unicodeScalars.prefix { ("A"..."Z").contains($0) }
            guard (1...3).contains(letters.count) else { return nil }
            return letters.reduce(0) { $0 * 26 + Int($1.value - 64) } - 1
        }
    }
}
