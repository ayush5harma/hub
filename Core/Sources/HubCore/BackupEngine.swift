import CryptoKit
import Foundation

public struct BackupSecret: Codable, Equatable, Hashable, Sendable {
    public var service: String
    public var account: String
    public var value: String
    public init(service: String, account: String, value: String) {
        self.service = service; self.account = account; self.value = value
    }
}

/// The app's UserDefaults domain.
public protocol BackupSettings: Sendable {
    func all() -> [String: Any]
    /// nil removes the key.
    func set(_ value: Any?, forKey key: String)
}

/// The app's Keychain items.
public protocol BackupSecrets: Sendable {
    /// Every item that is not derived (BackupInventory).
    func items() throws -> [BackupSecret]
    func value(service: String, account: String) throws -> String?
    func set(_ item: BackupSecret) throws
    func remove(service: String, account: String) throws
}

public struct BackupLocations: Sendable {
    public var container: [String: URL]
    /// Staging and the undo copy; outside every backed-up folder.
    public var work: URL
    /// - Parameter folders: where each of BackupInventory.folders is, by name.
    public init(folders: [String: URL], work: URL) { container = folders; self.work = work }
}

/// What was on the phone at the moment of export: files cloned aside, so later saves cannot tear it.
public struct BackupCapture: Sendable {
    public let folder: URL
    let settings: Data
    let secrets: [BackupSecret]
}

/// A backup that opened and passed every check, unpacked and ready to restore.
public struct BackupContents: Sendable {
    public let header: BackupHeader
    public let manifest: BackupManifest
    let folder: URL
    let settings: Data
    let secrets: [BackupSecret]
}

/// A connection a restore would point somewhere else than this phone does now, or somewhere when it
/// points nowhere.
public struct BackupAddressChange: Identifiable, Equatable, Sendable {
    public enum Connection: String, CaseIterable, Sendable { case bridge, ledger }
    public let connection: Connection
    public let current: String?
    public let incoming: String
    public var id: Connection { connection }

    public var currentName: String? { current.map { Self.name($0, beside: incoming) } }
    public var incomingName: String { Self.name(incoming, beside: current) }

    /// The server a request would reach, in its encoded form, so a look-alike letter shows as "xn--".
    private static func host(_ address: String) -> String? {
        guard let parts = URLComponents(string: address), let host = parts.encodedHost, !host.isEmpty else { return nil }
        let scheme = parts.scheme?.lowercased() == "https" ? "" : "\(parts.scheme?.lowercased() ?? "")://"
        return scheme + host.lowercased() + (parts.port.map { ":\($0)" } ?? "")
    }

    /// Every shared sheet is on script.google.com, so an address also shows how it ends, unless the one beside
    /// it is on another host. With nothing connected the end is all that tells a sheet from someone else's.
    private static func name(_ address: String, beside other: String?) -> String {
        guard let name = host(address), let parts = URLComponents(string: address) else { return "an address Hub cannot read" }
        let rest = parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        if rest.isEmpty || rest == "/" { return name }
        if let other, host(other) != name { return name }
        return "\(name) (ending \(rest.suffix(24)))"
    }
}

/// Makes, opens and restores backups. Restoring is all or nothing: everything is unpacked and checked
/// first, the current data is moved aside, and a journal lets an interrupted swap be put back at the
/// next launch.
public struct BackupEngine: Sendable {
    public let locations: BackupLocations
    let settings: any BackupSettings
    public let secrets: any BackupSecrets
    var iterations: Int
    /// This build's data folder; a test stands in for a build that uses another.
    var dataFolder = BackupInventory.dataFolderName
    /// Tests make a restore fail part way here.
    var interrupt: (@Sendable (String) throws -> Void)?

    public init(locations: BackupLocations, settings: any BackupSettings, secrets: any BackupSecrets) {
        self.locations = locations; self.settings = settings; self.secrets = secrets
        iterations = BackupFormat.defaultIterations
    }

    private var files: FileManager { .default }
    private var work: URL { locations.work }
    private var undoFolder: URL { work.appendingPathComponent("undo", isDirectory: true) }
    private var earlierUndo: URL { work.appendingPathComponent("undo.earlier", isDirectory: true) }
    private var journal: URL { work.appendingPathComponent("journal") }
    private static var protection: [FileAttributeKey: Any] { [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication] }

