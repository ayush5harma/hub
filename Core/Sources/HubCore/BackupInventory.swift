import Foundation

/// Every place Hub keeps the owner's data, and what a backup does with each. The backup iterates
/// these rules, never a list of file names: whole folders are copied, so a file a later feature writes
/// under them is backed up without anyone remembering to add it. Anything outside them, and any settings
/// key or Keychain service not named here, reads as `unclassified`; the app tests fail on one.
///
/// An unclassified key or item still goes into the file, but a restore writes only what is listed here:
/// a file is something anyone can make, so it must not choose what lands in the Keychain or the settings.
/// List a new key or service here and a file already made brings it back.
public enum BackupInventory {
    public enum Kind: Equatable, Sendable {
        case backedUp
        /// Left out on purpose, with why: it is made again, or it is not the owner's.
        case derived(String)
        case unclassified
    }

    /// The folders copied whole, byte for byte: name in the backup file, then place in the app container.
    public static let folders: [(name: String, path: String)] = [
        ("ApplicationSupport", "Library/Application Support"),
        ("Documents", "Documents"),
    ]

    static let derivedPlaces: [(prefix: String, why: String)] = [
        ("tmp/", "working copies: picked files, exports, this backup before it is shared"),
        ("Library/Caches/", "caches iOS may empty at any time"),
        ("Library/Preferences/", "settings are backed up key by key, not as this file"),
        ("Library/HubRestore/", "restore staging and the copy an undo puts back"),
        ("Library/SplashBoard/", "iOS launch snapshots"),
        ("Library/Saved Application State/", "iOS window state"),
        ("Library/HTTPStorages/", "network cache"),
        ("Library/Cookies/", "network cookies; Hub signs in with tokens, not cookies"),
        ("Library/WebKit/", "web view cache"),
        ("Library/LanguageModeling/", "what the iOS keyboard learns from typing; iOS rebuilds it"),
        ("SystemData/", "owned by iOS"),
        (".com.apple.", "owned by iOS"),
    ]

    public static func classify(containerPath path: String) -> Kind {
        if folders.contains(where: { path.hasPrefix($0.path + "/") }) { return .backedUp }
        if let place = derivedPlaces.first(where: { path.hasPrefix($0.prefix) }) { return .derived(place.why) }
        return .unclassified
    }

    // MARK: settings (the app's UserDefaults domain)

    public static let settingsKeys: [String: String] = [
        "hub.profile.name": "name behind the avatar",
        "cards.statementTextShown": "whether a card statement's text is shown while importing",
        "hub.summary.pins": "pinned cards",
        "hub.summary.dismissedAlerts": "dismissed alerts",
        "hub.summary.dismissedSuggestions": "dismissed suggestions",
        "hub.whatsNew.seenVersion": "What's new seen",
        "hub.onboarding.seenVersion": "tour offered",
        "hub.loanRate.lastAutomaticLookup": "day of the last automatic loan rate lookup",
        "hub.backup.restoreOffered": "first launch restore offer answered",
        HubAreas.defaultsKey: "areas switched off",
        HubSetupStep.dismissedKey: "set-up rows put away",
        AppUpdateKeys.automatic: "check for updates automatically",
        AppUpdateKeys.skippedVersion: "update version skipped",
    ]
    /// Keys made from a text, one per page.
    public static let settingsPrefixes: [String: String] = ["howToOpen-": "which how-to sections are open"]
    public static let lastBackupKey = "hub.backup.lastMadeAt"
    static let derivedKeys: [String: String] = [
        lastBackupKey: "when this phone last saved a backup; a restore sets it to the restored file's date",
        // What GitHub said and when: asked again by the next due check.
        AppUpdateKeys.lastAnswer: "when the release list was last answered",
        AppUpdateKeys.lastFailure: "when a check for updates last failed",
        AppUpdateKeys.offer: "the newer release last found, with its notes",
        // A unit test leaves these behind if it is stopped part way; a release build never reads them,
        // and a token must not travel in an unencrypted file.
        "HubBridgeURL": "DEBUG builds only: a test's hub address",
        "HubBridgeToken": "DEBUG builds only: a test's hub token",
    ]
    /// Keys iOS and its frameworks write into an app's own domain.
    static let systemKeyPrefixes = ["Apple", "NS", "com.apple.", "AK", "IN", "MS", "PK", "Web", "XC"]

