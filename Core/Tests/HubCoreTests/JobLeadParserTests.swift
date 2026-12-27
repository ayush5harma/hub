import Foundation
import Testing
@testable import HubCore

// Reading the assistant's answer: only whole LEAD lines are read, and anything uncertain is refused with a
// reason. Every company and link here is invented.

private func parse(_ text: String, existing: [JobLead] = []) -> (added: [JobLead], skipped: [(line: String, reason: String)]) {
    JobLeadParser.parse(text, existing: existing, today: "2026-12-25")
}

private func line(company: String = "Example Systems", role: String = "Platform Engineer", pay: String = "30-36 LPA",
                  mode: String = "remote", location: String = "India", link: String = "https://example.com/jobs/1",
                  source: String = "Careers page", note: String = "Uses Swift") -> String {
    "LEAD | \(company) | \(role) | \(pay) | \(mode) | \(location) | \(link) | \(source) | \(note)"
}

private func reason(_ text: String) -> String {
    let result = parse(text)
    #expect(result.added.isEmpty, "\(text)")
    #expect(result.skipped.count == 1, "\(text)")
    return result.skipped.first?.reason ?? ""
}

@Suite("Job switch: reading the answer")
struct JobLeadParserTests {
    @Test("A good line keeps every field as written, is new, found today and has a stable id")
    func good() throws {
        let result = parse("Here is what I found.\n\n\(line())\nThat is all.")
        #expect(result.skipped.isEmpty)
        let lead = try #require(result.added.first)
        #expect(lead.company == "Example Systems" && lead.role == "Platform Engineer" && lead.payText == "30-36 LPA")
        #expect(lead.workMode == .remote && lead.location == "India" && lead.link == "https://example.com/jobs/1")
        #expect(lead.source == "Careers page" && lead.note == "Uses Swift")
        #expect(lead.status == .new && lead.foundOn == "2026-12-25" && lead.nextDate == nil)
        #expect(lead.id.hasPrefix("lead-") && lead.id == parse(line(company: "Renamed")).added.first?.id)
        try JobSwitchWorkspace(leads: result.added).validate()
    }

    @Test("A dash or nothing means unknown, and an unknown mode is allowed")
    func unknowns() throws {
        let lead = try #require(parse(line(pay: "-", mode: "-", location: "", source: "—", note: "")).added.first)
        #expect(lead.payText == nil && lead.location == nil && lead.source == nil && lead.note == nil)
        #expect(lead.workMode == .unknown)
        #expect(parse(line(mode: "Unknown")).added.first?.workMode == .unknown)
        #expect(parse(line(mode: "Hybrid")).added.first?.workMode == .hybrid)
        #expect(parse(line(mode: "OFFICE")).added.first?.workMode == .office)
    }

    @Test("Bullets, numbers, bold, code marks, table pipes and linked addresses around a line are tolerated")
    func markdown() {
        let fields = "Example Systems | Platform Engineer | - | remote | - | https://example.com/jobs/1 | - | -"
        for wrapped in ["- LEAD | \(fields)", "* LEAD | \(fields)", "• LEAD | \(fields)", "1. LEAD | \(fields)",
                        "2) LEAD | \(fields)", "> LEAD | \(fields)", "**LEAD** | \(fields)", "**LEAD | \(fields)**",
                        "`LEAD | \(fields)`", "- `LEAD | \(fields)`", "1. **LEAD** | \(fields)",
                        "| LEAD | \(fields) |", "LEAD | \(fields) |", "  lead | \(fields)\r"] {
            let result = parse(wrapped)
            #expect(result.added.map(\.company) == ["Example Systems"], "\(wrapped)")
            #expect(result.added.first?.link == "https://example.com/jobs/1", "\(wrapped)")
            #expect(result.skipped.isEmpty, "\(wrapped)")
        }
        for link in ["<https://example.com/jobs/1>", "[Apply](https://example.com/jobs/1)", "`https://example.com/jobs/1`"] {
            #expect(parse(line(link: link)).added.first?.link == "https://example.com/jobs/1", "\(link)")
        }
        #expect(parse(line(company: "**Example Systems**")).added.first?.company == "Example Systems")
        // A table whose note cell is empty still has nine fields.
        #expect(parse("| LEAD | a | b | - | - | - | https://example.com/t | - | |").added.count == 1)
    }

