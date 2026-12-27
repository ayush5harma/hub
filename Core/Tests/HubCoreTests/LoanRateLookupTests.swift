import Foundation
import Testing
@testable import HubCore

/// The hub's rate lookup against a FICTIONAL loan (sanctioned 20 Jan 2026 at 8%, HomeStatusFixtures) whose rate
/// is the repo rate plus 2: what each answer means, how leniently it is read, and what the plan may hold.
@Suite("Loan rate lookup")
struct LoanRateLookupTests {
    private typealias Quote = LoanRateCheckResponse.Quote

    private static let bankURL = "https://www.centralbank.example/"
    private static let lenderURL = "https://www.bank.example/rates"

    private func link(_ spread: Double = 2, sources: [String] = [bankURL, lenderURL]) -> HomeLoanRateLink {
        HomeLoanRateLink(benchmark: "EBLR", spreadOverRepo: spread, sources: sources)
    }

    private func loan(_ changes: [HomeLoanRateChange]? = nil, link: HomeLoanRateLink? = nil) -> HomeLoanStatus {
        var loan = HomeStatusFixtures.loan()
        loan.rateChanges = changes
        loan.rateLink = link ?? self.link()
        return loan
    }

    private func change(_ day: String, _ rate: Double) -> HomeLoanRateChange {
        HomeLoanRateChange(id: "\(day)-rate", effectiveFrom: day, annualRate: rate)
    }

    private func answer(repo: Double? = 6, repoVerified: Bool = true, benchmarkFrom: String? = "2026-12-05",
                        benchmarkVerified: Bool = true) -> LoanRateCheckResponse {
        LoanRateCheckResponse(checkedOn: "2026-12-24",
                              repo: Quote(percent: repo, sourceUrl: Self.bankURL, verified: repoVerified),
                              benchmark: Quote(name: "EBLR", percent: 9.25, effectiveFrom: benchmarkFrom,
                                               sourceUrl: Self.lenderURL, verified: benchmarkVerified))
    }

    private func finding(_ loan: HomeLoanStatus, _ response: LoanRateCheckResponse) -> LoanRateFinding {
        LoanRateFinding.evaluate(loan: loan, result: response, today: "2026-12-24")
    }

    @Test("repo plus the spread equal to the rate in force is unchanged, to two decimals")
    func unchanged() {
        let response = answer()
        #expect(finding(loan(), response) == .unchanged(rate: 8, repo: 6, benchmark: response.benchmark))
        // An unconfirmed benchmark is not shown beside the figure.
        #expect(finding(loan(), answer(benchmarkVerified: false)) == .unchanged(rate: 8, repo: 6, benchmark: nil))
        #expect(finding(loan(), answer(repo: 6.001, benchmarkVerified: false)) == .unchanged(rate: 8, repo: 6.001, benchmark: nil))
        // The latest recorded change is the rate to match, one dated ahead included.
        let announced = loan([change("2026-04-15", 8.5), change("2027-01-10", 8.25)])
        #expect(finding(announced, answer(repo: 6.25, benchmarkVerified: false)) == .unchanged(rate: 8.25, repo: 6.25, benchmark: nil))
    }

    @Test("a new rate needs a confirmed repo and the lender's own later revision")
    func changed() {
        let response = answer(repo: 6.25, benchmarkFrom: "2026-12-05")
        guard case .changed(let rate, let from, let repo, let benchmark, let note) = finding(loan(), response) else {
            Issue.record("expected a change, got \(finding(loan(), response))")
            return
        }
        #expect(rate == 8.25 && from == "2026-12-05" && repo == 6.25 && benchmark == response.benchmark)
        #expect(note == "Hub lookup 24 Dec 2026: repo 6.25% (centralbank.example), EBLR 9.25% from 5 Dec 2026 (bank.example).")
        // Binary fractions must not leak into the recorded rate.
        guard case .changed(let exact, _, _, _, _) = finding(loan(link: link(2.6)), answer(repo: 5.55)) else {
            Issue.record("expected a change"); return
        }
        #expect(exact == 8.15)
    }