    public static func classify(settingsKey key: String) -> Kind {
        if settingsKeys[key] != nil || settingsPrefixes.keys.contains(where: key.hasPrefix) { return .backedUp }
        if let why = derivedKeys[key] { return .derived(why) }
        if systemKeyPrefixes.contains(where: key.hasPrefix) { return .derived("written by iOS") }
        return .unclassified
    }

    // MARK: the build's names

    /// Read from Info.plist, as Shared/HubBuildConfig does (the widget does not link this package). The
    /// defaults are what a build with no settings, such as a `swift test` run, gets.
    private static func buildName(_ key: String, default fallback: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("$(") else { return fallback }
        return value
    }

    /// Folder under Application Support that holds plan.json and everything beside it.
    public static let dataFolderName = buildName("HubDataFolder", default: "Hub")
    public static let servicePrefix = buildName("HubKeychainServicePrefix", default: "hub")

    /// Addresses a profile suggested, waiting on the connection screens (HubProfileSuggestion).
    public static let addressSuggestionFile = "profile-connection.json"

    // MARK: Keychain (the app's own access group)

    public static func service(_ what: String) -> String { "\(servicePrefix).Hub.\(what).v1" }

    public static let bridgeService = service("bridge")
    public static let ledgerService = service("ledger")
    public static let statementService = service("statement-password")
    public static let widgetService = service("widget-snapshot")
    public static let undoService = service("restore-undo")

    /// The two connections: an address, which any backup may hold, and the secret that goes to it.
    private static let connections: [String: (address: String, secret: String, name: String)] = [
        "bridge": ("url", "token", "Hub app token"),
        "ledger": ("url", "key", "Shared sheet key"),
    ]
    private static let derivedServices: [String: String] = [
        "widget-snapshot": "the widget's copy, republished from the plan",
        "restore-undo": "the Keychain items a restore replaced",
    ]
    private static let statements = "statement-password"

    /// What a service holds, whichever build named it: "bridge" for "<any prefix>.Hub.bridge.v1". The
    /// prefix is a build setting, so a backup from another build names the same things differently.
    private static func kind(_ service: String) -> String? {
        (Array(connections.keys) + derivedServices.keys + [statements]).first { what in
            let tail = ".Hub.\(what).v1"
            return service.count > tail.count && service.hasSuffix(tail)
        }
    }

    public static func classify(service: String) -> Kind {
        guard let what = kind(service) else { return .unclassified }
        if let why = derivedServices[what] { return .derived(why) }
        return .backedUp
    }

    /// The item under this build's names when a restore may write it, else nil.
    public static func restorable(_ item: BackupSecret) -> BackupSecret? {
        guard classify(service: item.service) == .backedUp, let what = kind(item.service) else { return nil }
        return BackupSecret(service: service(what), account: item.account, value: item.value)
    }

    /// Secret values go into a backup only when the whole file is encrypted. Unknown items count as secret.
    public static func isSecret(service: String, account: String) -> Bool {
        kind(service).flatMap { connections[$0] }?.address != account
    }

    /// What to call the secrets an unencrypted backup leaves out, for "you will need to re-enter".
    public static func leftOutNames(_ items: [BackupSecret]) -> [String] {
        let secrets = items.filter { isSecret(service: $0.service, account: $0.account) }
        var names = connections.filter { what, rule in
            secrets.contains { kind($0.service) == what && $0.account == rule.secret }
        }.map(\.value.name).sorted()
        let passwords = secrets.filter { kind($0.service) == statements }.count
        if passwords > 0 { names.append(passwords == 1 ? "1 statement password" : "\(passwords) statement passwords") }
        let others = secrets.filter { classify(service: $0.service) == .unclassified }.count
        if others > 0 { names.append(others == 1 ? "1 other saved secret" : "\(others) other saved secrets") }
        return names
    }
}
