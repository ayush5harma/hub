import Foundation
import Testing
@testable import HubCore

/// The template profile in the repository: invented content that the reader, the app tests and the UI test
/// all import.
let templateProfile = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../template/profile").standardizedFileURL

/// A profile folder made for one test.
struct ScratchProfile {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    @discardableResult func write(_ path: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult func write(_ path: String, _ text: String) throws -> URL { try write(path, Data(text.utf8)) }

    func copyTemplate(_ path: String) throws {
        try write(path, Data(contentsOf: templateProfile.appendingPathComponent(path)))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private let tinyPDF = Data("%PDF-1.4\n%%EOF\n".utf8)

@Suite("Profile folder")
struct ProfileFolderTests {
    @Test("the template profile reads whole, with nothing left out")
    func template() throws {
        let profile = try ProfileFolder.read(templateProfile)
        #expect(profile.notes == [])
        #expect(profile.updated == "2027-01-04")
        let summary = profile.summary
        #expect(summary.hasPlan)
        #expect(summary.roadmapItems == 3)
        #expect(summary.cards == 2)
        #expect(summary.documents == ["Sample loan letter.pdf", "Sample sale agreement.pdf"])
        #expect(summary.media == [])
        #expect(summary.resume == ["facts.json", "name.txt", "resume.pdf", "resume.tex"])
        #expect(summary.updates == ["2027-02-01-registration-booked.json"])
        #expect(summary.hubHost == "hub.example.com")
        #expect(summary.hasSheetAddress)
        #expect(summary.line == "Plan: 1, 3 roadmap items. Cards: 2. Documents: 2. Résumé: yes. Hub address: yes")
    }

    @Test("every document the template plan names is in the template")
    func templateDocumentsMatch() throws {
        let profile = try ProfileFolder.read(templateProfile)
        let named = profile.plan?.homeStatus?.documents.compactMap(\.bundledFile) ?? []
        #expect(Set(named) == Set(profile.documents.map(\.name)))
        #expect(!named.isEmpty)
    }

    @Test("every part is optional")
    func missingParts() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.plan == nil && profile.connection == nil && profile.updated == nil)
        #expect(profile.documents.isEmpty && profile.media.isEmpty && profile.resume.isEmpty && profile.updates.isEmpty)
        #expect(profile.summary.cards == 2)
        #expect(profile.summary.line == "Plan: none. Cards: 2. Documents: 0. Résumé: no. Hub address: no")
    }

    @Test("a folder with nothing Hub reads is refused, not imported as empty")
    func empty() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("notes/readme.txt", "hello")
        try scratch.write("profile.json", #"{"format":"hub-profile","version":1}"#)
        #expect(throws: ProfileError.nothingToImport) { try ProfileFolder.read(scratch.root) }
    }

    @Test("a file is not a folder")
    func notAFolder() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        let file = try scratch.write("x.json", "{}")
        #expect(throws: ProfileError.notAFolder) { try ProfileFolder.read(file) }
    }

