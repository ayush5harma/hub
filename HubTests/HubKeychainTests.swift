import Foundation
import Security
import XCTest
import HubCore
@testable import Hub

/// The app's own keychain items: round trip, replace, delete, and the access group they land in.
final class HubKeychainTests: XCTestCase {
    /// Under this build's prefix, and marked so BackupAppTests passes over anything left behind.
    private func service(_ name: String) -> String { HubBuildConfig.keychainService("tests." + name) }

    /// Measured 2026-11-15: a simulator build made with CODE_SIGNING_ALLOWED=NO has no entitlements and
    /// every keychain call fails with errSecMissingEntitlement (-34018), named group or not. These
    /// tests then skip; an ad-hoc signed run (CODE_SIGN_IDENTITY=-) exercises them.
    private func keychain() throws -> HubKeychain {
        let probe = HubKeychain(service: service("probe"))
        do { try probe.write("x", account: "probe"); try probe.delete("probe") } catch HubKeychainError.status(errSecMissingEntitlement) {
            throw XCTSkip("Keychain needs a signed build (CODE_SIGNING_ALLOWED=NO gives -34018)")
        }
        let k = HubKeychain(service: service(UUID().uuidString))
        addTeardownBlock { try? k.delete("a"); try? k.delete("b"); try? k.delete("url"); try? k.delete("token") }
        return k
    }

    func testRoundTripReplaceAndDelete() throws {
        let k = try keychain()
        XCTAssertNil(try k.read("a"))
        try k.write("first", account: "a")
        XCTAssertEqual(try k.read("a"), "first")
        try k.write("second", account: "a")
        XCTAssertEqual(try k.read("a"), "second")
        try k.write("other", account: "b")
        try k.delete("a")
        XCTAssertNil(try k.read("a"))
        XCTAssertEqual(try k.read("b"), "other", "deleting one account leaves the others")
        try k.delete("a")
    }

    /// With a team the app names its own group. Without one there is no shared group, and Keychain's default
    /// is the app's own application identifier. Either way the widget cannot read the item.
    func testItemsAreFiledInTheAppsOwnGroupNotTheWidgetGroup() throws {
        let k = try keychain()
        try k.write("secret", account: "a")
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: k.service,
                                    kSecAttrAccount as String: "a", kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        let filed = try XCTUnwrap(attributes[kSecAttrAccessGroup as String] as? String)
        if let shared = HubBuildConfig.sharedKeychainGroup {
            let group = try XCTUnwrap(HubKeychain.appAccessGroup, "a build with a shared group names the app's own")
            XCTAssertNotEqual(group, shared)
            XCTAssertEqual(k.query("a")[kSecAttrAccessGroup as String] as? String, group)
            XCTAssertEqual(filed, group, "filed under the app's own group")
        } else {
            XCTAssertNil(HubKeychain.appAccessGroup)
            XCTAssertNil(k.query("a")[kSecAttrAccessGroup as String])
            XCTAssertTrue(filed.hasSuffix(try XCTUnwrap(Bundle.main.bundleIdentifier)), filed)
        }
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }

    /// With a shared group but no app group, Keychain would file items under the widget's.
    func testNoAppGroupRefusesEveryCallWhereAGroupIsShared() throws {
        let unpinned = HubKeychain(service: service("unpinned"), accessGroup: nil, allowsDefaultGroup: false)
        XCTAssertThrowsError(try unpinned.write("secret", account: "a")) { XCTAssertEqual($0 as? HubKeychainError, .noAppGroup) }
        XCTAssertThrowsError(try unpinned.read("a")) { XCTAssertEqual($0 as? HubKeychainError, .noAppGroup) }
        XCTAssertThrowsError(try unpinned.delete("a")) { XCTAssertEqual($0 as? HubKeychainError, .noAppGroup) }
        XCTAssertEqual(HubKeychain(service: service("unpinned")).allowsDefaultGroup, !HubBuildConfig.hasSharedGroup,
                       "the default group is used only where nothing is shared")
        let optedIn = HubKeychain(service: service("unpinned"), accessGroup: nil, allowsDefaultGroup: true)
        do { _ = try optedIn.read("a") } catch { XCTAssertNotEqual(error as? HubKeychainError, .noAppGroup, "a test may opt in") }
    }

