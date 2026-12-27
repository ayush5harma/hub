import Foundation
import Testing
@testable import HubCore

/// Every way a refresh can end, and what happened to the access it was given each time.
@Suite("INDmoney refresh: access is removed on every path")
struct IndmoneyRefreshTests {
    private typealias Stub = StubIndmoneyTransport
    private typealias Fixture = IndmoneyFixture

    private final class Phases: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [IndmoneyRefresh.Phase] = []
        var all: [IndmoneyRefresh.Phase] { lock.withLock { seen } }
        func add(_ phase: IndmoneyRefresh.Phase) { lock.withLock { seen.append(phase) } }
    }

    /// Lets a test cancel the run from inside one of its own requests.
    private final class Canceller: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<IndmoneyRefresh.Outcome, Never>?
        private var cancelled = false
        func hold(_ task: Task<IndmoneyRefresh.Outcome, Never>) {
            lock.withLock { self.task = task; if cancelled { task.cancel() } }
        }
        func cancel() { lock.withLock { cancelled = true; task?.cancel() } }
    }

    private func refresh(_ transport: Stub, signIn: @escaping IndmoneyRefresh.SignIn = { url, _ in approvedCallback(url) },
                         phases: Phases = Phases()) async -> IndmoneyRefresh.Outcome {
        await IndmoneyRefresh(transport: transport, signIn: signIn).refresh { phases.add($0) }
    }

    private func revoked(_ transport: Stub) -> [String] {
        transport.revokes.compactMap { call in
            call.body.split(separator: "&").first { $0.hasPrefix("token=") }.map { String($0.dropFirst(6)) }
        }
    }

    private let both = [IndmoneyFixture.refreshToken, IndmoneyFixture.accessToken]

    private func assertNoSecrets(_ outcome: IndmoneyRefresh.Outcome) {
        var text = ""
        dump(outcome, to: &text)
        if case .failure(let error) = outcome.holdings { text += error.localizedDescription + String(reflecting: error) }
        for secret in Fixture.secrets { #expect(!text.contains(secret)) }
    }

    @Test("Success: every type is read, then the session ends and both tokens are revoked")
    func success() async throws {
        let transport = Stub()
        let phases = Phases()
        let seenScheme = Phases()
        let outcome = await refresh(transport, signIn: { url, scheme in
            #expect(scheme == "hub-app")
            seenScheme.add(.signingIn)
            return approvedCallback(url)
        }, phases: phases)
        let holdings = try outcome.holdings.get()
        #expect(holdings.rows.map(\.name) == ["Example Flexi Cap Fund", "Sample Index Fund"])
        #expect(outcome.access == .removed)
        #expect(phases.all == [.signingIn, .reading, .removingAccess])
        #expect(seenScheme.all.count == 1)
        #expect(revoked(transport) == both)
        #expect(transport.toolCalls.compactMap { ($0.params?["arguments"] as? [String: String])?["asset_type"] }
                == ["MF", "IND_STOCK", "US_STOCK", "BOND", "EPF", "NPS", "FD"])
        #expect(Set(transport.toolCalls.compactMap { $0.params?["name"] as? String }) == ["networth_holdings"])
        #expect(transport.toolCalls.allSatisfy { ($0.params?["arguments"] as? [String: Any])?.count == 1 }, "no family member")
        #expect(transport.calls.map(\.url.path).suffix(3) == ["/mcp", "/revoke", "/revoke"])
        #expect(transport.calls.allSatisfy { IndmoneyAuth.allows($0.url) })
        assertNoSecrets(outcome)
    }

    @Test("A reply that cannot be read still removes access")
    func parseFailure() async {
        let transport = Stub(tools: Dictionary(uniqueKeysWithValues: IndmoneyAssetType.allCases.map { ($0.rawValue, "surprise") }))
        let outcome = await refresh(transport)
        #expect(outcome.holdings == .failure(.unreadableReply))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == both)
    }

    @Test("Nothing readable and something unreadable is not reported as holding nothing")
    func partlyUnreadableAndEmpty() async {
        let outcome = await refresh(Stub(tools: ["MF": "surprise"]))
        #expect(outcome.holdings == .failure(.unreadableReply))
    }

    @Test("One unreadable type does not lose the others")
    func partial() async throws {
        let outcome = await refresh(Stub(tools: ["MF": Fixture.mutualFunds, "NPS": "surprise"]))
        let holdings = try outcome.holdings.get()
        #expect(holdings.classes.first { $0.assetType == .nps }?.readable == false)
        #expect(holdings.rows.count == 2)
    }

    @Test("Holding nothing at all is a result, not an error")
    func empty() async throws {
        let outcome = await refresh(Stub(tools: [:]))
        #expect(try outcome.holdings.get().rows.isEmpty)
        #expect(outcome.access == .removed)
    }

    @Test("A network failure while reading still removes access")
    func networkFailure() async {
        let transport = Stub { call in call.rpcMethod == "tools/call" ? .failure(.networkConnectionLost) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.holdings == .failure(.offline))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == both)
        assertNoSecrets(outcome)
    }

    @Test("A refused MCP call, at any step, still removes access", arguments: ["initialize", "notifications/initialized", "tools/call"])
    func serverFailure(step: String) async {
        let transport = Stub { call in call.rpcMethod == step ? .json(Fixture.accessToken, status: 500) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.holdings == .failure(.server(500)))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == both)
        assertNoSecrets(outcome)
    }

    @Test("Cancelled while reading: access is still removed, though the run's task is cancelled")
    func cancelWhileReading() async {
        let canceller = Canceller()
        let transport = Stub { call in
            if call.rpcMethod == "tools/call" { canceller.cancel(); return .failure(.cancelled) }
            return nil
        }
        let task = Task { await refresh(transport) }
        canceller.hold(task)
        let outcome = await task.value
        #expect(outcome.holdings == .failure(.cancelled))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == both)
    }

    @Test("Cancelled while the token is on its way: the answer is still heard, and revoked")
    func cancelDuringExchange() async {
        let canceller = Canceller()
        let transport = Stub { call in
            if call.url.path == "/token" { canceller.cancel(); try await Task.sleep(for: .milliseconds(20)) }
            return nil
        }
        let task = Task { await refresh(transport) }
        canceller.hold(task)
        let outcome = await task.value
        #expect(outcome.holdings == .failure(.cancelled))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == both)
        #expect(!transport.calls.contains { $0.url.path == "/mcp" })
    }

    @Test("Cancelled on the last reply: the figures are dropped and access removed")
    func cancelAtTheEnd() async {
        let canceller = Canceller()
        let transport = Stub { call in
            if (call.params?["arguments"] as? [String: String])?["asset_type"] == "FD" { canceller.cancel() }
            return nil
        }
        let task = Task { await refresh(transport) }
        canceller.hold(task)
        let outcome = await task.value
        #expect(outcome.holdings == .failure(.cancelled))
        #expect(outcome.access == .removed)
    }

    @Test("A revoke that fails is reported")
    func revokeRefused() async {
        let transport = Stub { call in call.url.path == "/revoke" ? .status(400) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.access == .notRemoved)
        #expect((try? outcome.holdings.get()) != nil, "the figures were still read")
        #expect(transport.revokes.count == 2, "the second token is tried though the first failed")
    }

    @Test("A dropped connection while revoking is tried once more")
    func revokeRetried() async {
        let drops = Phases()
        let transport = Stub { call in
            guard call.url.path == "/revoke", drops.all.isEmpty else { return nil }
            drops.add(.removingAccess)
            return .failure(.networkConnectionLost)
        }
        let outcome = await refresh(transport)
        #expect(outcome.access == .removed)
        #expect(transport.revokes.count == 3)
    }

    @Test("A revoke that keeps failing gives up after the second try")
    func revokeOffline() async {
        let transport = Stub { call in call.url.path == "/revoke" ? .failure(.notConnectedToInternet) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.access == .notRemoved)
        #expect(transport.revokes.count == 4)
    }

    @Test("Closing the sign-in page grants nothing")
    func signInClosed() async {
        let transport = Stub()
        let outcome = await refresh(transport, signIn: { _, _ in throw CancellationError() })
        #expect(outcome.holdings == .failure(.cancelled))
        #expect(outcome.access == .notGranted)
        #expect(transport.calls.map(\.url.path) == ["/register"])
    }

    @Test("A callback with the wrong state is never exchanged")
    func wrongState() async {
        let transport = Stub()
        let outcome = await refresh(transport, signIn: { _, _ in URL(string: "hub-app://oauth/callback?code=x&state=forged")! })
        #expect(outcome.holdings == .failure(.signInFailed))
        #expect(outcome.access == .notGranted)
        #expect(!transport.calls.contains { $0.url.path == "/token" })
    }

    @Test("A refused registration or token grants nothing", arguments: [("/register", IndmoneyError.registrationRefused),
                                                                      ("/token", IndmoneyError.tokenRefused)])
    func refused(path: String, expected: IndmoneyError) async {
        let transport = Stub { call in call.url.path == path ? .json(#"{"error":"invalid_client","error_description":"\#(IndmoneyFixture.code)"}"#, status: 401) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.holdings == .failure(expected))
        #expect(outcome.access == .notGranted)
        assertNoSecrets(outcome)
    }

    @Test("A token answer that never arrives or cannot be read leaves the access unknown, and says so",
          arguments: [StubIndmoneyTransport.Reply.failure(.timedOut), .json("<html>"), .status(502)])
    func unknownAccess(reply: StubIndmoneyTransport.Reply) async {
        let transport = Stub { call in call.url.path == "/token" ? reply : nil }
        let outcome = await refresh(transport)
        #expect(outcome.access == .unknown)
        #expect((try? outcome.holdings.get()) == nil)
    }

    @Test("A refresh token with no access token is still revoked")
    func refreshOnly() async {
        let transport = Stub { call in call.url.path == "/token" ? .json(#"{"refresh_token":"\#(IndmoneyFixture.refreshToken)"}"#) : nil }
        let outcome = await refresh(transport)
        #expect(outcome.holdings == .failure(.unreadableReply))
        #expect(outcome.access == .removed)
        #expect(revoked(transport) == [IndmoneyFixture.refreshToken])
    }

    @Test("A client secret is used for the token and for revoking, then dropped with the rest")
    func secretClient() async {
        let transport = Stub { call in
            call.url.path == "/register" ? .json(#"{"client_id":"c","client_secret":"\#(IndmoneyFixture.clientSecret)"}"#, status: 201) : nil
        }
        let outcome = await refresh(transport)
        #expect(outcome.access == .removed)
        for call in transport.calls where ["/token", "/revoke"].contains(call.url.path) {
            #expect(call.body.contains("client_secret=\(IndmoneyFixture.clientSecret)"))
        }
        assertNoSecrets(outcome)
    }
}
