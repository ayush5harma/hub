import Foundation

/// What a job site's reader would get from the PDF's text layer. Such systems search the text, not the
/// page: a hyphen stored as U+2010 hides "on-device", and "fi" stored as one symbol hides "fixed".
public struct ResumeTextCheck: Equatable, Sendable {
    public let hyphens: Int
    public let ligatures: Int
    public let pages: Int
    public let unreadable: Bool

    /// `ligatureShapes` comes from the PDF's font tables: PDFKit splits a joined pair back into two
    /// letters as it reads (measured 27 Dec 2026), so the text alone never shows one.
    public init(text: String, pages: Int, ligatureShapes: Int = 0) {
        var hyphens = 0, joined = 0, letters = false
        for scalar in text.unicodeScalars {
            if scalar.value == 0x2010 { hyphens += 1 }
            if Self.joinedLetters.contains(scalar.value) { joined += 1 }
            if !letters, !CharacterSet.whitespacesAndNewlines.contains(scalar) { letters = true }
        }
        self.hyphens = hyphens
        ligatures = max(joined, ligatureShapes)
        self.pages = pages
        unreadable = !letters
    }

    private static let joinedLetters: ClosedRange<UInt32> = 0xFB00...0xFB06

    /// One plain sentence for each thing that would be missed.
    public var findings: [String] {
        var findings: [String] = []
        if unreadable { findings.append("No text can be read from the PDF, so a job site sees an empty page.") }
        if pages != 1 { findings.append("It runs to \(pages) pages, not one.") }
        if hyphens > 0 {
            findings.append(hyphens == 1
                ? "1 hyphen is stored as a look-alike character, so a search for words like \"on-device\" can miss it."
                : "\(hyphens) hyphens are stored as a look-alike character, so a search for words like \"on-device\" can miss them.")
        }
        if ligatures > 0 {
            findings.append("Joined letters such as \"fi\" are stored as one symbol, so a search for words like \"fixed\" can miss them.")
        }
        return findings
    }

    /// How many entries of a font's ToUnicode table stand for a joined pair of letters.
    public static func ligatureShapes(inToUnicode table: String) -> Int {
        enum Section { case none, char, range }
        var section = Section.none, values: [String] = [], list: [String]?, count = 0

        func units(_ hex: String) -> [UInt32] {
            stride(from: 0, to: hex.count - hex.count % 4, by: 4).compactMap { offset in
                let start = hex.index(hex.startIndex, offsetBy: offset)
                return UInt32(hex[start..<hex.index(start, offsetBy: 4)], radix: 16)
            }
        }
        func joins(_ hex: String) -> Bool { units(hex).contains { joinedLetters.contains($0) } }

        var rest = Substring(table)
        while let character = rest.first {
            if character == "<" {
                let end = rest.firstIndex(of: ">") ?? rest.endIndex
                let hex = rest[rest.index(after: rest.startIndex)..<end].filter(\.isHexDigit)
                rest = rest[end...].dropFirst()
                if list != nil { list?.append(String(hex)) } else if section != .none { values.append(String(hex)) }
            } else if character == "[" {
                list = []
                rest = rest.dropFirst()
            } else if character == "]" {
                if section == .range, values.count == 2 { count += (list ?? []).filter(joins).count }
                list = nil
                values = []
                rest = rest.dropFirst()
            } else if character.isLetter {
                let word = rest.prefix { $0.isLetter }
                rest = rest.dropFirst(word.count)
                switch word {
                case "beginbfchar": section = .char; values = []
                case "beginbfrange": section = .range; values = []
                case "endbfchar", "endbfrange": section = .none; values = []
                default: break
                }
            } else {
                rest = rest.dropFirst()
            }
            if section == .char, values.count == 2 {
                if joins(values[1]) { count += 1 }
                values = []
            } else if section == .range, list == nil, values.count == 3 {
                if let low = UInt32(values[0], radix: 16), let high = UInt32(values[1], radix: 16), high >= low,
                   let first = units(values[2]).first, units(values[2]).count == 1 {
                    let overlap = Int(min(first &+ min(high - low, 0xFFFF), joinedLetters.upperBound)) - Int(max(first, joinedLetters.lowerBound))
                    count += max(0, overlap + 1)
                }
                values = []
            }
        }
        return count
    }
}
