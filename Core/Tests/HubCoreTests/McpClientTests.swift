import Foundation
import Testing
@testable import HubCore

@Suite("INDmoney MCP client")
struct McpClientTests {
    private func client(_ transport: StubIndmoneyTransport) -> McpClient {
        McpClient(transport: transport, token: IndmoneySecret(IndmoneyFixture.accessToken))
    }

    @Test("Initialize, the initialized notification, then the one tool, with the headers the transport rules ask for")
    func handshake() async throws {
        let transport = StubIndmoneyTransport()
        var mcp = client(transport)
        try await mcp.start()
        let reply = try await mcp.networthHoldings(.mf)
        #expect(reply != nil)
        await mcp.end()
        let calls = transport.calls
        #expect(calls.map(\.url.absoluteString) == Array(repeating: "https://mcp.indmoney.com/mcp", count: 4))
        #expect(calls.map(\.method) == ["POST", "POST", "POST", "DELETE"])
        #expect(calls.prefix(3).map(\.rpcMethod) == ["initialize", "notifications/initialized", "tools/call"])
        for call in calls {
            #expect(call.headers["Authorization"] == "Bearer \(IndmoneyFixture.accessToken)")
        }
        for call in calls.prefix(3) {
            #expect(call.headers["Accept"] == "application/json, text/event-stream")
            #expect(call.headers["Content-Type"] == "application/json")
        }
        #expect(calls[0].headers["Mcp-Session-Id"] == nil)
        #expect(calls[0].headers["MCP-Protocol-Version"] == nil)
        #expect(calls[0].params?["protocolVersion"] as? String == "2025-11-25")
        for call in calls.dropFirst() {
            #expect(call.headers["Mcp-Session-Id"] == "stub-session-1")
            // The version the server answered with, not the one asked for.
            #expect(call.headers["MCP-Protocol-Version"] == "2025-06-18")
        }
        #expect(StubIndmoneyTransport.Call.json(calls[1].body)?["id"] == nil, "a notification has no id")
        #expect(calls[2].params?["name"] as? String == "networth_holdings")
        #expect(calls[2].params?["arguments"] as? [String: String] == ["asset_type": "MF"])
    }

    @Test("A reply framed as server-sent events is read, past notifications and other ids")
    func sse() async throws {
        let transport = StubIndmoneyTransport { call in
            guard call.rpcMethod == "tools/call", let id = StubIndmoneyTransport.Call.json(call.body)?["id"] as? Int else { return nil }
            let other = #"{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info"}}"#
            let answer = StubIndmoneyTransport.toolReply(id: id, text: #"{"holdings":[]}"#)
            // Split over two data lines, as the format allows: the reader joins them with a newline.
            let cut = answer.index(after: answer.firstIndex(of: ",")!)
            let body = ": keep-alive\r\nid: 1\r\ndata:\r\n\r\nevent: message\r\ndata: \(other)\r\n\r\nevent: message\r\ndata: \(answer[..<cut])\r\ndata: \(answer[cut...])\r\n\r\n"
            return StubIndmoneyTransport.Reply(headers: ["Content-Type": "text/event-stream; charset=utf-8"], body: body)
        }
        var mcp = client(transport)
        try await mcp.start()
        let reply = try await mcp.networthHoldings(.epf)
        #expect(reply != nil)
    }

    @Test("A tool the server refuses is nil, not a thrown error")
    func toolRefused() async throws {
        let transport = StubIndmoneyTransport { call in
            guard call.rpcMethod == "tools/call", let id = StubIndmoneyTransport.Call.json(call.body)?["id"] as? Int else { return nil }
            let type = (call.params?["arguments"] as? [String: Any])?["asset_type"] as? String
            if type == "MF" { return .json(#"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32602,"message":"nope"}}"#) }
            return .json(StubIndmoneyTransport.toolReply(id: id, text: "Error executing tool", isError: true))
        }
        var mcp = client(transport)
        try await mcp.start()
        #expect(try await mcp.networthHoldings(.mf) == nil)
        #expect(try await mcp.networthHoldings(.nps) == nil)
    }

    @Test("HTTP and framing failures are named without repeating what the server said", arguments: [
        (401, "", IndmoneyError.accessRefused), (403, "", IndmoneyError.accessRefused),
        (500, IndmoneyFixture.accessToken, IndmoneyError.server(500)), (200, "<html>", IndmoneyError.unreadableReply),
        (200, "{\"jsonrpc\":\"2.0\",\"id\":999,\"result\":{}}", IndmoneyError.unreadableReply),
    ])
    func failures(status: Int, body: String, expected: IndmoneyError) async {
        let transport = StubIndmoneyTransport { call in call.url.path == "/mcp" ? .json(body, status: status) : nil }
        var mcp = client(transport)
        await #expect(throws: expected) { try await mcp.start() }
    }

    @Test("A network failure is offline and a cancelled one is cancelled")
    func network() async {
        for (code, expected) in [(URLError.Code.timedOut, IndmoneyError.offline), (.cancelled, .cancelled)] {
            let transport = StubIndmoneyTransport { _ in .failure(code) }
            var mcp = client(transport)
            await #expect(throws: expected) { try await mcp.start() }
        }
    }

    @Test("A session id that could not go in a header is not sent back")
    func badSessionID() async throws {
        let transport = StubIndmoneyTransport { call in
            guard call.rpcMethod == "initialize" else { return nil }
            var reply = StubIndmoneyTransport.Reply.json(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-11-25"}}"#)
            reply.headers["Mcp-Session-Id"] = "two words"
            return reply
        }
        var mcp = client(transport)
        try await mcp.start()
        #expect(transport.calls.last?.headers["Mcp-Session-Id"] == nil)
        await mcp.end()
        #expect(!transport.calls.contains { $0.method == "DELETE" }, "no session, nothing to end")
    }

    @Test("The real transport keeps nothing and refuses any other address")
    func urlSessionTransport() async {
        let transport = URLSessionIndmoneyTransport()
        let configuration = transport.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.httpCookieAcceptPolicy == .never)
        // Both fail before anything is sent, so this test uses no network.
        for address in ["http://mcp.indmoney.com/mcp", "https://example.com/mcp"] {
            await #expect(throws: IndmoneyError.blockedAddress) { try await transport.send(URLRequest(url: URL(string: address)!)) }
        }
    }

    @Test("A redirect is followed only within https://mcp.indmoney.com")
    func redirects() async {
        let guardian = IndmoneyRedirectGuard()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = URL(string: "https://mcp.indmoney.com/mcp")!
        let task = session.dataTask(with: url)
        let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil)!
        for (target, allowed) in [("https://mcp.indmoney.com/mcp/", true), ("https://example.com/mcp", false),
                                  ("http://mcp.indmoney.com/mcp", false), ("https://indmoney.com/mcp", false)] {
            let next = await guardian.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                 newRequest: URLRequest(url: URL(string: target)!))
            #expect((next != nil) == allowed, "\(target)")
        }
    }
}
