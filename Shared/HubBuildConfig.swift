import Foundation

/// The names a build decides, read from Info.plist so the source carries nobody's own: the data folder under
/// Application Support, the prefix of the Keychain service names, and whether the app shares a Keychain group
/// with its widget. A value that did not expand ("$(...)") counts as absent.
public enum HubBuildConfig {
    private static func text(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// Folder under Application Support that holds plan.json and everything beside it.
    public static let dataFolderName: String = text("HubDataFolder") ?? "Hub"

    /// Keychain services are named "<prefix>.Hub.<what>.v1".
    public static let keychainServicePrefix: String = text("HubKeychainServicePrefix") ?? "hub"

    /// The Keychain group the app and its widget both carry, or nil in a build without one (a sideloaded copy,
    /// a build with no team): the widget then has nothing to read and the app uses its own default group.
    public static let sharedKeychainGroup: String? = text("HubSharedKeychainAccessGroup")

    public static var hasSharedGroup: Bool { sharedKeychainGroup != nil }

    public static func keychainService(_ what: String) -> String { "\(keychainServicePrefix).Hub.\(what).v1" }
}