    @Test("Lines that do not start with LEAD are not read and not reported")
    func otherLines() {
        let result = parse("""
        | Company | Role |
        |---|---|
        Leading companies | are hiring
        Lead engineer at Example Systems https://example.com/x
        ```
        """)
        #expect(result.added.isEmpty && result.skipped.isEmpty)
    }

    @Test("Each uncertain line is refused with its own reason")
    func refusals() {
        #expect(reason("LEAD | Example Systems | Engineer | - | remote | - | https://example.com/1").contains("7 fields"))
        #expect(reason(line() + " | extra").contains("10 fields"))
        #expect(reason(line(company: "-")).contains("company"))
        #expect(reason(line(role: "")).contains("role"))
        #expect(reason(line(link: "-")).contains("link is missing"))
        for link in ["example.com/jobs", "www.example.com", "mailto:jobs@example.com", "https://", "https://example",
                     "https://example.com/jobs/...", "https://example.com/jobs/…", "see https://example.com/1",
                     "https://user@example.com/1"] {
            #expect(reason(line(link: link)).contains("web address"), "\(link)")
        }
        #expect(reason(line(mode: "Remote (India)")).contains("remote, hybrid or office"))
        #expect(reason(line(mode: "WFH")).contains("remote, hybrid or office"))
        let result = parse(line(company: "-"))
        #expect(result.skipped.first?.line == line(company: "-"), "The line is shown as it was pasted")
    }

    @Test("The same link, or the same company and role, is skipped whether already kept or earlier in the answer")
    func duplicates() {
        let kept = JobLead(id: "a", company: "Example Systems", role: "Platform Engineer",
                           link: "https://www.example.com/jobs/1/", foundOn: "2026-12-01")
        for link in ["https://example.com/jobs/1", "http://EXAMPLE.com/jobs/1?utm_source=mail"] {
            let same = parse(line(company: "Other", role: "Other", link: link), existing: [kept])
            #expect(same.added.isEmpty, "\(link)")
            #expect(same.skipped.first?.reason.contains("same link") == true, "\(link)")
        }
        let named = parse(line(company: "example  SYSTEMS", role: "PlatformEngineer", link: "https://example.com/other"), existing: [kept])
        #expect(named.added.isEmpty && named.skipped.first?.reason.contains("company and role") == true)

        // The query names the posting, so two of them are two roles.
        let two = parse([line(role: "One", link: "https://example.com/jobs?id=1"),
                         line(role: "Two", link: "https://example.com/jobs?id=2"),
                         line(role: "Three", link: "https://example.com/jobs?id=1")].joined(separator: "\n"))
        #expect(two.added.map(\.role) == ["One", "Two"])
        #expect(two.skipped.first?.reason.contains("earlier line") == true)
        #expect(Set(two.added.map(\.id)).count == 2)
    }

    @Test("An id already taken by another lead is not reused")
    func idCollision() throws {
        let first = try #require(parse(line()).added.first)
        var moved = first
        moved.link = "https://example.com/moved"
        moved.company = "Elsewhere"
        let again = try #require(parse(line(), existing: [moved]).added.first)
        #expect(again.id != first.id)
    }

    @Test("The brief's own format line, pasted back, adds nothing")
    func templateLine() {
        let result = parse(JobSearchBrief.text(profile: JobSearchProfile(), current: nil, today: "2026-12-25"))
        #expect(result.added.isEmpty && result.skipped.count == 1)
    }
}
