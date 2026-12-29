import Foundation
import XCTest
import HubCore
@testable import Hub

/// Importing a profile folder into a data folder of the test's own. The folder imported is a copy of
/// template/profile, which is invented; a simulator reads it straight from the repository on this Mac, and a
/// device, which cannot, skips these tests (SourceTree).
@MainActor final class HubProfileImportTests: XCTestCase {
    private var template: URL { get throws { try SourceTree.url("template/profile") } }
    private let today = "2027-01-05"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func importer(_ directory: URL, hubConnected: Bool = false, sheetConnected: Bool = false) -> HubProfileImport {
        HubProfileImport(plan: PlanStore(directory: directory), cards: CardsStore(directory: directory),
                         resumeDirectory: directory.appendingPathComponent("Resume", isDirectory: true),
                         hubConnected: hubConnected, sheetConnected: sheetConnected, today: today)
    }

    /// The template staged as the app stages a picked folder, then read.
    private func stagedTemplate(_ change: ((URL) throws -> Void)? = nil) throws -> ProfileFolder {
        let source = try temporaryDirectory().appendingPathComponent("profile", isDirectory: true)
        try FileManager.default.copyItem(at: template, to: source)
        try change?(source)
        let staged = try HubProfileImport.stage(source)
        addTeardownBlock { HubProfileImport.discard(staged) }
        return try HubProfileImport.read(staged)
    }

