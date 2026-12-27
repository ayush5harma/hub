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

    /// "owner/repository" whose releases are offered as updates, or nil in a build that looks for none.
    public static let updateRepository: String? =
        updateRepository(plist: Bundle.main.object(forInfoDictionaryKey: "HubUpdateRepository") as? String)

    /// Info.plist carries the build setting HUB_UPDATE_REPOSITORY: the published repository in the public
    /// project, and in a build of your own nothing, unless build.json's updateRepository names one. An empty
    /// value turns the check off, which is why `text` is not used here; a plist without the key (not one this
    /// project builds) means the published repository.
    static func updateRepository(plist value: String?) -> String? {
        guard let value, !value.contains("$(") else { return "ayush5harma/hub" }
        return value.isEmpty ? nil : value
    }

    public static func keychainService(_ what: String) -> String { "\(keychainServicePrefix).Hub.\(what).v1" }
}
