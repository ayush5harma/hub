import Foundation
import Testing
@testable import HubCore

/// The hub's job search and paste reading: the wire, what becomes a lead, and when a search is due.
/// Every company and link is invented.
@Suite struct JobSwitchHubTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func kept(_ link: String = "https://example.com/kept", status: JobLeadStatus = .applied, next: String? = nil,
                      id: String = "lead-kept") -> JobLead {
        JobLead(id: id, company: "Kept Already", role: "Engineer", link: link, foundOn: "2026-12-01", status: status,
                note: "Sent the form", nextDate: next)
    }

    private func record(_ leads: [JobLead] = [], profile: JobSearchProfile = JobSearchProfile(roles: ["Engineer"])) -> JobSwitchWorkspace {
        JobSwitchWorkspace(profile: profile, leads: leads)
    }

    @Test func aSearchAnswerBecomesNewLeadsOnceEachAndKeptOnesStayAsTheyAre() throws {
        let answer = try JSONDecoder().decode(JobSearchResponse.self, from: fixture("JobSearchResult"))
        #expect(answer.leads.count == 6 && answer.remarks == ["One job site did not answer."])
        #expect(answer.pagesRead == ["https://example.com/orbit"])
        var finance = FinanceWorkspace().settingUpJobSwitch(today: "2026-12-01")
        finance.jobSwitch = record([kept()])
        let next = finance.recordingJobSearch(answer.leads, remarks: answer.remarks, at: "2026-12-25T04:00:00Z", today: "2026-12-25")
        let leads = try #require(next.jobSwitch?.leads)
        // The kept posting, the repeat, the one without a company and the one without a web address are dropped.
        #expect(leads.map(\.company) == ["Kept Already", "Example Orbit", "Sample Harbour"])
        #expect(leads[0] == kept())
        #expect(leads[1].status == .new && leads[1].foundOn == "2026-12-25" && leads[1].source == "example.com")
        #expect(leads[1].workMode == .remote && leads[1].payText == "34-40 lakh")
        // No source named: the link's host.
        #expect(leads[2].source == "jobs.example.org" && leads[2].payText == nil && leads[2].note == nil)
        #expect(next.jobSwitch?.lastSearch == JobSearchRun(at: "2026-12-25T04:00:00Z", added: 2, remarks: ["One job site did not answer."]))
        #expect(throws: Never.self) { try next.jobSwitch?.validate() }

        let again = next.recordingJobSearch(answer.leads, remarks: [], at: "2026-12-26T04:00:00Z", today: "2026-12-26")
        #expect(again.jobSwitch?.leads == leads)
        #expect(again.jobSwitch?.lastSearch?.added == 0 && again.jobSwitch?.updatedOn == "2026-12-25")
    }

    @Test func aParseAnswerKeepsWhatLacksALinkApart() throws {
        let answer = try JSONDecoder().decode(JobParseResponse.self, from: fixture("JobParseResult"))
        #expect(answer.leads.map(\.company) == ["Example Orbit"])
        #expect(answer.incomplete.map(\.missing) == ["link", "company, link"])
        #expect(answer.incomplete.map(\.canTakeALink) == [true, false])
        let completed = answer.incomplete[0].completed(link: " https://example.com/nolink/4 ")
        let lead = try #require(record().newLeads(from: [completed], today: "2026-12-25").first)
        #expect(lead.company == "Sample Nolink Labs" && lead.link == "https://example.com/nolink/4")
        #expect(lead.payText == "30 LPA" && lead.source == "example.com")
        #expect(record().newLeads(from: [answer.incomplete[0].completed(link: "soon")], today: "2026-12-25").isEmpty)
    }

    @Test func anAnswerWithoutLeadsIsNotAResult() {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(JobSearchResponse.self, from: Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(JobParseResponse.self, from: Data(#"{"remarks":[]}"#.utf8)) }
    }

    @Test func aSearchedLeadAlwaysNamesItsSite() throws {
        var finance = FinanceWorkspace().settingUpJobSwitch(today: "2026-12-01")
        finance.jobSwitch = record()
        let found = [JobFoundLead(company: "Example Orbit", role: "Engineer", link: "https://www.example.com/1", source: "Careers page")]
        let next = finance.recordingJobSearch(found, remarks: [], at: "2026-12-25T04:00:00Z", today: "2026-12-25")
        #expect(next.jobSwitch?.leads.first?.source == "example.com")
        // The link opens the posting as the hub gave it.
        #expect(next.jobSwitch?.leads.first?.link == "https://www.example.com/1")
    }

    @Test func onlyTheNewestThreeHundredShortHTTPSLinksAreSent() throws {
        let old = (1...300).map { JobLead(id: "o\($0)", company: "A", role: "B", link: "https://example.com/old/\($0)", foundOn: "2026-11-01") }
        let new = JobLead(id: "n", company: "A", role: "B", link: "https://example.com/new", foundOn: "2026-12-01")
        let long = JobLead(id: "l", company: "A", role: "B", link: "https://example.com/" + String(repeating: "x", count: 2040), foundOn: "2026-12-02")
        let request = try #require(JobSearchRequest(record: record([new, long] + old), today: "2026-12-25"))
        #expect(request.known.count == 300 && request.known.last == new.link && !request.known.contains(old[0].link))
    }

    @Test func theSearchSendsTheProfileAndKnownLinksAndNothingElse() throws {
        let profile = JobSearchProfile(roles: (1...8).map { "Role \($0)" }, skills: ["Swift"], minFixedAnnual: 3_000_000,
                                       targetFixedAnnual: 9_900_000, remotePreferred: true, officeCities: ["Example City"],
                                       officeExtraAnnual: 700_000, exclude: ["Example Staffing"], notes: "private note")
        var record = record([kept(), kept("http://example.com/plain", id: "b"),
                             kept("https://mail.google.com/mail/u/0/#inbox/abc", id: "c")], profile: profile)
        record.current = JobCurrentPackage(fixedAnnual: 2_222_222, source: "Example Employer letter")
        let request = try #require(JobSearchRequest(record: record, today: "2026-12-25"))
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(sent.keys) == ["roles", "skills", "minPay", "workMode", "cities", "exclude", "known", "today"])
        #expect(request.roles.count == 6 && request.minPay == "₹30 lakh a year of fixed pay" && request.workMode == "any")
        #expect(request.known == ["https://example.com/kept"])
        let text = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        for secret in ["2222222", "22.22", "Employer", "private note", "99", "7 lakh"] { #expect(!text.contains(secret)) }

        record.profile.officeCities = []
        #expect(JobSearchRequest(record: record, today: "2026-12-25")?.workMode == "remote")
        record.profile.roles = [" "]
        #expect(JobSearchRequest(record: record, today: "2026-12-25") == nil)
    }

    @Test func pastedTextIsSentWholeOrNotAtAll() {
        let record = record([kept()])
        #expect(JobParseRequest(text: "  \n ", record: record, today: "2026-12-25") == nil)
        #expect(JobParseRequest(text: String(repeating: "a", count: 20_001), record: record, today: "2026-12-25") == nil)
        #expect(JobParseRequest(text: String(repeating: "a", count: 20_000), record: record, today: "2026-12-25")?.known
                == ["https://example.com/kept"])
    }

    @Test func aSearchIsDueAfterMoreThanTwelveHours() {
        let now = ISO8601DateFormatter().date(from: "2026-12-25T18:00:00Z")!
        func due(_ at: String) -> Bool { JobSearchSchedule.isDue(JobSearchRun(at: at, added: 0), now: now) }
        #expect(JobSearchSchedule.isDue(nil, now: now))
        #expect(!due("2026-12-25T06:00:00Z"))
        #expect(due("2026-12-25T05:59:59Z"))
        #expect(!due("2026-12-25T18:00:00Z"))
        #expect(due("2027-01-10T00:00:00Z"))
        #expect(due("not a time"))
    }

    @Test func theLastSearchReadsAsOneLine() {
        let now = ISO8601DateFormatter().date(from: "2026-12-25T18:00:00Z")!
        func line(_ at: String, _ added: Int) -> String { JobSearchSchedule.line(JobSearchRun(at: at, added: added), now: now) }
        #expect(line("2026-12-25T17:59:40Z", 0) == "Checked just now, nothing new")
        #expect(line("2026-12-25T17:58:00Z", 3) == "Checked 2 min ago, 3 new")
        #expect(line("2026-12-25T13:00:00Z", 1) == "Checked 5 h ago, 1 new")
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) {
            #expect(line("2026-12-20T08:00:00Z", 0).hasPrefix("Checked on 20"))
        }
    }

    @Test func whatNeedsAnAnswerAndTheNextStep() {
        let leads = [kept(status: .new, id: "a"), kept(status: .offer, next: "2027-01-04", id: "b"),
                     kept(status: .interviewing, next: "2026-12-29", id: "c"), kept(status: .rejected, next: "2026-12-01", id: "d")]
        #expect(record(leads).awaitingDecision == 2)
        #expect(record(leads).nextStep?.id == "c")
        #expect(record([kept()]).nextStep == nil)
    }

    @Test func aPlanSavedBeforeTheSearchStillLoads() throws {
        let old = #"{"profile":{"roles":["Engineer"]},"leads":[{"id":"a","company":"Example","role":"Engineer","link":"https://example.com/1"}],"updatedOn":"2026-12-01"}"#
        let record = try JSONDecoder().decode(JobSwitchWorkspace.self, from: Data(old.utf8))
        #expect(record.lastSearch == nil && record.leads.count == 1)
        let written = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        #expect(!written.contains("lastSearch"))
    }
}
