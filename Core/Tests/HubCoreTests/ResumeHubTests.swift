import XCTest
@testable import HubCore

/// The `resume-update` and `resume-compile` wire types. Every name and line is invented.
final class ResumeHubTests: XCTestCase {
    private let pdf = Data("%PDF-1.5 example".utf8)

    private func decode<T: Decodable>(_ type: T.Type, _ object: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    private func answer(_ changes: [String: Any?] = [:]) -> [String: Any] {
        var object: [String: Any] = ["tex": "\\begin{document}x\\end{document}", "summary": "Shortened.",
                                     "pdf": pdf.base64EncodedString(), "pages": 1,
                                     "warnings": ["One warning."], "engine": "tectonic 0.15.0"]
        for (key, value) in changes { object[key] = value }
        return object
    }

    func testAnUpdateResultDecodesWithItsPDFBytes() throws {
        let result = try decode(ResumeUpdateResult.self, answer())
        XCTAssertEqual(result.tex, "\\begin{document}x\\end{document}")
        XCTAssertEqual(result.summary, "Shortened.")
        XCTAssertEqual(result.build?.pdf, pdf)
        XCTAssertEqual(result.build?.pages, 1)
        XCTAssertEqual(result.warnings, ["One warning."])
        XCTAssertEqual(result.build?.engine, "tectonic 0.15.0")
    }

    func testAPDFThatIsNotBase64OrNotAPDFIsRefused() {
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["pdf": "not base64 !!"])))
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["pdf": Data("<html>".utf8).base64EncodedString()])))
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["pdf": ""])))
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["pdf": nil])))
        XCTAssertThrowsError(try decode(ResumeBuild.self, ["pdf": Data("PK".utf8).base64EncodedString(), "pages": 1]))
    }

    /// A hub with PDF builds off (its default since 27 Dec 2026) answers with null for the PDF and says why.
    func testAnUpdateWithNoPDFDecodesWhenTheHubSaysItSkippedIt() throws {
        let why = "PDF builds are off on this hub."
        let skipped = answer(["pdf": NSNull(), "pages": NSNull(), "engine": NSNull(), "pdfSkipped": why,
                              "warnings": ["The preamble was put back.", why]])
        let result = try decode(ResumeUpdateResult.self, skipped)
        XCTAssertNil(result.build)
        XCTAssertEqual(result.tex, "\\begin{document}x\\end{document}")
        XCTAssertEqual(result.summary, "Shortened.")
        // The app says in its own words that there is no PDF, so the hub's sentence is not listed with the warnings.
        XCTAssertEqual(result.warnings, ["The preamble was put back."])
        // Left out altogether reads the same as null.
        XCTAssertNil(try decode(ResumeUpdateResult.self, answer(["pdf": nil, "pages": nil, "pdfSkipped": why])).build)
        // A compile job is asked for nothing but the PDF.
        XCTAssertThrowsError(try decode(ResumeBuild.self, skipped))
    }

    func testAMissingOrEmptySourceIsRefused() {
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["tex": nil])))
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["tex": ""])))
        XCTAssertThrowsError(try decode(ResumeUpdateResult.self, answer(["tex": "  \n "])))
    }

    func testACompileResultNeedsNoWarningsOrEngine() throws {
        let build = try decode(ResumeBuild.self, ["pdf": pdf.base64EncodedString(), "pages": 2])
        XCTAssertEqual(build.pages, 2)
        XCTAssertEqual(build.warnings, [])
        XCTAssertEqual(build.engine, "")
    }

    /// The hub answers 400 to a wrong type, so a field that is not there must be left out, not sent as null.
    func testARequestLeavesOutWhatItDoesNotHave() throws {
        let request = try ResumeUpdateRequest(tex: "x", instruction: "  Shorten the summary ", today: "2026-12-27",
                                              facts: "  ", listing: nil)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["tex", "instruction", "today"])
        XCTAssertEqual(sent["instruction"] as? String, "Shorten the summary")
    }

    func testARequestCarriesFactsAndTheListing() throws {
        let listing = ResumeListing(company: "Example Robotics", role: "Platform Engineer", text: "Role: Platform Engineer")
        let request = try ResumeUpdateRequest(tex: "x", instruction: "Tailor it", today: "2026-12-27",
                                              facts: "{\"never\":[]}", listing: listing)
        XCTAssertEqual(request.facts, "{\"never\":[]}")
        XCTAssertEqual(request.listing, listing)
    }

    func testTheHubsLimitsAreCheckedBeforeSending() {
        func failure(tex: String = "x", instruction: String = "y", facts: String? = nil) -> ResumeRequestError? {
            do {
                _ = try ResumeUpdateRequest(tex: tex, instruction: instruction, today: "2026-12-27", facts: facts, listing: nil)
                return nil
            } catch { return error as? ResumeRequestError }
        }
        XCTAssertEqual(failure(tex: ""), .noSource)
        XCTAssertEqual(failure(tex: String(repeating: "a", count: 60_001)), .sourceTooLong)
        XCTAssertNil(failure(tex: String(repeating: "a", count: 60_000)))
        XCTAssertEqual(failure(instruction: "  "), .noInstruction)
        XCTAssertEqual(failure(instruction: String(repeating: "a", count: 2_001)), .instructionTooLong)
        XCTAssertEqual(failure(facts: String(repeating: "a", count: 20_001)), .factsTooLong)
        // The hub counts as JavaScript does, in UTF-16 units.
        XCTAssertEqual(failure(instruction: String(repeating: "\u{1F600}", count: 1_001)), .instructionTooLong)
        XCTAssertThrowsError(try ResumeCompileRequest(tex: ""))
    }

    func testAListingIsCutToTheHubsLimitsAndNeverEmpty() {
        let listing = ResumeListing(company: String(repeating: "c", count: 250), role: "Engineer",
                                    text: String(repeating: "t", count: 9_000))
        XCTAssertEqual(listing.company.utf16.count, 200)
        XCTAssertEqual(listing.text.utf16.count, 8_000)
        let lead = JobLead(id: "a", company: "Example Robotics", role: "Platform Engineer", workMode: .hybrid,
                           location: "Example City", link: "https://example.com/jobs/1", foundOn: nil,
                           note: "A friend works there.")
        let made = ResumeListing(lead: lead)
        XCTAssertEqual(made.company, "Example Robotics")
        XCTAssertEqual(made.role, "Platform Engineer")
        XCTAssertEqual(made.text, """
        Role: Platform Engineer at Example Robotics
        Location: Example City (hybrid)
        Note: A friend works there.
        Posting: https://example.com/jobs/1
        """)
        let bare = JobLead(id: "b", company: "Sample Works", role: "Engineer", link: "", foundOn: nil)
        XCTAssertEqual(ResumeListing(lead: bare).text, "Role: Engineer at Sample Works")
    }

    func testAFailedJobIsKnownByItsCode() {
        XCTAssertEqual(ResumeJobFailure(message: "resume-unsafe: the rewrite used \\write"), .unsafe)
        XCTAssertEqual(ResumeJobFailure(message: "resume-compile: ! Undefined control sequence.\nl.12"),
                       .build(log: "! Undefined control sequence.\nl.12"))
        XCTAssertEqual(ResumeJobFailure(message: "resume-compile"), .build(log: ""))
        XCTAssertEqual(ResumeJobFailure(message: "resume-engine-missing: no tectonic here"), .noEngine)
        XCTAssertEqual(ResumeJobFailure(message: "timed out after 300 s"), .other)
    }

    func testTheCodesAHubWithPDFBuildsAndLinkRulesSends() {
        XCTAssertEqual(ResumeJobFailure(message: "unapproved-source: the rewrite uses a command; nothing was built"),
                       .unapprovedSource)
        XCTAssertEqual(ResumeJobFailure(message: "resume-link: the rewrite adds a link: https://example.com/x"), .addedLink)
        // errorDetail.class says the same as fields, and is read when it is there.
        XCTAssertEqual(ResumeJobFailure(message: "", detailClass: "unapproved-source"), .unapprovedSource)
        XCTAssertEqual(ResumeJobFailure(message: "", detailClass: "resume-link"), .addedLink)
        // A failed build's class is "compile"; the message still names the code.
        XCTAssertEqual(ResumeJobFailure(message: "resume-compile: the PDF did not build (source line 3).", detailClass: "compile"),
                       .build(log: "the PDF did not build (source line 3)."))
        // Only the code the message starts with counts for these two: the rest may quote the source.
        XCTAssertEqual(ResumeJobFailure(message: "resume-unsafe: the source uses resume-link"), .unsafe)
    }
}
