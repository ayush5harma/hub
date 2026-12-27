import Foundation
import UIKit
import XCTest
import HubCore
@testable import Hub

/// The résumé's files, its Update with AI sheet and its backup, in temporary folders with a fake hub.
/// Everything about the person and the jobs is invented.
@MainActor final class ResumeStoreTests: XCTestCase {
    private final class FakeHub: ResumeHubbing, @unchecked Sendable {
        var types = ["resume-update", "resume-compile"]
        var failure: Error?
        var tex = "\\begin{document}\nNew words\n\\end{document}"
        var pdf = ResumeStoreTests.pdf("New words")
        private(set) var updates: [ResumeUpdateRequest] = []
        private(set) var compiles: [ResumeCompileRequest] = []
        /// False is a hub with PDF builds off: no compile job, and an update answers without a PDF.
        var buildsPDF = true {
            didSet { types = buildsPDF ? ["resume-update", "resume-compile"] : ["resume-update"] }
        }

        func resumeTypes() async throws -> [String] { types }
        func resumeUpdate(_ input: ResumeUpdateRequest) async throws -> ResumeUpdateResult {
            updates.append(input)
            if let failure { throw failure }
            return ResumeUpdateResult(tex: tex, summary: "A summary that says nothing about the change.",
                                      build: buildsPDF ? ResumeBuild(pdf: pdf, pages: 1, warnings: ["A warning."]) : nil,
                                      warnings: ["A warning."])
        }
        func resumeCompile(_ input: ResumeCompileRequest) async throws -> ResumeBuild {
            compiles.append(input)
            if let failure { throw failure }
            return ResumeBuild(pdf: pdf, pages: 1)
        }
    }

    private var root: URL!
    private var folder: URL { root.appendingPathComponent("Library/Application Support/Hub/Resume", isDirectory: true) }
    private let hub = FakeHub()
    private var open: Set<String> = []

    private nonisolated static let source = "\\begin{document}\nOld words\n\\end{document}"

