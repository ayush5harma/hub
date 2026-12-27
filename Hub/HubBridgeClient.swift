import Foundation
import HubCore

// The phone side of the hub's /app/* routes. Jobs are
// asynchronous because Heroku's router cuts a request that sends nothing for 30 s: submit, then
// poll every 2 s, then DELETE the job once its result is read. Past the job type's deadline the job
// is left running and the owner chooses to keep waiting or to stop it.

struct HubJobProgress: Equatable, Sendable {
    let status: String
    let done: Int
    let total: Int
}

/// What the hub answered on GET /app/health.
struct HubBridgeHealth: Decodable, Equatable, Sendable {
    let ok: Bool
    let types: [String]?
    let defaultModel: String?
    let running: Int?
    let queued: Int?
}

/// The statement-extract job input. Only masked text ever goes in `text`.
struct StatementJobInput: Encodable, Equatable, Sendable {
    struct Hint: Encodable, Equatable, Sendable {
        let issuer: String?
        let product: String?
        let last4: String?
    }
    let text: String
    let hint: Hint
    let model: String?
}

struct TermsJobInput: Encodable, Equatable, Sendable {
    struct Card: Encodable, Equatable, Sendable {
        let cardKey: String
        let issuer: String
        let product: String
        let sources: [String]
        let current: CardRuleSet?
    }
    let cards: [Card]
    let model: String?
}

enum HubBridgeError: LocalizedError, Equatable {
    case notConfigured
    case insecureURL
    case unauthorized
    case forbidden(String)
    case appEndpointsMissing
    case jobGone
    case busy
    case rejected(String)
    case server(Int)
    case unreachable(String)
    /// Still queued or running at the deadline; the job is left on the hub until the owner decides.
    case stillRunning(jobId: String, minutes: Int)
    case redirected
    /// `detailClass` is the job's `errorDetail.class`; only some failures, and newer hubs, carry one.
    case jobFailed(String, detailClass: String? = nil)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Set up the hub connection first: its address and the app token."
        case .insecureURL: "The hub address must start with https://. Plain http is only allowed to this Mac (127.0.0.1 or localhost) in a test build."
        case .unauthorized: "The hub refused the app token. Check it in Hub connection; it is the hub's BRIDGE_APP_TOKEN, not the browser token."
        case .forbidden(let why): "The hub refused the request: \(why)"
        case .appEndpointsMissing: "This hub has no app endpoints. It is older than the cards update, or BRIDGE_APP_TOKEN is not set on it."
        case .jobGone: "The hub no longer has this job; it may have restarted. Try again."
        case .busy: "The hub is busy with other jobs. Try again in a minute."
        case .rejected(let why): "The hub did not accept the request: \(why)"
        case .server(let code): "The hub had a problem (HTTP \(code)). Try again later."
        case .unreachable(let why): "The hub could not be reached: \(why)"
        case .stillRunning(_, let minutes): "The hub is still working on this after \(minutes) minutes. Keep waiting, or stop the job. Nothing is saved until it finishes."
        case .redirected: "The hub answered with a redirect. Hub never follows one, so the app token stays with the hub's own address; check the address in Hub connection."
        case .jobFailed(let why, _): why.isEmpty ? "The hub could not finish the job." : "The hub could not finish the job: \(why)"
        case .invalidResponse(let why): "The hub's answer could not be read: \(why)"
        }
    }
}

enum HubBridgeConfig {
    /// http is accepted only for this Mac's loopback and only in DEBUG builds, so a simulator can
    /// talk to a hub on the same Mac; a release build refuses it whatever the address.
    static var allowsLoopbackHTTP: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static func validatedURL(_ text: String, allowLoopbackHTTP: Bool = allowsLoopbackHTTP) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HubBridgeError.notConfigured }
        guard var components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw HubBridgeError.insecureURL
        }
        let loopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        guard scheme == "https" || (scheme == "http" && loopback && allowLoopbackHTTP) else { throw HubBridgeError.insecureURL }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        guard let url = components.url else { throw HubBridgeError.insecureURL }
        return url
    }
}