    @Test("another format or a newer version is refused outright")
    func format() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        try scratch.write("profile.json", #"{"format":"something-else","version":1}"#)
        #expect(throws: ProfileError.notAProfile) { try ProfileFolder.read(scratch.root) }
        try scratch.write("profile.json", #"{"format":"hub-profile","version":2}"#)
        #expect(throws: ProfileError.newerVersion) { try ProfileFolder.read(scratch.root) }
        try scratch.write("profile.json", "not json")
        #expect(throws: ProfileError.notAProfile) { try ProfileFolder.read(scratch.root) }
    }

    @Test("unknown entries, the Mac-side folders included, are ignored without a word")
    func unknownEntries() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        for path in ["build.json", "public-tree.json", "signing/app.mobileprovision", "backups/a.hubbackup", "release/x",
                     "plan/phone/plan.json", "plan/specs/s.json", "cards/phone/cards.json", "cards/seed-input/profiles.json",
                     ".DS_Store", "documents/.DS_Store"] {
            try scratch.write(path, "secret")
        }
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.notes == [])
        #expect(ProfileFolder.list(scratch.root).files.map(\.path) == ["cards/CardsPersonal.json"])
    }

    @Test("a name the app could not look up safely is left out and said so")
    func badNames() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("documents/good.pdf", tinyPDF)
        try scratch.write("documents/ padded.pdf", tinyPDF)
        try scratch.write("documents/back\\slash.pdf", tinyPDF)
        try scratch.write("documents/\(String(repeating: "n", count: 130)).pdf", tinyPDF)
        try scratch.write("documents/turn\u{202E}fdp.pdf", tinyPDF)
        try scratch.write("documents/word.docx", "x")
        try scratch.write("media/clip.exe", "x")
        try scratch.write("plan/updates/note.txt", "x")
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.documents.map(\.name) == ["good.pdf"])
        #expect(profile.media.isEmpty && profile.updates.isEmpty)
        #expect(profile.notes.count == 7)
    }

    @Test("a link pointing out of the folder is not followed, for a file or a whole subfolder")
    func symbolicLinks() throws {
        let outside = try ScratchProfile(); defer { outside.remove() }
        let secret = try outside.write("secret.pdf", tinyPDF)
        try outside.write("docs/other.pdf", tinyPDF)
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        try scratch.write("media/keep.mp4", "x")
        try FileManager.default.createSymbolicLink(at: scratch.root.appendingPathComponent("media/linked.mp4"), withDestinationURL: secret)
        try FileManager.default.createSymbolicLink(at: scratch.root.appendingPathComponent("documents"),
                                                   withDestinationURL: outside.root.appendingPathComponent("docs"))
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.documents.isEmpty)
        #expect(profile.media.map(\.name) == ["keep.mp4"])
        #expect(Set(profile.notes.map(\.path)) == ["documents", "media/linked.mp4"])
    }

    @Test("a file over its limit is left out; a folder over the total is refused")
    func oversize() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("documents/big.pdf", tinyPDF + Data(count: 100))
        try scratch.write("documents/small.pdf", tinyPDF)
        try scratch.copyTemplate("plan/PersonalPlan.json")
        var limits = ProfileLimits.standard
        limits.documentBytes = 50
        limits.planBytes = 100
        let profile = try ProfileFolder.read(scratch.root, limits: limits)
        #expect(profile.documents.map(\.name) == ["small.pdf"])
        #expect(profile.plan == nil)
        #expect(profile.notes.map(\.path).sorted() == ["documents/big.pdf", "plan/PersonalPlan.json"])
        limits = .standard
        limits.totalBytes = 10
        #expect(throws: ProfileError.tooLarge) { try ProfileFolder.read(scratch.root, limits: limits) }
    }

    @Test("past the count limit the rest are left out, in name order")
    func tooMany() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        for n in 1...4 { try scratch.write("documents/\(n).pdf", tinyPDF) }
        var limits = ProfileLimits.standard
        limits.documents = 2
        let profile = try ProfileFolder.read(scratch.root, limits: limits)
        #expect(profile.documents.map(\.name) == ["1.pdf", "2.pdf"])
        #expect(profile.notes.map(\.path) == ["documents/3.pdf", "documents/4.pdf"])
    }

    @Test("a file that is not what its place says is left out with a reason that quotes nothing from it")
    func wrongContent() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("plan/PersonalPlan.json", #"{"title":"SECRETWORD"}"#)
        try scratch.write("cards/CardsPersonal.json", "SECRETWORD")
        try scratch.write("documents/fake.pdf", "SECRETWORD")
        try scratch.write("resume/resume.pdf", "SECRETWORD")
        try scratch.write("resume/facts.json", "SECRETWORD")
        try scratch.write("resume/resume.tex", Data([0xFF, 0xFE, 0x00]))
        try scratch.write("plan/updates/a.json", #"{"id":"","summary":"SECRETWORD","ops":[]}"#)
        try scratch.write("plan/updates/b.json", #"{"id":"b","summary":"s","ops":[{"op":"move","path":"/a"}]}"#)
        try scratch.write("resume/name.txt", "ok")
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.plan == nil && profile.cards == nil)
        #expect(profile.documents.isEmpty && profile.updates.isEmpty)
        #expect(profile.resume.map(\.name) == ["name.txt"])
        #expect(profile.notes.count == 8)
        #expect(!profile.notes.contains { $0.reason.contains("SECRETWORD") })
    }

    @Test("a profile's older plan imports, as the app reads an older plan of its own")
    func olderPlan() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        let bytes = try Data(contentsOf: templateProfile.appendingPathComponent("plan/PersonalPlan.json"))
        var tree = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        tree["schemaVersion"] = 1
        // Keys a plan written by an earlier build may not have had.
        for key in ["generalNotes", "snags", "furniture", "evidence"] { tree[key] = nil }
        try scratch.write("plan/PersonalPlan.json", try JSONSerialization.data(withJSONObject: tree))
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.notes == [])
        let plan = try #require(profile.plan)
        #expect(plan.schemaVersion == PlanData.currentSchemaVersion)
        #expect(plan.title == tree["title"] as? String)
    }

    @Test("a plan from a newer Hub is left out and says so")
    func newerPlan() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("documents/a.pdf", tinyPDF)
        try scratch.write("plan/PersonalPlan.json", #"{"schemaVersion":99,"inputs":{}}"#)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.plan == nil)
        #expect(profile.notes.map(\.reason) == [PlanReadError.newer(version: 99).localizedDescription])
    }

    @Test("a plan that fails the app's own checks is left out, naming the field")
    func invalidPlan() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        var plan = try ProfileFolder.read(templateProfile).plan!
        plan.asOf = "yesterday"
        try scratch.write("plan/PersonalPlan.json", try JSONEncoder().encode(plan))
        try scratch.write("documents/a.pdf", tinyPDF)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.plan == nil)
        #expect(profile.notes.first?.reason.contains("asOf") == true)
    }

    @Test("a token or key in the connection file is never read, and the file says so")
    func connectionSecrets() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("hub/connection.json", #"{"address":"https://hub.example.com/","token":"SECRETWORD","key":"k"}"#)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.connection?.address?.absoluteString == "https://hub.example.com")
        #expect(profile.connection?.sheetAddress == nil)
        #expect(profile.notes.map(\.path) == ["hub/connection.json"])
        #expect(!profile.notes.contains { $0.reason.contains("SECRETWORD") })
    }

    @Test("an address that is not safe to send a token to is not offered", arguments: [
        "http://hub.example.com", "https://user:pass@hub.example.com", "https://hub.example.com/?t=1",
        "https://", "ftp://hub.example.com", "hub.example.com",
    ])
    func unsafeAddress(_ address: String) throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.copyTemplate("cards/CardsPersonal.json")
        try scratch.write("hub/connection.json", #"{"address":"\#(address)","sheetAddress":"https://example.com/macros/s/x/exec"}"#)
        let profile = try ProfileFolder.read(scratch.root)
        #expect(profile.connection == nil)
        #expect(profile.notes.count == 2)
    }

    @Test("an iCloud placeholder stands for the file it names")
    func placeholders() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        try scratch.write("documents/.Deed.pdf.icloud", "stub")
        let listed = ProfileFolder.list(scratch.root).files
        #expect(listed.map(\.path) == ["documents/Deed.pdf"])
        #expect(listed.first?.url.lastPathComponent == "Deed.pdf")
    }

    @Test("the plan's own pending updates are applied for an import, as a fresh install applies them")
    func pendingPatches() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        var plan = try ProfileFolder.read(templateProfile).plan!
        plan.pendingPatches = [
            PlanPatchGroup(id: "fits", summary: "s", ops: [
                PlanPatchOp(op: "test", path: "/propertyName", value: .string("Sample House")),
                PlanPatchOp(op: "replace", path: "/propertyName", value: .string("Renamed House"))]),
            PlanPatchGroup(id: "stale", summary: "s", ops: [
                PlanPatchOp(op: "test", path: "/propertyName", value: .string("Other"))]),
        ]
        try scratch.write("plan/PersonalPlan.json", try JSONEncoder().encode(plan))
        let ready = try #require(try ProfileFolder.read(scratch.root).planForImport(today: "2027-01-05"))
        #expect(ready.plan.propertyName == "Renamed House")
        #expect(ready.plan.pendingPatches == nil)
        #expect(ready.applied == 1 && ready.skipped == 1)
    }
}
