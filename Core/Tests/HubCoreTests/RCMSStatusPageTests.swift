import Foundation
import XCTest
@testable import HubCore

/// The RCMS application-status page, read from sanitised captures of the real portal (fictional
/// numbers and names): the empty form, a search answer, its detailed view and "not found".
final class RCMSStatusPageTests: XCTestCase {
    static func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "html", subdirectory: "Fixtures"), name)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static let hiddenNames = ["__EVENTTARGET", "__EVENTARGUMENT", "__VIEWSTATE", "__VIEWSTATEGENERATOR",
                                      "__VIEWSTATEENCRYPTED", "__EVENTVALIDATION"]

    /// The form body as ordered name/value pairs, decoded the way ASP.NET reads it.
    private func pairs(_ body: Data) -> [(String, String)] {
        String(decoding: body, as: UTF8.self).split(separator: "&", omittingEmptySubsequences: false).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "?"
            }
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }
    }

    // MARK: Hidden fields and form bodies

    func testHiddenFieldsAreReadInPageOrder() throws {
        let fields = try RCMSStatusPage.hiddenFields(in: Self.fixture("rcms-status"))
        XCTAssertEqual(fields.map(\.name), Self.hiddenNames)
        XCTAssertEqual(fields.first { $0.name == "__VIEWSTATE" }?.value, "VIEWSTATE-EXAMPLE")
        XCTAssertEqual(fields.first { $0.name == "__EVENTVALIDATION" }?.value, "EVENTVALIDATION-EXAMPLE")
    }

    func testHiddenValuesAreEntityDecodedAndAttributeOrderDoesNotMatter() throws {
        let html = #"""
        <input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="/wEPDw+U==&amp;x&#43;" />
        <input value='gen' name='__VIEWSTATEGENERATOR' type='HIDDEN'>
        <input name="txtID" type="text" value="not hidden" />
        <input type="hidden" name="__EVENTVALIDATION" value="" />
        """#
        let fields = try RCMSStatusPage.hiddenFields(in: html)
        XCTAssertEqual(fields, [.init(name: "__VIEWSTATE", value: "/wEPDw+U==&x+"), .init(name: "__VIEWSTATEGENERATOR", value: "gen"),
                                .init(name: "__EVENTVALIDATION", value: "")])
    }

    func testAPageWithoutViewStateIsAChangedPage() {
        XCTAssertThrowsError(try RCMSStatusPage.hiddenFields(in: "<html><form><input name=\"txtID\"></form></html>")) { error in
            XCTAssertEqual(error as? RCMSCheckError, .pageChanged("__VIEWSTATE"))
        }
    }

    func testFormEncodingEscapesDollarsAndBase64() {
        let body = RCMSStatusPage.formEncoded([("__EVENTTARGET", "gvdtl$ctl02$lnkDetail"), ("__VIEWSTATE", "/wEPDw+U9a=="),
                                               ("txtID", "0700000000000-APP-10000001"), ("note", "a b&c*~"), ("hindi", "अ")])
        XCTAssertEqual(body, "__EVENTTARGET=gvdtl%24ctl02%24lnkDetail&__VIEWSTATE=%2FwEPDw%2BU9a%3D%3D"
                       + "&txtID=0700000000000-APP-10000001&note=a+b%26c*%7E&hindi=%E0%A4%85")
    }

    func testTheSearchSendsEveryHiddenFieldThenTheNumberAndSubmit() throws {
        let fields = try RCMSStatusPage.hiddenFields(in: Self.fixture("rcms-status"))
        let sent = pairs(RCMSStatusPage.searchBody(fields: fields, reference: "0700000000000-APP-10000001"))
        XCTAssertEqual(sent.map(\.0), Self.hiddenNames + ["txtID", "btn_submit"])
        XCTAssertEqual(sent.first { $0.0 == "__VIEWSTATE" }?.1, "VIEWSTATE-EXAMPLE")
        XCTAssertEqual(sent.first { $0.0 == "txtID" }?.1, "0700000000000-APP-10000001")
        XCTAssertEqual(sent.last?.1, "Submit")
    }

    func testTheDetailPostsBackTheRowLinkWithoutSubmit() throws {
        let fields = try RCMSStatusPage.hiddenFields(in: Self.fixture("rcms-result"))
        let body = RCMSStatusPage.detailBody(fields: fields, reference: "0700000000000-APP-10000001")
        XCTAssertTrue(String(decoding: body, as: UTF8.self).hasPrefix("__EVENTTARGET=gvdtl%24ctl02%24lnkDetail&__EVENTARGUMENT=&"))
        let sent = pairs(body)
        XCTAssertEqual(sent.map(\.0), Self.hiddenNames + ["txtID"], "no btn_submit, or the page runs the search again")
        XCTAssertEqual(sent.first { $0.0 == "__EVENTARGUMENT" }?.1, "")
        XCTAssertEqual(sent.first { $0.0 == "__EVENTVALIDATION" }?.1, "EVENTVALIDATION-EXAMPLE", "taken from the search answer")
    }

    func testTheDetailAddsTheEventFieldsWhenThePageLacksThem() {
        let sent = pairs(RCMSStatusPage.detailBody(fields: [.init(name: "__VIEWSTATE", value: "v")], reference: "A-1"))
        XCTAssertEqual(sent.map(\.0), ["__VIEWSTATE", "__EVENTTARGET", "__EVENTARGUMENT", "txtID"])
    }

    // MARK: Answers

    func testTheSearchAnswerGivesStatusFilingDayCourtAndCase() throws {
        let summary = try RCMSStatusPage.summary(in: Self.fixture("rcms-result"))
        XCTAssertEqual(summary.status, "InProces")
        XCTAssertEqual(summary.filedOn, "2026-11-02")
        XCTAssertEqual(summary.caseNumber, "1001/अ-6/2026-27")
        XCTAssertEqual(summary.court, "न्यायालय तहसीलदार, उदाहरणपुर 1, तहसील उदाहरणपुर, जिला नमूनानगर, (म.प्र)")
        XCTAssertTrue(summary.hasDetail)
    }

    func testTheDetailedViewGivesTheStageAndLeavesNAOut() throws {
        let detail = try RCMSStatusPage.detail(in: Self.fixture("rcms-detail"))
        XCTAssertEqual(detail.stage, "Submited To PO")
        XCTAssertEqual(detail.caseNumber, "1001/अ-6/2026-27")
        XCTAssertNil(detail.orderDate, "&nbsp; is no date")
        XCTAssertNil(detail.patwariReport, "NA is absent")
        XCTAssertNil(detail.patwariReportDate)
        XCTAssertNil(detail.noticeServed)
        XCTAssertNil(detail.noticeDate)
    }

    func testDetailValuesAndDatesAreKeptWhenPresent() throws {
        let html = """
        <table id="grdApp"><tr><th>आवेदन क्रमांक</th><th>प्रकरण क्रमांक</th><th>रजिस्ट्री क्रमांक</th><th>प्रकरण का प्रकार</th>
        <th>स्थिति</th><th>आदेश दिनांक</th><th>पटवारी प्रतिवेदन प्राप्त</th><th>प्रतिवेदन दिनांक</th><th>तामिली प्राप्त</th><th>तामिली दिनांक</th></tr>
        <tr><td>A-1</td><td>9/अ-6/2026-27</td><td>R-1</td><td>Example</td><td> Order&nbsp;Passed </td><td>05/12/2026</td>
        <td>Yes</td><td>01/12/2026 00:00:00</td><td>N/A</td><td>31/02/2026</td></tr></table>
        """
        let detail = try RCMSStatusPage.detail(in: html)
        XCTAssertEqual(detail.stage, "Order Passed")
        XCTAssertEqual(detail.orderDate, "2026-12-05")
        XCTAssertEqual(detail.patwariReport, "Yes")
        XCTAssertEqual(detail.patwariReportDate, "2026-12-01", "a time after the day is dropped")
        XCTAssertNil(detail.noticeServed)
        XCTAssertNil(detail.noticeDate, "31 February is no day")
    }

    /// Validation takes years 1900-2100 only, and a plan that fails validation is not saved at all;
    /// ASP.NET writes an empty date as 01/01/0001, and a typo can drop a digit of the year.
    func testDaysOutsideTheYearsValidationAcceptsAreNoDay() {
        XCTAssertNil(RCMSStatusPage.day("01/01/0001"))
        XCTAssertNil(RCMSStatusPage.day("02/11/0226"))
        XCTAssertNil(RCMSStatusPage.day("31/12/1899"))
        XCTAssertNil(RCMSStatusPage.day("01/01/2101"))
        XCTAssertEqual(RCMSStatusPage.day("01/01/1900"), "1900-01-01")
        XCTAssertEqual(RCMSStatusPage.day("31/12/2100"), "2100-12-31")
    }

    func testAnEmptyDetailGridIsNoDetailNotAChangedPage() throws {
        let html = "<table id=\"grdApp\"><tr><th>स्थिति</th></tr></table>"
        XCTAssertEqual(try RCMSStatusPage.detail(in: html), RCMSStatusPage.Detail())
    }

    func testNotFoundIsItsOwnAnswer() throws {
        XCTAssertThrowsError(try RCMSStatusPage.summary(in: Self.fixture("rcms-notfound"))) { error in
            XCTAssertEqual(error as? RCMSCheckError, .notFound)
        }
    }

    func testMissingTablesMeanThePortalChanged() throws {
        XCTAssertThrowsError(try RCMSStatusPage.summary(in: Self.fixture("rcms-status"))) { error in
            XCTAssertEqual(error as? RCMSCheckError, .pageChanged("gvdtl"))
        }
        XCTAssertThrowsError(try RCMSStatusPage.detail(in: Self.fixture("rcms-result"))) { error in
            XCTAssertEqual(error as? RCMSCheckError, .pageChanged("grdApp"))
        }
        let renamed = "<table id=\"gvdtl\"><tr><th>आवेदन दिनांक</th><th>State</th></tr><tr><td>02/11/2026</td><td>InProces</td></tr></table>"
        XCTAssertThrowsError(try RCMSStatusPage.summary(in: renamed)) { error in
            XCTAssertEqual(error as? RCMSCheckError, .pageChanged("gvdtl.Status"))
        }
        let blank = "<table id=\"gvdtl\"><tr><th>आवेदन दिनांक</th><th>Status</th></tr><tr><td>02/11/2026</td><td>&nbsp;</td></tr></table>"
        XCTAssertThrowsError(try RCMSStatusPage.summary(in: blank)) { error in
            XCTAssertEqual(error as? RCMSCheckError, .pageChanged("gvdtl.Status"))
        }
    }

    func testAnApplicationWithoutACaseOrDetailLinkStillReads() throws {
        let html = "<table id=\"gvdtl\"><tr><th>आवेदन दिनांक</th><th>Status</th></tr><tr><td>02/11/2026</td><td><span>Pending</span></td></tr></table>"
        let summary = try RCMSStatusPage.summary(in: html)
        XCTAssertEqual(summary, RCMSStatusPage.Summary(status: "Pending", filedOn: "2026-11-02"))
        XCTAssertFalse(summary.hasDetail)
    }

    func testTheResultJoinsBothAnswersAndKeepsNoPartyDetails() throws {
        let summary = try RCMSStatusPage.summary(in: Self.fixture("rcms-result"))
        let detail = try RCMSStatusPage.detail(in: Self.fixture("rcms-detail"))
        let result = RCMSStatusPage.result(summary: summary, detail: detail, checkedAt: "2026-12-07T04:30:00Z")
        XCTAssertEqual(result, TaskLiveCheckResult(checkedAt: "2026-12-07T04:30:00Z", status: "InProces", stage: "Submited To PO",
                                                   caseNumber: "1001/अ-6/2026-27", court: summary.court, filedOn: "2026-11-02"))
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        for party in ["EXAMPLE APPLICANT", "EXAMPLE PARENT", "EXAMPLE BUILDERS", "EXAMPLE DIRECTOR", "सर्व साधारण", "****", "नमूनाग्राम", "नमूनावृत्त"] {
            XCTAssertFalse(encoded.contains(party), party)
        }
        XCTAssertNil(RCMSStatusPage.result(summary: summary, detail: nil, checkedAt: "2026-12-07T04:30:00Z").stage)
    }

    /// Validation bounds every text field, and a plan that fails validation is not saved at all, so
    /// one overlong portal string must not block every later edit.
    func testOverlongPortalTextIsClippedSoThePlanStillSaves() throws {
        let long = String(repeating: "न्यायालय ", count: 100)
        XCTAssertGreaterThan(long.count, TaskLiveCheckResult.textLimit)
        let result = RCMSStatusPage.result(summary: .init(status: long, caseNumber: long, court: long),
                                           detail: .init(stage: long, patwariReport: long, noticeServed: long),
                                           checkedAt: "2026-12-07T04:30:00Z")
        for text in [result.status, result.stage, result.caseNumber, result.court, result.patwariReport, result.noticeServed] {
            let text = try XCTUnwrap(text)
            XCTAssertTrue(long.hasPrefix(text))
            XCTAssertLessThanOrEqual(text.count, TaskLiveCheckResult.textLimit)
            XCTAssertLessThanOrEqual(text.utf8.count, TaskLiveCheckResult.byteLimit)
            let next = long[long.index(long.startIndex, offsetBy: text.count)]
            XCTAssertGreaterThan(text.utf8.count + next.utf8.count, TaskLiveCheckResult.byteLimit, "cut as late as the bytes allow")
        }
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "t", stage: .aftercare, title: "T", detail: "",
                                  liveCheck: TaskLiveCheck(kind: .mpRCMSApplicationStatus, reference: "A-1", lastResult: result))]
        XCTAssertNoThrow(try PlanValidation.validate(plan))
    }

    /// One Character can carry any number of combining marks, so 300 characters can be far more than
    /// 300 bytes; text is cut by both counts, and only between characters.
    func testClippingCountsBytesAndCutsBetweenCharacters() {
        XCTAssertEqual(TaskLiveCheckResult.clipped(String(repeating: "x", count: 500)), String(repeating: "x", count: 300))
        let marked = "e\u{301}\u{301}\u{301}\u{301}\u{301}"
        XCTAssertEqual(marked.count, 1)
        XCTAssertEqual(marked.utf8.count, 11)
        let clipped = TaskLiveCheckResult.clipped(String(repeating: marked, count: 300))
        XCTAssertEqual(clipped, String(repeating: marked, count: 109), "109 x 11 = 1,199 bytes; one more is 1,210")
        let huge = "e" + String(repeating: "\u{301}", count: 2_000) + "abc"
        XCTAssertEqual(TaskLiveCheckResult.clipped(huge), "", "a first character over the limit leaves nothing rather than half of it")
        XCTAssertEqual(TaskLiveCheckResult.clipped("In process"), "In process")
    }

    /// Reading is a forward scan: a page of unclosed tags costs one pass, not one pass per tag.
    /// Measured before the scan: the lazy-regex reader had not finished them after 90 s.
    /// The limit is 10 s, not 1: one pass took 1.09 s on GitHub's shared runner on 2026-12-27 and
    /// about as long on a Mac at a load average over 100, and the slow reader is nine times beyond it.
    func testHostilePagesParseInOnePass() {
        let pages: [(String, String)] = [
            ("unclosed rows", "<table id=\"gvdtl\">" + String(repeating: "<tr><td>x", count: 50_000)),
            ("unclosed cells", "<table id=\"gvdtl\"><tr>" + String(repeating: "<td>", count: 50_000) + "</tr></table>"),
            ("unclosed inputs", String(repeating: "<input type=\"hidden\" name=\"__VIEWSTATE\" value=\"", count: 50_000)),
            ("unclosed tables", String(repeating: "<table id=\"x\" ", count: 50_000)),
            ("unclosed links", "<table id=\"gvdtl\"><tr><th>Status</th></tr><tr><td>" + String(repeating: "<a href=x>", count: 50_000)
                + "</td></tr></table>"),
            ("bare brackets", "<table id=\"gvdtl\"><tr><th>Status</th></tr><tr><td>" + String(repeating: "< ", count: 100_000)
                + "</td></tr></table>"),
            ("open quotes", "<input type=hidden name=__VIEWSTATE " + String(repeating: "a=\"", count: 50_000) + ">"),
        ]
        for (name, html) in pages {
            let start = Date()
            _ = try? RCMSStatusPage.hiddenFields(in: html)
            _ = try? RCMSStatusPage.summary(in: html)
            _ = try? RCMSStatusPage.detail(in: html)
            XCTAssertLessThan(Date().timeIntervalSince(start), 10, name)
        }
    }

    // MARK: Plain words

    func testKnownPortalWordsReadPlainlyAndOthersStayAsWritten() {
        XCTAssertEqual(RCMSStatusPage.plain("InProces"), "In process")
        XCTAssertEqual(RCMSStatusPage.plain("  submited   to PO "), "With the presiding officer")
        XCTAssertEqual(RCMSStatusPage.plain("Submitted To PO"), "With the presiding officer")
        XCTAssertEqual(RCMSStatusPage.plain("Disposed"), "Disposed")
        XCTAssertEqual(RCMSStatusPage.plain("आदेश  पारित"), "आदेश पारित")
    }
}
