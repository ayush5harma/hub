import Foundation

/// One refresh from INDmoney: sign in, read the holdings, remove the access again.
///
/// The rule it exists to keep: once a token may have been issued, its revocation runs however the rest ends,
/// including a cancelled task, and the outcome says whether it worked.
public struct IndmoneyRefresh: Sendable {
    public enum Phase: Equatable, Sendable { case signingIn, reading, removingAccess }

    /// What is left on INDmoney's side.
    public enum Access: Equatable, Sendable {
        case notGranted
        case removed
        case notRemoved
        /// The token was asked for and no usable answer came, so one may exist that cannot be revoked.
        case unknown
    }

    public struct Outcome: Equatable, Sendable {
        public var holdings: Result<IndmoneyHoldings, IndmoneyError>
        public var access: Access

        public init(holdings: Result<IndmoneyHoldings, IndmoneyError>, access: Access) {
            self.holdings = holdings; self.access = access
        }
    }

    /// Shows the sign-in page and returns the address it came back to. Throws CancellationError when closed.
    public typealias SignIn = @Sendable (_ url: URL, _ callbackScheme: String) async throws -> URL

    private let transport: any IndmoneyTransport
    private let signIn: SignIn

    public init(transport: (any IndmoneyTransport)? = nil, signIn: @escaping SignIn) {
        self.transport = transport ?? URLSessionIndmoneyTransport()
        self.signIn = signIn
    }

    public func refresh(progress: @escaping @Sendable (Phase) async -> Void) async -> Outcome {
        await progress(.signingIn)
        let client: IndmoneyClient
        let tokens: IndmoneyTokens
        var asked = false
        do {
            let registered = try await indmoneySend(IndmoneyAuth.registerRequest(), on: transport)
            client = try IndmoneyAuth.client(status: registered.1.statusCode, data: registered.0)
            let pkce = IndmoneyPKCE.random()
            let state = IndmoneyAuth.state()
            let callback = try await signIn(IndmoneyAuth.authorizeURL(client: client, challenge: pkce.challenge, state: state),
                                            IndmoneyAuth.callbackScheme)
            let code = try IndmoneyAuth.code(fromCallback: callback, state: state)
            try Task.checkCancellation()
            let request = IndmoneyAuth.tokenRequest(code: code, verifier: pkce.verifier, client: client)
            asked = true
            // Its own task, which a cancellation does not reach: once INDmoney has been asked for a token
            // the answer must be heard, or there is nothing to revoke.
            let transport = transport
            let (data, response) = try await Task { try await indmoneySend(request, on: transport) }.value
            let status = response.statusCode
            if (400...499).contains(status) {
                asked = false
                throw IndmoneyError.tokenRefused
            }
            guard status == 200 else { throw IndmoneyError.server(status) }
            tokens = try IndmoneyAuth.tokens(data: data)
        } catch {
            return Outcome(holdings: .failure(Self.named(error)), access: asked ? .unknown : .notGranted)
        }

        var mcp = tokens.access.map { McpClient(transport: transport, token: $0) }
        var holdings: Result<IndmoneyHoldings, IndmoneyError>
        do {
            guard mcp != nil else { throw IndmoneyError.unreadableReply }
            try Task.checkCancellation()
            await progress(.reading)
            try await mcp!.start()
            var classes: [IndmoneyClass] = []
            for type in IndmoneyAssetType.allCases {
                try Task.checkCancellation()
                let result = try await mcp!.networthHoldings(type)
                classes.append(result.map { IndmoneyHoldings.read(type, result: $0) } ?? .unreadable(type))
            }
            let read = IndmoneyHoldings(classes: classes)
            guard read.saysSomething else { throw IndmoneyError.unreadableReply }
            holdings = .success(read)
        } catch {
            holdings = .failure(Self.named(error))
        }
        if Task.isCancelled { holdings = .failure(.cancelled) }

        await progress(.removingAccess)
        // A new task for the same reason as above: URLSession sends nothing from a cancelled one.
        let session = mcp
        let removed = await Task {
            await session?.end()
            return await revoke(tokens, client: client)
        }.value
        tokens.wipe()
        client.secret?.wipe()
        return Outcome(holdings: holdings, access: removed ? .removed : .notRemoved)
    }

    /// The refresh token first, which on most servers takes the access token with it; both are sent regardless.
    private func revoke(_ tokens: IndmoneyTokens, client: IndmoneyClient) async -> Bool {
        var removed = true
        for (secret, kind) in [(tokens.refresh, IndmoneyTokenKind.refresh), (tokens.access, .access)] {
            guard let token = secret?.value else { continue }
            let request = IndmoneyAuth.revokeRequest(token: token, kind: kind, client: client)
            var status = try? await transport.send(request).1.statusCode
            // Once more when the connection dropped or the server faltered: a grant left behind is the worse outcome.
            if status == nil || status! >= 500 { status = try? await transport.send(request).1.statusCode }
            if status != 200 { removed = false }
        }
        return removed
    }

    private static func named(_ error: any Error) -> IndmoneyError {
        if let error = error as? IndmoneyError { return error }
        return error is CancellationError ? .cancelled : .signInFailed
    }
}