    @Test("the lender's date may be announced up to 31 days ahead, and no further")
    func announcedAhead() {
        guard case .changed(_, let from, _, _, _) = finding(loan(), answer(repo: 6.25, benchmarkFrom: "2027-01-24")) else {
            Issue.record("31 days ahead should count"); return
        }
        #expect(from == "2027-01-24")
        #expect(finding(loan(), answer(repo: 6.25, benchmarkFrom: "2027-01-25")) == .awaitingLender(wouldBe: 8.25, repo: 6.25))
    }

    @Test("until the lender's page shows a later revision, nothing changes")
    func awaitingLender() {
        let waiting = LoanRateFinding.awaitingLender(wouldBe: 8.25, repo: 6.25)
        #expect(finding(loan(), answer(repo: 6.25, benchmarkVerified: false)) == waiting)
        #expect(finding(loan(), answer(repo: 6.25, benchmarkFrom: nil)) == waiting)
        #expect(finding(loan(), answer(repo: 6.25, benchmarkFrom: "soon")) == waiting)
        // Not later than the sanction, nor than the latest change on record.
        #expect(finding(loan(), answer(repo: 6.25, benchmarkFrom: "2026-01-20")) == waiting)
        #expect(finding(loan([change("2026-12-05", 8)]), answer(repo: 6.25, benchmarkFrom: "2026-12-05")) == waiting)
        var none = answer(repo: 6.25)
        none.benchmark = nil
        #expect(finding(loan(), none) == waiting)
    }

    @Test("an unconfirmed or missing repo rate says nothing about the loan")
    func unverified() {
        func isUnverified(_ found: LoanRateFinding) -> Bool {
            if case .unverified(let reason) = found { return !reason.isEmpty }
            return false
        }
        #expect(isUnverified(finding(loan(), answer(repoVerified: false))))
        #expect(isUnverified(finding(loan(), answer(repo: nil))))
        #expect(isUnverified(finding(loan(), LoanRateCheckResponse())))
        #expect(isUnverified(finding(loan(), answer(repo: -1))))
        #expect(isUnverified(finding(loan(), answer(repo: 99))), "99 plus the spread is not a rate")
        var unlinked = loan()
        unlinked.rateLink = nil
        #expect(isUnverified(finding(unlinked, answer())))
    }

    @Test("the answer is read leniently: missing keys are unknown, and only https links are kept")
    func decoding() throws {
        func decode(_ json: String) throws -> LoanRateCheckResponse {
            try JSONDecoder().decode(LoanRateCheckResponse.self, from: Data(json.utf8))
        }
        let full = try decode("""
        {"checkedOn":"2026-12-24",
         "repo":{"percent":6.0,"effectiveFrom":null,"sourceUrl":"https://www.centralbank.example/","verified":true},
         "benchmark":{"name":"EBLR","percent":9.0,"effectiveFrom":"2026-12-05","sourceUrl":"https://www.bank.example/rates","verified":true},
         "sources":[{"url":"https://www.bank.example/rates","fetched":true,"error":null}],"notes":""}
        """)
        #expect(full.repo?.percent == 6 && full.repo?.verified == true && full.repo?.effectiveFrom == nil)
        #expect(full.benchmark?.effectiveFrom == "2026-12-05")
        #expect(full.sources.first?.fetched == true)
        #expect(full.links.map(\.absoluteString) == [Self.bankURL, Self.lenderURL])

        let empty = try decode("{}")
        #expect(empty.repo == nil && empty.benchmark == nil && empty.sources.isEmpty && empty.checkedOn == nil)
        #expect(empty.links.isEmpty)

        let odd = try decode("""
        {"repo":{"percent":"six","sourceUrl":"http://www.centralbank.example/"},"sources":[{}],"notes":["x"]}
        """)
        #expect(odd.repo?.percent == nil && odd.repo?.verified == false && odd.repo?.sourceUrl == nil)
        #expect(odd.sources.first?.fetched == false)

        // With no figure to point at, the pages the hub did fetch are the links.
        let failed = try decode("""
        {"sources":[{"url":"https://www.bank.example/rates","fetched":true},{"url":"https://www.centralbank.example/","fetched":false}]}
        """)
        #expect(failed.links.map(\.absoluteString) == [Self.lenderURL])
        #expect(LoanRateCheckResponse.host(URL(string: Self.bankURL)!) == "centralbank.example")
    }

