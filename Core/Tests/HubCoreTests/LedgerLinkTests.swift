import Testing
import Foundation
@testable import HubCore

/// A posting pasted into the app and a row an assistant typed into the sheet must be the same lead, so the
/// identity rule is the script's `normalizeLink_`, checked against the vectors in tools/hub-ledger/test.js.
@Suite struct LedgerLinkTests {
    static let vectors: [(String?, String?)] = [
        ("https://example.com/jobs/1", "https://example.com/jobs/1"),
        (" HTTP://WWW.Example.com/Jobs/1/ ", "https://example.com/Jobs/1"),
        ("https://example.com/j?b=2&a=1&utm_source=x&gclid=1&fbclid=2#frag", "https://example.com/j?a=1&b=2"),
        ("https://example.com", "https://example.com"),
        ("https://example.com/?", "https://example.com"),
        ("https://boards.example.io/acme?gh_jid=123", "https://boards.example.io/acme?gh_jid=123"),
        ("example.com/jobs", nil), ("ftp://example.com/x", nil), ("javascript:alert(1)", nil),
        ("https://exa mple.com/x", nil), ("", nil), (nil, nil),
        ("https://example.com/a?utm=1", "https://example.com/a?utm=1"),
        ("https://mail.google.com/mail/u/0/#inbox/AbC123", "https://mail.google.com/mail/u/0#inbox/AbC123"),
        ("https://mail.google.com/mail/u/0/#", "https://mail.google.com/mail/u/0"),
    ]

    @Test func theScriptsVectorsGiveTheSameAnswers() {
        for (link, key) in Self.vectors { #expect(JobLink.key(link) == key, "\(link ?? "nil")") }
    }

    @Test func theRulesNotInTheVectorsAlsoFollowTheScript() {
        // The port is part of the host; "www." is dropped only from the front; the query sorts by code unit.
        #expect(JobLink.key("https://Example.com:8443/a//") == "https://example.com:8443/a")
        #expect(JobLink.key("https://wwwexample.com/a") == "https://wwwexample.com/a")
        #expect(JobLink.key("https://example.com/a?b=1&B=2&&a&UTM_Medium=x&GCLID&gclidx=1")
                == "https://example.com/a?B=2&a&b=1&gclidx=1")
        #expect(JobLink.key("https://www./a") == nil)
        #expect(JobLink.key("https://example.com/a#one two") == nil)
    }

    /// Ids kept from before the rule changed stay as they are: a lead is matched by its link.
    @Test func aLeadStoredUnderAnOldIdStillStopsItsDuplicate() throws {
        let kept = JobLead(id: "lead-0000000000000001", company: "Example Systems", role: "Engineer",
                           link: "https://www.example.com/jobs/1/?b=2&a=1#apply", foundOn: "2026-12-01")
        let line = "LEAD | Other | Other role | | remote | India | http://example.com/jobs/1?a=1&b=2&gclid=z | Mail | x"
        let read = JobLeadParser.parse(line, existing: [kept], today: "2026-12-25")
        #expect(read.added.isEmpty)
        #expect(read.skipped.first?.reason == "It has the same link as a lead you already have.")
    }
}
