import Foundation
import XCTest
import HubCore
@testable import Hub

/// Answers every request from a handler and records what was sent. One handler at a time: the
/// tests in a class run one after another.
final class StubHub: @unchecked Sendable {
    struct Sent { let method: String; let path: String; let headers: [String: String]; let body: Data? }
    static let shared = StubHub()
    private let lock = NSLock()
    private var handler: (@Sendable (String, String) -> (Int, Data))?
    private var error: URLError?
    private var sent: [Sent] = []

    func reset(error: URLError? = nil, _ handler: @escaping @Sendable (_ method: String, _ path: String) -> (Int, Data)) {
        lock.withLock { self.handler = handler; self.error = error; sent = [] }
    }
    var requests: [Sent] { lock.withLock { sent } }

    func answer(_ request: URLRequest) -> Result<(Int, Data), URLError> {
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let entry = Sent(method: request.httpMethod ?? "GET", path: request.url?.path ?? "",
                         headers: request.allHTTPHeaderFields ?? [:], body: body)
        return lock.withLock {
            sent.append(entry)
            if let error { return .failure(error) }
            return .success(handler?(entry.method, entry.path) ?? (500, Data()))
        }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open(); defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            guard n > 0 else { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

final class StubHubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        switch StubHub.shared.answer(request) {
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .success(let (status, data)):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

final class HubBridgeClientTests: XCTestCase {
    static func client(deadline: Duration = .seconds(5)) -> HubBridgeClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubHubProtocol.self]
        return HubBridgeClient(baseURL: URL(string: "https://hub.example")!, token: "app-token",
                               session: URLSession(configuration: configuration), pollInterval: .milliseconds(10), deadline: deadline)
    }

    static func json(_ text: String) -> Data { Data(text.utf8) }

    static let extractionJSON: String = {
        let data = try! JSONEncoder().encode(StatementExtraction(cardLast4: "0001", periodStart: "2026-10-12", periodEnd: "2026-11-11",
            transactions: [StatementExtractionTransaction(date: "2026-10-14", description: "SYNTHETIC SHOP", amount: 100)]))
        return String(decoding: data, as: UTF8.self)
    }()

    private let noProgress: @Sendable (HubJobProgress) -> Void = { _ in }
    private let input = StatementJobInput(text: "masked text", hint: .init(issuer: "Example", product: nil, last4: "0001"), model: "sonnet")

    // MARK: addresses

    func testOnlyHTTPSOrLoopbackHTTPInDebugIsAccepted() throws {
        XCTAssertEqual(try HubBridgeConfig.validatedURL(" https://hub.example/base/ ").absoluteString, "https://hub.example/base")
        XCTAssertEqual(try HubBridgeConfig.validatedURL("http://127.0.0.1:29170", allowLoopbackHTTP: true).absoluteString, "http://127.0.0.1:29170")
        XCTAssertEqual(try HubBridgeConfig.validatedURL("http://localhost:29170/", allowLoopbackHTTP: true).absoluteString, "http://localhost:29170")
        for bad in ["http://hub.example", "http://192.168.1.5:29170", "ftp://hub.example", "https://user:pw@hub.example", "hub.example", "https://hub.example?x=1"] {
            XCTAssertThrowsError(try HubBridgeConfig.validatedURL(bad, allowLoopbackHTTP: true), bad)
        }
        XCTAssertThrowsError(try HubBridgeConfig.validatedURL("http://127.0.0.1:29170", allowLoopbackHTTP: false), "release builds refuse http")
        XCTAssertTrue(HubBridgeConfig.allowsLoopbackHTTP, "tests run the Debug configuration")
    }

    // MARK: health and errors

    func testHealthSendsTheBearerTokenAndNoBrowserHeaders() async throws {
        StubHub.shared.reset { _, _ in (200, Self.json(#"{"ok":true,"types":["statement-extract","terms-extract"],"running":0,"queued":1}"#)) }
        let health = try await Self.client().health()
        XCTAssertEqual(health.ok, true)
        XCTAssertEqual(health.queued, 1)
        let sent = try XCTUnwrap(StubHub.shared.requests.first)
        XCTAssertEqual(sent.path, "/app/health")
        XCTAssertEqual(sent.headers["Authorization"], "Bearer app-token")
        XCTAssertNil(sent.headers["Origin"])
        XCTAssertNil(sent.headers["Sec-Fetch-Site"])
    }

    func testStatusCodesBecomeOwnerReadableErrors() async {
        let cases: [(Int, String, HubBridgeError)] = [
            (401, #"{"error":"unauthorized"}"#, .unauthorized),
            (404, #"{"error":"not found"}"#, .appEndpointsMissing),
            (429, #"{"error":"too many jobs"}"#, .busy),
            (400, #"{"error":"input.text must be a non-empty string"}"#, .rejected("input.text must be a non-empty string")),
            (413, #"{"error":"too long"}"#, .rejected("too long")),
            (403, #"{"error":"forbidden: native clients only"}"#, .forbidden("forbidden: native clients only")),
            (503, "", .server(503))
        ]
        for (status, body, expected) in cases {
            StubHub.shared.reset { _, _ in (status, Self.json(body)) }
            do { _ = try await Self.client().health(); XCTFail("\(status) must throw") } catch {
                XCTAssertEqual(error as? HubBridgeError, expected, "HTTP \(status)")
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
        StubHub.shared.reset(error: URLError(.cannotConnectToHost)) { _, _ in (200, Data()) }
        do { _ = try await Self.client().health(); XCTFail("must throw") } catch {
            guard case .unreachable = error as? HubBridgeError else { return XCTFail("\(error)") }
        }
    }

    // MARK: jobs

    func testStatementJobSubmitsPollsDecodesAndDeletes() async throws {
        let polls = Counter()
        StubHub.shared.reset { method, path in
            switch (method, path) {
            case ("POST", "/app/jobs"): return (202, Self.json(#"{"jobId":"job-1","status":"queued"}"#))
            case ("GET", "/app/jobs/job-1"):
                return polls.next() < 2 ? (200, Self.json(#"{"jobId":"job-1","status":"running","progress":{"done":0,"total":1},"result":null,"error":null}"#))
                    : (200, Self.json(#"{"jobId":"job-1","status":"done","progress":{"done":1,"total":1},"error":null,"result":"# + Self.extractionJSON + "}"))
            case ("DELETE", "/app/jobs/job-1"): return (200, Self.json(#"{"jobId":"job-1","deleted":true}"#))
            default: return (404, Data())
            }
        }
        let seen = Counter()
        let extraction = try await Self.client().extractStatement(input) { _ in _ = seen.next() }
        XCTAssertEqual(extraction.cardLast4, "0001")
        XCTAssertEqual(extraction.transactions.count, 1)
        let sent = StubHub.shared.requests
        XCTAssertEqual(sent.map(\.method), ["POST", "GET", "GET", "GET", "DELETE"])
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(sent[0].body)) as? [String: Any]
        XCTAssertEqual(body?["type"] as? String, "statement-extract")
        let input = body?["input"] as? [String: Any]
        XCTAssertEqual(input?["text"] as? String, "masked text")
        XCTAssertEqual((input?["hint"] as? [String: Any])?["last4"] as? String, "0001")
        XCTAssertGreaterThanOrEqual(seen.value, 3, "progress is reported while polling")
    }

    func testAFailedJobThrowsItsReasonAndIsDeleted() async {
        StubHub.shared.reset { method, _ in
            method == "POST" ? (202, Self.json(#"{"jobId":"job-2"}"#))
                : method == "GET" ? (200, Self.json(#"{"status":"failed","error":"output did not validate"}"#)) : (200, Data("{}".utf8))
        }
        do { _ = try await Self.client().extractStatement(input, progress: noProgress); XCTFail("must throw") } catch {
            XCTAssertEqual(error as? HubBridgeError, .jobFailed("output did not validate"))
        }
        XCTAssertEqual(StubHub.shared.requests.last?.method, "DELETE")
    }

    /// A job still running at the deadline is left on the hub, not deleted: the owner keeps waiting or stops it.
    func testAJobPastTheDeadlineIsLeftRunningUntilTheOwnerDecides() async throws {
        let finished = Counter()
        StubHub.shared.reset { method, _ in
            switch method {
            case "POST": (202, Self.json(#"{"jobId":"job-3"}"#))
            case "GET": finished.value > 0 ? (200, Self.json(#"{"status":"done","result":"# + Self.extractionJSON + "}"))
                : (200, Self.json(#"{"status":"running"}"#))
            default: (200, Data("{}".utf8))
            }
        }
        let client = Self.client(deadline: .milliseconds(60))
        do { _ = try await client.extractStatement(input, progress: noProgress); XCTFail("must throw") } catch {
            guard case .stillRunning(let jobId, _)? = error as? HubBridgeError else { return XCTFail("\(error)") }
            XCTAssertEqual(jobId, "job-3")
        }
        XCTAssertFalse(StubHub.shared.requests.contains { $0.method == "DELETE" }, "not deleted behind the owner's back")

        _ = finished.next()
        let resumed = try await client.resumeStatement(jobId: "job-3", progress: noProgress)
        XCTAssertEqual(resumed.cardLast4, "0001")
        XCTAssertEqual(StubHub.shared.requests.last?.method, "DELETE", "deleted once its result is read")

        StubHub.shared.reset { _, _ in (200, Data("{}".utf8)) }
        await client.discardJob("job-9")
        XCTAssertEqual(StubHub.shared.requests.map { "\($0.method) \($0.path)" }, ["DELETE /app/jobs/job-9"], "Stop deletes the job")
    }

    func testRateCheckSendsTheContractAndReadsTheAnswer() async throws {
        StubHub.shared.reset { method, _ in
            switch method {
            case "POST": (202, Self.json(#"{"jobId":"job-7"}"#))
            case "GET": (200, Self.json(#"{"status":"done","progress":{"done":2,"total":2},"result":{"checkedOn":"2026-12-24","repo":{"percent":6.0,"effectiveFrom":null,"sourceUrl":"https://www.centralbank.example/","verified":true},"sources":[],"notes":""}}"#))
            default: (200, Data("{}".utf8))
            }
        }
        var loan = HomeLoanStatus(lender: "Example Bank A", scheme: "", sanctionedOn: "2026-01-20", sanctionedAmount: 1,
                                  annualRate: 8, rateBasis: "", tenureMonths: 12, moratoriumMonths: 0, emi: 1,
                                  firstEMIDate: "2027-01-01")
        loan.rateLink = HomeLoanRateLink(benchmark: "EBLR", spreadOverRepo: 2,
                                         sources: ["https://www.centralbank.example/", "https://www.bank.example/rates"])
        let response = try await Self.client().rateCheck(try XCTUnwrap(LoanRateCheckRequest(loan: loan)))
        XCTAssertEqual(response.repo?.percent, 6)
        XCTAssertNil(response.benchmark)
        let sent = StubHub.shared.requests
        XCTAssertEqual(sent.map(\.method), ["POST", "GET", "DELETE"])
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(sent[0].body)) as? [String: Any]
        XCTAssertEqual(body?["type"] as? String, "rate-check")
        let input = body?["input"] as? [String: Any]
        XCTAssertEqual(input?["lender"] as? String, "Example Bank A")
        XCTAssertEqual(input?["benchmark"] as? String, "EBLR")
        XCTAssertEqual(input?["sources"] as? [String], ["https://www.centralbank.example/", "https://www.bank.example/rates"])
        XCTAssertEqual(HubBridgeClient.deadline(forType: "rate-check", cards: 0), .seconds(170),
                       "the hub gives the job 150 s")
    }

    func testDeadlinesFollowTheJobType() {
        XCTAssertEqual(HubBridgeClient.deadline(forType: "statement-extract", cards: 0), .seconds(360))
        XCTAssertEqual(HubBridgeClient.deadline(forType: "terms-extract", cards: 1), .seconds(480))
        XCTAssertEqual(HubBridgeClient.deadline(forType: "terms-extract", cards: 6), .seconds(1_980), "300 s a card plus 3 minutes")
    }

    /// Neither the bearer token nor masked statement text may follow a redirect to another address.
    func testRedirectsAreRefusedAndNeverFollowed() async throws {
        let refused = await HubRefuseRedirects().urlSession(
            URLSession.shared, task: URLSession.shared.dataTask(with: URL(string: "https://hub.example")!),
            willPerformHTTPRedirection: HTTPURLResponse(url: URL(string: "https://hub.example/app/health")!, statusCode: 302,
                                                        httpVersion: "HTTP/1.1", headerFields: ["Location": "https://elsewhere.example/"])!,
            newRequest: URLRequest(url: URL(string: "https://elsewhere.example/")!))
        XCTAssertNil(refused)

        StubHub.shared.reset { _, _ in (307, Data()) }
        do { _ = try await Self.client().health(); XCTFail("must throw") } catch {
            XCTAssertEqual(error as? HubBridgeError, .redirected)
        }
        XCTAssertEqual(StubHub.shared.requests.count, 1)
    }

    func testAJobTheHubForgotIsReported() async {
        StubHub.shared.reset { method, _ in method == "POST" ? (202, Self.json(#"{"jobId":"job-4"}"#)) : (404, Self.json(#"{"error":"no such job"}"#)) }
        do { _ = try await Self.client().extractStatement(input, progress: noProgress); XCTFail("must throw") } catch {
            XCTAssertEqual(error as? HubBridgeError, .jobGone)
        }
    }

    func testCancellingStopsPollingAndPurgesTheJob() async throws {
        StubHub.shared.reset { method, _ in
            method == "POST" ? (202, Self.json(#"{"jobId":"job-5"}"#)) : (200, Self.json(#"{"status":"running"}"#))
        }
        let client = Self.client()
        let input = self.input
        let task = Task { try await client.extractStatement(input) { _ in } }
        for _ in 0..<200 where !StubHub.shared.requests.contains(where: { $0.method == "GET" }) { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        do { _ = try await task.value; XCTFail("must throw") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        for _ in 0..<200 where !StubHub.shared.requests.contains(where: { $0.method == "DELETE" }) { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(StubHub.shared.requests.contains { $0.method == "DELETE" && $0.path == "/app/jobs/job-5" })
    }

    func testTermsJobCarriesTheCurrentRuleSet() async throws {
        let result = #"{"cards":[{"cardKey":"axis-airtel","status":"failed","checkedOn":"2026-11-15","sources":[],"ruleSet":null,"notes":["x"]}]}"#
        StubHub.shared.reset { method, _ in
            method == "POST" ? (202, Self.json(#"{"jobId":"job-6"}"#))
                : method == "GET" ? (200, Self.json(#"{"status":"done","result":"# + result + "}")) : (200, Data("{}".utf8))
        }
        let current = CardRuleSet(productKey: "axis-airtel", issuer: "Axis Bank", product: "Airtel Axis", rewardCurrency: .cashback)
        let terms = try await Self.client().extractTerms(TermsJobInput(cards: [.init(cardKey: "axis-airtel", issuer: "Axis Bank", product: "Airtel Axis",
                                                                                     sources: ["https://www.axis.bank.in/terms.pdf"], current: current)],
                                                                       model: "sonnet"), progress: noProgress)
        XCTAssertEqual(terms.cards.first?.status, .failed)
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(StubHub.shared.requests.first?.body)) as? [String: Any]
        XCTAssertEqual(body?["type"] as? String, "terms-extract")
        let card = ((body?["input"] as? [String: Any])?["cards"] as? [[String: Any]])?.first
        XCTAssertEqual((card?["current"] as? [String: Any])?["productKey"] as? String, "axis-airtel")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { defer { n += 1 }; return n } }
    var value: Int { lock.withLock { n } }
}
