import Foundation
import Security
import HubCore

/// The app's UserDefaults domain, read as stored: launch arguments and registered defaults are not in it.
struct HubBackupSettings: BackupSettings, @unchecked Sendable {
    let defaults: UserDefaults
    let domain: String

    static var standard: HubBackupSettings {
        HubBackupSettings(defaults: .standard, domain: Bundle.main.bundleIdentifier ?? "")
    }

    func all() -> [String: Any] { defaults.persistentDomain(forName: domain) ?? [:] }
    func set(_ value: Any?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

/// Every item in the app's own Keychain group, listed from the Keychain itself rather than from a list
/// of services, so one added later is still backed up. The widget's shared group is never read.
struct HubBackupKeychain: BackupSecrets {
    var accessGroup: String? = HubKeychain.appAccessGroup
    /// Tests add one so they never touch the app's real items.
    var suffix = ""

    private func keychain(_ service: String) -> HubKeychain { HubKeychain(service: service + suffix, accessGroup: accessGroup) }

    func items() throws -> [BackupSecret] {
        // With a shared group but no app group nothing could have been saved (HubKeychain refuses). With no
        // shared group the items are in the default group, which a query naming none lists.
        if accessGroup == nil, HubBuildConfig.hasSharedGroup { return [] }
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrSynchronizable as String: false, kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitAll]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        // An unsigned simulator build has no Keychain at all.
        if status == errSecItemNotFound || status == errSecMissingEntitlement { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw HubKeychainError.status(status) }
        return try rows.compactMap { row in
            guard let full = row[kSecAttrService as String] as? String, full.hasSuffix(suffix),
                  let account = row[kSecAttrAccount as String] as? String else { return nil }
            let service = String(full.dropLast(suffix.count))
            if case .derived = BackupInventory.classify(service: service) { return nil }
            do {
                guard let value = try keychain(service).read(account) else { return nil }
                return BackupSecret(service: service, account: account, value: value)
            } catch HubKeychainError.unreadable where BackupInventory.classify(service: service) == .unclassified {
                return nil // something iOS filed there that is not text
            }
        }
    }

    func value(service: String, account: String) throws -> String? { try keychain(service).read(account) }
    func set(_ item: BackupSecret) throws { try keychain(item.service).write(item.value, account: item.account) }
    func remove(service: String, account: String) throws { try keychain(service).delete(account) }
}

/// For the UI tests' sandbox, which must not touch the simulator's Keychain.
private final class HubBackupMemorySecrets: BackupSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [[String]: String] = [:]
    func items() throws -> [BackupSecret] {
        lock.withLock {
            values.filter { BackupInventory.classify(service: $0.key[0]) == .backedUp }
                .map { BackupSecret(service: $0.key[0], account: $0.key[1], value: $0.value) }
        }
    }
    func value(service: String, account: String) throws -> String? { lock.withLock { values[[service, account]] } }
    func set(_ item: BackupSecret) throws { lock.withLock { values[[item.service, item.account]] = item.value } }
    func remove(service: String, account: String) throws { lock.withLock { values[[service, account]] = nil } }
}