    private func exists(_ directory: URL, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(path).path)
    }

    private func savedPlan(_ directory: URL) throws -> PlanData {
        try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: directory.appendingPathComponent("plan.json")))
    }

    func testStagingCopiesOnlyWhatHubReads() throws {
        let source = try temporaryDirectory().appendingPathComponent("profile", isDirectory: true)
        try FileManager.default.copyItem(at: template, to: source)
        for extra in ["build.json", "signing/app.mobileprovision", "backups/a.hubbackup"] {
            let url = source.appendingPathComponent(extra)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        let staged = try HubProfileImport.stage(source)
        defer { HubProfileImport.discard(staged) }
        XCTAssertTrue(exists(staged.folder, "plan/PersonalPlan.json"))
        XCTAssertTrue(exists(staged.folder, "documents/Sample loan letter.pdf"))
        for extra in ["build.json", "signing", "backups"] { XCTAssertFalse(exists(staged.folder, extra)) }
    }

    func testPreviewSaysWhatIsThereAndWhatWillChange() throws {
        let directory = try temporaryDirectory()
        let preview = importer(directory).preview(try stagedTemplate())
        XCTAssertEqual(preview.rows.map { "\($0.label): \($0.value)" },
                       ["Plan: 1, 3 roadmap items", "Cards: 2", "Documents: 2", "Videos and pictures: 0",
                        "Résumé: yes", "Hub address: hub.example.com", "Plan updates: 1"])
        XCTAssertTrue(preview.importsSomething)
        XCTAssertTrue(preview.changes.contains { $0.hasPrefix("Plan: the folder's") })
        XCTAssertTrue(preview.changes.contains("Cards: 2 from the folder, in place of the example cards."))
        XCTAssertTrue(preview.changes.contains { $0.contains("token") })
        XCTAssertEqual(preview.notImported, [])
        // A preview writes nothing.
        XCTAssertFalse(exists(directory, "plan.json"))
        XCTAssertFalse(exists(directory, "cards.json"))
        XCTAssertFalse(exists(directory, "Documents"))
    }

    func testImportOnAFreshInstall() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        try target.apply(try stagedTemplate())

        XCTAssertEqual(target.plan.data.propertyName, "Sample House")
        XCTAssertEqual(try savedPlan(directory).homeStatus?.documents.count, 2)
        XCTAssertEqual(target.cards.workspace.profiles.map(\.id), ["sample-everyday", "sample-travel"])
        XCTAssertEqual(CardsStore(directory: directory).workspace.profiles.map(\.id), ["sample-everyday", "sample-travel"])
        for path in ["Documents/Sample loan letter.pdf", "Documents/Sample sale agreement.pdf", "Resume/resume.tex",
                     "Resume/resume.pdf", "Resume/facts.json", "Resume/name.txt"] {
            XCTAssertTrue(exists(directory, path), path)
        }
        let suggestion = HubProfileSuggestion.load(in: directory)
        XCTAssertEqual(suggestion?.address, "https://hub.example.com")
        XCTAssertEqual(suggestion?.sheetAddress, "https://script.google.com/macros/s/EXAMPLE-DEPLOYMENT/exec")
        XCTAssertTrue(exists(directory, "before-profile-import"))
    }

    func testImportedDocumentsOpenFromAppStorage() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        let name = "Sample loan letter.pdf"
        XCTAssertNil(BundledDocuments.url(for: name, mediaFolder: target.plan.mediaDirectory))
        try target.apply(try stagedTemplate())
        let url = try XCTUnwrap(BundledDocuments.url(for: name, mediaFolder: target.plan.mediaDirectory))
        XCTAssertEqual(url.standardizedFileURL, directory.appendingPathComponent("Documents/\(name)").standardizedFileURL)
    }

    func testImportKeepsWhatWasHereAndASafetyCopy() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory, hubConnected: true)
        target.plan.data.generalNotes = "typed on the phone"
        try target.cards.update { _ in CardsWorkspace(profiles: [CardProfile(id: "mine", productKey: "x", nickname: "Mine")]) }
        let documents = directory.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try Data("%PDF-old".utf8).write(to: documents.appendingPathComponent("Sample loan letter.pdf"))
        try Data("%PDF-own".utf8).write(to: documents.appendingPathComponent("Own.pdf"))

        let profile = try stagedTemplate()
        let preview = target.preview(profile)
        XCTAssertTrue(preview.changes.contains("Cards: 2 added. 1 card already here stays."), "\(preview.changes)")
        XCTAssertTrue(preview.changes.contains("Documents: 2 added, 1 of them over a copy already on this phone."), "\(preview.changes)")
        XCTAssertTrue(preview.kept.contains { $0.contains("already connected to a hub") }, "\(preview.kept)")
        try target.apply(profile)

        XCTAssertEqual(target.cards.workspace.profiles.map(\.id), ["mine", "sample-everyday", "sample-travel"])
        XCTAssertTrue(exists(directory, "Documents/Own.pdf"))
        XCTAssertNil(HubProfileSuggestion.load(in: directory)?.address)
        let safety = directory.appendingPathComponent("before-profile-import", isDirectory: true)
        XCTAssertEqual(try savedPlan(safety).generalNotes, "typed on the phone")
        XCTAssertEqual(try Data(contentsOf: safety.appendingPathComponent("Documents/Sample loan letter.pdf")), Data("%PDF-old".utf8))
    }

    func testRésuméWithKeptCopiesIsNotOverwritten() throws {
        let directory = try temporaryDirectory()
        let resume = directory.appendingPathComponent("Resume", isDirectory: true)
        try FileManager.default.createDirectory(at: resume, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: resume.appendingPathComponent("index.json"))
        try Data("kept".utf8).write(to: resume.appendingPathComponent("resume.tex"))
        let target = importer(directory)
        let profile = try stagedTemplate()
        XCTAssertTrue(target.preview(profile).kept.contains { $0.contains("résumé") })
        try target.apply(profile)
        XCTAssertEqual(try Data(contentsOf: resume.appendingPathComponent("resume.tex")), Data("kept".utf8))
        XCTAssertFalse(exists(directory, "Resume/resume.pdf"))
        XCTAssertTrue(exists(directory, "Resume/facts.json"))
    }

    func testAFailurePartWayChangesNothing() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        target.plan.data.generalNotes = "typed on the phone"
        let before = try Data(contentsOf: directory.appendingPathComponent("plan.json"))
        // A file where the résumé folder has to be: the documents are copied first, then this fails.
        try Data("x".utf8).write(to: directory.appendingPathComponent("Resume"))

        let profile = try stagedTemplate()
        XCTAssertThrowsError(try target.apply(profile))

        XCTAssertFalse(exists(directory, "Documents/Sample loan letter.pdf"))
        XCTAssertFalse(exists(directory, "cards.json"))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("plan.json")), before)
        XCTAssertEqual(target.plan.data.generalNotes, "typed on the phone")
    }

    func testAPlanThatCannotBeSavedUndoesTheCards() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        // A folder where plan.json has to be written: everything before the plan succeeds.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("plan.json/blocked"),
                                                withIntermediateDirectories: true)
        let profile = try stagedTemplate()
        XCTAssertThrowsError(try target.apply(profile))
        XCTAssertFalse(exists(directory, "cards.json"))
        XCTAssertFalse(exists(directory, "Documents/Sample loan letter.pdf"))
        XCTAssertFalse(exists(directory, "Resume/resume.tex"))
    }

    func testAPlanUpdateAppliesOnceAndKeepsACopy() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        try target.apply(try stagedTemplate())
        let update = try PlanUpdate.read(Data(contentsOf: template.appendingPathComponent("plan/updates/2027-02-01-registration-booked.json")))

        guard case .applied = try target.apply(update) else { return XCTFail("not applied") }
        XCTAssertEqual(try savedPlan(directory).homeStatus?.headline, "Registration booked for 12 February")
        let copy = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: directory.appendingPathComponent("before-plan-update.json")))
        XCTAssertEqual(copy.homeStatus?.headline, "Loan sanctioned, registration next")
        guard case .alreadyDecided = try target.apply(update) else { return XCTFail("ran twice") }
    }

    func testASkippedPlanUpdateChangesAndRecordsNothing() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        try target.apply(try stagedTemplate())
        target.plan.data.homeStatus?.headline = "edited on the phone"
        let before = try Data(contentsOf: directory.appendingPathComponent("plan.json"))
        let update = try PlanUpdate.read(Data(contentsOf: template.appendingPathComponent("plan/updates/2027-02-01-registration-booked.json")))

        guard case .skipped(let why) = try target.apply(update) else { return XCTFail("applied over an edit") }
        XCTAssertTrue(why.contains("/homeStatus/headline"))
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("plan.json")), before)
        XCTAssertFalse(exists(directory, "before-plan-update.json"))
    }

    func testThePlansOwnUpdatesRunOnImport() throws {
        let directory = try temporaryDirectory()
        let target = importer(directory)
        let profile = try stagedTemplate { source in
            let url = source.appendingPathComponent("plan/PersonalPlan.json")
            var plan = try JSONDecoder().decode(PlanData.self, from: Data(contentsOf: url))
            plan.pendingPatches = [PlanPatchGroup(id: "seeded", summary: "s", ops: [
                PlanPatchOp(op: "replace", path: "/propertyName", value: .string("Renamed House"))])]
            try JSONEncoder().encode(plan).write(to: url)
        }
        XCTAssertTrue(target.preview(profile).changes.contains { $0.hasPrefix("Updates inside the plan file: ") })
        try target.apply(profile)
        XCTAssertEqual(target.plan.data.propertyName, "Renamed House")
        XCTAssertEqual(target.plan.data.appliedPatches?.map(\.id), ["seeded"])
        XCTAssertNil(target.plan.data.pendingPatches)
    }
}
