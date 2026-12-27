import Foundation

/// Why a live RCMS check gave no answer.
public enum RCMSCheckError: Error, Equatable, Sendable, LocalizedError {
    /// No connection, a timeout, or the portal's server could not be reached.
    case offline
    /// The portal answered with a status outside 200...299.
    case httpStatus(Int)
    /// The portal has no application with this number.
    case notFound
    /// An expected form field, table or column is missing: the portal's page changed and this parser
    /// needs updating. The associated value names what was missing.
    case pageChanged(String)
    /// The saved number has characters the portal's search box should never be sent.
    case invalidReference

    public var errorDescription: String? {
        switch self {
        case .offline: "Hub could not reach the RCMS portal. Check the connection and try again."
        case .httpStatus(let code): "The RCMS portal answered with an error (HTTP \(code)). Try again later."
        case .notFound: "The RCMS portal has no application with this number."
        case .pageChanged: "The RCMS portal’s page has changed, so Hub could not read it. Open the website to check by hand."
        case .invalidReference: "The application number has characters the portal does not take."
        }
    }
}

/// The MP RCMS citizen application-status page, an ASP.NET WebForms page (measured Dec 2026, no
/// login, no captcha): a GET gives the empty form; a POST of its hidden fields with `txtID` and
/// `btn_submit` gives the search answer (table `gvdtl`, and `gdcasedetails` once a case is
/// registered); a POST back of the answer's hidden fields with `__EVENTTARGET` set to the row's
/// "More Details" link gives the detailed view (table `grdApp`). Pure text in, values out: the
/// networking is RCMSStatusClient's. Party names and phone numbers are on the page but never read.
public enum RCMSStatusPage {
    public static let url = URL(string: "https://rcms.mp.gov.in/citizen/applicationstatus.aspx")!
    /// The first result row's "More Details" postback target.
    static let detailEventTarget = "gvdtl$ctl02$lnkDetail"

    public struct FormField: Equatable, Sendable {
        public var name: String
        public var value: String
        public init(name: String, value: String) { self.name = name; self.value = value }
    }

    /// What the search answer says.
    public struct Summary: Equatable, Sendable {
        public var status: String
        public var filedOn: String?
        public var caseNumber: String?
        public var court: String?
        /// The answer offers the detailed view; without the link there is nothing to post back to.
        public var hasDetail: Bool
        public init(status: String, filedOn: String? = nil, caseNumber: String? = nil, court: String? = nil, hasDetail: Bool = false) {
            self.status = status; self.filedOn = filedOn; self.caseNumber = caseNumber; self.court = court; self.hasDetail = hasDetail
        }
    }

    /// What the detailed view adds. All nil when its grid has no row.
    public struct Detail: Equatable, Sendable {
        public var stage: String?
        public var caseNumber: String?
        public var orderDate: String?
        public var patwariReport: String?
        public var patwariReportDate: String?
        public var noticeServed: String?
        public var noticeDate: String?
        public init(stage: String? = nil, caseNumber: String? = nil, orderDate: String? = nil, patwariReport: String? = nil,
                    patwariReportDate: String? = nil, noticeServed: String? = nil, noticeDate: String? = nil) {
            self.stage = stage; self.caseNumber = caseNumber; self.orderDate = orderDate; self.patwariReport = patwariReport
            self.patwariReportDate = patwariReportDate; self.noticeServed = noticeServed; self.noticeDate = noticeDate
        }
    }

    // MARK: Form

    /// Every `<input type="hidden">` in page order, values entity-decoded. The page cannot be posted
    /// back without `__VIEWSTATE`, so its absence means the page changed.
    public static func hiddenFields(in html: String) throws(RCMSCheckError) -> [FormField] {
        let fields = HTMLText.startTags("input", in: html)
            .filter { $0["type"]?.lowercased() == "hidden" }
            .compactMap { attributes in attributes["name"].map { FormField(name: $0, value: attributes["value"] ?? "") } }
        guard fields.contains(where: { $0.name == "__VIEWSTATE" }) else { throw .pageChanged("__VIEWSTATE") }
        return fields
    }

    /// The search: the hidden fields as the page gave them, the number, and the Submit button.
    public static func searchBody(fields: [FormField], reference: String) -> Data {
        Data(formEncoded(fields.map { ($0.name, $0.value) } + [("txtID", reference), ("btn_submit", "Submit")]).utf8)
    }

