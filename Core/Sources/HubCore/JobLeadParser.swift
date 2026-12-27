import Foundation

/// Reads the assistant's answer to JobSearchBrief. Only lines whose first field is LEAD are read, and a line
/// is taken whole or refused with the reason: a field is never guessed.
public enum JobLeadParser {
    private static let fieldCount = 9

    public static func parse(_ text: String, existing: [JobLead], today: String)
        -> (added: [JobLead], skipped: [(line: String, reason: String)]) {
        var added: [JobLead] = []
        var skipped: [(line: String, reason: String)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let fields = fields(line) else { continue }
            switch read(fields, existing: existing, earlier: added, today: today) {
            case .success(let lead): added.append(lead)
            case .failure(let refusal): skipped.append((line, refusal.reason))
            }
        }
        return (added, skipped)
    }

    /// The line's fields when it is a LEAD line, with the markdown an assistant wraps around one taken off.
    private static func fields(_ line: String) -> [String]? {
        var text = line
        let marks = CharacterSet(charactersIn: "*`_ \t")
        while true {
            let before = text
            // A bullet or a number needs its space, so that "**LEAD" is not read as a bullet.
            text = text.replacing(#/^(?:>\s*|[-*+•]\s+|\d{1,3}[.)]\s+)/#, with: "")
            if let first = text.unicodeScalars.first, marks.contains(first) { text = text.trimmingCharacters(in: marks) }
            if text == before { break }
        }
        let inTable = text.hasPrefix("|")
        if inTable {
            text.removeFirst()
            if text.hasSuffix("|") { text.removeLast() }
        }
        var fields = text.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count > 1, fields[0].trimmingCharacters(in: marks).uppercased() == "LEAD" else { return nil }
        // A pipe closing a line that did not open with one.
        if !inTable, fields.count == fieldCount + 1, fields.last?.isEmpty == true { fields.removeLast() }
        return fields
    }

    private struct Refusal: Error { let reason: String }

    private static func read(_ fields: [String], existing: [JobLead], earlier: [JobLead], today: String) -> Result<JobLead, Refusal> {
        func refuse(_ reason: String) -> Result<JobLead, Refusal> { .failure(Refusal(reason: reason)) }
        guard fields.count == fieldCount else {
            return refuse("It has \(fields.count) fields. A LEAD line has exactly \(fieldCount).")
        }
        let values = fields.dropFirst().map(value)
        guard let company = values[0] else { return refuse("The company is missing.") }
        guard let role = values[1] else { return refuse("The role is missing.") }
        guard let written = values[5] else { return refuse("The link is missing.") }
        let link = address(written)
        guard JobLink.url(link) != nil, let key = JobLink.key(link) else {
            return refuse("The link is not a full http or https web address.")
        }
        guard let mode = values[3].map({ JobWorkMode(rawValue: $0.lowercased()) }) ?? .unknown else {
            return refuse("The work mode is not remote, hybrid or office.")
        }

        let name = sameness(company, role)
        for (leads, place) in [(existing, "a lead you already have"), (earlier, "an earlier line")] {
            if leads.contains(where: { JobLink.key($0.link) == key }) { return refuse("It has the same link as \(place).") }
            if leads.contains(where: { sameness($0.company, $0.role) == name }) {
                return refuse("It has the same company and role as \(place).")
            }
        }

        let taken = Set((existing + earlier).map(\.id))
        let base = "lead-" + CardImporter.fnv1a(key)
        var id = base, number = 2
        while taken.contains(id) {
            id = "\(base)-\(number)"
            number += 1
        }
        return .success(JobLead(id: id, company: company, role: role, payText: values[2], workMode: mode,
                                location: values[4], link: link, source: values[6], foundOn: today, note: values[7]))
    }

    /// A field's text without bold or code marks around it; nil for a dash or nothing.
    private static func value(_ field: String) -> String? {
        var text = field
        for mark in ["**", "__", "`"] {
            while text.count >= mark.count * 2, text.hasPrefix(mark), text.hasSuffix(mark) {
                text = String(text.dropFirst(mark.count).dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return ["", "-", "–", "—"].contains(text) ? nil : text
    }

    /// The address inside "<...>" or a markdown link; otherwise the text as it is.
    private static func address(_ text: String) -> String {
        if let match = text.wholeMatch(of: #/\[[^\]]*\]\(([^()\s]+)\)/#) { return String(match.output.1) }
        if let match = text.wholeMatch(of: #/<([^<>]+)>/#) { return String(match.output.1) }
        return text
    }

    private static func sameness(_ company: String, _ role: String) -> String {
        [company, role].map { $0.lowercased().filter { !$0.isWhitespace } }.joined(separator: "|")
    }
}