    func testTheServiceNamesAreTheBuildsAndTheBackupKnowsThem() {
        XCTAssertEqual(BackupInventory.servicePrefix, HubBuildConfig.keychainServicePrefix)
        XCTAssertEqual(BackupInventory.dataFolderName, HubBuildConfig.dataFolderName)
        for (service, what) in [(HubKeychain.bridge.service, "bridge"), (HubKeychain.statementPasswords.service, "statement-password"),
                                (HubKeychain.ledger.service, "ledger"), (LedgerKeychain().keychain.service, "ledger"),
                                (BackupInventory.widgetService, "widget-snapshot"), (BackupInventory.undoService, "restore-undo")] {
            XCTAssertEqual(service, HubBuildConfig.keychainService(what))
        }
    }

    /// Without a shared group there is no widget: writing the summary does nothing and nothing is left in
    /// the app's own group for a later build to pick up.
    func testTheWidgetSummaryIsSharedOnlyWhereThereIsAGroupToShareItWith() throws {
        let section = HubSnapshot.Section(headline: "Example", detail: "Example")
        let snapshot = HubSnapshot(home: section, finance: section, health: section)
        do { try HubSnapshotStore.write(snapshot) } catch HubSnapshotError.keychain(errSecMissingEntitlement) {
            throw XCTSkip("Keychain needs a signed build")
        }
        let read = try HubSnapshotStore.read()
        XCTAssertEqual(read != nil, HubBuildConfig.hasSharedGroup)
    }

    /// A token opens the hub it was typed for. "Use this address instead" must not carry it elsewhere.
    @MainActor func testANewHubAddressDropsTheSavedToken() throws {
        let k = try keychain()
        try HubBridgeSettings.save(url: "https://hub.example", token: "tok", keychain: k)
        try HubBridgeSettings.save(url: "https://hub.example/", token: "", keychain: k)
        XCTAssertEqual(try k.read("token"), "tok", "the same address keeps it")
        try HubBridgeSettings.save(url: "https://elsewhere.example", token: nil, keychain: k)
        XCTAssertNil(try k.read("token"))
        XCTAssertEqual(HubBridgeSettings.load(keychain: k), .init(url: "https://elsewhere.example", hasToken: false))
        try HubBridgeSettings.save(url: "https://third.example", token: "new", keychain: k)
        XCTAssertEqual(try k.read("token"), "new")
    }

    @MainActor func testSettingsRefuseAnInsecureAddressBeforeTouchingTheKeychain() throws {
        let untouched = HubKeychain(service: service("never-written"))
        XCTAssertThrowsError(try HubBridgeSettings.save(url: "http://hub.example", token: "t", keychain: untouched)) {
            XCTAssertEqual($0 as? HubBridgeError, .insecureURL)
        }
        let k = try keychain()
        XCTAssertThrowsError(try HubBridgeSettings.save(url: "http://hub.example", token: "t", keychain: k))
        XCTAssertNil(try k.read("url"))
        XCTAssertNil(try k.read("token"))
        try HubBridgeSettings.save(url: "https://hub.example/", token: " tok ", keychain: k)
        XCTAssertEqual(HubBridgeSettings.load(keychain: k), .init(url: "https://hub.example", hasToken: true))
        try HubBridgeSettings.save(url: "https://hub.example", token: nil, keychain: k)
        XCTAssertEqual(try k.read("token"), "tok", "saving without a token keeps the saved one")
        try HubBridgeSettings.clear(keychain: k)
        XCTAssertEqual(HubBridgeSettings.load(keychain: k), .init(url: "", hasToken: false))
    }
}