    /// The "More Details" postback: the search answer's hidden fields with the link as the event
    /// target. Sending btn_submit as well makes the page run the search again instead.
    public static func detailBody(fields: [FormField], reference: String) -> Data {
        var pairs = fields.map { ($0.name, $0.value) }
        for (name, value) in [("__EVENTTARGET", detailEventTarget), ("__EVENTARGUMENT", "")] {
            if let index = pairs.firstIndex(where: { $0.0 == name }) { pairs[index].1 = value } else { pairs.append((name, value)) }
        }
        return Data(formEncoded(pairs + [("txtID", reference)]).utf8)
    }

    /// application/x-www-form-urlencoded as browsers write it: ASCII letters, digits and `*-._`
    /// as they are, space as `+`, every other UTF-8 byte as %XX. The view state is base64, whose
    /// `+`, `/` and `=` must be escaped or the server decodes a different state and refuses it.
    public static func formEncoded(_ pairs: [(String, String)]) -> String {
        func encode(_ text: String) -> String {
            var out = ""
            for byte in text.utf8 {
                switch byte {
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                     UInt8(ascii: "*"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                    out.unicodeScalars.append(Unicode.Scalar(byte))
                case UInt8(ascii: " "): out += "+"
                default: out += String(format: "%%%02X", byte)
                }
            }
            return out
        }
        return pairs.map { encode($0.0) + "=" + encode($0.1) }.joined(separator: "&")
    }

    // MARK: Answers

    /// The search answer. "Not found" is the page's alert "जानकारी उपलब्ध नहीं है" with no result
    /// table; no table and no alert means the page changed.
    public static func summary(in html: String) throws(RCMSCheckError) -> Summary {
        guard let grid = HTMLText.table(id: "gvdtl", in: html) else {
            if html.contains("जानकारी उपलब्ध नहीं") { throw .notFound }
            throw .pageChanged("gvdtl")
        }
        guard let row = grid.rows.first, let status = grid.value("Status", in: row) else { throw .pageChanged("gvdtl.Status") }
        var summary = Summary(status: status, filedOn: grid.value("आवेदन दिनांक", in: row).flatMap(day),
                              hasDetail: html.contains(detailEventTarget))
        if let cases = HTMLText.table(id: "gdcasedetails", in: html), let first = cases.rows.first {
            summary.court = cases.value("न्यायालय जिसमे प्रकरण दर्ज किया गया", in: first)
            summary.caseNumber = cases.value("प्रकरण नंबर", in: first)
        }
        return summary
    }

    /// The detailed view. Its grid with a header and no row is a legitimate empty answer.
    public static func detail(in html: String) throws(RCMSCheckError) -> Detail {
        guard let grid = HTMLText.table(id: "grdApp", in: html) else { throw .pageChanged("grdApp") }
        guard let row = grid.rows.first else { return Detail() }
        return Detail(stage: grid.value("स्थिति", in: row), caseNumber: grid.value("प्रकरण क्रमांक", in: row),
                      orderDate: grid.value("आदेश दिनांक", in: row).flatMap(day),
                      patwariReport: grid.value("पटवारी प्रतिवेदन प्राप्त", in: row),
                      patwariReportDate: grid.value("प्रतिवेदन दिनांक", in: row).flatMap(day),
                      noticeServed: grid.value("तामिली प्राप्त", in: row),
                      noticeDate: grid.value("तामिली दिनांक", in: row).flatMap(day))
    }

    /// Both answers as one stored result; the detailed view's case number wins when both have one.
    /// Text is cut at the validation limit: a plan that fails validation is not saved at all, so one
    /// overlong portal string would otherwise block every later edit.
    public static func result(summary: Summary, detail: Detail?, checkedAt: String) -> TaskLiveCheckResult {
        func clip(_ text: String?) -> String? { text.map(TaskLiveCheckResult.clipped) }
        return TaskLiveCheckResult(checkedAt: checkedAt, status: clip(summary.status) ?? summary.status, stage: clip(detail?.stage),
                                   caseNumber: clip(detail?.caseNumber ?? summary.caseNumber), court: clip(summary.court),
                                   filedOn: summary.filedOn, orderDate: detail?.orderDate, patwariReport: clip(detail?.patwariReport),
                                   patwariReportDate: detail?.patwariReportDate, noticeServed: clip(detail?.noticeServed),
                                   noticeDate: detail?.noticeDate)
    }

    // MARK: Words

    /// Portal words seen on real answers, keyed lowercased with single spaces; the portal's own
    /// spelling ("InProces", "Submited") and the correct one read the same. PO is the presiding officer.
    private static let plainWords: [String: String] = [
        "inproces": "In process", "inprocess": "In process", "in process": "In process",
        "submited to po": "With the presiding officer", "submitted to po": "With the presiding officer",
    ]

    /// A plain-English reading of a status or stage, or the portal's words as written when unknown.
    public static func plain(_ words: String) -> String {
        let spaced = HTMLText.collapsed(words)
        return plainWords[spaced.lowercased()] ?? spaced
    }

    /// dd/MM/yyyy (a time after it is ignored) as yyyy-MM-dd; nil when it is no real day or its year
    /// is outside 1900-2100, the years plan validation takes. ASP.NET writes an empty date as
    /// 01/01/0001, and stored as a day it would stop the whole plan saving.
    static func day(_ text: String) -> String? {
        guard let match = text.prefixMatch(of: #/(\d{2})/(\d{2})/(\d{4})/#),
              let d = Int(match.output.1), let m = Int(match.output.2), let y = Int(match.output.3), (1900...2100).contains(y),
              DateComponents(calendar: Calendar(identifier: .gregorian), year: y, month: m, day: d).isValidDate else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}

/// Just enough HTML reading for ASP.NET's generated markup: start tags' attributes and GridView
/// tables. Not a general parser; the page has no nested tables in the grids read.
enum HTMLText {
    struct Grid {
        let header: [String]
        /// Data rows; rows with no cells are left out.
        let rows: [[String]]

        /// The cell under `column` (matched ignoring case and runs of spaces), nil when the column is
        /// missing or the cell says nothing: blank, `&nbsp;`, "NA" or "N/A".
        func value(_ column: String, in row: [String]) -> String? {
            guard let index = header.firstIndex(where: { $0.caseInsensitiveCompare(column) == .orderedSame }),
                  index < row.count else { return nil }
            let cell = row[index]
            guard !cell.isEmpty, !["NA", "N/A"].contains(cell.uppercased()) else { return nil }
            return cell
        }
    }

    /// The attributes of every `<name ...>` start tag, names lowercased and values entity-decoded.
    static func startTags(_ name: String, in html: String) -> [[String: String]] {
        let page = html[...]
        var result: [[String: String]] = []
        var cursor = page.startIndex
        while let tag = nextStartTag([name], in: page, from: cursor) {
            result.append(attributes(page[tag]))
            cursor = tag.upperBound
        }
        return result
    }

    /// A start tag's attributes, read left to right in one pass; a later duplicate wins.
    static func attributes(_ tag: Substring) -> [String: String] {
        var result: [String: String] = [:]
        guard !tag.isEmpty else { return result }
        var i = tag.index(after: tag.startIndex)
        func skip(while keep: (Character) -> Bool) {
            while i < tag.endIndex, keep(tag[i]) { i = tag.index(after: i) }
        }
        skip { !$0.isWhitespace && $0 != ">" && $0 != "/" }
        while i < tag.endIndex {
            let c = tag[i]
            if c == ">" { break }
            if c.isWhitespace || c == "/" { i = tag.index(after: i); continue }
            let nameStart = i
            skip { !$0.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" }
            let name = tag[nameStart..<i].lowercased()
            skip { $0.isWhitespace }
            var value = ""
            if i < tag.endIndex, tag[i] == "=" {
                i = tag.index(after: i)
                skip { $0.isWhitespace }
                if i < tag.endIndex, tag[i] == "\"" || tag[i] == "'" {
                    let quote = tag[i]
                    let valueStart = tag.index(after: i)
                    let valueEnd = tag[valueStart...].firstIndex(of: quote) ?? tag.endIndex
                    value = String(tag[valueStart..<valueEnd])
                    i = valueEnd < tag.endIndex ? tag.index(after: valueEnd) : valueEnd
                } else {
                    let valueStart = i
                    skip { !$0.isWhitespace && $0 != ">" }
                    value = String(tag[valueStart..<i])
                }
            }
            if !name.isEmpty { result[name] = decoded(value) }
        }
        return result
    }

    /// The table whose id is exactly `id`: its first row as the header, the rest as data, each cell
    /// as plain text. nil when there is no such table.
    static func table(id: String, in html: String) -> Grid? {
        let page = html[...]
        var cursor = page.startIndex
        while let tag = nextStartTag(["table"], in: page, from: cursor) {
            cursor = tag.upperBound
            guard attributes(page[tag])["id"] == id else { continue }
            let end = page[cursor...].range(of: "</table", options: .caseInsensitive)?.lowerBound ?? page.endIndex
            let rows = elements(["tr"], in: page[cursor..<end]).map { row in elements(["td", "th"], in: row).map(text) }
            guard let header = rows.first else { return Grid(header: [], rows: []) }
            return Grid(header: header, rows: rows.dropFirst().filter { !$0.isEmpty })
        }
        return nil
    }

    /// A cell's words: links (the row's "More Details") and tags dropped, entities decoded, runs of
    /// white space (non-breaking ones too) as one space. A `<` with no `>` after it stays as text.
    static func text(_ fragment: Substring) -> String {
        var out = ""
        var cursor = fragment.startIndex
        // Once a link has no end tag, none after it has one either: stop looking, or each would scan to the end.
        var linksCanClose = true
        while let lt = fragment[cursor...].firstIndex(of: "<") {
            out += fragment[cursor..<lt]
            guard let gt = fragment[lt...].firstIndex(of: ">") else {
                cursor = lt
                break
            }
            out += " "
            cursor = fragment.index(after: gt)
            if linksCanClose, hasName("a", in: fragment, at: fragment.index(after: lt)) {
                if let close = nextEndTag(["a"], in: fragment, from: cursor) { cursor = close.upperBound } else { linksCanClose = false }
            }
        }
        out += fragment[cursor...]
        return collapsed(decoded(out))
    }

    // MARK: Scanning
    // Forward scans with no backtracking: every search starts where the last one ended, so a page of
    // unclosed tags costs one pass. Lazy regexes over the page rescanned to its end once per tag.

    /// The contents of each `<name ...>...</name>` in order (td and th close each other, as the
    /// regex this replaced allowed). An element with no end tag ends the list.
    static func elements(_ names: [String], in text: Substring) -> [Substring] {
        var result: [Substring] = []
        var cursor = text.startIndex
        while let open = nextStartTag(names, in: text, from: cursor),
              let close = nextEndTag(names, in: text, from: open.upperBound) {
            result.append(text[open.upperBound..<close.lowerBound])
            cursor = close.upperBound
        }
        return result
    }

    /// The next `<name ...>` with one of `names` at or after `start`. A tag with no `>` after it
    /// ends the scan: no later tag could close either.
    static func nextStartTag(_ names: [String], in text: Substring, from start: String.Index) -> Range<String.Index>? {
        var cursor = start
        while let lt = text[cursor...].firstIndex(of: "<") {
            let afterLT = text.index(after: lt)
            if let name = names.first(where: { hasName($0, in: text, at: afterLT) }) {
                let afterName = text.index(afterLT, offsetBy: name.count)
                guard let gt = text[afterName...].firstIndex(of: ">") else { return nil }
                return lt..<text.index(after: gt)
            }
            cursor = afterLT
        }
        return nil
    }

    /// The next `</name ...>` with one of `names` at or after `start`.
    static func nextEndTag(_ names: [String], in text: Substring, from start: String.Index) -> Range<String.Index>? {
        var cursor = start
        while let slash = text[cursor...].range(of: "</") {
            if let name = names.first(where: { hasName($0, in: text, at: slash.upperBound) }) {
                let afterName = text.index(slash.upperBound, offsetBy: name.count)
                guard let gt = text[afterName...].firstIndex(of: ">") else { return nil }
                return slash.lowerBound..<text.index(after: gt)
            }
            cursor = slash.upperBound
        }
        return nil
    }

    /// `name` (ASCII letters, any case) at `index`, then white space, `/`, `>` or the end.
    static func hasName(_ name: String, in text: Substring, at index: String.Index) -> Bool {
        var i = index
        for letter in name {
            guard i < text.endIndex, text[i].lowercased() == String(letter) else { return false }
            i = text.index(after: i)
        }
        return i == text.endIndex || text[i].isWhitespace || text[i] == "/" || text[i] == ">"
    }

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        return text.replacing(#/&(#[0-9]{1,7}|#[xX][0-9A-Fa-f]{1,6}|[A-Za-z]{2,8});/#) { match in
            let entity = match.output.1
            if entity.hasPrefix("#") {
                let digits = entity.dropFirst()
                let number = digits.first.map { $0 == "x" || $0 == "X" } == true ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                if let number, let scalar = Unicode.Scalar(number) { return String(Character(scalar)) }
                return String(match.output.0)
            }
            return named[String(entity)] ?? String(match.output.0)
        }
    }
}
