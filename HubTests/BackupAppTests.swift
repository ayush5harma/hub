import Foundation
import Security
import UIKit
import XCTest
import HubCore
@testable import Hub

/// Backup against the real app: its container, its UserDefaults, its stores and the phone's Keychain.
/// Core's BackupTests covers the file format and the restore mechanics.
@MainActor final class BackupAppTests: XCTestCase {
    /// HubKeychainTests and the round trip below file items under made-up services.
    private let testServices = ".tests."

    /// Everything on the phone the inventory has no answer for.
    private func unclassified() -> [String] {
        let container = URL(fileURLWithPath: NSHomeDirectory())
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(atPath: container.path)
        while let path = enumerator?.nextObject() as? String {
            guard enumerator?.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
            if BackupInventory.classify(containerPath: path) == .unclassified { found.append("file " + path) }
        }
        for key in HubBackupSettings.standard.all().keys where BackupInventory.classify(settingsKey: key) == .unclassified {
            found.append("setting " + key)
        }
        // Without a shared group the app's items are in its default group, which a query naming none lists.
        if HubKeychain.appAccessGroup != nil || !HubBuildConfig.hasSharedGroup {
            var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
            if let group = HubKeychain.appAccessGroup { query[kSecAttrAccessGroup as String] = group }
            var result: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let rows = result as? [[String: Any]] {
                for service in rows.compactMap({ $0[kSecAttrService as String] as? String })
                where !service.contains(testServices) && !service.hasSuffix(".tests.probe")
                    && BackupInventory.classify(service: service) == .unclassified {
                    found.append("keychain " + service)
                }
            }
        }
        return found.sorted()
    }

    /// A failure here means a feature writes somewhere a backup does not know about: name it in
    /// BackupInventory as backed up or derived. Best run after the UI tests, on the same simulator.
    func testEverythingOnThePhoneIsClassified() {
        PlanStore.shared.save()
        XCTAssertEqual(unclassified(), [])
    }

