import XCTest
@testable import HubCore

/// "What changed", read from two LaTeX sources on the phone. The person and employers are invented.
final class ResumeDiffTests: XCTestCase {
    private func source(_ body: [String], preamble: String = "\\documentclass[9pt]{extarticle}") -> String {
        ([preamble, "\\begin{document}"] + body + ["\\end{document}"]).joined(separator: "\n")
    }

    private let bullets = [
        "\\begin{itemize}[leftmargin=*]",
        "  \\item Built a \\textbf{billing service} handling 2M requests a day",
        "  \\item Mentored three engineers on the platform team",
        "  \\item Cut deploy time from 40 to 9 minutes",
        "\\end{itemize}",
    ]

    func testTheSameSourceHasNoChanges() {
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(bullets)), [])
        // Blank lines and indentation print nothing.
        let spaced = bullets.flatMap { ["", "    " + $0] }
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(spaced)), [])
    }

    func testARewrittenBulletReadsAsTwoSentences() {
        var next = bullets
        next[2] = "  \\item Mentored three platform engineers"
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(next)),
                       [ResumeChange(kind: .changed, before: "Mentored three engineers on the platform team",
                                     after: "Mentored three platform engineers")])
    }

    func testAReorderIsAMoveNotARemovalAndAnAddition() {
        var next = bullets
        next.swapAt(1, 3)
        let changes = ResumeDiff.changes(from: source(bullets), to: source(next))
        XCTAssertFalse(changes.isEmpty)
        XCTAssertEqual(Set(changes.map(\.kind)), [.moved])
    }

    func testAddedAndRemovedLinesSaySo() {
        var next = bullets
        next.remove(at: 3)
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(next)),
                       [ResumeChange(kind: .removed, before: "Cut deploy time from 40 to 9 minutes", after: nil)])
        XCTAssertEqual(ResumeDiff.changes(from: source(next), to: source(bullets)),
                       [ResumeChange(kind: .added, before: nil, after: "Cut deploy time from 40 to 9 minutes")])
    }

    func testAChangedNumberIsShown() {
        var next = bullets
        next[1] = "  \\item Built a \\textbf{billing service} handling 20M requests a day"
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(next)).first?.after,
                       "Built a billing service handling 20M requests a day")
    }

    /// A rewrite must not be able to change where a link goes without the owner seeing it.
    func testAChangedLinkAddressIsShownEvenWhenItsWordsStay() {
        let old = source(["\\href{https://example.com/alex}{Portfolio}"])
        let new = source(["\\href{https://elsewhere.example/x}{Portfolio}"])
        XCTAssertEqual(ResumeDiff.changes(from: old, to: new),
                       [ResumeChange(kind: .changed, before: "Portfolio (https://example.com/alex)",
                                     after: "Portfolio (https://elsewhere.example/x)")])
        let plain = source(["\\href{https://example.com/alex}{example.com/alex}"])
        XCTAssertEqual(ResumeDiff.readable("\\href{https://example.com/alex}{example.com/alex}"), "example.com/alex")
        XCTAssertEqual(ResumeDiff.changes(from: plain, to: source(["\\href{https://other.example}{example.com/alex}"])).first?.after,
                       "example.com/alex (https://other.example)")
    }

    func testAMarkupOnlyChangeIsListedAsFormattingWithItsSource() {
        var next = bullets
        next[2] = "  \\item Mentored \\textbf{three} engineers on the platform team"
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(next)),
                       [ResumeChange(kind: .formatting, before: "\\item Mentored three engineers on the platform team",
                                     after: "\\item Mentored \\textbf{three} engineers on the platform team")])
        let spaced = source(["\\vspace{2pt}", "Summary text"]), tighter = source(["\\vspace{8pt}", "Summary text"])
        XCTAssertEqual(ResumeDiff.changes(from: spaced, to: tighter).map(\.kind), [.formatting])
        XCTAssertEqual(ResumeDiff.changes(from: source(["Text"]), to: source(["Text", "% a hidden note"])).map(\.kind), [.formatting])
    }

    func testAChangedPreambleIsNeverReadAsAWordingChange() {
        let changes = ResumeDiff.changes(from: source(["Text"]), to: source(["Text"], preamble: "\\documentclass{article}"))
        XCTAssertEqual(changes.map(\.kind), [.formatting])
    }

    func testSentencesWrappedOverSeveralSourceLinesStayWhole() {
        let old = source(["\\section*{Summary}", "Backend engineer who builds", "payment systems for small shops."])
        let new = source(["\\section*{Summary}", "Backend engineer who builds", "ledger systems for small shops."])
        XCTAssertEqual(ResumeDiff.changes(from: old, to: new),
                       [ResumeChange(kind: .changed, before: "Backend engineer who builds payment systems for small shops.",
                                     after: "Backend engineer who builds ledger systems for small shops.")])
    }

    func testMarkupIsStrippedToWhatThePageSays() {
        XCTAssertEqual(ResumeDiff.readable("\\textbf{Acme} \\& Sons \\hfill 2022 -- 2024 \\\\[2pt]"), "Acme & Sons 2022 – 2024")
        XCTAssertEqual(ResumeDiff.readable("\\item[Languages] Swift, Go % not shown"), "Languages Swift, Go")
        XCTAssertEqual(ResumeDiff.readable("Grew revenue 40\\% at \\$2M~ARR"), "Grew revenue 40% at $2M ARR")
        XCTAssertEqual(ResumeDiff.readable("\\textcolor{blue}{Lead} {\\small on-device} work"), "Lead on-device work")
        XCTAssertEqual(ResumeDiff.readable("\\begin{tabularx}{\\linewidth}{Xr} Engineer & 2024"), "Engineer · 2024")
        XCTAssertEqual(ResumeDiff.readable("\\resumeRole{Engineer}{Example Robotics}"), "Engineer Example Robotics")
        XCTAssertEqual(ResumeDiff.readable("\\url{https://example.com/a%20b}"), "https://example.com/a%20b")
    }

    /// A file saved with Windows line endings is the same file.
    func testLineEndingsDoNotMatter() {
        var next = bullets
        next[2] = "  \\item Mentored three platform engineers"
        let windows = source(next).replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: windows),
                       ResumeDiff.changes(from: source(bullets), to: source(next)))
        XCTAssertEqual(ResumeDiff.changes(from: source(bullets), to: source(bullets).replacingOccurrences(of: "\n", with: "\r\n")), [])
    }

    /// Words moved behind a `%` are no longer printed, whatever the characters around them say.
    func testWordsHiddenInACommentAreReportedAsGone() {
        let changes = ResumeDiff.changes(from: source(["Led the team %", "and the budget."]),
                                         to: source(["Led the team % and the budget."]))
        XCTAssertEqual(changes, [ResumeChange(kind: .changed, before: "Led the team and the budget.", after: "Led the team")])
        let hidden = ResumeDiff.changes(from: source(["\\item Ran payroll"]), to: source(["% \\item Ran payroll"]))
        XCTAssertTrue(hidden.contains(ResumeChange(kind: .removed, before: "Ran payroll", after: nil)), "\(hidden)")
    }

    func testBrokenMarkupDoesNotCrashOrLoop() {
        XCTAssertEqual(ResumeDiff.readable("\\textbf{open"), "open")
        XCTAssertEqual(ResumeDiff.readable("close} \\"), "close")
        XCTAssertEqual(ResumeDiff.readable("\\href{x"), "x")
        XCTAssertEqual(ResumeDiff.readable("\\begin"), "")
    }
}
