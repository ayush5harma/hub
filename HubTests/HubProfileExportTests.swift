import Foundation
import XCTest
import HubCore
@testable import Hub

/// Exporting what the app holds as a profile folder, and importing that folder into an empty one. The data
/// is the invented template profile plus a few invented files, each in folders of the test's own.
@MainActor final class HubProfileExportTests: XCTestCase {
    private let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../template/profile").standardizedFileURL
    private let today = "2027-01-05"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func defaults() -> UserDefaults {
        let name = "export-" + UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    private func importer(_ directory: URL, settings: UserDefaults) -> HubProfileImport {
        var importer = HubProfileImport(plan: PlanStore(directory: directory), cards: CardsStore(directory: directory),
                                        resumeDirectory: directory.appendingPathComponent("Resume", isDirectory: true),
                                        hubConnected: false, sheetConnected: false, today: today)
        importer.settings = settings
        return importer
    }

    private func read(_ folder: URL) throws -> ProfileFolder {
        let staged = try HubProfileImport.stage(folder)
        addTeardownBlock { HubProfileImport.discard(staged) }
        return try HubProfileImport.read(staged)
    }

    private func exporter(_ directory: URL, settings: UserDefaults) -> HubProfileExport {
        HubProfileExport(plan: PlanStore(directory: directory), cards: CardsStore(directory: directory),
                         resume: ResumeStore(directory: directory.appendingPathComponent("Resume", isDirectory: true),
                                             seed: ResumeSeed(), hub: { nil }, openLeadIDs: { [] }),
                         seed: ResumeSeed(), settings: settings, hubAddress: "", sheetAddress: nil, today: today)
    }

    private func write(_ data: String, _ directory: URL, _ path: String) throws {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(data.utf8).write(to: url)
    }

    private func values(_ plan: PlanData) throws -> JSONValue {
        var plan = plan
        plan.ledger = nil
        return try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(plan))
    }

    /// A data folder as a person who has used the app for a while leaves it.
    private func used(settings: UserDefaults) throws -> URL {
        let directory = try temporaryDirectory()
        let start = importer(directory, settings: settings)
        try start.apply(try read(template))
        try write("%PDF- own paper", directory, "Documents/Own paper.pdf")
        try write("video", directory, "Media/walkthrough-1a2b3c4d.mp4")
        try write("picture", directory, "Photos/snag.jpg")
        var snag = SnagItem()
        snag.issue = "Invented crack"
        snag.photoNames = ["snag.jpg"]
        start.plan.data.snags.append(snag)
        start.plan.data.generalNotes = "typed on the phone"
        try start.cards.update { cards in
            var cards = cards
            cards.profiles[0].nickname = "Renamed here"
            cards.profiles[0].creditLimitINR = 123_000
            return cards
        }
        settings.set("Meera Rao", forKey: HubMonogram.nameKey)
        settings.set("health", forKey: HubAreas.defaultsKey)
        return directory
    }

    func testAnExportImportedOnAnEmptyInstallBringsEverythingBack() throws {
        let mine = defaults()
        let directory = try used(settings: mine)
        let source = exporter(directory, settings: mine)
        XCTAssertNil(source.refusal)
        let (folder, notes) = try HubProfileExport.write(source.gather(), into: try temporaryDirectory())
        XCTAssertEqual(notes, [])
        XCTAssertTrue(folder.lastPathComponent.hasPrefix("Hub profile \(today) "), folder.lastPathComponent)

        let profile = try read(folder)
        XCTAssertEqual(profile.notes, [])
        XCTAssertEqual(profile.connection?.address?.absoluteString, "https://hub.example.com")

        let theirs = defaults()
        let fresh = try temporaryDirectory()
        let target = importer(fresh, settings: theirs)
        let preview = target.preview(profile)
        XCTAssertTrue(preview.rows.contains { $0.label == "Repair photos" && $0.value == "1" }, "\(preview.rows)")
        XCTAssertTrue(preview.changes.contains("Your name: the folder's."), "\(preview.changes)")
        try target.apply(profile)

        XCTAssertEqual(try values(target.plan.data), try values(source.plan.data))
        XCTAssertEqual(target.cards.workspace.profiles, source.cards.workspace.profiles)
        XCTAssertEqual(target.cards.workspace.transactions, source.cards.workspace.transactions)
        XCTAssertEqual(target.cards.workspace.maskTerms, source.cards.workspace.maskTerms)
        XCTAssertEqual(theirs.string(forKey: HubMonogram.nameKey), "Meera Rao")
        XCTAssertEqual(theirs.string(forKey: HubAreas.defaultsKey), "health")
        for path in ["Documents/Sample loan letter.pdf", "Documents/Own paper.pdf", "Media/walkthrough-1a2b3c4d.mp4",
                     "Photos/snag.jpg", "Resume/resume.tex", "Resume/facts.json", "Resume/name.txt", "Resume/index.json"] {
            XCTAssertEqual(try? Data(contentsOf: fresh.appendingPathComponent(path)),
                           try? Data(contentsOf: directory.appendingPathComponent(path)), path)
        }
        let resume = ResumeStore(directory: fresh.appendingPathComponent("Resume", isDirectory: true), seed: ResumeSeed(),
                                 hub: { nil }, openLeadIDs: { [] })
        XCTAssertEqual(resume.library, source.resume.library)
        XCTAssertNotNil(resume.main.flatMap { resume.tex(of: $0) })
    }

    func testImportingAnExportAgainOverItselfAddsNoCard() throws {
        let mine = defaults()
        let directory = try used(settings: mine)
        let (folder, _) = try HubProfileExport.write(exporter(directory, settings: mine).gather(), into: try temporaryDirectory())
        let target = importer(directory, settings: mine)
        let preview = target.preview(try read(folder))
        XCTAssertTrue(preview.kept.contains("Your cards: the folder's cards are already here."), "\(preview.kept)")
        XCTAssertFalse(preview.changes.contains { $0.hasPrefix("Your name") || $0.hasPrefix("Areas") }, "\(preview.changes)")
    }

    func testAnEditedMainRésuméInTheFolderReplacesTheMainCopy() throws {
        let mine = defaults()
        let directory = try used(settings: mine)
        let (folder, _) = try HubProfileExport.write(exporter(directory, settings: mine).gather(), into: try temporaryDirectory())
        try write("edited by hand", folder, "resume/resume.tex")
        let fresh = try temporaryDirectory()
        try importer(fresh, settings: defaults()).apply(try read(folder))
        let resume = ResumeStore(directory: fresh.appendingPathComponent("Resume", isDirectory: true), seed: ResumeSeed(),
                                 hub: { nil }, openLeadIDs: { [] })
        XCTAssertEqual(resume.main.flatMap { resume.tex(of: $0) }, "edited by hand")
    }

    func testAnEmptyPlanExportsAndImports() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        try store.startBlank()
        try CardsStore(directory: directory).startBlank()
        let (folder, notes) = try HubProfileExport.write(exporter(directory, settings: defaults()).gather(),
                                                         into: try temporaryDirectory())
        XCTAssertEqual(notes, [])
        let fresh = try temporaryDirectory()
        try importer(fresh, settings: defaults()).apply(try read(folder))
        XCTAssertEqual(try values(PlanStore(directory: fresh).data), try values(PlanStore(directory: directory).data))
    }

    func testTheSampleIsNotExported() throws {
        let source = exporter(try temporaryDirectory(), settings: defaults())
        source.plan.showSample(in: try temporaryDirectory())
        XCTAssertNotNil(source.refusal)
    }
}