/// The hub as the import and rules screens see it. A stub stands in for UI tests.
protocol HubBridging: Sendable {
    func health() async throws -> HubBridgeHealth
    func extractStatement(_ input: StatementJobInput,
                          progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction
    func extractTerms(_ input: TermsJobInput,
                      progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult
    /// Waits again for a statement job that was still running at its deadline.
    func resumeStatement(jobId: String, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction
    /// Waits again for a terms job of `cards` cards that was still running at its deadline.
    func resumeTerms(jobId: String, cards: Int, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult
    /// Stops and deletes a job the owner chose not to wait for.
    func discardJob(_ jobId: String) async
    /// The move-in shopping price check (`shopping-refresh`).
    func refreshShopping(_ input: MoveInRefreshInput,
                         progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse
    /// Waits again for a shopping job of `categories` categories that was still running at its deadline.
    func resumeShopping(jobId: String, categories: Int,
                        progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse
    /// Ask Hub (`assistant`): a question and a section digest in, an answer and proposed actions out.
    func assistant(_ input: HubAssistantRequest,
                   progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> HubAssistantReply
    /// The loan rate lookup (`rate-check`): the repo rate and the lender's benchmark as published.
    func rateCheck(_ input: LoanRateCheckRequest) async throws -> LoanRateCheckResponse
}

/// Stubs that never leave a job running need none of the resume calls.
extension HubBridging {
    func resumeStatement(jobId: String, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        throw HubBridgeError.jobGone
    }
    func resumeTerms(jobId: String, cards: Int, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
        throw HubBridgeError.jobGone
    }
    func discardJob(_ jobId: String) async {}
    func refreshShopping(_ input: MoveInRefreshInput,
                         progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
        throw HubBridgeError.rejected("this hub does not check shopping prices")
    }
    func resumeShopping(jobId: String, categories: Int,
                        progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
        throw HubBridgeError.jobGone
    }
    func assistant(_ input: HubAssistantRequest,
                   progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> HubAssistantReply {
        throw HubBridgeError.rejected("this hub does not answer questions")
    }
    func rateCheck(_ input: LoanRateCheckRequest) async throws -> LoanRateCheckResponse {
        throw HubBridgeError.rejected("this hub does not look up loan rates")
    }
}

/// Refuses every redirect, so neither the bearer token nor a statement's masked text is ever sent
/// on to an address the owner did not configure.
final class HubRefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

struct HubBridgeClient: HubBridging {
    let baseURL: URL
    let token: String
    var session: URLSession = HubBridgeClient.makeSession()
    var pollInterval: Duration = .seconds(2)
    /// Overrides `deadline(forType:cards:)`; tests only.
    var deadline: Duration?

    /// How long to wait for a job before asking the owner. A statement job times out on the hub at
    /// 240 s, so 6 minutes covers it and some queueing. A terms job may run 300 s per card on the hub,
    /// one card after another, behind up to two other jobs: 300 s per card plus 3 minutes. A
    /// shopping job searches sellers' pages for each category (`cards` counts categories there):
    /// 90 s a category plus 3 minutes, so a ten-category list waits 18 minutes before asking.
    /// An assistant answer is one short `claude -p` run with no tools: 120 s on the hub, after
    /// which Ask Hub reports the hub as slow rather than leaving the owner on a spinner. A rate check
    /// times out on the hub at 150 s, so 170 s lets its own failure arrive first.
    static func deadline(forType type: String, cards: Int) -> Duration {
        switch type {
        case "terms-extract": .seconds(300 * Swift.max(1, cards) + 180)
        case "shopping-refresh": .seconds(90 * Swift.max(1, cards) + 180)
        case "assistant": .seconds(120)
        case "rate-check": .seconds(170)
        default: .seconds(360)
        }
    }

    /// Ephemeral, with no URL cache: answers carry statement-derived data and must not be kept on disk.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    func health() async throws -> HubBridgeHealth {
        let data = try await send("GET", "app/health")
        return try decode(HubBridgeHealth.self, data, what: "health")
    }

    func extractStatement(_ input: StatementJobInput,
                          progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        try await runJob(type: "statement-extract", input: input, cards: 0, as: StatementExtraction.self, progress: progress)
    }

    func extractTerms(_ input: TermsJobInput,
                      progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
        try await runJob(type: "terms-extract", input: input, cards: input.cards.count, as: TermsResult.self, progress: progress)
    }

    func resumeStatement(jobId: String, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        try await poll(jobId, type: "statement-extract", cards: 0, as: StatementExtraction.self, progress: progress)
    }

    func resumeTerms(jobId: String, cards: Int, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
        try await poll(jobId, type: "terms-extract", cards: cards, as: TermsResult.self, progress: progress)
    }

    func discardJob(_ jobId: String) async { await purge(jobId) }

    func refreshShopping(_ input: MoveInRefreshInput,
                         progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
        try await runJob(type: "shopping-refresh", input: input, cards: input.categories.count, as: MoveInRefreshResponse.self,
                         progress: progress)
    }

    func resumeShopping(jobId: String, categories: Int,
                        progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
        try await poll(jobId, type: "shopping-refresh", cards: categories, as: MoveInRefreshResponse.self, progress: progress)
    }

    func assistant(_ input: HubAssistantRequest,
                   progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> HubAssistantReply {
        try await runJob(type: "assistant", input: input, cards: 0, as: HubAssistantReply.self, progress: progress)
    }

    func rateCheck(_ input: LoanRateCheckRequest) async throws -> LoanRateCheckResponse {
        try await runJob(type: "rate-check", input: input, cards: 0, as: LoanRateCheckResponse.self, progress: { _ in })
    }

    // MARK: jobs

    private struct JobRequest<Input: Encodable>: Encodable {
        let type: String
        let input: Input
    }
    private struct Accepted: Decodable { let jobId: String }
    private struct JobView<Result: Decodable>: Decodable {
        struct Progress: Decodable { let done: Int?; let total: Int? }
        struct ErrorDetail: Decodable {
            let errorClass: String?
            enum CodingKeys: String, CodingKey { case errorClass = "class" }
        }
        let status: String
        let progress: Progress?
        let result: Result?
        let error: String?
        let errorDetail: ErrorDetail?
    }

    func runJob<Input: Encodable & Sendable, Result: Decodable & Sendable>(
        type: String, input: Input, cards: Int, as resultType: Result.Type, progress: @escaping @Sendable (HubJobProgress) -> Void
    ) async throws -> Result {
        let body = try JSONEncoder().encode(JobRequest(type: type, input: input))
        let accepted = try decode(Accepted.self, try await send("POST", "app/jobs", body: body), what: "job")
        let jobId = accepted.jobId
        guard jobId.range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else {
            throw HubBridgeError.invalidResponse("the job id")
        }
        progress(HubJobProgress(status: "queued", done: 0, total: 1))
        return try await poll(jobId, type: type, cards: cards, as: resultType, progress: progress)
    }

    /// Polls until the job finishes, then deletes it. At the deadline the job is left running and
    /// `stillRunning` is thrown: deleting it there threw away a terms job the hub was still working
    /// through, card by card, without the owner knowing.
    private func poll<Result: Decodable & Sendable>(
        _ jobId: String, type: String, cards: Int, as resultType: Result.Type, progress: @escaping @Sendable (HubJobProgress) -> Void
    ) async throws -> Result {
        let limit = deadline ?? Self.deadline(forType: type, cards: cards)
        let clock = ContinuousClock()
        let start = clock.now
        do {
            while true {
                try Task.checkCancellation()
                let data = try await send("GET", "app/jobs/\(jobId)", missing: .jobGone)
                let view: JobView<Result>
                do { view = try JSONDecoder().decode(JobView<Result>.self, from: data) } catch {
                    await purge(jobId)
                    throw HubBridgeError.invalidResponse("the \(type) result does not match this app's format")
                }
                progress(HubJobProgress(status: view.status, done: view.progress?.done ?? 0, total: view.progress?.total ?? 1))
                switch view.status {
                case "done":
                    await purge(jobId)
                    guard let result = view.result else { throw HubBridgeError.invalidResponse("a finished job without a result") }
                    return result
                case "failed":
                    await purge(jobId)
                    throw HubBridgeError.jobFailed(view.error ?? "", detailClass: view.errorDetail?.errorClass)
                default:
                    break
                }
                guard clock.now - start < limit else {
                    throw HubBridgeError.stillRunning(jobId: jobId, minutes: Int((limit.components.seconds + 59) / 60))
                }
                try await Task.sleep(for: pollInterval)
            }
        } catch is CancellationError {
            // This task is cancelled, so its own requests would fail at once; a fresh task purges the job.
            let client = self
            Task { await client.purge(jobId) }
            throw CancellationError()
        }
    }

    /// DELETE after reading; the hub also purges finished jobs after 15 minutes, so a failure here is not an error.
    func purge(_ jobId: String) async {
        _ = try? await send("DELETE", "app/jobs/\(jobId)", missing: .jobGone)
    }

    // MARK: HTTP

    private func send(_ method: String, _ path: String, body: Data? = nil,
                      missing: HubBridgeError = .appEndpointsMissing) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: HubRefuseRedirects()) } catch {
            throw Self.map(error)
        }
        guard let http = response as? HTTPURLResponse else { throw HubBridgeError.invalidResponse("not HTTP") }
        switch http.statusCode {
        case 200...299: return data
        case 300...399: throw HubBridgeError.redirected
        case 401: throw HubBridgeError.unauthorized
        case 403: throw HubBridgeError.forbidden(Self.message(in: data) ?? "forbidden")
        case 404: throw missing
        case 429: throw HubBridgeError.busy
        case 400...499: throw HubBridgeError.rejected(Self.message(in: data) ?? "HTTP \(http.statusCode)")
        default: throw HubBridgeError.server(http.statusCode)
        }
    }

    private static func message(in data: Data) -> String? {
        struct Body: Decodable { let error: String? }
        return (try? JSONDecoder().decode(Body.self, from: data))?.error.map { String($0.prefix(300)) }
    }

    static func map(_ error: Error) -> Error {
        if error is CancellationError { return error }
        guard let urlError = error as? URLError else { return HubBridgeError.unreachable(error.localizedDescription) }
        switch urlError.code {
        case .cancelled: return CancellationError()
        case .timedOut: return HubBridgeError.unreachable("no answer within 30 seconds")
        case .appTransportSecurityRequiresSecureConnection: return HubBridgeError.insecureURL
        case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .networkConnectionLost, .dnsLookupFailed:
            return HubBridgeError.unreachable(urlError.localizedDescription)
        default: return HubBridgeError.unreachable(urlError.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data, what: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw HubBridgeError.invalidResponse("the \(what) answer")
        }
    }
}
