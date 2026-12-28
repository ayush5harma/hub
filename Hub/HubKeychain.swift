import Foundation
import Security
import HubCore

/// Generic-password items in the app's OWN keychain access group: the hub URL and app token, and
/// statement passwords per card.
///
/// Where the build shares a group with a widget, the app's own group is pinned on every query. The
/// app's entitlements list the widget's shared
/// group in keychain-access-groups, and Keychain files an item that names no group under the first
/// entry of that list, so an unpinned item would land where the widget extension can read it. The
/// application identifier is always one of the app's groups and is never shared with the widget.
/// Items are this-device-only and readable only while the phone is unlocked.
struct HubKeychain: Sendable {
    let service: String
    let accessGroup: String?
    /// Lets a nil `accessGroup` fall back to Keychain's default group: true only in a build that shares no
    /// group with a widget, where the default is the app's own.
    let allowsDefaultGroup: Bool

    static let bridge = HubKeychain(service: HubBuildConfig.keychainService("bridge"))
    static let ledger = HubKeychain(service: HubBuildConfig.keychainService("ledger"))
    static let statementPasswords = HubKeychain(service: HubBuildConfig.keychainService("statement-password"))

    init(service: String, accessGroup: String? = HubKeychain.appAccessGroup,
         allowsDefaultGroup: Bool = !HubBuildConfig.hasSharedGroup) {
        self.service = service
        self.accessGroup = accessGroup
        self.allowsDefaultGroup = allowsDefaultGroup
    }

    /// From Info.plist (HubAppKeychainAccessGroup = the app's application identifier). nil in a build with
    /// no team (a sideloaded copy, the public build), which shares nothing and uses the default group; nil
    /// beside a shared group means the setting did not expand, and reads and writes are then refused.
    static let appAccessGroup: String? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "HubAppKeychainAccessGroup") as? String,
              !group.isEmpty, !group.contains("$(") else { return nil }
        return group
    }()

    func query(_ account: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecAttrSynchronizable as String: false]
        if let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
        return q
    }

    /// The query, or `noAppGroup` when the app's own group is not known but one is shared: Keychain's
    /// default is then the first group in the entitlements, which is the group the widget shares, so a
    /// token or a statement password filed there would be readable by the widget extension.
    private func checkedQuery(_ account: String) throws -> [String: Any] {
        guard accessGroup != nil || allowsDefaultGroup else { throw HubKeychainError.noAppGroup }
        return query(account)
    }

    func read(_ account: String) throws -> String? {
        var lookup = try checkedQuery(account)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw HubKeychainError.status(status) }
        guard let bytes = result as? Data, let text = String(data: bytes, encoding: .utf8) else { throw HubKeychainError.unreadable }
        return text
    }

    func write(_ value: String, account: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var item = try checkedQuery(account)
        let updated = SecItemUpdate(item as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw HubKeychainError.status(updated) }
        attributes.forEach { item[$0.key] = $0.value }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw HubKeychainError.status(added) }
    }

    func delete(_ account: String) throws {
        let lookup = try checkedQuery(account)
        let status = SecItemDelete(lookup as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HubKeychainError.status(status) }
    }
}

enum HubKeychainError: LocalizedError, Equatable {
    case status(OSStatus)
    case unreadable
    case noAppGroup

    var errorDescription: String? {
        switch self {
        case .status(errSecMissingEntitlement):
            "This build cannot use the keychain (it is unsigned). Use a signed build to save the hub token or a statement password."
        case .status(let status): "The \(HubDevice.phone)'s keychain refused the request (\(status))."
        case .unreadable: "A keychain item could not be read."
        case .noAppGroup:
            "This build does not name the app's own keychain group, so Hub will not save or read the hub token or statement passwords: without it they could land where the widget can read them."
        }
    }
}