    private func folder(_ url: URL) throws {
        try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: Self.protection)
    }

    private func children(_ url: URL) throws -> [URL] {
        guard files.fileExists(atPath: url.path) else { return [] }
        return try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
    }

    /// Every file below `url`, as sorted paths relative to it.
    static func filePaths(under url: URL) -> [String] {
        let found = FileManager.default.enumerator(atPath: url.path)?.compactMap { $0 as? String } ?? []
        return found.filter { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.appendingPathComponent(path).path, isDirectory: &directory) && !directory.boolValue
        }.sorted()
    }

    private func backedUpSettings() -> [String: Any] {
        settings.all().filter { key, _ in
            if case .derived = BackupInventory.classify(settingsKey: key) { return false }
            return true
        }
    }

    private static func plist(_ values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    private static func values(_ plist: Data) throws -> [String: Any] {
        guard let values = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] else {
            throw BackupError.damaged
        }
        return values
    }

    // MARK: making a backup

    /// Call on the thread that writes the data: it is quick, since APFS clones the files.
    /// `bundled` finds a file a build keeps inside itself (BundledFiles); the capture takes those along.
    public func capture(bundled: (String) -> URL? = { _ in nil }) throws -> BackupCapture {
        let target = work.appendingPathComponent("capture-\(UUID().uuidString)", isDirectory: true)
        try folder(target)
        for (name, url) in locations.container where files.fileExists(atPath: url.path) {
            try files.copyItem(at: url, to: target.appendingPathComponent(name, isDirectory: true))
        }
        let data = target.appendingPathComponent("ApplicationSupport/" + dataFolder, isDirectory: true)
        if files.fileExists(atPath: data.path) { try BundledFiles.add(to: data, bundled: bundled) }
        return BackupCapture(folder: target, settings: try Self.plist(backedUpSettings()), secrets: try secrets.items())
    }

    /// After `restore`: see `BundledFiles.removeCopies`.
    public func dropBundledCopies(_ bundled: (String) -> URL?) {
        guard let support = locations.container.first(where: { $0.0 == "ApplicationSupport" })?.1 else { return }
        BundledFiles.removeCopies(in: support.appendingPathComponent(dataFolder, isDirectory: true), bundled: bundled)
    }

    /// Writes the capture to `destination` and removes it. Without a password the file holds everything
    /// except the secrets.
    @discardableResult
    public func pack(_ capture: BackupCapture, to destination: URL, password: String?, createdAt: Date,
                     appVersion: String, appBuild: String) throws -> BackupManifest {
        defer { try? files.removeItem(at: capture.folder) }
        let password = password.flatMap { $0.isEmpty ? nil : $0 }
        var header = BackupHeader(createdAt: ISO8601DateFormatter().string(from: createdAt), appVersion: appVersion, appBuild: appBuild)
        if password != nil {
            var random = SystemRandomNumberGenerator()
            let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
            header.encryption = .init(iterations: iterations, salt: salt)
        }
        let kept = capture.secrets.filter {
            password != nil || !BackupInventory.isSecret(service: $0.service, account: $0.account)
        }.sorted { ($0.service, $0.account) < ($1.service, $1.account) }

        let extras = [("@settings", capture.settings), ("@keychain", try JSONEncoder().encode(kept))]
        var entries = extras.map { path, data in
            BackupManifest.Entry(path: path, size: data.count, sha256: BackupFormat.hex(SHA256.hash(data: data)))
        }
        let paths = Self.filePaths(under: capture.folder)
        for path in paths {
            let digest = try Self.digest(capture.folder.appendingPathComponent(path))
            entries.append(.init(path: path, size: digest.size, sha256: digest.sha256))
        }
        let manifest = BackupManifest(entries: entries, counts: Self.counts(in: capture.folder.appendingPathComponent("ApplicationSupport")),
                                      leftOut: password == nil ? BackupInventory.leftOutNames(capture.secrets) : [])

        let partial = work.appendingPathComponent("partial-\(UUID().uuidString)")
        defer { try? files.removeItem(at: partial) }
        let writer = try BackupWriter(url: partial, header: header, password: password)
        let encoded = try JSONEncoder().encode(manifest)
        try writer.write(BackupFormat.bytes(UInt32(encoded.count)) + encoded)
        for (_, data) in extras { try writer.write(data) }
        for (path, entry) in zip(paths, entries.dropFirst(extras.count)) {
            var hash = SHA256(), size = 0
            try Self.pieces(of: capture.folder.appendingPathComponent(path)) { data in
                hash.update(data: data); size += data.count
                try writer.write(data)
            }
            guard size == entry.size, BackupFormat.hex(hash.finalize()) == entry.sha256 else {
                throw BackupError.changedWhileReading(path)
            }
        }
        try writer.finish()
        try? files.removeItem(at: destination)
        try files.moveItem(at: partial, to: destination)
        return manifest
    }

    /// A file a piece at a time. Each piece gets its own autorelease pool: a background task drains
    /// none until it ends, so a long video would otherwise pile up in memory.
    private static func pieces(of url: URL, _ body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: BackupFormat.chunkSize), !data.isEmpty else { return false }
            try body(data)
            return true
        }) {}
    }

    private static func digest(_ url: URL) throws -> (size: Int, sha256: String) {
        var hash = SHA256(), size = 0
        try pieces(of: url) { hash.update(data: $0); size += $0.count }
        return (size, BackupFormat.hex(hash.finalize()))
    }

    /// What the owner would recognise, read from an Application Support folder.
    public static func counts(in support: URL) -> [BackupManifest.Count] {
        let hub = support.appendingPathComponent(BackupInventory.dataFolderName)
        func decode<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
            (try? Data(contentsOf: hub.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        let plan = (try? Data(contentsOf: hub.appendingPathComponent("plan.json"))).flatMap { try? PlanData.read($0).plan }
        let cards = decode(CardsWorkspace.self, "cards.json")
        let all = [
            ("To-dos", plan?.tasks.filter { !$0.isRetired }.count ?? 0),
            ("Money events", plan?.financeWorkspace?.roadmap?.events.count ?? 0),
            ("Repairs", plan?.snags.count ?? 0),
            ("Cards", cards?.profiles.count ?? 0),
            ("Card transactions", cards?.transactions.count ?? 0),
            ("Photos", filePaths(under: hub.appendingPathComponent("Photos")).count),
            ("Videos", filePaths(under: hub.appendingPathComponent("Media")).count),
            ("PDFs", filePaths(under: hub.appendingPathComponent("Documents")).count { $0.lowercased().hasSuffix(".pdf") }),
        ]
        return all.filter { $0.1 > 0 }.map { BackupManifest.Count(name: $0.0, count: $0.1) }
    }

    // MARK: opening

    /// Unpacks into staging and checks everything. Changes nothing the app reads.
    public func open(_ url: URL, password: String?) throws -> BackupContents {
        let staging = work.appendingPathComponent("incoming", isDirectory: true)
        try? files.removeItem(at: staging)
        do {
            let reader = try BackupReader(url: url, password: password)
            let length = BackupFormat.number(try reader.read(4))
            guard length > 0, length <= 32 << 20,
                  let manifest = try? JSONDecoder().decode(BackupManifest.self, from: try reader.read(length)) else {
                throw BackupError.damaged
            }
            guard Set(manifest.entries.map(\.path)).count == manifest.entries.count else { throw BackupError.damaged }
            try folder(staging)
            var extras: [String: Data] = [:]
            for entry in manifest.entries {
                guard entry.size >= 0 else { throw BackupError.damaged }
                var hash = SHA256(), left = entry.size
                if entry.path.hasPrefix("@") {
                    guard entry.size <= 32 << 20 else { throw BackupError.damaged }
                    let data = try reader.read(entry.size)
                    hash.update(data: data)
                    extras[entry.path] = data
                } else {
                    let target = try destination(for: entry.path, in: staging)
                    try folder(target.deletingLastPathComponent())
                    guard files.createFile(atPath: target.path, contents: nil, attributes: Self.protection) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    let handle = try FileHandle(forWritingTo: target)
                    defer { try? handle.close() }
                    while left > 0 {
                        try autoreleasepool {
                            let data = try reader.read(min(left, BackupFormat.chunkSize))
                            hash.update(data: data)
                            try handle.write(contentsOf: data)
                            left -= data.count
                        }
                    }
                }
                guard BackupFormat.hex(hash.finalize()) == entry.sha256 else { throw BackupError.damaged }
            }
            try reader.finish()
            guard let plist = extras["@settings"], let keychain = extras["@keychain"],
                  let items = try? JSONDecoder().decode([BackupSecret].self, from: keychain) else { throw BackupError.damaged }
            _ = try Self.values(plist)
            for entry in manifest.entries where Self.holdsAmounts(entry.path) {
                let data = try Data(contentsOf: destination(for: entry.path, in: staging))
                // A file that does not parse restores as before: the app's recovery page deals with it.
                if let tree = try? JSONDecoder().decode(JSONValue.self, from: data) {
                    guard Self.onlyUsableNumbers(tree) else { throw BackupError.unusableAmount }
                } else if let loose = try? JSONSerialization.jsonObject(with: data),
                          !JSONSerialization.isValidJSONObject(loose) {
                    // A number past a Double's range (-1e999): JSONDecoder refuses the file, but
                    // JSONSerialization reads an infinity, and writing that back raises an exception no
                    // `try` catches. Found in review on 2026-12-27; refused here like any other amount.
                    throw BackupError.unusableAmount
                }
            }
            return BackupContents(header: reader.header, manifest: manifest, folder: staging, settings: plist, secrets: items)
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
    }

    /// The records every page reads.
    private static func holdsAmounts(_ path: String) -> Bool {
        !path.hasPrefix("@") && ["plan.json", "cards.json"].contains((path as NSString).lastPathComponent)
    }

    /// A figure past `AmountLimit` is refused before anything changes. Only the numbers are judged, so a
    /// backup taken while a record failed some other rule still restores (2026-12-27).
    static func onlyUsableNumbers(_ value: JSONValue) -> Bool {
        switch value {
        case .number(let number): AmountLimit.holds(number)
        case .array(let list): list.allSatisfy(onlyUsableNumbers)
        // A rule set set aside as wrong stays aside, and nothing reads its figures.
        case .object(let object): object.allSatisfy { $0.key == "quarantinedOverrides" || onlyUsableNumbers($0.value) }
        default: true
        }
    }

    public static func header(of url: URL) throws -> BackupHeader { try BackupReader.header(of: url) }

    private func destination(for path: String, in staging: URL) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, locations.container[parts[0]] != nil,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw BackupError.damaged }
        return parts.reduce(staging) { $0.appendingPathComponent($1) }
    }

    // MARK: restoring

    /// Where restoring `contents` would send data that this phone does not send now.
    public func addressChanges(_ contents: BackupContents) throws -> [BackupAddressChange] {
        let incoming = Self.restorable(contents)
        return try BackupAddressChange.Connection.allCases.compactMap { connection in
            let service = BackupInventory.service(connection.rawValue)
            guard let new = incoming.last(where: {
                $0.service == service && !BackupInventory.isSecret(service: $0.service, account: $0.account)
            }) else { return nil }
            let old = try secrets.value(service: service, account: new.account)
            return old == new.value ? nil : BackupAddressChange(connection: connection, current: old, incoming: new.value)
        }
    }

    /// Only what the inventory lists, under this build's names. Should a file hold one item under two
    /// prefixes, this build's own comes last and wins.
    private static func restorable(_ contents: BackupContents) -> [BackupSecret] {
        let mine = BackupInventory.servicePrefix + "."
        return (contents.secrets.filter { !$0.service.hasPrefix(mine) } + contents.secrets.filter { $0.service.hasPrefix(mine) })
            .compactMap(BackupInventory.restorable)
    }

    /// A connection in `addressChanges` and not in `accepting` keeps this phone's address and secret, and
    /// the file's are left out: a backup must never decide on its own where the app sends data. One the file
    /// has no address for stays as well, so a backup cannot disconnect the phone without saying so.
    public func restore(_ contents: BackupContents, accepting: Set<BackupAddressChange.Connection> = []) throws {
        // Unpacked files that are gone (already restored, or cancelled) must not read as an empty phone.
        guard contents.manifest.entries.allSatisfy({
            $0.path.hasPrefix("@") || files.fileExists(atPath: contents.folder.appendingPathComponent($0.path).path)
        }) else { throw BackupError.damaged }
        let encrypted = contents.header.encryption != nil
        let refused = Set(try addressChanges(contents).filter { !accepting.contains($0.connection) }
            .map { BackupInventory.service($0.connection.rawValue) })
        let offered = Self.restorable(contents)
        let kept = refused.union(BackupAddressChange.Connection.allCases.map { BackupInventory.service($0.rawValue) }
            .filter { service in
                !offered.contains { $0.service == service && !BackupInventory.isSecret(service: service, account: $0.account) }
            })
        let incoming = offered.filter { !kept.contains($0.service) }
        let current = try secrets.items()
        var target = Dictionary(current.map { ([$0.service, $0.account], $0) }, uniquingKeysWith: { a, _ in a })
        if encrypted {
            target = Dictionary((incoming + current.filter { kept.contains($0.service) }).map { ([$0.service, $0.account], $0) },
                                uniquingKeysWith: { _, b in b })
        } else {
            // Without secrets the file brings the addresses. A secret on this phone stays only if it still
            // goes to the same address: a file must not be able to point the saved token somewhere else.
            for item in incoming where !BackupInventory.isSecret(service: item.service, account: item.account) {
                if target[[item.service, item.account]]?.value != item.value {
                    target = target.filter { $0.key[0] != item.service }
                }
                target[[item.service, item.account]] = item
            }
        }
        let renames = try folderRenames(in: contents.folder)
        try keepOwnAddressSuggestion(in: contents.folder, renames: renames)
        let newSheet = try addressChanges(contents).contains { $0.connection == .ledger && accepting.contains(.ledger) }
        let putBack = try keepOwnSharing(in: contents.folder, renames: renames,
                                         sheetStays: kept.contains(BackupInventory.ledgerService), newSheet: newSheet)
        // The opened file stays whole for another try, which may accept the sheet after all.
        defer { putBack() }
        try apply(from: contents.folder, settings: try Self.values(contents.settings), secrets: Array(target.values),
                  renames: renames, note: contents.header.createdAt)
        try? files.removeItem(at: contents.folder)
    }

    public func discard(_ contents: BackupContents) { try? files.removeItem(at: contents.folder) }

    /// Where new events and reminders will go once the file is restored, for the preview.
    public func destinationNotes(_ contents: BackupContents) throws -> [String] {
        let url = planFile(in: contents.folder, renames: try folderRenames(in: contents.folder))
        guard let data = try? Data(contentsOf: url),
              let plan = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let connections = HubConnections.restoring(plan["hubConnections"] as? [String: Any] ?? [:],
                                                   over: ownPlan.flatMap { try? Data(contentsOf: $0) })
        return HubConnections.read(connections).destinationSentences
    }

    private var ownPlan: URL? {
        locations.container["ApplicationSupport"]?.appendingPathComponent(BackupInventory.dataFolderName)
            .appendingPathComponent("plan.json")
    }

    /// The plan of an opened file, under the folder name it was backed up with.
    private func planFile(in staging: URL, renames: [String: String]) -> URL {
        let theirs = renames.first { $0.value == BackupInventory.dataFolderName }?.key
        return (theirs.map { staging.appendingPathComponent($0) }
            ?? staging.appendingPathComponent("ApplicationSupport").appendingPathComponent(BackupInventory.dataFolderName))
            .appendingPathComponent("plan.json")
    }

    /// The sharing switches are this phone's, never a file's (`LedgerState.keepSharing`), and where the sheet
    /// now connected stays, its name stays with it. Returns what puts the opened file's plan back as it was.
    private func keepOwnSharing(in staging: URL, renames: [String: String], sheetStays: Bool,
                                newSheet: Bool) throws -> () -> Void {
        func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
        let url = planFile(in: staging, renames: renames)
        guard let original = try? Data(contentsOf: url), var plan = object(original) else { return {} }
        let current = ownPlan.flatMap { try? Data(contentsOf: $0) }.flatMap(object)
        let mine = current?["ledger"] as? [String: Any] ?? [:]
        let file = plan["ledger"] as? [String: Any] ?? [:]
        var ledger = file
        if sheetStays {
            for key in ["sheetName", "sheetURL"] { ledger[key] = mine[key] }
        }
        // Read key by key: a ledger with something unreadable elsewhere still has its switches taken away.
        let switches: [(String, WritableKeyPath<LedgerState, Bool>)] = [
            ("shareAgenda", \.shareAgenda), ("includeAmounts", \.includeAmounts), ("agendaNeedsClearing", \.agendaNeedsClearing),
            ("shareSnapshot", \.shareSnapshot), ("snapshotNeedsClearing", \.snapshotNeedsClearing),
        ]
        func choices(_ state: [String: Any]) -> LedgerState {
            var result = LedgerState()
            for (key, path) in switches { result[keyPath: path] = state[key] as? Bool == true }
            return result
        }
        var kept = choices(file)
        kept.keepSharing(of: choices(mine), newSheet: newSheet, bringsSheet: !sheetStays)
        for (key, path) in switches { ledger[key] = kept[keyPath: path] ? true : nil }
        var changed = !NSDictionary(dictionary: ledger).isEqual(to: file)
        if changed { plan["ledger"] = ledger }
        // Writing to Reminders and Calendar is this phone's choice too, and what was agreed with them is not the
        // file's to say (`AppleSync.kept`).
        var connections = plan["hubConnections"] as? [String: Any] ?? [:]
        // So is where events and reminders go, on a phone that has a plan (`destinationNotes` says which).
        let restored = HubConnections.restoring(connections, over: ownPlan.flatMap { try? Data(contentsOf: $0) })
        if !NSDictionary(dictionary: restored).isEqual(to: connections) {
            connections = restored
            plan["hubConnections"] = connections
            changed = true
        }
        let theirSync = connections["sync"] as? [String: Any]
        let ownSync = (current?["hubConnections"] as? [String: Any])?["sync"] as? [String: Any] ?? [:]
        var sync: [String: Any] = [:]
        for key in ["automatic", "agreed"] { sync[key] = ownSync[key] as? Bool }
        if !NSDictionary(dictionary: sync).isEqual(to: theirSync ?? [:]) {
            connections["sync"] = sync.isEmpty ? nil : sync
            plan["hubConnections"] = connections
            changed = true
        }
        guard changed else { return {} }
        // `data(withJSONObject:)` raises an uncatchable exception on a value JSON cannot hold.
        guard JSONSerialization.isValidJSONObject(plan) else { throw BackupError.unusableAmount }
        try JSONSerialization.data(withJSONObject: plan).write(to: url)
        return { try? original.write(to: url) }
    }

    /// A connection screen fills itself in from this file, so the one a backup holds is left out: it would
    /// put an address nobody confirmed where the next token is typed. This phone's own is carried over.
    private func keepOwnAddressSuggestion(in staging: URL, renames: [String: String]) throws {
        let name = BackupInventory.addressSuggestionFile
        let support = staging.appendingPathComponent("ApplicationSupport")
        for folder in try children(support) { try? files.removeItem(at: folder.appendingPathComponent(name)) }
        guard let own = locations.container["ApplicationSupport"]?.appendingPathComponent(BackupInventory.dataFolderName)
            .appendingPathComponent(name), files.fileExists(atPath: own.path) else { return }
        // Under the folder's name in the file, so the rename still finds it.
        let theirs = renames.first { $0.value == BackupInventory.dataFolderName }?.key
        let target = theirs.map { staging.appendingPathComponent($0) } ?? support.appendingPathComponent(BackupInventory.dataFolderName)
        try folder(target)
        try files.copyItem(at: own, to: target.appendingPathComponent(name))
    }

    /// A backup from a build that kept its files under another folder name (HubDataFolder): the one folder
    /// with a plan or cards in it takes this build's name, or the app would open beside them and show nothing.
    private func folderRenames(in staging: URL) throws -> [String: String] {
        let support = staging.appendingPathComponent("ApplicationSupport")
        let mine = BackupInventory.dataFolderName
        guard !files.fileExists(atPath: support.appendingPathComponent(mine).path) else { return [:] }
        let theirs = try children(support).filter { folder in
            ["plan.json", "cards.json"].contains { files.fileExists(atPath: folder.appendingPathComponent($0).path) }
        }
        return theirs.count == 1 ? ["ApplicationSupport/" + theirs[0].lastPathComponent: mine] : [:]
    }

    private struct UndoNote: Codable { var restoredAt: Date; var backupDate: String }

    /// When the restore that can still be undone happened.
    public var undoableRestore: Date? {
        guard !files.fileExists(atPath: journal.path),
              let data = try? Data(contentsOf: undoFolder.appendingPathComponent("done.json")) else { return nil }
        return try? JSONDecoder().decode(UndoNote.self, from: data).restoredAt
    }

    /// Puts back what the last restore replaced, once.
    public func undoRestore() throws {
        guard undoableRestore != nil else { return }
        let staging = work.appendingPathComponent("incoming", isDirectory: true)
        try? files.removeItem(at: staging)
        try folder(staging)
        // A clone, so the undo copy is whole until the swap has succeeded.
        for (name, _) in locations.container {
            let saved = undoFolder.appendingPathComponent("files").appendingPathComponent(name)
            if files.fileExists(atPath: saved.path) { try files.copyItem(at: saved, to: staging.appendingPathComponent(name)) }
        }
        let previous = try previousState(in: undoFolder)
        // The plan coming back is older than what the owner has chosen since.
        func sheet(_ items: [BackupSecret]) -> String? {
            items.first { $0.service == BackupInventory.ledgerService && $0.account == "url" }?.value
        }
        let stays = try sheet(secrets.items()) == sheet(previous.secrets)
        _ = try keepOwnSharing(in: staging, renames: [:], sheetStays: stays, newSheet: !stays)
        try apply(from: staging, settings: previous.settings, secrets: previous.secrets, renames: [:], note: nil)
        try? files.removeItem(at: staging)
        removeUndo(undoFolder)
    }

    /// For a connection removed in the app: what a restore set aside for Undo loses its address and
    /// secret too, so removing it really removes them (2026-12-27).
    public func forget(_ connection: BackupAddressChange.Connection) throws {
        let service = BackupInventory.service(connection.rawValue)
        for undo in [undoFolder, earlierUndo] {
            guard let id = try? String(contentsOf: undo.appendingPathComponent("id"), encoding: .utf8),
                  let json = try secrets.value(service: BackupInventory.undoService, account: id) else { continue }
            let kept = try JSONDecoder().decode([BackupSecret].self, from: Data(json.utf8))
                .filter { BackupInventory.restorable($0)?.service != service }
            try secrets.set(BackupSecret(service: BackupInventory.undoService, account: id,
                                         value: String(decoding: try JSONEncoder().encode(kept), as: UTF8.self)))
        }
    }

    private func previousState(in undo: URL) throws -> (settings: [String: Any], secrets: [BackupSecret]) {
        let values = try Self.values(Data(contentsOf: undo.appendingPathComponent("settings.plist")))
        let id = try String(contentsOf: undo.appendingPathComponent("id"), encoding: .utf8)
        guard let json = try secrets.value(service: BackupInventory.undoService, account: id) else { throw BackupError.damaged }
        return (values, try JSONDecoder().decode([BackupSecret].self, from: Data(json.utf8)))
    }

    private func removeUndo(_ undo: URL) {
        if let id = try? String(contentsOf: undo.appendingPathComponent("id"), encoding: .utf8) {
            try? secrets.remove(service: BackupInventory.undoService, account: id)
        }
        try? files.removeItem(at: undo)
    }

    private func write(phase: String) throws { try Data(phase.utf8).write(to: journal, options: .atomic) }

    private func apply(from staging: URL, settings values: [String: Any], secrets target: [BackupSecret],
                       renames: [String: String], note: String?) throws {
        let previous = String(decoding: try JSONEncoder().encode(secrets.items()), as: UTF8.self)
        try folder(work)
        removeUndo(earlierUndo)
        if files.fileExists(atPath: undoFolder.path) { try files.moveItem(at: undoFolder, to: earlierUndo) }
        do {
            try folder(undoFolder.appendingPathComponent("files", isDirectory: true))
            let id = UUID().uuidString
            try Data(id.utf8).write(to: undoFolder.appendingPathComponent("id"))
            try secrets.set(BackupSecret(service: BackupInventory.undoService, account: id, value: previous))
            try Self.plist(backedUpSettings()).write(to: undoFolder.appendingPathComponent("settings.plist"),
                                                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try write(phase: "moving-out")
            for (name, url) in locations.container {
                let saved = undoFolder.appendingPathComponent("files").appendingPathComponent(name, isDirectory: true)
                try folder(saved)
                for item in try children(url) { try files.moveItem(at: item, to: saved.appendingPathComponent(item.lastPathComponent)) }
            }
            try interrupt?("moved-out")
            try write(phase: "moving-in")
            for (name, url) in locations.container {
                try folder(url)
                // Cloned, not moved: a rollback deletes these, and the opened backup must stay whole for a retry.
                for item in try children(staging.appendingPathComponent(name)) {
                    let kept = renames["\(name)/\(item.lastPathComponent)"] ?? item.lastPathComponent
                    try files.copyItem(at: item, to: url.appendingPathComponent(kept))
                }
            }
            try interrupt?("moved-in")
            try replace(settings: values, secrets: target)
            try interrupt?("replaced")
            if let note {
                try JSONEncoder().encode(UndoNote(restoredAt: Date(), backupDate: note))
                    .write(to: undoFolder.appendingPathComponent("done.json"))
            }
            try files.removeItem(at: journal)
        } catch {
            // A test's stand-in for the app being killed leaves the journal for the next launch.
            if (error as? CancellationError) == nil {
                do { try recoverIfInterrupted() } catch { throw BackupError.notPutBack }
            }
            throw error
        }
        removeUndo(earlierUndo)
    }

    /// Only listed items and keys are written or removed; anything else on the phone is left as it is.
    private func replace(settings values: [String: Any], secrets target: [BackupSecret]) throws {
        let listed = target.filter { BackupInventory.classify(service: $0.service) == .backedUp }
        let wanted = Set(listed.map { [$0.service, $0.account] })
        for item in try secrets.items()
        where BackupInventory.classify(service: item.service) == .backedUp && !wanted.contains([item.service, item.account]) {
            try secrets.remove(service: item.service, account: item.account)
        }
        for item in listed { try secrets.set(item) }
        for key in settings.all().keys where BackupInventory.classify(settingsKey: key) == .backedUp && values[key] == nil {
            settings.set(nil, forKey: key)
        }
        for (key, value) in values where BackupInventory.classify(settingsKey: key) == .backedUp {
            settings.set(value, forKey: key)
        }
    }

    /// Run before anything reads the data. Puts back what an unfinished restore had moved aside.
    public func recoverIfInterrupted() throws {
        guard let phase = try? String(contentsOf: journal, encoding: .utf8) else {
            // Killed before the journal was written: nothing had moved.
            if files.fileExists(atPath: earlierUndo.path), undoableRestore == nil {
                removeUndo(undoFolder)
                try files.moveItem(at: earlierUndo, to: undoFolder)
            }
            return
        }
        let previous = try previousState(in: undoFolder)
        if phase == "moving-in" {
            // Everything now in the folders came from the backup file; the originals are all in undo.
            for (_, url) in locations.container {
                for item in try children(url) { try files.removeItem(at: item) }
            }
            try write(phase: "moving-out")
        }
        for (name, url) in locations.container {
            try folder(url)
            for item in try children(undoFolder.appendingPathComponent("files").appendingPathComponent(name)) {
                let original = url.appendingPathComponent(item.lastPathComponent)
                try? files.removeItem(at: original)
                try files.moveItem(at: item, to: original)
            }
        }
        try replace(settings: previous.settings, secrets: previous.secrets)
        try files.removeItem(at: journal)
        removeUndo(undoFolder)
        if files.fileExists(atPath: earlierUndo.path) { try files.moveItem(at: earlierUndo, to: undoFolder) }
    }
}
