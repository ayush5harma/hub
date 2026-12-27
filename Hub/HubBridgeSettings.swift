import Foundation

/// Where the hub address and app token live (the app's own Keychain), and which client the cards
/// screens get.
@MainActor enum HubBridgeSettings {
    private static let urlAccount = "url"
    private static let tokenAccount = "token"

    struct Saved: Equatable {
        var url: String
        var hasToken: Bool
    }

    static func load(keychain: HubKeychain = .bridge) -> Saved {
        Saved(url: (try? keychain.read(urlAccount)) ?? "", hasToken: ((try? keychain.read(tokenAccount)) ?? nil)?.isEmpty == false)
    }

    /// Saves the address and, when given, a new token. Without one the saved token is kept only for the
    /// same address: it opens the hub it was typed for, and must not be sent to another. The address is
    /// checked first so an http address never reaches the keychain.
    static func save(url: String, token: String?, keychain: HubKeychain = .bridge) throws {
        let checked = try HubBridgeConfig.validatedURL(url)
        let token = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Dropped before the new address is written, so a failure part way cannot pair the two.
        if token.isEmpty, try keychain.read(urlAccount) != checked.absoluteString { try keychain.delete(tokenAccount) }
        try keychain.write(checked.absoluteString, account: urlAccount)
        if !token.isEmpty { try keychain.write(token, account: tokenAccount) }
        HubConnectionState.shared.refresh()
        // Move-in items Apple Intelligence only suggested (or that failed) are researched again by the newly saved hub.
        NotificationCenter.default.post(name: .hubBridgeSettingsSaved, object: nil)
    }

    static func clear(keychain: HubKeychain = .bridge) throws {
        try keychain.delete(urlAccount)
        try keychain.delete(tokenAccount)
        HubConnectionState.shared.refresh()
    }

    /// The stub in a DEBUG build launched with -HubCardsStubBridge; otherwise the real client from the
    /// saved settings. A DEBUG build also reads -HubBridgeURL and -HubBridgeToken launch arguments
    /// (never saved), so a simulator can be pointed at a hub on this Mac without typing a token.
    static func makeClient(keychain: HubKeychain = .bridge) throws -> any HubBridging {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let defaults = UserDefaults.standard
        if arguments.contains("-HubCardsStubBridge") {
            let rateSeconds = defaults.double(forKey: "HubRateStubDelay")
            return HubBridgeStub(shortExtractions: defaults.integer(forKey: "HubCardsStubShortRows"),
                                 creditBalance: arguments.contains("-HubCardsStubCreditBalance"),
                                 rateChanged: arguments.contains("-HubRateStubChanged"),
                                 rateDelay: rateSeconds > 0 ? .seconds(rateSeconds) : nil)
        }
        if let url = defaults.string(forKey: "HubBridgeURL"), let token = defaults.string(forKey: "HubBridgeToken"),
           !token.isEmpty {
            return HubBridgeClient(baseURL: try HubBridgeConfig.validatedURL(url), token: token)
        }
        #endif
        guard let urlText = try keychain.read(urlAccount), let token = try keychain.read(tokenAccount), !token.isEmpty else {
            throw HubBridgeError.notConfigured
        }
        return HubBridgeClient(baseURL: try HubBridgeConfig.validatedURL(urlText), token: token)
    }

    /// True when a client can be made without asking for settings first.
    static var isConfigured: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-HubCardsStubBridge") { return true }
        if UserDefaults.standard.string(forKey: "HubBridgeToken")?.isEmpty == false { return true }
        #endif
        let saved = load()
        return !saved.url.isEmpty && saved.hasToken
    }
}
