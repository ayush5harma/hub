import XCTest
@testable import HubCore

/// The index of kept résumé copies. Companies and roles are invented.
final class ResumeLibraryTests: XCTestCase {
    private func copy(_ id: String, _ day: Int, job: ResumeJob? = nil, from: String? = nil) -> ResumeCopy {
        ResumeCopy(id: id, createdAt: String(format: "2026-%02d-%02dT09:00:00Z", 1 + day / 28, 1 + day % 28),
                   label: "Copy \(id)", job: job, from: from, fileName: "Resume.pdf")
    }

    private let robotics = ResumeJob(leadID: "lead-1", company: "Example Robotics", role: "Platform Engineer")

    func testKeepingAsMainMovesTheOldMainToHistory() {
        var library = ResumeLibrary()
        XCTAssertEqual(library.keepAsMain(copy("a", 1), openLeadIDs: []), [])
        XCTAssertEqual(library.main?.id, "a")
        XCTAssertEqual(library.history, [])
        _ = library.keepAsMain(copy("b", 2, from: "a"), openLeadIDs: [])
        XCTAssertEqual(library.main?.id, "b")
        XCTAssertEqual(library.history.map(\.id), ["a"])
        XCTAssertEqual(library.jobCopies, [])
    }

    func testKeepingForAJobLeavesTheMainAlone() {
        var library = ResumeLibrary()
        _ = library.keepAsMain(copy("a", 1), openLeadIDs: [])
        _ = library.keepForJob(copy("j1", 2, from: "a"), job: robotics, openLeadIDs: ["lead-1"])
        _ = library.keepForJob(copy("j2", 3, from: "a"), job: robotics, openLeadIDs: ["lead-1"])
        XCTAssertEqual(library.main?.id, "a")
        XCTAssertEqual(library.jobCopies.map(\.id), ["j2", "j1"])
        XCTAssertEqual(library.jobCopies.first?.job, robotics)
        XCTAssertEqual(library.history, [])
    }

    func testKeepingAJobCopyAsMainDropsItsJob() {
        var library = ResumeLibrary()
        _ = library.keepAsMain(copy("a", 1, job: robotics), openLeadIDs: [])
        XCTAssertNil(library.main?.job)
    }

    func testRestoringAnEarlierCopySwapsItWithTheMain() {
        var library = ResumeLibrary()
        _ = library.keepAsMain(copy("a", 1), openLeadIDs: [])
        _ = library.keepAsMain(copy("b", 2), openLeadIDs: [])
        XCTAssertTrue(library.restore("a"))
        XCTAssertEqual(library.main?.id, "a")
        XCTAssertEqual(library.history.map(\.id), ["b"])
        XCTAssertFalse(library.restore("a"), "already the main")
        XCTAssertFalse(library.restore("missing"))
        _ = library.keepForJob(copy("j", 3), job: robotics, openLeadIDs: [])
        XCTAssertFalse(library.restore("j"), "a job copy is not an earlier main")
    }

    func testTheMainCannotBeDeleted() {
        var library = ResumeLibrary()
        _ = library.keepAsMain(copy("a", 1), openLeadIDs: [])
        _ = library.keepAsMain(copy("b", 2), openLeadIDs: [])
        XCTAssertNil(library.delete("b"))
        XCTAssertNil(library.delete("missing"))
        XCTAssertEqual(library.delete("a")?.id, "a")
        XCTAssertEqual(library.copies.map(\.id), ["b"])
    }

    func testHistoryIsCappedAtTheNewestTwenty() {
        var library = ResumeLibrary()
        var dropped: [String] = []
        for index in 0..<25 { dropped += library.keepAsMain(copy("m\(index)", index), openLeadIDs: []).map(\.id) }
        XCTAssertEqual(library.main?.id, "m24")
        XCTAssertEqual(library.history.count, ResumeLibrary.kept)
        XCTAssertEqual(library.history.first?.id, "m23")
        XCTAssertEqual(library.history.last?.id, "m4")
        XCTAssertEqual(dropped, ["m0", "m1", "m2", "m3"])
    }