    /// The live hub's answer (24 Dec 2026) sends a whole rate as a JSON integer and no date for the repo rate.
    @Test("integer percents and a repo rate without a date are read and acted on")
    func integerPercents() throws {
        func answer(repo: Int, benchmark: Int) throws -> LoanRateCheckResponse {
            try JSONDecoder().decode(LoanRateCheckResponse.self, from: Data("""
            {"checkedOn":"2026-12-24",
             "repo":{"percent":\(repo),"effectiveFrom":null,"sourceUrl":"https://www.centralbank.example/","verified":true},
             "benchmark":{"name":"EBLR","percent":\(benchmark),"effectiveFrom":"2026-12-05","sourceUrl":"https://www.bank.example/rates","verified":true},
             "sources":[],"notes":""}
            """.utf8))
        }
        let same = try answer(repo: 6, benchmark: 9)
        #expect(same.repo?.percent == 6 && same.repo?.effectiveFrom == nil && same.benchmark?.percent == 9)
        #expect(finding(loan(), same) == .unchanged(rate: 8, repo: 6, benchmark: same.benchmark))
        guard case .changed(let rate, let from, _, _, let note) = finding(loan(), try answer(repo: 7, benchmark: 10)) else {
            Issue.record("expected a change"); return
        }
        #expect(rate == 9 && from == "2026-12-05")
        #expect(note == "Hub lookup 24 Dec 2026: repo 7% (centralbank.example), EBLR 10% from 5 Dec 2026 (bank.example).")
    }

    @Test("the request names the lender, the benchmark and up to four https pages, or is not made")
    func request() throws {
        var loan = self.loan(link: link(sources: [Self.bankURL, "http://plain.example/", Self.bankURL, Self.lenderURL,
                                                  "https://a.example/", "https://b.example/", "https://c.example/"]))
        loan.lender = "  Example\nBank A  " + String(repeating: "x", count: 200)
        let request = try #require(LoanRateCheckRequest(loan: loan))
        #expect(request.lender.count == 100 && request.lender.hasPrefix("Example Bank A"))
        #expect(request.benchmark == "EBLR")
        #expect(request.sources == [Self.bankURL, Self.lenderURL, "https://a.example/", "https://b.example/"])
        let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(body.contains("\"lender\"") && body.contains("\"benchmark\"") && body.contains("\"sources\""))

        var unlinked = self.loan()
        unlinked.rateLink = nil
        #expect(LoanRateCheckRequest(loan: unlinked) == nil)
        #expect(LoanRateCheckRequest(loan: self.loan(link: link(sources: ["http://plain.example/"]))) == nil)
        var unnamed = self.loan()
        unnamed.lender = " \n "
        #expect(LoanRateCheckRequest(loan: unnamed) == nil)
    }

    @Test("a plan's rate link is bounded, and a plan without one reads and writes as before")
    func validation() throws {
        func validate(_ link: HomeLoanRateLink?) throws {
            var status = HomeStatusFixtures.status()
            var loan = HomeStatusFixtures.loan()
            loan.rateLink = link
            status.loan = loan
            var plan = PlanData()
            plan.homeStatus = status
            try PlanValidation.validate(plan)
        }
        try validate(nil)
        try validate(link())
        try validate(link(-5))
        try validate(link(15, sources: [Self.bankURL]))
        let long = "https://www.bank.example/" + String(repeating: "a", count: 300)
        for bad in [link(-5.01), link(15.01), link(sources: []), link(sources: ["http://plain.example/"]), link(sources: [long]),
                    link(sources: (1...5).map { "https://\($0).example/" }),
                    HomeLoanRateLink(benchmark: " ", spreadOverRepo: 2, sources: [Self.bankURL]),
                    HomeLoanRateLink(benchmark: String(repeating: "b", count: 61), spreadOverRepo: 2, sources: [Self.bankURL])] {
            #expect(throws: (any Error).self, "\(bad)") { try validate(bad) }
        }

        let plain = String(decoding: try JSONEncoder().encode(HomeStatusFixtures.loan()), as: UTF8.self)
        #expect(!plain.contains("rateLink"))
        let linked = try JSONEncoder().encode(loan())
        #expect(String(decoding: linked, as: UTF8.self).contains("\"spreadOverRepo\""))
        #expect(try JSONDecoder().decode(HomeLoanStatus.self, from: linked).rateLink == link())
    }
}
