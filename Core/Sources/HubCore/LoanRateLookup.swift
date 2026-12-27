import Foundation

// The hub's `rate-check` app job and what its answer means for this loan. The loan's rate is the policy repo rate
// plus a fixed spread (HomeLoanRateLink), and the lender's benchmark page says from which day it passed a repo
// change on. Nothing in an answer reaches the plan by itself: a new rate is recorded only when the owner says so.

/// The job input: `{lender, benchmark, sources}`.
public struct LoanRateCheckRequest: Codable, Equatable, Sendable {
    public var lender: String
    public var benchmark: String
    public var sources: [String]

    static let lenderLimit = 100

    /// nil when the loan has no rate link, or nothing in it the hub would accept.
    public init?(loan: HomeLoanStatus) {
        guard let link = loan.rateLink else { return nil }
        func line(_ text: String, _ limit: Int) -> String {
            String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
        }
        var seen = Set<String>()
        let pages = link.sources.filter { HomeLoanRateLink.isUsableSource($0) && seen.insert($0).inserted }
        lender = line(loan.lender, Self.lenderLimit)
        benchmark = line(link.benchmark, HomeLoanRateLink.benchmarkLimit)
        sources = Array(pages.prefix(HomeLoanRateLink.sourceLimit))
        if lender.isEmpty || benchmark.isEmpty || sources.isEmpty { return nil }
    }
}

/// The job result. Lenient like the rest of the hub contract: a missing or unreadable field is unknown (nil or
/// false), and a link that is not https is dropped.
public struct LoanRateCheckResponse: Decodable, Equatable, Sendable {
    /// One published figure. `verified` is the hub's word that it found the figure on a page it fetched.
    public struct Quote: Decodable, Equatable, Sendable {
        public var name: String?
        public var percent: Double?
        public var effectiveFrom: String?
        public var sourceUrl: String?
        public var verified: Bool

        public init(name: String? = nil, percent: Double? = nil, effectiveFrom: String? = nil, sourceUrl: String? = nil,
                    verified: Bool = false) {
            self.name = name; self.percent = percent; self.effectiveFrom = effectiveFrom
            self.sourceUrl = sourceUrl; self.verified = verified
        }