    func testACopyForAnOpenLeadIsNeverDroppedAndForAClosedOneIs() {
        var library = ResumeLibrary()
        let closed = ResumeJob(leadID: "lead-2", company: "Sample Works", role: "Engineer")
        _ = library.keepAsMain(copy("main", 0), openLeadIDs: [])
        _ = library.keepForJob(copy("open", 0), job: robotics, openLeadIDs: ["lead-1"])
        _ = library.keepForJob(copy("closed", 0), job: closed, openLeadIDs: ["lead-1"])
        for index in 1...30 { _ = library.keepAsMain(copy("m\(index)", index), openLeadIDs: ["lead-1"]) }
        XCTAssertNotNil(library.copy("open"))
        XCTAssertNil(library.copy("closed"))
        XCTAssertEqual(library.history.count, ResumeLibrary.kept)
    }

    /// The copy that was on screen a moment ago must not vanish because it is old.
    func testTheCopyJustReplacedIsNotTheOneDropped() {
        var library = ResumeLibrary()
        for index in 1...21 { _ = library.keepAsMain(copy("m\(index)", index), openLeadIDs: []) }
        _ = library.keepAsMain(copy("old", 0), openLeadIDs: [])
        XCTAssertEqual(library.history.count, ResumeLibrary.kept)
        _ = library.keepAsMain(copy("new", 40), openLeadIDs: [])
        XCTAssertNotNil(library.copy("old"))
        XCTAssertEqual(library.history.count, ResumeLibrary.kept)
    }

    func testTheIndexSurvivesARoundTripAndOlderShapesDecode() throws {
        var library = ResumeLibrary()
        _ = library.keepAsMain(copy("a", 1), openLeadIDs: [])
        _ = library.keepForJob(copy("j", 2, from: "a"), job: robotics, openLeadIDs: [])
        let data = try JSONEncoder().encode(library)
        XCTAssertEqual(try JSONDecoder().decode(ResumeLibrary.self, from: data), library)
        let bare = Data(#"{"mainID":"a","copies":[{"id":"a","createdAt":"2026-12-27T09:00:00Z"}]}"#.utf8)
        let read = try JSONDecoder().decode(ResumeLibrary.self, from: bare)
        XCTAssertEqual(read.version, 1)
        XCTAssertEqual(read.main?.fileName, ResumeFileName.standard)
        XCTAssertEqual(read.main?.hasPDF, false)
        XCTAssertEqual(read.main?.hasTex, false)
    }

    func testALeadIsOpenUntilItIsRejectedOrSkipped() {
        let leads = JobLeadStatus.allCases.enumerated().map { index, status in
            JobLead(id: status.rawValue, company: "Example \(index)", role: "Engineer", link: "", foundOn: nil, status: status)
        }
        XCTAssertEqual(ResumeJob.openLeads(leads).map(\.id), ["new", "shortlisted", "applied", "interviewing", "offer"])
    }

    func testSharedFileNames() {
        XCTAssertEqual(ResumeFileName.pdf("Alex Rivers - Resume.pdf"), "Alex Rivers - Resume.pdf")
        XCTAssertEqual(ResumeFileName.pdf("Alex Rivers - Resume.PDF"), "Alex Rivers - Resume.pdf")
        XCTAssertEqual(ResumeFileName.pdf("  "), "Resume.pdf")
        XCTAssertEqual(ResumeFileName.pdf(nil), "Resume.pdf")
        XCTAssertEqual(ResumeFileName.pdf("../a/b:c\nd"), "a b c d.pdf")
        XCTAssertEqual(ResumeFileName.forJob("Alex Rivers - Resume.pdf", company: "Example Robotics"),
                       "Alex Rivers - Resume - Example Robotics.pdf")
        XCTAssertEqual(ResumeFileName.forJob("Resume.pdf", company: "A/B Labs"), "Resume - A B Labs.pdf")
        XCTAssertEqual(ResumeFileName.forJob("Resume.pdf", company: " "), "Resume.pdf")
        XCTAssertLessThanOrEqual(ResumeFileName.forJob("Resume.pdf", company: String(repeating: "x", count: 500)).utf8.count, 200)
        XCTAssertEqual(ResumeFileName.tex("Alex Rivers - Resume.pdf"), "Alex Rivers - Resume.tex")
    }
}
