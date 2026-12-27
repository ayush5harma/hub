import Foundation

/// The little Markdown that release notes use: headings, lists, bold and inline code. The result is
/// plain text with those two marks, so nothing in a release's notes can become a link, an image or
/// HTML on screen.
public enum ReleaseMarkdown {
    public struct Span: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var code: Bool

        public init(_ text: String, bold: Bool = false, code: Bool = false) {
            (self.text, self.bold, self.code) = (text, bold, code)
        }
    }

    public enum Block: Equatable, Sendable {
        case heading(level: Int, [Span])
        /// `marker` is a bullet, or a numbered item's own number.
        case item(marker: String, depth: Int, [Span])
        case paragraph([Span])
        case code(String)
    }

    public static func blocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        // The paragraph or list item whose later lines may still be coming.
        var item: (marker: String, depth: Int)?
        var open = ""
        var fence: [Substring]?
        func close() {
            guard !open.isEmpty || item != nil else { return }
            if let item {
                blocks.append(.item(marker: item.marker, depth: item.depth, spans(open)))
            } else {
                blocks.append(.paragraph(spans(open)))
            }
            (item, open) = (nil, "")
        }
        for line in withoutComments(markdown.replacingOccurrences(of: "\r\n", with: "\n")).split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            let isFence = trimmed.hasPrefix("```")
            if let lines = fence {
                if isFence {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    fence?.append(line)
                }
            } else if isFence {
                close()
                fence = []
            } else if trimmed.isEmpty || ["---", "***", "___"].contains(trimmed) {
                close()
            } else if let heading = heading(trimmed) {
                close()
                blocks.append(.heading(level: heading.level, spans(heading.text)))
            } else if let next = listItem(trimmed) {
                close()
                (item, open) = ((next.marker, min(indent / 2, 4)), next.text)
            } else if !open.isEmpty, item == nil ? !trimmed.hasPrefix("|") : indent > 0 {
                open += " "
                open += trimmed
            } else {
                close()
                open = trimmed
            }
        }
        close()
        // A cut can end the notes inside a fence.
        if let fence { blocks.append(.code(fence.joined(separator: "\n"))) }
        return blocks
    }

    /// One pass, so that thousands of comments, or of openings that never close, cost nothing extra.
    private static func withoutComments(_ text: String) -> String {
        var kept = ""
        var rest = text[...]
        while let start = rest.range(of: "<!--", options: .literal),
              let end = rest.range(of: "-->", options: .literal, range: start.upperBound..<rest.endIndex) {
            kept += rest[..<start.lowerBound]
            rest = rest[end.upperBound...]
        }
        kept += rest
        return kept
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let level = line.prefix { $0 == "#" }.count
        var rest = line.dropFirst(level)
        guard (1...6).contains(level), rest.first == " " else { return nil }
        // "## Title ##" closes itself; "C#" does not.
        let closed = rest.reversed().drop { $0 == "#" }
        if closed.first == " " { rest = rest.prefix(closed.count) }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ line: String) -> (marker: String, text: String)? {
        if let first = line.first, "-*+".contains(first), line.dropFirst().first == " " {
            return ("\u{2022}", line.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        let rest = line.dropFirst(digits.count)
        guard (1...3).contains(digits.count), rest.first == "." || rest.first == ")", rest.dropFirst().first == " " else { return nil }
        return ("\(digits).", rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    public static func spans(_ text: String) -> [Span] {
        var scanner = Scanner(text)
        scanner.scan(0..<scanner.text.count, bold: false, depth: 0)
        return scanner.spans
    }

    /// One block's inline marks. Every closing mark is found in a table made in one pass, so thousands
    /// of marks that never close cannot stall the screen: searching forward from each took over a
    /// second for 10,000 "[" (2026-12-27).
    private struct Scanner {
        let text: [Character]
        private(set) var spans: [Span] = []
        /// For "[" and "(", the place of the bracket that closes it.
        private var closing: [Int: Int] = [:]
        /// For "`" and ">", and the first "*" of "**": where the next one is, for each place.
        private let nextTick: [Int]
        private let nextAngle: [Int]
        private let nextStars: [Int]

        init(_ source: String) {
            let text = Array(source)
            self.text = text
            var squares: [Int] = [], rounds: [Int] = []
            var ticks = [Int](repeating: text.count, count: text.count + 1)
            var angles = ticks, stars = ticks
            for index in text.indices {
                switch text[index] {
                case "[": squares.append(index)
                case "]": if let open = squares.popLast() { closing[open] = index }
                case "(": rounds.append(index)
                case ")": if let open = rounds.popLast() { closing[open] = index }
                default: break
                }
            }
            for index in text.indices.reversed() {
                ticks[index] = text[index] == "`" ? index : ticks[index + 1]
                angles[index] = text[index] == ">" ? index : angles[index + 1]
                stars[index] = text[index] == "*" && index + 1 < text.count && text[index + 1] == "*" ? index : stars[index + 1]
            }
            (nextTick, nextAngle, nextStars) = (ticks, angles, stars)
        }

        mutating func scan(_ range: Range<Int>, bold outer: Bool, depth: Int) {
            var opened = false
            var plain = ""
            var index = range.lowerBound
            func at(_ position: Int) -> Character? { position < range.upperBound ? text[position] : nil }
            func next(_ table: [Int], from position: Int) -> Int? {
                guard position < range.upperBound, table[position] < range.upperBound else { return nil }
                return table[position]
            }
            while index < range.upperBound {
                let character = text[index]
                let following = at(index + 1)
                if character == "\\", let following, following.isPunctuation || following.isSymbol {
                    plain.append(following)
                    index += 2
                } else if character == "`", let end = next(nextTick, from: index + 1), end > index + 1 {
                    add(&plain, bold: outer || opened)
                    var code = String(text[(index + 1)..<end])
                    add(&code, bold: outer || opened, code: true)
                    index = end + 1
                } else if depth < 4, character == "[" || (character == "!" && following == "["),
                          let link = link(at: character == "[" ? index : index + 1, within: range) {
                    // A link reads as its text and an image as its description.
                    add(&plain, bold: outer || opened)
                    scan(link.label, bold: outer || opened, depth: depth + 1)
                    index = link.end
                } else if character == "<", isWebAddress(at: index + 1, within: range), let end = next(nextAngle, from: index + 1) {
                    plain += String(text[(index + 1)..<end])
                    index = end + 1
                } else if character == "*", following == "*" {
                    if opened {
                        add(&plain, bold: true)
                        opened = false
                    } else if let first = at(index + 2), !first.isWhitespace, next(nextStars, from: index + 3) != nil {
                        add(&plain, bold: outer)
                        opened = true
                    } else {
                        plain += "**"
                    }
                    index += 2
                } else {
                    plain.append(character)
                    index += 1
                }
            }
            add(&plain, bold: outer || opened)
        }

        /// Appends and empties `piece`, joining it to the last span when they look alike.
        private mutating func add(_ piece: inout String, bold: Bool, code: Bool = false) {
            guard !piece.isEmpty else { return }
            if let last = spans.indices.last, spans[last].bold == bold, spans[last].code == code {
                spans[last].text += piece
            } else {
                spans.append(Span(piece, bold: bold, code: code))
            }
            piece = ""
        }

        private func isWebAddress(at start: Int, within range: Range<Int>) -> Bool {
            let head = String(text[min(start, range.upperBound)..<min(start + 8, range.upperBound)])
            return head.hasPrefix("http://") || head.hasPrefix("https://")
        }

        /// `[label](address)` starting at `start`, brackets and parentheses matched.
        private func link(at start: Int, within range: Range<Int>) -> (label: Range<Int>, end: Int)? {
            guard let label = closing[start], label + 1 < range.upperBound, text[label + 1] == "(",
                  let address = closing[label + 1], address < range.upperBound else { return nil }
            return ((start + 1)..<label, address + 1)
        }
    }
}
