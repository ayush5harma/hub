import Foundation
import Testing
@testable import HubCore

// Release notes are remote text: only headings, lists, bold and inline code keep a shape, and nothing
// can become a link, an image or HTML.

private typealias Span = ReleaseMarkdown.Span

private func plain(_ markdown: String) -> String {
    ReleaseMarkdown.blocks(markdown).map { block in
        switch block {
        case .heading(_, let spans), .item(_, _, let spans), .paragraph(let spans): spans.map(\.text).joined()
        case .code(let text): text
        }
    }.joined(separator: "\n")
}

@Suite("Release notes' Markdown")
struct ReleaseMarkdownTests {
    @Test func headingsBulletsAndNumbers() {
        let blocks = ReleaseMarkdown.blocks("## What's new ##\n\n- One\n* Two\n  - Under two\n3. Three\nC# is not a heading")
        #expect(blocks == [
            .heading(level: 2, [Span("What's new")]),
            .item(marker: "\u{2022}", depth: 0, [Span("One")]),
            .item(marker: "\u{2022}", depth: 0, [Span("Two")]),
            .item(marker: "\u{2022}", depth: 1, [Span("Under two")]),
            .item(marker: "3.", depth: 0, [Span("Three")]),
            .paragraph([Span("C# is not a heading")]),
        ])
    }

    @Test func wrappedLinesStayInTheirParagraphOrItem() {
        #expect(ReleaseMarkdown.blocks("A line\r\nand its rest.\r\n\r\n- Item\n  continued") == [
            .paragraph([Span("A line and its rest.")]),
            .item(marker: "\u{2022}", depth: 0, [Span("Item continued")]),
        ])
    }

    @Test func boldAndInlineCode() {
        #expect(ReleaseMarkdown.spans("a **bold `x = 1`** and `**not bold**`") == [
            Span("a "), Span("bold ", bold: true), Span("x = 1", bold: true, code: true), Span(" and "),
            Span("**not bold**", code: true),
        ])
    }

    @Test func aLinkReadsAsItsTextAndAnImageAsItsDescription() {
        #expect(ReleaseMarkdown.spans("See [the **notes**](https://example.com/a_(b)) now") == [
            Span("See the "), Span("notes", bold: true), Span(" now"),
        ])
        #expect(plain("![A chart](https://example.com/c.png) and [![badge](https://example.com/b)](https://example.com)") == "A chart and badge")
        #expect(plain("<https://example.com/x> [eider](eider://install/https://example.com/a.ipa)") == "https://example.com/x eider")
    }

    @Test func htmlCommentsAreDropped() {
        #expect(plain("Before <!-- hidden\nmore hidden --> after <!--x--><!--y-->end") == "Before  after end")
    }

    @Test func fencedCodeIsKeptAsWrittenEvenWhenTheFenceNeverCloses() {
        #expect(ReleaseMarkdown.blocks("```sh\nmake **all**\n  run\n```\ntext") == [.code("make **all**\n  run"), .paragraph([Span("text")])])
        #expect(ReleaseMarkdown.blocks("```\ncut here") == [.code("cut here")])
    }

    @Test func unclosedMarksAreText() {
        for text in ["**bold never ends", "a `code never ends", "[label](never", "[never", "![never](", "<https://never", "a ** b", "<!-- never"] {
            #expect(plain(text) == text)
        }
    }

    @Test(arguments: ["[", "![", "[](", "**a ", "`", "<http://", "<", "<!--", "]("])
    func tenThousandUnclosedMarksDoNotStall(_ mark: String) {
        let text = String(repeating: mark, count: 10_000)
        let clock = ContinuousClock()
        let spent = clock.measure { _ = ReleaseMarkdown.blocks(text) }
        #expect(spent < .seconds(1), "\(mark) took \(spent)")
    }

    @Test func thousandsOfShortLinesDoNotStall() {
        let clock = ContinuousClock()
        for text in [String(repeating: "a\n", count: 10_000), String(repeating: "- a\n  b\n", count: 4_000)] {
            let spent = clock.measure { _ = ReleaseMarkdown.blocks(text) }
            #expect(spent < .seconds(1), "took \(spent)")
        }
    }
}
