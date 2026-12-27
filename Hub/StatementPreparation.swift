import Foundation
import PDFKit
import HubCore

// The on-phone half of a statement import:
// the PDF is opened and unlocked here, its text is read and the card is detected here, and only the
// masked text leaves the phone. Nothing in this file writes to disk or logs statement text.

enum StatementPDFError: LocalizedError, Equatable {
    case unreadable
    case tooLarge
    case wrongPassword
    case noText

    var errorDescription: String? {
        switch self {
        case .unreadable: "This file could not be opened as a PDF."
        case .tooLarge: "This PDF is larger than 25 MB, which no card statement should be."
        case .wrongPassword: "That password did not open the statement."
        case .noText: "This PDF has no text to read (a scanned image?). Hub cannot import it."
        }
    }
}

enum StatementPDF {
    static let maximumBytes = 25_000_000

    @MainActor static func open(_ data: Data) throws -> PDFDocument {
        guard data.count <= maximumBytes else { throw StatementPDFError.tooLarge }
        guard let document = PDFDocument(data: data) else { throw StatementPDFError.unreadable }
        return document
    }

    @MainActor static func text(of document: PDFDocument) throws -> String {
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }
        let text = pages.joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StatementPDFError.noText }
        return text
    }
}

/// Which of the owner's cards a statement is for, read from card numbers in the UNMASKED text:
/// "5555 XXXX XXXX 1234", "5555XXXXXXXX1234", "XX1234" and full numbers all name last 4 "1234".
/// A bare four-digit run (an amount, a PIN code) never counts.
enum StatementCardDetector {
    private static let numberRun = try! NSRegularExpression(pattern: #"(?<![0-9A-Za-z*])[0-9Xx*][0-9Xx* -]{1,24}[0-9]{4}(?![0-9])"#)

    /// The last 4s printed as card numbers, most frequent first.
    static func printedLast4s(in text: String) -> [String] {
        var counts: [String: Int] = [:]
        for match in numberRun.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let last4 = cardEnding(in: String(text[range])) else { continue }
            counts[last4, default: 0] += 1
        }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }

    /// The card number in `run`, which may run on into an amount ("XXXX XXXX XXXX 1234 5000").
    /// Each group boundary is a possible end; a full-length reading (14-19 characters, closest to 16)
    /// wins, else the shortest masked one ("XX1234"). A run with no masked character must be
    /// full length, so bare digit runs (amounts, PIN codes) never count.
    private static func cardEnding(in run: String) -> String? {
        let chars = Array(run)
        var readings: [(length: Int, last4: String)] = []
        for end in chars.indices where end + 1 == chars.count || chars[end + 1] == " " || chars[end + 1] == "-" {
            let prefix = chars[...end].filter { $0 != " " && $0 != "-" }
            guard (6...19).contains(prefix.count), prefix.suffix(4).allSatisfy(\.isNumber) else { continue }
            let masked = prefix.dropLast(4).contains { $0 == "X" || $0 == "x" || $0 == "*" }
            guard masked || prefix.count >= 12 else { continue }
            readings.append((prefix.count, String(prefix.suffix(4))))
        }
        let full = readings.filter { (14...19).contains($0.length) }
        if let best = full.min(by: { abs($0.length - 16) < abs($1.length - 16) }) { return best.last4 }
        return readings.min { $0.length < $1.length }?.last4
    }

    /// The owner's credit cards whose last 4 the statement prints, best match first.
    static func candidates(in text: String, profiles: [CardProfile]) -> [CardProfile] {
        let printed = printedLast4s(in: text)
        return printed.flatMap { last4 in profiles.filter { $0.last4 == last4 && !$0.isDebit } }
    }
}

/// What will be sent: the masked text and how much was masked, for the "what will be sent" summary.
struct StatementOutgoing: Equatable, Sendable {
    let masked: MaskedStatement
    var maskedText: String { masked.text }
    var maskedTerms: Int { masked.terms }
    var maskedCardNumbers: Int { masked.cardNumbers }
    var characterCount: Int { maskedText.count }
    var maskedItems: Int { masked.total }
    /// The hub refuses longer text (spec: <= 200000 chars).
    static let maximumCharacters = 200_000
    var isTooLong: Bool { characterCount > Self.maximumCharacters }

    /// Masks with the workspace's mask terms and Core's own rules.
    static func prepare(_ text: String, terms: [String]) -> StatementOutgoing {
        StatementOutgoing(masked: maskStatement(text, terms: terms))
    }
}