    nonisolated static func pdf(_ text: String, pages: Int = 1) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for _ in 0..<pages {
                context.beginPage()
                NSAttributedString(string: text, attributes: [.font: UIFont(name: "Helvetica", size: 12)!, .ligature: 0])
                    .draw(at: CGPoint(x: 48, y: 48))
            }
        }
    }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("resume-\(UUID().uuidString)", isDirectory: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func store(seed: ResumeSeed = ResumeSeed(), hub: (any ResumeHubbing)? = nil) -> ResumeStore {
        let hub = hub ?? self.hub
        return ResumeStore(directory: folder, seed: seed, hub: { hub }, openLeadIDs: { [weak self] in self?.open ?? [] })
    }

    /// A store holding one kept résumé.
    private func filled() -> ResumeStore {
        let store = store()
        XCTAssertTrue(store.keep(draft("Old words", tex: Self.source)))
        return store
    }

    private func draft(_ label: String, tex: String?, made: Date = Date(timeIntervalSince1970: 1_790_000_000)) -> ResumeDraft {
        ResumeDraft(tex: tex, pdf: Self.pdf(label), label: label, fileName: "Alex Rivers - Resume.pdf", made: made)
    }

    private func read(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent("picked/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    private func lead(_ id: String = "lead-1", status: JobLeadStatus = .shortlisted) -> JobLead {
        JobLead(id: id, company: "Example Robotics", role: "Platform Engineer", link: "https://example.com/jobs/1",
                foundOn: nil, status: status, note: "A friend works there.")
    }

    private func model(_ store: ResumeStore, lead: JobLead? = nil, leads: [JobLead] = [],
                       hub: (any ResumeHubbing)? = nil, noHub: Bool = false) -> ResumeUpdateModel {
        let hub: (any ResumeHubbing)? = noHub ? nil : (hub ?? self.hub)
        return ResumeUpdateModel(lead: lead, leads: leads, store: store, hub: { hub })
    }

    private func answered(_ model: ResumeUpdateModel) async {
        for _ in 0..<200 where model.running { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(model.running)
    }

    // MARK: first launch

    func testAnEmptyFolderTakesTheBundledResumeAndItsName() throws {
        let seed = ResumeSeed.named("Demo")
        XCTAssertNotNil(seed.tex); XCTAssertNotNil(seed.pdf); XCTAssertNotNil(seed.facts); XCTAssertNotNil(seed.name)
        let store = store(seed: seed)
        let main = try XCTUnwrap(store.main)
        XCTAssertEqual(main.fileName, "Alex Rivers - Resume.pdf")
        XCTAssertEqual(main.pages, 1)
        XCTAssertEqual(read("resume.tex"), try Data(contentsOf: XCTUnwrap(seed.tex)))
        XCTAssertEqual(read("resume.pdf"), try Data(contentsOf: XCTUnwrap(seed.pdf)))
        XCTAssertEqual(read("facts.json"), try Data(contentsOf: XCTUnwrap(seed.facts)))
        XCTAssertEqual(store.sharePDF(main)?.lastPathComponent, "Alex Rivers - Resume.pdf")
        XCTAssertEqual(store.shareTex(main)?.lastPathComponent, "Alex Rivers - Resume.tex")
        XCTAssertEqual(store.reading(of: main)?.check.findings, [], "the demo's own PDF must pass the check")
        // The next launch finds it there and adds nothing.
        XCTAssertEqual(self.store(seed: seed).library, store.library)
    }

    func testWithoutANameFileThePDFIsCalledResume() throws {
        var seed = ResumeSeed.named("Demo")
        seed.name = nil
        XCTAssertEqual(store(seed: seed).main?.fileName, "Resume.pdf")
    }

    func testAResumeAlreadyOnThePhoneIsNeverOverwritten() throws {
        let mine = Self.pdf("Mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("my source".utf8).write(to: folder.appendingPathComponent("resume.tex"))
        try mine.write(to: folder.appendingPathComponent("resume.pdf"))
        let store = store(seed: .named("Demo"))
        XCTAssertEqual(read("resume.tex"), Data("my source".utf8))
        XCTAssertEqual(read("resume.pdf"), mine)
        XCTAssertEqual(store.library.copies.count, 1)
        XCTAssertEqual(store.main.flatMap(store.tex), "my source")
    }

    func testABundleWithNoResumeLeavesTheFolderEmpty() {
        let store = store()
        XCTAssertNil(store.main)
        XCTAssertNil(read("index.json"))
    }

    func testAnUnreadableIndexIsSetAsideAndTheResumeKept() throws {
        _ = filled()
        try Data("{".utf8).write(to: folder.appendingPathComponent("index.json"))
        let store = store(seed: .named("Demo"))
        XCTAssertEqual(store.main.flatMap(store.tex), Self.source)
        XCTAssertNotNil(store.problem)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(kept.contains { $0.hasPrefix("index-unreadable-") }, "\(kept)")
    }

    // MARK: the name it is shared under

    /// A profile import copies resume.pdf, resume.tex and name.txt into the folder before any index exists.
    func testAProfilesNameFileNamesTheResumeItCameWith() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("my source".utf8).write(to: folder.appendingPathComponent("resume.tex"))
        try Self.pdf("Mine").write(to: folder.appendingPathComponent("resume.pdf"))
        try Data("\n  Sam Doe - Resume.pdf\nnot this line\n".utf8).write(to: folder.appendingPathComponent("name.txt"))
        let store = store()
        let main = try XCTUnwrap(store.main)
        XCTAssertEqual(store.sharePDF(main)?.lastPathComponent, "Sam Doe - Resume.pdf")
        XCTAssertEqual(store.shareTex(main)?.lastPathComponent, "Sam Doe - Resume.tex")
    }

    func testANameFileImportedOverKeptCopiesRenamesEveryShare() throws {
        let store = filled()
        XCTAssertTrue(store.keep(draft("Tailored", tex: "tailored"), job: ResumeJob(lead: lead())))
        try Data("Sam Doe".utf8).write(to: folder.appendingPathComponent("name.txt"))
        let main = try XCTUnwrap(store.main), job = try XCTUnwrap(store.library.jobCopies.first)
        XCTAssertEqual(store.sharePDF(main)?.lastPathComponent, "Sam Doe.pdf")
        XCTAssertEqual(store.sharePDF(job)?.lastPathComponent, "Sam Doe - Example Robotics.pdf")
    }

    func testABundledNameNamesAResumeThatHadNone() throws {
        var unnamed = ResumeSeed.named("Demo")
        unnamed.name = nil
        XCTAssertEqual(store(seed: unnamed).main?.fileName, "Resume.pdf")
        // The next build carries a name file; the index already exists.
        let named = store(seed: .named("Demo"))
        let main = try XCTUnwrap(named.main)
        XCTAssertEqual(named.sharePDF(main)?.lastPathComponent, "Alex Rivers - Resume.pdf")
    }

    func testABlankNameFileChangesNothing() throws {
        let store = filled()
        try Data(" \n".utf8).write(to: folder.appendingPathComponent("name.txt"))
        let main = try XCTUnwrap(store.main)
        XCTAssertEqual(store.sharePDF(main)?.lastPathComponent, "Alex Rivers - Resume.pdf")
    }

    // MARK: copies

    func testKeepingRestoringAndDeletingKeepTheTwoMainFilesInStep() throws {
        let store = filled()
        let first = try XCTUnwrap(store.main)
        XCTAssertTrue(store.keep(draft("Newer", tex: "newer source")))
        XCTAssertEqual(read("resume.tex"), Data("newer source".utf8))
        XCTAssertEqual(store.library.history.map(\.id), [first.id])

        XCTAssertTrue(store.restore(first.id))
        XCTAssertEqual(read("resume.tex"), Data(Self.source.utf8))
        XCTAssertEqual(read("resume.pdf"), try Data(contentsOf: XCTUnwrap(store.pdfURL(of: first))))

        let newer = try XCTUnwrap(store.library.history.first)
        XCTAssertTrue(store.delete(newer.id))
        XCTAssertEqual(store.library.copies.count, 1)
        XCTAssertNil(read("versions/\(newer.id).tex"))
        XCTAssertNil(read("versions/\(newer.id).pdf"))
        XCTAssertFalse(store.delete(first.id), "the main résumé stays")
    }

    func testACopyForAJobIsNamedForTheCompanyAndLeavesTheMainAlone() throws {
        let store = filled()
        let before = read("resume.tex")
        XCTAssertTrue(store.keep(draft("Tailored", tex: "tailored"), job: ResumeJob(lead: lead())))
        let copy = try XCTUnwrap(store.library.jobCopies.first)
        XCTAssertEqual(copy.fileName, "Alex Rivers - Resume - Example Robotics.pdf")
        XCTAssertEqual(store.sharePDF(copy)?.lastPathComponent, copy.fileName)
        XCTAssertEqual(read("resume.tex"), before)
    }

    func testDroppedCopiesLoseTheirFiles() throws {
        let store = filled()
        let first = try XCTUnwrap(store.main)
        for index in 1...ResumeLibrary.kept + 1 {
            XCTAssertTrue(store.keep(draft("v\(index)", tex: "v\(index)", made: Date(timeIntervalSince1970: 1_790_000_000 + Double(index)))))
        }
        XCTAssertEqual(store.library.history.count, ResumeLibrary.kept)
        XCTAssertNil(store.library.copy(first.id))
        XCTAssertNil(read("versions/\(first.id).pdf"))
    }

    // MARK: bringing in and rebuilding

    func testBringingInASourceAndItsPDFNeedsNoHub() async throws {
        let store = filled()
        let pdf = Self.pdf("Brought")
        let urls = [try file("cv.tex", Data("brought source".utf8)), try file("Alex R - CV.pdf", pdf)]
        let done = await store.bringIn(urls)
        XCTAssertTrue(done)
        XCTAssertEqual(store.main?.fileName, "Alex R - CV.pdf")
        XCTAssertEqual(read("resume.tex"), Data("brought source".utf8))
        XCTAssertEqual(read("resume.pdf"), pdf)
        XCTAssertEqual(store.library.history.count, 1)
        XCTAssertEqual(hub.compiles.count, 0)
    }

    func testAPDFOnItsOwnHasNoSourceToUpdate() async throws {
        let store = filled()
        let done = await store.bringIn([try file("Only.pdf", Self.pdf("Only"))])
        XCTAssertTrue(done)
        XCTAssertEqual(store.main?.hasTex, false)
        XCTAssertNil(read("resume.tex"), "the old source does not belong to the new PDF")
        XCTAssertFalse(model(store).hasSource)
    }

    func testASourceOnItsOwnIsBuiltByTheHubAndKeepsTheName() async throws {
        let store = filled()
        let done = await store.bringIn([try file("new.tex", Data("alone".utf8))])
        XCTAssertTrue(done)
        XCTAssertEqual(hub.compiles.map(\.tex), ["alone"])
        XCTAssertEqual(read("resume.pdf"), hub.pdf)
        XCTAssertEqual(store.main?.fileName, "Alex Rivers - Resume.pdf")
    }

    func testASourceThatCannotBeBuiltIsNotKept() async throws {
        let store = filled()
        let before = store.library
        let tex = try file("new.tex", Data("alone".utf8))

        hub.failure = HubBridgeError.jobFailed("resume-compile: ! Missing $ inserted.")
        var done = await store.bringIn([tex])
        XCTAssertFalse(done)
        XCTAssertEqual(store.problem?.log, "! Missing $ inserted.")

        hub.failure = nil
        hub.types = []
        done = await store.bringIn([tex])
        XCTAssertFalse(done)
        XCTAssertEqual(store.problem, .cannotBuild)

        let unconnected = ResumeStore(directory: folder, seed: ResumeSeed(), hub: { nil }, openLeadIDs: { [] })
        done = await unconnected.bringIn([tex])
        XCTAssertFalse(done)
        XCTAssertEqual(unconnected.problem, .notConnected)
        XCTAssertEqual(store.library, before)
        XCTAssertNil(store.working)
    }

    func testFilesThatAreNotAResumeAreRefused() async throws {
        let store = filled()
        let before = store.library
        for urls in [[], [try file("notes.txt", Data("x".utf8))], [try file("a.pdf", Data("not a pdf".utf8))],
                     [try file("b.tex", Data())], [try file("c.pdf", Self.pdf("c")), try file("d.pdf", Self.pdf("d"))]] {
            let done = await store.bringIn(urls)
            XCTAssertFalse(done, "\(urls)")
            XCTAssertNotNil(store.problem)
        }
        XCTAssertEqual(store.library, before)
    }

    func testRebuildingKeepsTheReplacedPDF() async {
        let store = filled()
        let done = await store.rebuild()
        XCTAssertTrue(done)
        XCTAssertEqual(read("resume.pdf"), hub.pdf)
        XCTAssertEqual(read("resume.tex"), Data(Self.source.utf8))
        XCTAssertEqual(store.library.history.count, 1)
    }

    // MARK: Update with AI

    func testNothingIsSavedBeforeKeepAndTheChangesComeFromTheSources() async throws {
        let store = filled()
        try Data(#"{"never":["x"]}"#.utf8).write(to: folder.appendingPathComponent("facts.json"))
        let before = store.library
        let model = model(store, leads: [lead(), lead("lead-2", status: .rejected)])
        XCTAssertEqual(model.leads.map(\.id), ["lead-1"], "only open leads are offered")
        XCTAssertFalse(model.canSend)
        model.instruction = "Say it better"
        model.send()
        XCTAssertTrue(model.running)
        await answered(model)

        let proposal = try XCTUnwrap(model.proposal)
        XCTAssertEqual(hub.updates.first?.facts, #"{"never":["x"]}"#)
        XCTAssertNil(hub.updates.first?.listing)
        XCTAssertEqual(proposal.changes, [ResumeChange(kind: .changed, before: "Old words", after: "New words")])
        XCTAssertEqual(proposal.warnings, ["A warning."])
        XCTAssertEqual(proposal.preview?.lastPathComponent, "Alex Rivers - Resume.pdf")
        XCTAssertEqual(store.library, before, "nothing is saved before Keep")
        XCTAssertEqual(read("resume.tex"), Data(Self.source.utf8))
        XCTAssertFalse(model.keep(forJobOnly: true), "there is no job to keep it for")

        XCTAssertTrue(model.keep(forJobOnly: false))
        XCTAssertNil(model.proposal)
        XCTAssertEqual(store.main?.instruction, "Say it better")
        XCTAssertEqual(store.main?.from, before.mainID)
        XCTAssertEqual(read("resume.tex"), Data(hub.tex.utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(proposal.preview).path))
    }

    func testALeadFromItsRowIsSentAsTheListingAndCanBeKeptForThatJobOnly() async throws {
        let store = filled()
        let model = model(store, lead: lead())
        XCTAssertEqual(model.leadID, "lead-1")
        XCTAssertTrue(model.canSend, "it opens ready to send")
        model.send()
        await answered(model)
        let listing = try XCTUnwrap(hub.updates.first?.listing)
        XCTAssertEqual(listing.company, "Example Robotics")
        XCTAssertEqual(listing.role, "Platform Engineer")
        XCTAssertTrue(listing.text.contains("A friend works there."))
        XCTAssertEqual(model.proposal?.preview?.lastPathComponent, "Alex Rivers - Resume - Example Robotics.pdf")
        XCTAssertTrue(model.keep(forJobOnly: true))
        XCTAssertEqual(read("resume.tex"), Data(Self.source.utf8))
        XCTAssertEqual(store.library.jobCopies.first?.job, ResumeJob(lead: lead()))
    }

    func testDiscardingSavesNothing() async {
        let store = filled()
        let before = store.library
        let model = model(store)
        model.instruction = "Anything"
        model.send()
        await answered(model)
        model.discard()
        XCTAssertNil(model.proposal)
        XCTAssertEqual(store.library, before)
    }

    func testWhatStopsAnUpdateIsSaidPlainly() async {
        let store = filled()
        func problem(_ failure: Error? = nil, types: [String]? = nil, noHub: Bool = false) async -> ResumeHub.Problem? {
            hub.failure = failure
            hub.types = types ?? ["resume-update"]
            let model = model(store, noHub: noHub)
            model.instruction = "Anything"
            model.send()
            await answered(model)
            XCTAssertNil(model.proposal)
            return model.problem
        }
        let notConnected = await problem(noHub: true)
        XCTAssertEqual(notConnected, .notConnected)
        let old = await problem(types: ["assistant", "resume-compile"])
        XCTAssertEqual(old, .cannotBuild)
        let unsafe = await problem(HubBridgeError.jobFailed("resume-unsafe: \\write"))
        XCTAssertEqual(unsafe?.message, "The rewrite used LaTeX commands your résumé does not use, so it was not accepted.")
        let build = await problem(HubBridgeError.jobFailed("resume-compile: ! Undefined control sequence."))
        XCTAssertEqual(build?.log, "! Undefined control sequence.")
        let other = await problem(HubBridgeError.busy)
        XCTAssertEqual(other?.message, HubBridgeError.busy.localizedDescription)

        hub.failure = nil
        hub.types = ["resume-update"]
        hub.pdf = Data("%PDF but not really".utf8)
        let broken = model(store)
        broken.instruction = "Anything"
        broken.send()
        await answered(broken)
        XCTAssertNil(broken.proposal)
        XCTAssertEqual(broken.problem?.message, "The PDF the hub sent could not be opened.")
    }

    // MARK: a hub that does not build PDFs

    func testAnUpdateWithNoPDFKeepsTheNewSource() async throws {
        hub.buildsPDF = false
        let store = filled()
        let before = store.library
        let oldPDF = try XCTUnwrap(read("resume.pdf"))
        let model = model(store)
        model.instruction = "Say it better"
        model.send()
        await answered(model)

        XCTAssertNil(model.problem, "no PDF is not a failure")
        let proposal = try XCTUnwrap(model.proposal)
        XCTAssertNil(proposal.preview)
        XCTAssertNil(proposal.reading)
        XCTAssertEqual(proposal.warnings, ["A warning."])
        XCTAssertEqual(proposal.changes, [ResumeChange(kind: .changed, before: "Old words", after: "New words")])
        XCTAssertEqual(store.library, before, "nothing is saved before Keep")

        XCTAssertTrue(model.keep(forJobOnly: false))
        let main = try XCTUnwrap(store.main)
        XCTAssertTrue(main.hasTex)
        XCTAssertFalse(main.hasPDF, "the old PDF does not belong to the new source")
        XCTAssertEqual(read("resume.tex"), Data(hub.tex.utf8))
        XCTAssertNil(read("resume.pdf"))
        let earlier = try XCTUnwrap(store.library.history.first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.pdfURL(of: earlier))), oldPDF)
    }

    /// The old PDF still matches an unchanged source, so saving a copy without one would only lose it.
    func testAnUnchangedSourceWithNoPDFIsNotKept() async throws {
        hub.buildsPDF = false
        hub.tex = Self.source
        let store = filled()
        let before = store.library
        let model = model(store)
        model.instruction = "Anything"
        model.send()
        await answered(model)
        XCTAssertEqual(model.proposal?.canKeep, false)
        XCTAssertFalse(model.keep(forJobOnly: false))
        XCTAssertEqual(store.library, before)
    }

    func testNoCompileIsStartedOnAHubThatDoesNotBuildPDFs() async throws {
        hub.buildsPDF = false
        let store = filled()
        XCTAssertFalse(store.lacksPDFBuilds, "not known before the hub was asked")
        await store.checkHub()
        XCTAssertTrue(store.lacksPDFBuilds)

        var done = await store.rebuild()
        XCTAssertFalse(done)
        XCTAssertEqual(store.problem, .noPDFBuilds)
        done = await store.bringIn([try file("new.tex", Data("alone".utf8))])
        XCTAssertFalse(done)
        XCTAssertEqual(store.problem, .noPDFBuilds)
        XCTAssertEqual(hub.compiles.count, 0)

        hub.buildsPDF = true
        await store.checkHub()
        XCTAssertFalse(store.lacksPDFBuilds)

        let unconnected = ResumeStore(directory: folder, seed: ResumeSeed(), hub: { nil }, openLeadIDs: { [] })
        await unconnected.checkHub()
        XCTAssertFalse(unconnected.lacksPDFBuilds, "with no hub the existing connection message says what is wrong")
    }

    func testTheNewRefusalsReadAsPlainSentencesWithNoServerText() {
        let unapproved = "Your hub has not approved this résumé's layout for building a PDF. Its operator approves it once with the hub's tex-approve tool."
        let link = "The change added a link that was not in your résumé, so it was not kept."
        for (message, detail, expected) in [
            ("unapproved-source: the rewrite has a preamble this hub does not approve; nothing was built", nil, unapproved),
            ("something else", "unapproved-source", unapproved),
            ("resume-link: the rewrite adds a link: https://example.com/x; nothing was built", nil, link),
            ("something else", "resume-link", link),
        ] as [(String, String?, String)] {
            let problem = ResumeHub.problem(HubBridgeError.jobFailed(message, detailClass: detail))
            XCTAssertEqual(problem, ResumeHub.Problem(message: expected), message)
        }
    }

    /// The job view carries `errorDetail` beside `error`; an older hub sends only `error`.
    func testTheHubClientReadsTheErrorDetail() async throws {
        let client = HubBridgeClientTests.client()
        for (view, expected) in [
            (#"{"status":"failed","error":"x","errorDetail":{"class":"unapproved-source","rule":"preamble"}}"#,
             HubBridgeError.jobFailed("x", detailClass: "unapproved-source")),
            (#"{"status":"failed","error":"x"}"#, .jobFailed("x")),
        ] {
            StubHub.shared.reset { method, _ in
                if method == "POST" { return (202, Data(#"{"jobId":"a3"}"#.utf8)) }
                return (200, Data(view.utf8))
            }
            do {
                _ = try await client.resumeCompile(ResumeCompileRequest(tex: "x"))
                XCTFail("a failed job should throw")
            } catch {
                XCTAssertEqual(error as? HubBridgeError, expected)
            }
        }
    }

    func testTheHubClientReadsAnUpdateWithNoPDF() async throws {
        let answer = #"{"status":"done","result":{"tex":"t","summary":"s","pdf":null,"pages":null,"engine":null,"warnings":["off"],"pdfSkipped":"off"}}"#
        StubHub.shared.reset { method, _ in
            if method == "POST" { return (202, Data(#"{"jobId":"a4"}"#.utf8)) }
            return (200, Data((method == "GET" ? answer : "{}").utf8))
        }
        let request = try ResumeUpdateRequest(tex: "x", instruction: "y", today: "2026-12-27", facts: nil, listing: nil)
        let result = try await HubBridgeClientTests.client().resumeUpdate(request)
        XCTAssertNil(result.build)
        XCTAssertEqual(result.tex, "t")
        XCTAssertEqual(result.warnings, [])
    }

    func testTheHubClientSendsTheJobAndReadsItsCode() async throws {
        let answer = #"{"status":"done","result":{"tex":"t","summary":"s","pdf":"\#(Self.pdf("x").base64EncodedString())","pages":1,"warnings":[],"engine":"e"}}"#
        StubHub.shared.reset { method, path in
            if method == "POST" { return (202, Data(#"{"jobId":"a1"}"#.utf8)) }
            return (200, Data((method == "GET" ? answer : "{}").utf8))
        }
        let client = HubBridgeClientTests.client()
        let request = try ResumeUpdateRequest(tex: "x", instruction: "y", today: "2026-12-27", facts: nil, listing: nil)
        let result = try await client.resumeUpdate(request)
        XCTAssertEqual(result.tex, "t")
        let sent = try XCTUnwrap(StubHub.shared.requests.first?.body)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        XCTAssertEqual(body["type"] as? String, "resume-update")
        XCTAssertEqual(Set((body["input"] as? [String: Any] ?? [:]).keys), ["tex", "instruction", "today"])
        XCTAssertTrue(StubHub.shared.requests.contains { $0.method == "DELETE" })

        StubHub.shared.reset { method, _ in
            if method == "POST" { return (202, Data(#"{"jobId":"a2"}"#.utf8)) }
            return (200, Data(#"{"status":"failed","error":"resume-unsafe: the rewrite adds write"}"#.utf8))
        }
        do {
            _ = try await client.resumeCompile(ResumeCompileRequest(tex: "x"))
            XCTFail("a failed job should throw")
        } catch {
            XCTAssertEqual(ResumeHub.problem(error).message,
                           "The rewrite used LaTeX commands your résumé does not use, so it was not accepted.")
        }
    }

    // MARK: the PDF

    func testTheStubHubDrawsAPDFThatPassesTheCheck() {
        let build = ResumeStubPDF.build("\\begin{document}\nFixed an on-device fault \\\\\nsecond line\n\\end{document}")
        let reading = ResumePDF.read(build.pdf)
        XCTAssertEqual(reading?.pages, 1)
        XCTAssertEqual(reading?.check.findings, [])
        XCTAssertEqual(ResumePDF.read(Self.pdf("two", pages: 2))?.check.findings, ["It runs to 2 pages, not one."])
        XCTAssertNil(ResumePDF.read(Data("plain".utf8)))
    }

    /// PDFKit splits a ligature back into its letters, so the fonts' tables are what give it away.
    func testLookalikeHyphensAndJoinedLettersAreFoundInARealPDF() throws {
        let table = """
        /CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /Adobe-Identity-UCS def /CMapType 2 def
        1 begincodespacerange <00> <FF> endcodespacerange
        2 beginbfchar
        <01> <2010>
        <02> <FB01>
        endbfchar
        endcmap CMapName currentdict /CMap defineresource pop end end
        """
        let content = "BT /F1 18 Tf 72 700 Td (on\\001device \\002xed) Tj ET"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /ToUnicode 6 0 R >>",
            "<< /Length \(table.utf8.count) >>\nstream\n\(table)\nendstream",
        ]
        var file = "%PDF-1.5\n", offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(file.utf8.count)
            file += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = file.utf8.count
        file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { file += String(format: "%010d 00000 n \n", offset) }
        file += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        let check = try XCTUnwrap(ResumePDF.read(Data(file.utf8))).check
        XCTAssertEqual(check.hyphens, 1)
        XCTAssertEqual(check.ligatures, 1)
        XCTAssertEqual(check.findings.count, 2)
    }

    // MARK: backup

    /// Export, then import on an empty phone: the résumé, the job copies, the history and the index come
    /// back byte for byte.
    func testABackupBringsEveryCopyBackByteForByte() throws {
        final class Settings: BackupSettings, @unchecked Sendable {
            func all() -> [String: Any] { [:] }
            func set(_ value: Any?, forKey key: String) {}
        }
        final class Secrets: BackupSecrets, @unchecked Sendable {
            private var values: [[String]: String] = [:]
            func items() throws -> [BackupSecret] {
                values.filter { BackupInventory.classify(service: $0.key[0]) == .backedUp }
                    .map { BackupSecret(service: $0.key[0], account: $0.key[1], value: $0.value) }
            }
            func value(service: String, account: String) throws -> String? { values[[service, account]] }
            func set(_ item: BackupSecret) throws { values[[item.service, item.account]] = item.value }
            func remove(service: String, account: String) throws { values[[service, account]] = nil }
        }
        let folders = Dictionary(uniqueKeysWithValues: BackupInventory.folders.map { ($0.name, root.appendingPathComponent($0.path)) })
        let engine = BackupEngine(locations: .init(folders: folders, work: root.appendingPathComponent("Library/HubRestore")),
                                  settings: Settings(), secrets: Secrets())
        let kept = store(seed: .named("Demo"))
        open = ["lead-1"]
        XCTAssertTrue(kept.keep(draft("Second", tex: "second")))
        XCTAssertTrue(kept.keep(draft("For Robotics", tex: "tailored"), job: ResumeJob(lead: lead())))

        func everything() -> [String: Data] {
            let paths = FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String } ?? []
            return Dictionary(uniqueKeysWithValues: paths.compactMap { path in read(path).map { (path, $0) } })
        }
        let before = everything()
        XCTAssertEqual(Set(before.keys).intersection(["index.json", "resume.tex", "resume.pdf", "facts.json"]).count, 4)
        XCTAssertEqual(before.keys.filter { $0.hasPrefix("versions/") }.count, 6)

        let file = root.appendingPathComponent("copy.hubbackup")
        try engine.pack(engine.capture(), to: file, password: nil, createdAt: Date(), appVersion: "test", appBuild: "1")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Library/Application Support"))
        try engine.restore(engine.open(file, password: nil))

        XCTAssertEqual(everything(), before)
        let back = store(seed: .named("Demo"))
        XCTAssertEqual(back.library, kept.library)
        XCTAssertEqual(everything(), before, "loading it again changes nothing")
    }
}
