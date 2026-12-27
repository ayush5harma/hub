import Foundation
import Testing
@testable import HubCore

/// The fit of each job against the résumé: what is stored, what goes to the hub, what its answer means, which jobs
/// are due and how they are ordered. Every company, link and résumé line is invented.
@Suite struct JobFitTests {
    static let resume = "\\documentclass{article}\\begin{document}Fictional engineer. Swift and PostgreSQL.\\end{document}"

    static func lead(_ n: Int, status: JobLeadStatus = .new, found: String? = "2026-12-20", note: String? = nil,
                     fit: JobFit? = nil) -> JobLead {
        JobLead(id: "lead-\(n)", company: "Company \(n)", role: "Engineer", link: "https://example.com/jobs/\(n)",
                foundOn: found, status: status, note: note, fit: fit)
    }

    static func fit(_ score: Int, basis: JobFitBasis = .listing, stamp: String = "aaaaaaaaaaaa") -> JobFit {
        JobFit(score: score, basis: basis, matches: ["Swift"], gaps: ["Kafka"], summary: "Invented.",
               ratedOn: "2026-12-25", resumeStamp: stamp)
    }

    private func finance(_ leads: [JobLead]) -> FinanceWorkspace {
        var finance = FinanceWorkspace().settingUpJobSwitch(today: "2026-12-01")
        finance.jobSwitch = JobSwitchWorkspace(leads: leads, updatedOn: "2026-12-01")
        return finance
    }

    // MARK: Stored

