import Foundation
import XCTest
import HubCore
@testable import Hub

/// Moving from a build made from a profile to one without: what the old build kept inside the app has to
/// arrive as ordinary files. The app under test really does carry DemoResume.pdf and DemoWalkthrough.mp4,
/// so they stand for a profile's paper and video, and the demo résumé for its résumé.
@MainActor final class HubBuildMoveTests: XCTestCase {
    private let today = "2027-01-05"
    private let paper = "DemoResume.pdf"
    private let video = "DemoWalkthrough.mp4"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func defaults() -> UserDefaults {
        let name = "move-" + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    private func resume(_ data: URL, seed: ResumeSeed) -> ResumeStore {
        ResumeStore(directory: data.appendingPathComponent("Resume", isDirectory: true), seed: seed,
                    hub: { nil }, openLeadIDs: { [] })
    }

    /// The old build's data folder: the plan names files that only the app holds.
    private func oldPhone(_ data: URL) throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("..").standardizedFileURL
        var plan = try PlanData.read(Data(contentsOf: repository.appendingPathComponent("Hub/Resources/DemoRichPlan.json"))).plan
        let first = try XCTUnwrap(plan.homeStatus?.documents.indices.first)
        plan.homeStatus?.documents[first].bundledFile = paper
        XCTAssertEqual(plan.moveIn?.walkthrough?.file, video)
        plan.appliedPatches = [AppliedPatch(id: "invented-group", result: .applied, date: "2027-01-02")]
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try JSONEncoder().encode(plan).write(to: data.appendingPathComponent("plan.json"))
        _ = resume(data, seed: .named("Demo"))
        XCTAssertNil(try? Data(contentsOf: data.appendingPathComponent("Documents/" + paper)), "only the app holds it")
    }

    private func bytes(_ name: String) throws -> Data {
        try Data(contentsOf: try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: nil)))
    }

    /// Every file the plan names opens from the phone's own folder, not from the app.
    private func assertArrived(in data: URL, _ note: String) throws {
        let store = PlanStore(directory: data, policy: .blank)
        XCTAssertEqual(store.data.appliedPatches?.map(\.id), ["invented-group"], note)
        let named = ProfileExport.namedFiles(in: store.data)
        XCTAssertTrue(named.contains(paper) && named.contains(video), note)
        for name in [paper, video] {
            let url = try XCTUnwrap(BundledDocuments.url(for: name, mediaFolder: store.mediaDirectory), "\(note) \(name)")
            XCTAssertTrue(url.standardizedFileURL.path.hasPrefix(data.standardizedFileURL.path), "\(note) \(url.path)")
            XCTAssertEqual(try Data(contentsOf: url), try bytes(name), "\(note) \(name)")
        }
        let kept = resume(data, seed: ResumeSeed())
        let main = try XCTUnwrap(kept.main, note)
        XCTAssertNotNil(kept.pdfURL(of: main), note)
        XCTAssertNotNil(kept.tex(of: main), note)
    }

    func testABackupCarriesWhatTheAppHeld() throws {
        for password in [nil, "a long password"] {
            let old = try temporaryDirectory(), new = try temporaryDirectory()
            func engine(_ root: URL) -> BackupEngine {
                let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
                let suite = "move." + UUID().uuidString
                return BackupEngine(locations: .init(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                                    settings: HubBackupSettings(defaults: UserDefaults(suiteName: suite)!, domain: suite),
                                    secrets: NoSecrets())
            }
            let folder = "Library/Application Support/" + HubBuildConfig.dataFolderName
            try oldPhone(old.appendingPathComponent(folder))
            let file = old.appendingPathComponent("out.hubbackup")
            let source = engine(old)
            try source.pack(source.capture(bundled: BundledDocuments.bundled), to: file, password: password,
                            createdAt: Date(), appVersion: "3.8", appBuild: "1")
            let target = engine(new)
            try target.restore(target.open(file, password: password))
            try assertArrived(in: new.appendingPathComponent(folder), password == nil ? "plain" : "with a password")
        }
    }

    func testAnExportCarriesWhatTheAppHeld() throws {
        let old = try temporaryDirectory(), new = try temporaryDirectory()
        try oldPhone(old)
        let export = HubProfileExport(plan: PlanStore(directory: old, policy: .blank), cards: CardsStore(directory: old, policy: .blank),
                                      resume: resume(old, seed: .named("Demo")), seed: .named("Demo"),
                                      settings: defaults(), hubAddress: "", sheetAddress: nil, today: today)
        let (folder, notes) = try HubProfileExport.write(export.gather(), into: try temporaryDirectory())
        XCTAssertFalse(notes.contains { [paper, video].contains(($0.path as NSString).lastPathComponent) }, "\(notes)")

        var importer = HubProfileImport(plan: PlanStore(directory: new, policy: .blank), cards: CardsStore(directory: new, policy: .blank),
                                        resumeDirectory: new.appendingPathComponent("Resume", isDirectory: true),
                                        hubConnected: false, sheetConnected: false, today: today)
        importer.settings = defaults()
        let staged = try HubProfileImport.stage(folder)
        addTeardownBlock { HubProfileImport.discard(staged) }
        try importer.apply(try HubProfileImport.read(staged))
        try assertArrived(in: new, "export")
    }

    /// A personal build holds in memory what it filled in from its bundle, and a backup copies files.
    func testAPersonalBuildWritesWhatItHoldsBeforeABackup() throws {
        let data = try temporaryDirectory()
        try oldPhone(data)
        let store = PlanStore(directory: data, policy: .personal)
        let file = data.appendingPathComponent("plan.json")
        var older = try PlanData.read(Data(contentsOf: file)).plan
        older.moveIn = nil
        try JSONEncoder().encode(older).write(to: file)
        store.saveBeforeBackup()
        XCTAssertNotNil(try PlanData.read(Data(contentsOf: file)).plan.moveIn)
    }

    /// The published build carries no update groups; a restored plan must come through its launch as it was.
    func testAPlanFromAnotherBuildIsNeitherPatchedNorRewritten() throws {
        let data = try temporaryDirectory()
        try oldPhone(data)
        let file = data.appendingPathComponent("plan.json")
        let before = try Data(contentsOf: file)
        let store = PlanStore(directory: data, policy: .blank)
        XCTAssertNil(store.recovery)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(store.data.appliedPatches, [AppliedPatch(id: "invented-group", result: .applied, date: "2027-01-02")])
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(store.data)),
                       try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(PlanData.read(before).plan)))
    }
}

private struct NoSecrets: BackupSecrets {
    func items() throws -> [BackupSecret] { [] }
    func value(service: String, account: String) throws -> String? { nil }
    func set(_ item: BackupSecret) throws {}
    func remove(service: String, account: String) throws {}
}
