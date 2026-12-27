import Foundation

/// One difference between two LaTeX sources, in the words the page prints.
public struct ResumeChange: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case changed, added, removed
        /// The same words, somewhere else.
        case moved
        /// Nothing the reader would read differently: layout, comments or markup. `before` and `after`
        /// are then the source lines themselves, so nothing is hidden.
        case formatting
    }

    public let kind: Kind
    public let before: String?
    public let after: String?

    public init(kind: Kind, before: String?, after: String?) {
        self.kind = kind; self.before = before; self.after = after
    }
}

/// What changed between two LaTeX sources, worked out on the phone so the owner never has to take the
/// hub's word for it. Every source line that differs is in the answer: as words where the words differ,
/// otherwise as the line itself.
public enum ResumeDiff {
    public static func changes(from old: String, to new: String) -> [ResumeChange] {
        let before = units(old), after = units(new)
        let difference = after.map(\.identity).difference(from: before.map(\.identity))
        var gone = Set<Int>(), came = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): came.insert(offset)
            }
        }

        // Where each differing line sits, so the list reads in the order of the new résumé.
        var removed: [Loose] = [], added: [Loose] = []
        var i = 0, j = 0, hunk = 0
        while i < before.count || j < after.count {
            guard gone.contains(i) || came.contains(j) else { i += 1; j += 1; continue }
            let anchor = j
            while true {
                if gone.contains(i) {
                    removed.append(Loose(unit: before[i], hunk: hunk, position: anchor)); i += 1
                } else if came.contains(j) {
                    added.append(Loose(unit: after[j], hunk: hunk, position: j)); j += 1
                } else { break }
            }
            hunk += 1
        }

        var found: [(position: Int, change: ResumeChange)] = []
        var usedOld = Set<Int>(), usedNew = Set<Int>()
        func pair(_ r: Int, _ a: Int, _ change: ResumeChange) {
            usedOld.insert(r); usedNew.insert(a)
            found.append((added[a].position, change))
        }
        func formatting(_ r: Int, _ a: Int) {
            pair(r, a, ResumeChange(kind: .formatting, before: removed[r].unit.raw, after: added[a].unit.raw))
        }

        for r in removed.indices {
            guard let a = added.indices.first(where: { !usedNew.contains($0) && added[$0].unit.identity == removed[r].unit.identity })
            else { continue }
            let text = added[a].unit.text
            if text.isEmpty { formatting(r, a) } else { pair(r, a, ResumeChange(kind: .moved, before: nil, after: text)) }
        }
        for r in removed.indices where !usedOld.contains(r) && !removed[r].unit.text.isEmpty {
            if let a = added.indices.first(where: { !usedNew.contains($0) && added[$0].unit.text == removed[r].unit.text }) {
                formatting(r, a)
            }
        }
        // The most alike first, so a reworded line is set against the line it came from.
        var alike: [(score: Double, r: Int, a: Int)] = []
        for r in removed.indices where !usedOld.contains(r) {
            for a in added.indices where !usedNew.contains(a) {
                let score = similarity(removed[r].unit.text, added[a].unit.text)
                if score >= 0.3 { alike.append((score + (removed[r].hunk == added[a].hunk ? 0.01 : 0), r, a)) }
            }
        }
        for candidate in alike.sorted(by: { ($0.score, -$0.r, -$0.a) > ($1.score, -$1.r, -$1.a) })
        where !usedOld.contains(candidate.r) && !usedNew.contains(candidate.a) {
            pair(candidate.r, candidate.a, ResumeChange(kind: .changed, before: removed[candidate.r].unit.text,
                                                        after: added[candidate.a].unit.text))
        }
        for h in 0..<hunk {
            let old = removed.indices.filter { removed[$0].hunk == h && !usedOld.contains($0) }
            let new = added.indices.filter { added[$0].hunk == h && !usedNew.contains($0) }
            // One line out and one in at the same place is a rewrite, however different.
            let oldText = old.filter { !removed[$0].unit.text.isEmpty }, newText = new.filter { !added[$0].unit.text.isEmpty }
            if oldText.count == 1, newText.count == 1 {
                pair(oldText[0], newText[0], ResumeChange(kind: .changed, before: removed[oldText[0]].unit.text,
                                                          after: added[newText[0]].unit.text))
            }
            for (r, a) in zip(old.filter { removed[$0].unit.text.isEmpty }, new.filter { added[$0].unit.text.isEmpty }) {
                formatting(r, a)
            }
        }
        for r in removed.indices where !usedOld.contains(r) {
            let unit = removed[r].unit
            found.append((removed[r].position, unit.text.isEmpty
                ? ResumeChange(kind: .formatting, before: unit.raw, after: nil)
                : ResumeChange(kind: .removed, before: unit.text, after: nil)))
        }
        for a in added.indices where !usedNew.contains(a) {
            let unit = added[a].unit
            found.append((added[a].position, unit.text.isEmpty
                ? ResumeChange(kind: .formatting, before: nil, after: unit.raw)
                : ResumeChange(kind: .added, before: nil, after: unit.text)))
        }
        // Words first; layout lines after them.
        return found.enumerated().sorted { a, b in
            let left = (a.element.change.kind == .formatting ? 1 : 0, a.element.position, a.offset)
            return left < (b.element.change.kind == .formatting ? 1 : 0, b.element.position, b.offset)
        }.map(\.element.change)
    }

    // MARK: lines

    /// A sentence or command of the source: a line, with the lines it wraps onto.
    private struct Unit {
        var raw: String
        /// What the page prints of it; empty for layout, comments and the preamble.
        var text: String
        /// Both, so that moving words into a comment is a difference even when the characters are the same.
        var identity: String { raw.split(whereSeparator: \.isWhitespace).joined(separator: " ") + "\u{0}" + text }
    }

    private struct Loose {
        let unit: Unit
        let hunk: Int
        let position: Int
    }

    private static func units(_ source: String) -> [Unit] {
        var units: [Unit] = [], lines: [String] = []
        var inPreamble = source.contains("\\begin{document}")
        func flush() {
            guard !lines.isEmpty else { return }
            let raw = lines.joined(separator: "\n")
            if raw.hasPrefix("\\begin{document}") { inPreamble = false }
            units.append(Unit(raw: raw, text: inPreamble ? "" : readable(raw)))
            lines = []
        }
        // "\r\n" is one Character in Swift, so it is not split by "\n".
        for line in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { flush(); continue }
            if !continues(lines, with: trimmed) { flush() }
            lines.append(trimmed)
        }
        flush()
        return units
    }

    /// Whether a line is the rest of the sentence or group above it.
    private static func continues(_ lines: [String], with next: String) -> Bool {
        guard let first = lines.first, let last = lines.last, !next.hasPrefix("%"), !first.hasPrefix("%") else { return false }
        let open = lines.joined().reduce(0) { $1 == "{" ? $0 + 1 : $1 == "}" ? $0 - 1 : $0 }
        if open > 0, lines.count < 6 { return true }
        let standsAlone = ["\\section", "\\subsection", "\\begin", "\\end", "\\vspace"].contains { first.hasPrefix($0) }
        return !standsAlone && !last.hasSuffix("\\\\") && !next.hasPrefix("\\")
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty })
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let left = words(a), right = words(b)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(left.union(right).count)
    }

    // MARK: markup

    /// What the page prints of a piece of source. Unknown commands keep their arguments, so words are
    /// never lost to a command this does not know; a link keeps its address beside its words.
    public static func readable(_ latex: String) -> String {
        var reader = Reader(characters: Array(latex))
        let printed = reader.read(until: nil)
        var text = printed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let edges = CharacterSet(charactersIn: " ·|")
        text = text.trimmingCharacters(in: edges)
        return text
    }

    private struct Reader {
        let characters: [Character]
        var index = 0
        /// A hostile source must not run the stack out.
        var depth = 0

        private var next: Character? { index < characters.count ? characters[index] : nil }

        mutating func read(until stop: Character?) -> String {
            var text = ""
            while index < characters.count {
                let character = characters[index]
                index += 1
                if character == stop { return text }
                switch character {
                case "%":
                    while let c = next, !c.isNewline { index += 1 }
                case "{":
                    text += group()
                    if next == "{" { text += " " }
                case "}", "$": break
                case "~": text += " "
                case "&": text += " · "
                case "\\": text += command()
                case "-":
                    var dashes = 1
                    while next == "-" { index += 1; dashes += 1 }
                    text += dashes == 2 ? "–" : dashes == 3 ? "—" : String(repeating: "-", count: dashes)
                default: text.append(character.isNewline ? " " : character)
                }
            }
            return text
        }

        /// The inside of a group whose `{` has just been read.
        private mutating func group() -> String {
            guard depth < 50 else { return "" }
            depth += 1
            defer { depth -= 1 }
            return read(until: "}")
        }

        private mutating func skipSpaces() {
            while let c = next, c.isWhitespace { index += 1 }
        }

        /// The next `{...}` argument as printed text, or nothing.
        private mutating func argument() -> String {
            skipSpaces()
            guard next == "{" else { return "" }
            index += 1
            return group()
        }

        /// The next `{...}` argument exactly as written: an address may hold % and #.
        private mutating func verbatim() -> String {
            skipSpaces()
            guard next == "{" else { return "" }
            index += 1
            var text = "", open = 0
            while index < characters.count {
                let character = characters[index]
                index += 1
                if character == "\\", let escaped = next { text.append(escaped); index += 1; continue }
                if character == "{" { open += 1 }
                if character == "}" {
                    if open == 0 { break }
                    open -= 1
                }
                text.append(character)
            }
            return text
        }

        /// The next `[...]`, if there is one.
        private mutating func bracket() -> String? {
            guard next == "[" else { return nil }
            index += 1
            return read(until: "]")
        }

        private mutating func command() -> String {
            guard let first = next else { return "" }
            guard first.isLetter else {
                index += 1
                switch first {
                case "\\":
                    if next == "*" { index += 1 }
                    _ = bracket()
                    return " "
                case "&", "%", "$", "#", "_", "{", "}": return String(first)
                case ",", ";", ":", "!", " ": return " "
                default: return first.isNewline ? " " : ""
                }
            }
            var name = ""
            while let c = next, c.isLetter { name.append(c); index += 1 }
            if next == "*" { index += 1 }
            switch name {
            case "href":
                let address = verbatim(), words = argument()
                return words.isEmpty || bare(words) == bare(address) ? (words.isEmpty ? address : words) : "\(words) (\(address))"
            case "url": return verbatim()
            case "textcolor":
                _ = verbatim()
                return ""
            case "begin":
                let environment = verbatim()
                _ = bracket()
                let specifications = ["tabularx": 2, "tabular*": 2, "tabular": 1, "array": 1, "minipage": 1][environment] ?? 0
                for _ in 0..<specifications { _ = verbatim() }
                return " "
            case "end":
                _ = verbatim()
                return " "
            case "item":
                skipSpaces()
                return " " + (bracket().map { $0 + " " } ?? "")
            case "vspace", "hspace", "color", "label", "pagestyle":
                _ = verbatim()
                return " "
            case "setlength", "addtolength", "fontsize", "rule":
                _ = verbatim()
                _ = verbatim()
                return " "
            case "LaTeX", "TeX": return name
            case "textbar": return "|"
            case "textbullet", "bullet": return "•"
            case "cdot": return "·"
            case "ldots", "dots": return "…"
            case "textendash": return "–"
            case "textemdash": return "—"
            case "textasciitilde": return "~"
            case "textbackslash": return "\\"
            default: return " "
            }
        }

        private func bare(_ address: String) -> String {
            var text = address.lowercased()
            for prefix in ["https://", "http://", "mailto:", "tel:", "www."] where text.hasPrefix(prefix) {
                text.removeFirst(prefix.count)
            }
            while text.hasSuffix("/") { text.removeLast() }
            return text
        }
    }
}
