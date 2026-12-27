import XCTest
@testable import HubCore

/// What a job site's reader would miss in the PDF's text. All text is invented.
final class ResumeTextCheckTests: XCTestCase {
    func testCleanTextOnOnePageHasNoFindings() {
        let check = ResumeTextCheck(text: "Fixed an on-device bug", pages: 1)
        XCTAssertEqual(check.hyphens, 0)
        XCTAssertEqual(check.ligatures, 0)
        XCTAssertEqual(check.findings, [])
    }

    func testLookalikeHyphensAreCounted() {
        let check = ResumeTextCheck(text: "on\u{2010}device and re\u{2010}run, but self-hosted", pages: 1)
        XCTAssertEqual(check.hyphens, 2)
        XCTAssertEqual(check.findings,
                       ["2 hyphens are stored as a look-alike character, so a search for words like \"on-device\" can miss them."])
        XCTAssertEqual(ResumeTextCheck(text: "on\u{2010}device", pages: 1).findings,
                       ["1 hyphen is stored as a look-alike character, so a search for words like \"on-device\" can miss it."])
    }

    func testJoinedLettersAreFoundInTheTextOrInTheFontTables() {
        let text = ResumeTextCheck(text: "\u{FB01}xed o\u{FB03}ce \u{FB06}", pages: 1)
        XCTAssertEqual(text.ligatures, 3)
        let fonts = ResumeTextCheck(text: "fixed", pages: 1, ligatureShapes: 2)
        XCTAssertEqual(fonts.ligatures, 2)
        XCTAssertEqual(fonts.findings,
                       ["Joined letters such as \"fi\" are stored as one symbol, so a search for words like \"fixed\" can miss them."])
    }

    func testMoreThanOnePageAndUnreadablePagesAreFindings() {
        XCTAssertEqual(ResumeTextCheck(text: "a", pages: 2).findings, ["It runs to 2 pages, not one."])
        XCTAssertEqual(ResumeTextCheck(text: " \n", pages: 1).findings,
                       ["No text can be read from the PDF, so a job site sees an empty page."])
        XCTAssertEqual(ResumeTextCheck(text: "on\u{2010}device \u{FB00}", pages: 3).findings.count, 3)
    }

    func testFontTablesAreReadForJoinedLetters() {
        let table = """
        1 begincodespacerange
        <0000> <FFFF>
        endcodespacerange
        3 beginbfchar
        <0001> <0041>
        <0002> <FB01>
        <0003> <00660069>
        endbfchar
        3 beginbfrange
        <0010> <0012> <FAFF>
        <0020> <0021> [<FB02> <0042>]
        <0030> <0030> <2010>
        endbfrange
        """
        // FB01, FB00 and FB01 from the range starting at FAFF, and FB02 in the list.
        XCTAssertEqual(ResumeTextCheck.ligatureShapes(inToUnicode: table), 4)
        XCTAssertEqual(ResumeTextCheck.ligatureShapes(inToUnicode: "beginbfchar\n<01> <0041>\nendbfchar"), 0)
        XCTAssertEqual(ResumeTextCheck.ligatureShapes(inToUnicode: "nonsense <FB01>"), 0)
    }
}
