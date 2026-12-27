#if DEBUG
import HubCore
import Foundation

/// -HubIndmoneyStub: the whole refresh with invented figures, no sign-in page and no network. It answers the
/// real flow request by request, so the screens see what a sign-in would give them.
/// Every name and amount below is invented.
struct IndmoneyStub: IndmoneyTransport {
    static let argument = "-HubIndmoneyStub"
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    static let signIn: IndmoneyRefresh.SignIn = { url, scheme in
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(scheme)://oauth/callback?code=stub&state=\(state)")!
    }

    static let holdings: [String: String] = [
        "MF": #"{"asset_summary":{"total_value":842500},"holdings":[{"name":"Example Flexi Cap Fund Direct Growth","units":4120.512,"market_value":512300,"invested_amount":400000},{"name":"Sample Nifty 50 Index Fund Direct Growth","units":1875.25,"market_value":330200,"invested_amount":300000}]}"#,
        "IND_STOCK": #"{"asset_summary":{"total_value":156400},"holdings":[{"name":"Example Industries","units":40,"market_value":98400,"invested_amount":76000},{"name":"Sample Power","units":200,"market_value":58000,"invested_amount":0}]}"#,
        "US_STOCK": #"{"asset_summary":{"total_value":120750,"total_value_usd":1400},"holdings":[{"name":"Example Cloud Inc","units":6,"market_value":120750,"invested_amount":99000,"current_value_usd":1400}]}"#,
        "EPF": #"{"asset_summary":{"total_value":615000},"holdings":[{"name":"Example Employer Private Limited","market_value":615000}]}"#,
    ]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(150))
        var status = 200
        var body = ""
        switch request.url?.path {
        case "/register": (status, body) = (201, #"{"client_id":"stub"}"#)
        case "/token": body = #"{"access_token":"stub","token_type":"Bearer"}"#
        case "/mcp":
            let message = request.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
            guard case .object(let fields) = message, case .number(let id) = fields["id"] else { status = 202; break }
            var result: [String: JSONValue] = ["protocolVersion": .string("2025-11-25")]
            if case .object(let params) = fields["params"], case .object(let arguments) = params["arguments"],
               case .string(let type) = arguments["asset_type"] {
                let text = Self.holdings[type] ?? #"{"holdings":[]}"#
                result = ["content": .array([.object(["type": .string("text"), "text": .string(text)])])]
            }
            let reply = JSONValue.object(["jsonrpc": .string("2.0"), "id": .number(id), "result": .object(result)])
            body = String(decoding: try JSONEncoder().encode(reply), as: UTF8.self)
        default: break
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        return (Data(body.utf8), response)
    }
}
#endif