    @Test func aPlanSavedBeforeRatingsStillLoads() throws {
        let saved = #"""
        {"profile":{"roles":["Platform Engineer"]},"updatedOn":"2026-12-20","leads":[
          {"id":"lead-1","company":"Example Orbit","role":"Engineer","link":"https://example.com/orbit/1",
           "workMode":"remote","foundOn":"2026-12-20","status":"new","note":"Invented."}]}
        """#
        let record = try JSONDecoder().decode(JobSwitchWorkspace.self, from: Data(saved.utf8))
        #expect(record.leads.map(\.company) == ["Example Orbit"] && record.leads[0].fit == nil)
        #expect(throws: Never.self) { try record.validate() }
        // An unrated lead writes no key at all.
        let written = try JSONEncoder().encode(record.leads[0])
        #expect(!String(decoding: written, as: UTF8.self).contains("\"fit\""))
    }

    @Test func aRatingIsStoredWithItsLevelAndTheLevelAlwaysFollowsTheScore() throws {
        let data = try JSONEncoder().encode(Self.lead(1, fit: Self.fit(82)))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stored = try #require(object["fit"] as? [String: Any])
        #expect(Set(stored.keys) == ["score", "level", "basis", "matches", "gaps", "summary", "ratedOn", "resumeStamp"])
        #expect(stored["level"] as? String == "strong" && stored["basis"] as? String == "listing")
        #expect(try JSONDecoder().decode(JobLead.self, from: data).fit == Self.fit(82))

        // A hand edit that disagrees with its own score, and leaves out what it has nothing for.
        let edited = #"{"score":50,"level":"strong","basis":"title","ratedOn":"2026-12-25","resumeStamp":"abc"}"#
        let read = try JSONDecoder().decode(JobFit.self, from: Data(edited.utf8))
        #expect(read.level == .stretch && read.matches.isEmpty && read.gaps.isEmpty && read.summary.isEmpty)
        // A rating without a score or a basis is not one: it is refused, so a data patch carrying it is skipped.
        for broken in [#"{"basis":"title","ratedOn":"2026-12-25","resumeStamp":"a"}"#,
                       #"{"score":50,"basis":"hunch","ratedOn":"2026-12-25","resumeStamp":"a"}"#] {
            #expect(throws: (any Error).self) { try JSONDecoder().decode(JobFit.self, from: Data(broken.utf8)) }
        }
    }

    @Test func aStoredScoreOutOfRangeOrAWrongDateIsRefused() {
        var bad = Self.fit(82)
        bad.score = 101
        #expect(throws: (any Error).self) { try JobSwitchWorkspace(leads: [Self.lead(1, fit: bad)]).validate() }
        bad = Self.fit(82)
        bad.ratedOn = "yesterday"
        #expect(throws: (any Error).self) { try JobSwitchWorkspace(leads: [Self.lead(1, fit: bad)]).validate() }
    }

    @Test func theLevelFollowsTheContractsBands() {
        let scores = [100, 80, 79, 65, 64, 45, 44, 0]
        #expect(scores.map(JobFitLevel.init(score:)) == [.strong, .strong, .good, .good, .stretch, .stretch, .weak, .weak])
    }

    @Test func theStampIsTheStartOfTheSourcesDigest() {
        // SHA-256 of "abc" starts ba7816bf8f01cfea.
        #expect(JobFitStamp.of("abc") == "ba7816bf8f01")
        #expect(JobFitStamp.of("abc ") != JobFitStamp.of("abc"))
    }

    @Test func theSharedSheetNeverDropsOrOverwritesARating() {
        let rated = Self.lead(1, fit: Self.fit(82))
        var state = LedgerState()
        state.known = ["https://example.com/jobs/1"]
        let row = LedgerLead(link: "https://example.com/jobs/1", company: "Renamed", role: "Senior Engineer", pay: "40 lakh",
                             workMode: "remote", location: "India", source: "sheet", foundOn: "2026-12-21", status: "applied",
                             note: "From the assistant", nextDate: "", id: "https://example.com/jobs/1", row: 2)
        let answer = LedgerAnswer(sheet: LedgerSheet(name: "Hub ledger", url: nil), leads: [row], leadsSkipped: [],
                                  inbox: [], inboxSkipped: [])
        let prepared = LedgerMerge.prepare([rated], state: state, answer: answer)
        #expect(prepared.send.isEmpty, "a rating is nothing the sheet is owed")
        let merged = LedgerMerge.apply(answer, to: [rated], state: prepared.state, at: "2026-12-26T10:00:00Z")
        #expect(merged.leads.count == 1 && merged.leads[0].company == "Renamed" && merged.leads[0].status == .applied)
        #expect(merged.leads[0].fit == Self.fit(82))
        // And again with the sheet's row now equal to the phone's.
        #expect(LedgerMerge.apply(answer, to: merged.leads, state: merged.state, at: "2026-12-27T10:00:00Z").leads == merged.leads)
    }

    @Test func theOwnersEditsKeepTheRating() {
        let next = finance([Self.lead(1, fit: Self.fit(70))])
            .updatingJobLead(id: "lead-1", status: .applied, note: "Sent", nextDate: nil, today: "2026-12-26")
        #expect(next.jobSwitch?.leads[0].fit == Self.fit(70))
    }

    // MARK: The request

    @Test func theRequestSaysWhatIsWantedInPlainWordsAndNothingPrivate() {
        let profile = JobSearchProfile(roles: ["Platform Engineer", "Backend Engineer"], skills: ["Swift"],
                                       minFixedAnnual: 3_000_000, targetFixedAnnual: 3_600_000, remotePreferred: true,
                                       officeCities: ["Example City"], officeExtraAnnual: 300_000, exclude: ["Example Staffing"],
                                       notes: "Invented private note")
        #expect(JobFitRequest.wants(profile) == "Roles: Platform Engineer, Backend Engineer. "
            + "Fixed pay of at least ₹30 lakh a year. Prefers remote work; an office role in Example City is acceptable.")
        #expect(JobFitRequest.wants(JobSearchProfile(remotePreferred: true)) == "Prefers remote work.")
        #expect(JobFitRequest.wants(JobSearchProfile(officeCities: ["Sample Nagar"])) == "Office roles in Sample Nagar.")
        #expect(JobFitRequest.wants(JobSearchProfile()) == "")
        let long = JobSearchProfile(roles: (0..<40).map { "A rather long invented job title number \($0)" })
        #expect(JobFitRequest.wants(long).utf16.count <= 1000)
    }

    @Test func theRequestCarriesEachLeadWithinTheContractsLimits() throws {
        var rich = Self.lead(1, note: "Asks for Kubernetes.\nInvented.")
        rich.payText = "32-38 lakh"
        rich.workMode = .hybrid
        rich.location = "Example City"
        var plain = Self.lead(2)
        plain.company = String(repeating: "😀", count: 150)
        plain.link = "http://example.com/plain"
        var mail = Self.lead(3)
        mail.link = "https://mail.google.com/mail/u/0/#inbox/abc"
        let request = try #require(JobFitRequest(resume: Self.resume, leads: [rich, plain, mail],
                                                 profile: JobSearchProfile(), today: "2026-12-26"))
        #expect(request.resume == Self.resume && request.today == "2026-12-26" && request.wants == nil)
        #expect(request.leads[0] == JobFitRequest.Lead(id: "lead-1", company: "Company 1", role: "Engineer",
                                                       payText: "32-38 lakh", workMode: "hybrid", location: "Example City",
                                                       link: "https://example.com/jobs/1", text: "Asks for Kubernetes. Invented."))
        // The hub counts UTF-16 units; a name is cut between characters. Only an https posting's link goes out,
        // and never one into the owner's mail.
        #expect(request.leads[1].company == String(repeating: "😀", count: 100))
        #expect(request.leads[1].link == nil && request.leads[1].workMode == nil && request.leads[2].link == nil)
        let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(!body.contains("wants") && !body.contains("null"))
    }

    @Test func aRequestNeedsARésuméWithinTheLimitAndALeadTheHubCanTake() {
        func request(_ resume: String, _ leads: [JobLead]) -> JobFitRequest? {
            JobFitRequest(resume: resume, leads: leads, profile: JobSearchProfile(), today: "2026-12-26")
        }
        #expect(request("", [Self.lead(1)]) == nil)
        #expect(request(String(repeating: "a", count: 60_001), [Self.lead(1)]) == nil)
        #expect(request(String(repeating: "a", count: 60_000), [Self.lead(1)]) != nil)
        var long = Self.lead(1)
        long.id = String(repeating: "x", count: 81)
        #expect(!JobFitRequest.canSend(long) && request(Self.resume, [long]) == nil)
        #expect(request(Self.resume, (1...12).map { Self.lead($0) })?.leads.count == 10)
    }

    // MARK: The answer

    @Test func anAnswerIsReadRatingByRatingAndAnAnswerWithoutRatingsIsNotOne() throws {
        let body = #"""
        {"ratings":[{"id":"lead-1","score":82,"level":"strong","basis":"listing","matches":["Swift"],"gaps":[],"summary":"Good."},
                    {"id":"lead-2","score":"high","basis":"listing","summary":"x"}, 7,
                    {"id":"lead-3","score":61.5,"basis":"title","summary":"x"}],
         "pagesRead":["https://example.com/jobs/1"],"dropped":1}
        """#
        let answer = try JSONDecoder().decode(JobFitResponse.self, from: Data(body.utf8))
        #expect(answer.ratings.count == 4 && answer.ratings[0].score == 82 && answer.dropped == 1)
        #expect(answer.ratings[1].score == nil && answer.ratings[2].id == nil && answer.ratings[3].score == nil)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(JobFitResponse.self, from: Data("{}".utf8)) }
    }

    @Test func applyingAnAnswerRatesOnlyWhatWasAskedAndRefusesWhatIsWrong() throws {
        let before = finance((1...6).map { Self.lead($0) })
        func rating(_ id: String, _ score: Int?, basis: String? = "listing") -> JobFitRating {
            JobFitRating(id: id, score: score, basis: basis, matches: [" Swift ", "", String(repeating: "m", count: 200), "b", "c", "d"],
                         gaps: ["Kafka\u{202E}\nStreams"], summary: String(repeating: "s", count: 400))
        }
        let next = before.recordingJobFits(
            [rating("lead-1", 82), rating("lead-1", 10), rating("lead-2", 101), rating("lead-3", -1),
             rating("lead-4", nil), rating("lead-5", 50, basis: "guess"), rating("lead-6", 90), rating("lead-9", 90)],
            asked: ["lead-1", "lead-2", "lead-3", "lead-4", "lead-5"], resumeStamp: "abc", today: "2026-12-26")
        let leads = try #require(next.jobSwitch?.leads)
        #expect(leads.map { $0.fit?.score } == [82, nil, nil, nil, nil, nil], "lead-6 was not asked for")
        let fit = try #require(leads[0].fit)
        #expect(fit.level == .strong && fit.basis == .listing && fit.ratedOn == "2026-12-26" && fit.resumeStamp == "abc")
        #expect(fit.matches == ["Swift", String(repeating: "m", count: 160), "b", "c"])
        #expect(fit.gaps == ["Kafka Streams"] && fit.summary == String(repeating: "s", count: 300))
        // A rating is not an edit of the job search.
        #expect(next.jobSwitch?.updatedOn == "2026-12-01")
        #expect(throws: Never.self) { try next.jobSwitch?.validate() }
        #expect(before.recordingJobFits([], asked: ["lead-1"], resumeStamp: "abc", today: "2026-12-26") == before)
    }

    // MARK: Which jobs, in what order

    @Test func openUnratedJobsAreDueNewestFirstTenAtATimeAndThirtyAVisit() {
        let leads = [Self.lead(1, found: "2026-12-01"), Self.lead(2, status: .skipped), Self.lead(3, status: .rejected),
                     Self.lead(4, status: .offer, found: nil), Self.lead(5, status: .applied, found: "2026-12-22"),
                     Self.lead(6, fit: Self.fit(50, stamp: "old")), Self.lead(7, status: .interviewing, found: "2026-12-22"),
                     Self.lead(8, status: .shortlisted, found: "2026-12-23")]
        #expect(JobFitDue.unrated(leads).map(\.id) == ["lead-8", "lead-5", "lead-7", "lead-1", "lead-4"])
        let many = (1...45).map { Self.lead($0) }
        #expect(JobFitDue.next(many, tried: [], sent: 0).map(\.id) == (1...10).map { "lead-\($0)" })
        #expect(JobFitDue.next(many, tried: ["lead-1", "lead-2"], sent: 10).first?.id == "lead-3")
        #expect(JobFitDue.next(many, tried: [], sent: 25).count == 5)
        #expect(JobFitDue.next(many, tried: [], sent: 30).isEmpty)
        #expect(JobFitDue.remaining(many, tried: [], sent: 0) == 30)
        #expect(JobFitDue.remaining(leads, tried: ["lead-8"], sent: 0) == 4)
    }

    @Test func aRatingAgainstAnotherRésuméIsStaleAndOnlyOpenJobsCount() {
        let current = JobFitStamp.of(Self.resume)
        let leads = [Self.lead(1, fit: Self.fit(80, stamp: current)), Self.lead(2, fit: Self.fit(70, stamp: "old")),
                     Self.lead(3, status: .skipped, fit: Self.fit(60, stamp: "old")), Self.lead(4)]
        #expect(JobFitDue.stale(leads, stamp: current).map(\.id) == ["lead-2"])
        // Without a résumé on the phone there is nothing to compare with.
        #expect(JobFitDue.stale(leads, stamp: nil).isEmpty)
        #expect(JobFitDue.unrated(leads).map(\.id) == ["lead-4"], "a stale rating is not asked for again by itself")
    }

    @Test func newJobsAreOrderedByFitWithUnratedLastAndTiesAsBefore() {
        let leads = [Self.lead(1, found: "2026-12-25"), Self.lead(2, found: "2026-12-10", fit: Self.fit(90)),
                     Self.lead(3, found: "2026-12-11", fit: Self.fit(60)), Self.lead(4, found: "2026-12-12", fit: Self.fit(60)),
                     Self.lead(5, found: nil), Self.lead(6, found: "2026-12-25")]
        let scores = JobFitOrder.scores(leads)
        #expect(JobFitOrder.newestFirst(leads, scores: scores).map(\.id) == ["lead-2", "lead-4", "lead-3", "lead-1", "lead-6", "lead-5"])
        // Ratings that arrive after the order was taken do not move anything.
        var later = leads
        later[0].fit = Self.fit(99)
        #expect(JobFitOrder.newestFirst(later, scores: scores).map(\.id).first == "lead-2")
        #expect(JobFitOrder.newestFirst(later, scores: scores)[3].fit?.score == 99)
    }

    // MARK: Words

    @Test func theRowSaysTheScoreAndWhatItRestsOn() {
        #expect(JobFitText.chip(Self.fit(82), stale: false) == "Fit 82 · Strong")
        #expect(JobFitText.chip(Self.fit(68, basis: .pasted), stale: false) == "Fit 68 · Good")
        #expect(JobFitText.chip(Self.fit(55, basis: .title), stale: false) == "Fit 55 · rated on the title only")
        #expect(JobFitText.chip(Self.fit(30), stale: true) == "Fit 30 · Weak · older résumé")
        #expect(JobFitText.rating(6, new: true) == "Rating 6 new jobs against your résumé")
        #expect(JobFitText.rating(1, new: true) == "Rating 1 new job against your résumé")
        #expect(JobFitText.rating(3, new: false) == "Rating 3 jobs against your résumé")
        #expect(JobFitText.rateAll(1) == "Send my résumé and rate 1 job again")
        #expect(JobFitText.sendToRate(4) == "Send my résumé to your hub to rate 4 jobs")
        for label in [JobFitText.sendToRate(1), JobFitText.rateAll(4), JobFitText.sendForThisJob,
                      JobFitText.sendAgainForThisJob, JobFitText.sendAgain] {
            #expect(label.hasPrefix("Send my résumé"), "\(label)")
        }
    }
}