/// Back up, restore and undo on this phone.
@MainActor enum HubBackupService {
    static let engine: BackupEngine = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let container = sandbox ?? library.deletingLastPathComponent()
        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map {
            ($0.name, container.appendingPathComponent($0.path, isDirectory: true))
        })
        let locations = BackupLocations(folders: folders, work: container.appendingPathComponent("Library/HubRestore", isDirectory: true))
        return BackupEngine(locations: locations, settings: HubBackupSettings.standard,
                            secrets: sandbox == nil ? HubBackupKeychain() : HubBackupMemorySecrets())
    }()

    /// Set when an interrupted restore could not be put back at launch.
    private(set) static var launchProblem: String?

    /// A DEBUG build launched with `-HubBackupSandbox <id>` keeps its plan, cards and backups in a
    /// temporary stand-in for the app container, so a UI test can wipe and restore it.
    nonisolated static var sandbox: URL? {
        #if DEBUG
        if let id = argument("-HubBackupSandbox") {
            return FileManager.default.temporaryDirectory.appendingPathComponent("sandbox-\(id)", isDirectory: true)
        }
        #endif
        return nil
    }

    /// The sandbox's plan and cards folder.
    nonisolated static var sandboxDataDirectory: URL? {
        sandbox?.appendingPathComponent("Library/Application Support/\(HubBuildConfig.dataFolderName)", isDirectory: true)
    }

    /// The UI tests' stand-in for the share sheet and the file picker (`-HubBackupFile <name>`).
    static var testFile: URL? {
        #if DEBUG
        if let name = argument("-HubBackupFile") { return FileManager.default.temporaryDirectory.appendingPathComponent(name + ".hubbackup") }
        #endif
        return nil
    }

    nonisolated private static func argument(_ flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count,
              arguments[i + 1].range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        return arguments[i + 1]
    }

    /// Before any store reads its file: put back an unfinished restore and clear leftovers.
    static func prepareLaunch() {
        #if DEBUG
        // Settings are the simulator's own, so a "freshly installed" test launch empties them too.
        if sandbox != nil, ProcessInfo.processInfo.arguments.contains("-HubBackupWipe") {
            UserDefaults.standard.removePersistentDomain(forName: HubBackupSettings.standard.domain)
        }
        #endif
        do { try engine.recoverIfInterrupted() } catch {
            launchProblem = "A restore that was interrupted could not be put back: \(error.localizedDescription)"
        }
        let work = engine.locations.work
        for name in (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
        where name.hasPrefix("capture-") || name.hasPrefix("partial-") || name == "incoming" {
            try? FileManager.default.removeItem(at: work.appendingPathComponent(name))
        }
        // Backups already shared, and files picked for a restore, are not left lying about.
        let temporary = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        where name.hasSuffix(".hubbackup") && (name.hasPrefix("Hub backup ") || name == "picked.hubbackup") {
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        removeLeftovers(temporary: temporary,
                        data: sandboxDataDirectory ?? support.appendingPathComponent(HubBuildConfig.dataFolderName, isDirectory: true))
    }

    /// The plan and report exports are plain files left in tmp after sharing, and each import or reset
    /// keeps a copy of the plan that every later backup would carry. At launch nothing is being shared,
    /// so the exports go and the newest copy of each kind stays.
    static func removeLeftovers(temporary: URL, data: URL) {
        let files = FileManager.default
        func contents(_ folder: URL) -> [URL] {
            (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey])) ?? []
        }
        for url in contents(temporary)
        where ["json", "txt"].contains(url.pathExtension) && (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            try? files.removeItem(at: url)
        }
        // Profile folders written for Files: the same data, unencrypted.
        for url in contents(temporary) where url.lastPathComponent.hasPrefix(HubProfileExport.workPrefix) {
            try? files.removeItem(at: url)
        }
        func written(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        for prefix in ["before-import-", "before-reset-"] {
            let copies = contents(data).filter { $0.lastPathComponent.hasPrefix(prefix) }.sorted { written($0) > written($1) }
            for url in copies.dropFirst() { try? files.removeItem(at: url) }
        }
    }

    /// Whether the first screen should ask about a backup: nothing saved here and nothing ever shown.
    static func offersRestore(hasSavedPlan: Bool, defaults: UserDefaults = .standard,
                              arguments: [String] = ProcessInfo.processInfo.arguments,
                              underTest: Bool = NSClassFromString("XCTestCase") != nil) -> Bool {
        #if DEBUG
        if arguments.contains("-HubShowRestoreOffer") { return true }
        // Every other test or tour launch passes a -Hub argument and expects the app itself.
        if underTest || arguments.contains(where: { $0.hasPrefix("-Hub") }) { return false }
        #endif
        return !hasSavedPlan && [restoreOfferedKey, HubWhatsNew.seenKey, HubOnboarding.seenKey]
            .allSatisfy { defaults.object(forKey: $0) == nil }
    }

    static let restoreOfferedKey = "hub.backup.restoreOffered"

    static func makeBackup(password: String?) async throws -> URL {
        PlanStore.shared.saveBeforeBackup()
        CardsStore.shared.saveBeforeBackup()
        let engine = engine
        let capture = try engine.capture(bundled: BundledDocuments.bundled)
        let now = Date()
        let url = testFile ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("Hub backup \(HealthEngine.dateString(now)).hubbackup")
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        try await Task.detached {
            _ = try engine.pack(capture, to: url, password: password, createdAt: now, appVersion: version, appBuild: build)
        }.value
        return url
    }

    /// Copies the picked file in, so it outlives the picker's permission. Coordinated, so a file still
    /// in iCloud Drive is downloaded first.
    static func take(_ picked: URL) throws -> URL {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("picked.hubbackup")
        try? FileManager.default.removeItem(at: copy)
        var coordination: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: picked, error: &coordination) { url in
            do { try FileManager.default.copyItem(at: url, to: copy) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }
        return copy
    }

    static func open(_ url: URL, password: String?) async throws -> BackupContents {
        let engine = engine
        return try await Task.detached { try engine.open(url, password: password) }.value
    }

    static func restore(_ contents: BackupContents, accepting: Set<BackupAddressChange.Connection>) throws {
        try engine.restore(contents, accepting: accepting)
        engine.dropBundledCopies(BundledDocuments.bundled)
        UserDefaults.standard.set(contents.header.createdAt, forKey: BackupInventory.lastBackupKey)
        reloadApp()
    }

    static func undoRestore() throws {
        try engine.undoRestore()
        reloadApp()
    }

    /// The stores hold the old data in memory and would save it over the restored files. What is made
    /// from the data (widget, linked reminder ticks, Siri's names) is made again. Reminders and calendar
    /// events are left alone: Apple keeps them. The plan coming back holds nothing agreed with them
    /// (`AppleSync.kept`), so where the two differ Hub says so and changes neither.
    private static func reloadApp() {
        PlanStore.shared.reload()
        CardsStore.shared.reload()
        ResumeStore.shared.reload()
        AppUpdateModel.shared.reload()
        LedgerModel.shared.secretsChanged()
        LinkedReminderStore.shared.refresh(tasks: PlanStore.shared.data.tasks)
        PlanStore.shared.publishWidget()
        HubShortcuts.updateAppShortcutParameters()
    }
}