    func testAnUnknownFileOrSettingIsCaught() throws {
        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/BackupTestStore")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("state.json"))
        UserDefaults.standard.set(true, forKey: "hub.backupTest.unknown")
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults.standard.removeObject(forKey: "hub.backupTest.unknown")
        }
        XCTAssertTrue(unclassified().contains("file Library/BackupTestStore/state.json"))
        XCTAssertTrue(unclassified().contains("setting hub.backupTest.unknown"))
    }

    func testRealStoresSettingsAndKeychainSurviveAWipe() async throws {
        try await roundTrip(password: "a long password")
        try await roundTrip(password: nil)
    }

    /// Nothing kept in the Keychain, so this runs on an unsigned build too.
    private struct NoSecrets: BackupSecrets {
        func items() throws -> [BackupSecret] { [] }
        func value(service: String, account: String) throws -> String? { nil }
        func set(_ item: BackupSecret) throws {}
        func remove(service: String, account: String) throws {}
    }

    /// What can be typed on Home since 3.8, an item's own price and option and a photo kept as a PDF,
    /// comes back from a backup after a reinstall, and through the plan's own export and import.
    func testTypedMoveInFiguresAndAPhotoDocumentSurviveBackupAndExport() throws {
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-home-\(id)", isDirectory: true)
        let suite = "hub.backup.tests.\(id)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
        let engine = BackupEngine(locations: .init(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                                  settings: HubBackupSettings(defaults: defaults, domain: suite), secrets: NoSecrets())
        let data = root.appendingPathComponent("Library/Application Support/\(HubBuildConfig.dataFolderName)")

        let store = PlanStore(directory: data)
        store.data.moveIn = MoveInPlan(month: "2027-01", items: [
            MoveInItem(id: "lamp", category: "Lamp", title: "Lamp", options: [MoveInOption(id: "o1", name: "Shop lamp", priceINR: 900)],
                       priceINR: 850),
        ])
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 300)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 300))
        }
        try store.saveHomeDocument(HomeDocument(id: "doc-photo", title: "Receipt", location: "Home file", status: .reported),
                                   picked: PickedPDF(photo: picture, named: "receipt.jpg"), today: "2026-12-29")
        let moveIn = store.data.moveIn
        let documents = store.data.homeStatus?.documents
        let file = try XCTUnwrap(documents?.first { $0.id == "doc-photo" }?.bundledFile)
        let copy = store.documentsDirectory.appendingPathComponent(file)
        let bytes = try Data(contentsOf: copy)

        let backup = root.appendingPathComponent("out.hubbackup")
        try engine.pack(engine.capture(), to: backup, password: nil, createdAt: Date(), appVersion: "3.9", appBuild: "1")
        try FileManager.default.removeItem(at: data)
        try engine.restore(engine.open(backup, password: nil), accepting: [])

        let restored = PlanStore(directory: data)
        XCTAssertEqual(restored.data.moveIn, moveIn)
        XCTAssertEqual(restored.data.homeStatus?.documents, documents)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)

        let exported = try restored.exportPlan()
        restored.data.moveIn = nil
        try restored.importPlan(from: exported)
        XCTAssertEqual(restored.data.moveIn, moveIn)
        XCTAssertEqual(restored.data.homeStatus?.documents, documents)
    }

    private func roundTrip(password: String?) async throws {
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-app-\(id)", isDirectory: true)
        let suite = "hub.backup.tests.\(id)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let keychain = HubBackupKeychain(suffix: testServices + id)
        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
        let engine = BackupEngine(locations: .init(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                                  settings: HubBackupSettings(defaults: defaults, domain: suite), secrets: keychain)
        let services = [(BackupInventory.bridgeService, "url"), (BackupInventory.bridgeService, "token"),
                        (BackupInventory.ledgerService, "url"), (BackupInventory.ledgerService, "key"),
                        (BackupInventory.statementService, "card-1")]
        defer {
            for item in (try? keychain.items()) ?? [] { try? keychain.remove(service: item.service, account: item.account) }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        do {
            for (service, account) in services {
                try keychain.set(BackupSecret(service: service, account: account, value: "\(account) value"))
            }
        } catch HubKeychainError.status(errSecMissingEntitlement) {
            throw XCTSkip("Keychain needs a signed build")
        }

        let data = root.appendingPathComponent("Library/Application Support/\(HubBuildConfig.dataFolderName)")
        let store = PlanStore(directory: data)
        store.data.generalNotes = "Kept \(id)"
        var sprint = HealthWorkspace()
        sprint.removedCheckpointIDs = ["removed \(id)"]
        sprint.retiredCycleIDs = ["retired \(id)"]
        store.data.healthWorkspace = sprint
        store.data.appliedPatches = [AppliedPatch(id: "group-\(id)", result: .applied, date: "2026-12-25")]
        let cards = CardsStore(directory: data)
        try cards.setMaskTerms(["masked \(id)"])
        let photo = data.appendingPathComponent("Photos/one.jpg")
        try FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<4_000).map { UInt8(truncatingIfNeeded: $0) }).write(to: photo)
        defaults.set("Test Person", forKey: "hub.profile.name")
        defaults.set("cards,loan", forKey: "hub.summary.pins")
        defaults.set(true, forKey: "howToOpen-abc")
        defaults.set("2026-12-24", forKey: "hub.loanRate.lastAutomaticLookup")

        func files() throws -> [String: Data] {
            var result: [String: Data] = [:]
            let enumerator = FileManager.default.enumerator(atPath: data.path)
            while let path = enumerator?.nextObject() as? String {
                if enumerator?.fileAttributes?[.type] as? FileAttributeType == .typeRegular {
                    result[path] = try Data(contentsOf: data.appendingPathComponent(path))
                }
            }
            return result
        }
        let filesBefore = try files()
        let settingsBefore = try XCTUnwrap(defaults.persistentDomain(forName: suite)) as NSDictionary
        let secretsBefore = Set(try keychain.items())
        XCTAssertEqual(secretsBefore.count, services.count)

        let file = root.appendingPathComponent("out.hubbackup")
        try engine.pack(engine.capture(), to: file, password: password, createdAt: Date(), appVersion: "3.2", appBuild: "43")

        // As after a reinstall: nothing left.
        try FileManager.default.removeItem(at: data)
        defaults.removePersistentDomain(forName: suite)
        for item in secretsBefore { try keychain.remove(service: item.service, account: item.account) }
        let fresh = PlanStore(directory: data)
        XCTAssertNotEqual(fresh.data.generalNotes, "Kept \(id)")

        try engine.restore(engine.open(file, password: password), accepting: Set(BackupAddressChange.Connection.allCases))
        XCTAssertEqual(try files(), filesBefore)
        XCTAssertEqual(defaults.persistentDomain(forName: suite) as NSDictionary?, settingsBefore)
        let expected = password == nil ? secretsBefore.filter { $0.account == "url" } : secretsBefore
        XCTAssertEqual(Set(try keychain.items()), expected)

        // The running stores take the restored files, and keep them on their next save.
        fresh.reload()
        XCTAssertEqual(fresh.data.generalNotes, "Kept \(id)")
        XCTAssertEqual(fresh.data.healthWorkspace, sprint)
        XCTAssertEqual(fresh.data.appliedPatches, store.data.appliedPatches, "nothing may run again")
        fresh.save()
        XCTAssertEqual(PlanStore(directory: data).data.generalNotes, "Kept \(id)")
        let reloadedCards = CardsStore(directory: root.appendingPathComponent("empty"))
        XCTAssertNotEqual(reloadedCards.workspace.maskTerms, ["masked \(id)"])
        XCTAssertEqual(CardsStore(directory: data).workspace.maskTerms, ["masked \(id)"])
        try engine.undoRestore()
    }

    /// What a sideloaded or team-less build does: no group is named anywhere, and the token still saves,
    /// travels in an encrypted backup and comes back.
    func testADefaultGroupBuildSavesBacksUpAndRestoresTheHubToken() throws {
        try XCTSkipIf(HubBuildConfig.hasSharedGroup, "this build has a team and names its groups")
        let id = UUID().uuidString, suffix = testServices + id
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-token-\(id)", isDirectory: true)
        let suite = "hub.backup.tests.\(id)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let hub = HubKeychain(service: BackupInventory.bridgeService + suffix)
        let secrets = HubBackupKeychain(suffix: suffix)
        XCTAssertNil(secrets.accessGroup)
        defer {
            try? hub.delete("url"); try? hub.delete("token")
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        do { try HubBridgeSettings.save(url: "https://hub.example", token: "a token", keychain: hub) }
        catch HubKeychainError.status(errSecMissingEntitlement) { throw XCTSkip("Keychain needs a signed build") }
        XCTAssertEqual(Set(try secrets.items().map(\.account)), ["url", "token"], "a backup lists them with no group")

        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
        let engine = BackupEngine(locations: .init(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                                  settings: HubBackupSettings(defaults: defaults, domain: suite), secrets: secrets)
        let file = root.appendingPathComponent("out.hubbackup")
        try engine.pack(engine.capture(), to: file, password: "a long password", createdAt: Date(), appVersion: "3.2", appBuild: "45")
        try HubBridgeSettings.clear(keychain: hub)
        XCTAssertNil(try hub.read("token"))

        try engine.restore(engine.open(file, password: "a long password"), accepting: [.bridge])
        XCTAssertEqual(try hub.read("token"), "a token")
        XCTAssertEqual(try hub.read("url"), "https://hub.example")
    }

    /// Plain exports are readable by anything that gets hold of them, and every import and reset leaves a
    /// copy of the plan that each later backup would carry.
    func testLaunchRemovesPlainExportsAndKeepsOneSafetyCopyOfEachKind() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("leftovers-\(UUID().uuidString)", isDirectory: true)
        let temporary = root.appendingPathComponent("tmp"), data = root.appendingPathComponent("data")
        for folder in [temporary.appendingPathComponent("plan-run"), data] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ url: URL, age: TimeInterval = 0) throws {
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        for name in ["Private-Plan.json", "Meeting-Report.txt", "Pending-Import.json", "clip.mov", "plan-run/plan.json"] {
            try write(temporary.appendingPathComponent(name))
        }
        try write(data.appendingPathComponent("before-import-old.json"), age: 200)
        try write(data.appendingPathComponent("before-import-new.json"), age: 100)
        try write(data.appendingPathComponent("before-import-older.json"), age: 300)
        try write(data.appendingPathComponent("before-reset-only.json"), age: 400)
        for name in ["plan.json", "unreadable-1.json", "cards.json"] { try write(data.appendingPathComponent(name), age: 500) }

        HubBackupService.removeLeftovers(temporary: temporary, data: data)

        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: temporary.path)), ["clip.mov", "plan-run"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: temporary.appendingPathComponent("plan-run/plan.json").path))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: data.path)),
                       ["before-import-new.json", "before-reset-only.json", "plan.json", "unreadable-1.json", "cards.json"])
    }

    func testOnlyAFreshInstallIsAskedAboutABackup() throws {
        let suite = "hub.backup.tests.offer.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func offers(saved: Bool, _ arguments: [String] = []) -> Bool {
            HubBackupService.offersRestore(hasSavedPlan: saved, defaults: defaults, arguments: arguments, underTest: false)
        }
        XCTAssertTrue(offers(saved: false))
        XCTAssertFalse(offers(saved: true), "an update keeps the owner's plan")
        XCTAssertFalse(offers(saved: false, ["-HubDemoRich"]))
        XCTAssertTrue(offers(saved: false, ["-HubShowRestoreOffer"]))
        defaults.set("3.2", forKey: HubWhatsNew.seenKey)
        XCTAssertFalse(offers(saved: false), "Hub has been opened before")
        defaults.removeObject(forKey: HubWhatsNew.seenKey)
        defaults.set(true, forKey: HubBackupService.restoreOfferedKey)
        XCTAssertFalse(offers(saved: false), "Start fresh was chosen")
    }

    func testTheSettingsKeysTheAppUsesAreNamed() {
        for key in [HubMonogram.nameKey, HubWhatsNew.seenKey, HubOnboarding.seenKey,
                    HubBackupService.restoreOfferedKey] {
            XCTAssertEqual(BackupInventory.classify(settingsKey: key), .backedUp, key)
        }
        for service in [HubKeychain.bridge.service, HubKeychain.statementPasswords.service, LedgerKeychain().keychain.service] {
            XCTAssertEqual(BackupInventory.classify(service: service), .backedUp, service)
        }
    }
}