        private enum CodingKeys: String, CodingKey { case name, percent, effectiveFrom, sourceUrl, verified }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            percent = try? c.decodeIfPresent(Double.self, forKey: .percent)
            effectiveFrom = try? c.decodeIfPresent(String.self, forKey: .effectiveFrom)
            sourceUrl = (try? c.decodeIfPresent(String.self, forKey: .sourceUrl))
                .flatMap { HomeLoanRateLink.isUsableSource($0) ? $0 : nil }
            verified = (try? c.decodeIfPresent(Bool.self, forKey: .verified)) ?? false
        }
    }

    /// A page the hub was asked to read, and whether it could.
    public struct Source: Decodable, Equatable, Sendable {
        public var url: String
        public var fetched: Bool
        public var error: String?

        public init(url: String, fetched: Bool, error: String? = nil) {
            self.url = url; self.fetched = fetched; self.error = error
        }

        private enum CodingKeys: String, CodingKey { case url, fetched, error }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
            fetched = (try? c.decodeIfPresent(Bool.self, forKey: .fetched)) ?? false
            error = try? c.decodeIfPresent(String.self, forKey: .error)
        }
    }

    public var checkedOn: String?
    public var repo: Quote?
    public var benchmark: Quote?
    public var sources: [Source]

    public init(checkedOn: String? = nil, repo: Quote? = nil, benchmark: Quote? = nil, sources: [Source] = []) {
        self.checkedOn = checkedOn; self.repo = repo; self.benchmark = benchmark; self.sources = sources
    }

    private enum CodingKeys: String, CodingKey { case checkedOn, repo, benchmark, sources }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkedOn = try? c.decodeIfPresent(String.self, forKey: .checkedOn)
        repo = try? c.decodeIfPresent(Quote.self, forKey: .repo)
        benchmark = try? c.decodeIfPresent(Quote.self, forKey: .benchmark)
        sources = (try? c.decodeIfPresent([Source].self, forKey: .sources)) ?? []
    }

    /// The pages to offer beside the answer: where the two figures came from, else whatever the hub did read.
    public var links: [URL] {
        var texts = [repo?.sourceUrl, benchmark?.sourceUrl].compactMap { $0 }
        if texts.isEmpty { texts = sources.filter(\.fetched).map(\.url) }
        var seen = Set<String>()
        return texts.filter { HomeLoanRateLink.isUsableSource($0) && seen.insert($0).inserted }.compactMap { URL(string: $0) }
    }

    /// "bank.example" for "https://www.bank.example/rates".
    public static func host(_ url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// What an answer means for the loan.
public enum LoanRateFinding: Equatable, Sendable {
    /// The repo rate plus the spread is the rate already on record. `benchmark` only when the hub confirmed it.
    case unchanged(rate: Double, repo: Double, benchmark: LoanRateCheckResponse.Quote?)
    /// The lender has published a revision, from `effectiveFrom`; `note` is the history line for it.
    case changed(newRate: Double, effectiveFrom: String, repo: Double, benchmark: LoanRateCheckResponse.Quote, note: String)
    /// The repo rate has moved, but the lender's page shows no later revision yet. Nothing to record.
    case awaitingLender(wouldBe: Double, repo: Double)
    /// The repo rate could not be confirmed. Nothing to record.
    case unverified(reason: String)

    /// A lender announces a revision ahead of its day; further ahead than a month is more likely misread.
    public static let futureLimitDays = 31

    /// The rate to match is the latest on record (`HomeLoanStatus.latestRate`), a change dated ahead included: once
    /// the owner has recorded an announced rate, the lookup must not offer it again as news.
    public static func evaluate(loan: HomeLoanStatus, result: LoanRateCheckResponse, today: String) -> LoanRateFinding {
        guard let link = loan.rateLink else {
            return .unverified(reason: "This plan does not say how the loan's rate follows the repo rate.")
        }
        guard let repo = result.repo, repo.verified, let percent = repo.percent, percent.isFinite, percent >= 0 else {
            return .unverified(reason: "The Hub could not confirm the central bank's repo rate.")
        }
        // Two decimals, as lenders quote: 5.55 + 2.6 must not record as 8.149999999999999.
        func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        let rate = rounded(percent + link.spreadOverRepo)
        guard rate.isFinite, (0...100).contains(rate) else {
            return .unverified(reason: "The repo rate the Hub read does not give a believable loan rate.")
        }
        let confirmed = result.benchmark.flatMap { $0.verified ? $0 : nil }
        if rate == rounded(loan.latestRate) {
            return .unchanged(rate: loan.latestRate, repo: percent, benchmark: confirmed)
        }
        // Strictly after what is on record, and after the sanction while nothing is: the plan refuses anything earlier.
        let onRecord = loan.sortedRateChanges.last?.effectiveFrom ?? loan.sanctionedOn
        guard let benchmark = confirmed, let from = benchmark.effectiveFrom, let day = HealthEngine.date(from),
              let now = HealthEngine.date(today), from > onRecord,
              let limit = HealthEngine.calendar.date(byAdding: .day, value: futureLimitDays, to: now), day <= limit else {
            return .awaitingLender(wouldBe: rate, repo: percent)
        }
        return .changed(newRate: rate, effectiveFrom: from, repo: percent, benchmark: benchmark,
                        note: note(link: link, repo: repo, percent: percent, benchmark: benchmark, from: from, today: today))
    }

    /// "Hub lookup 24 Dec 2026: repo 6.25% (centralbank.example), EBLR 9.25% from 6 Feb 2027 (bank.example)."
    /// The benchmark's name is the plan's, not the answer's, so no text from a web page lands in the plan.
    private static func note(link: HomeLoanRateLink, repo: LoanRateCheckResponse.Quote, percent: Double,
                             benchmark: LoanRateCheckResponse.Quote, from: String, today: String) -> String {
        func host(_ quote: LoanRateCheckResponse.Quote) -> String {
            quote.sourceUrl.flatMap(URL.init(string:)).map { " (\(LoanRateCheckResponse.host($0)))" } ?? ""
        }
        let level = benchmark.percent.map { " \(HeldMoneyText.percent($0))" } ?? ""
        return "Hub lookup \(HeldMoneyText.date(today)): repo \(HeldMoneyText.percent(percent))\(host(repo)), "
            + "\(link.benchmark)\(level) from \(HeldMoneyText.date(from))\(host(benchmark))."
    }
}
