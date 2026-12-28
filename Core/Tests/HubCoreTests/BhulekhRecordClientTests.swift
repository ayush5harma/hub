import Foundation
import XCTest
@testable import HubCore

/// The land-record client against invented replies shaped like the portal's (measured 20 Dec 2026);
/// no test here touches the network, and every name, id and survey number is made up.
final class BhulekhRecordClientTests: XCTestCase {
    /// Answers each request through `handler` and keeps what was sent.
    private actor FakeTransport: RCMSTransport {
        struct Reply: Sendable {
            var body: String
            var status = 200
            var headers: [String: String] = [:]
        }
        private let handler: @Sendable (URLRequest) throws -> Reply
        private(set) var sent: [URLRequest] = []
        init(_ handler: @escaping @Sendable (URLRequest) throws -> Reply) { self.handler = handler }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            sent.append(request)
            let reply = try handler(request)
            return (Data(reply.body.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!)
        }
    }

    // One pixel PNG, so the base64 payload is a real image.
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    private static let surveys = #"{"data":[{"base_parcel":"412","parcel_no":"412/30","parcel_type":"S","parcel_id":"P-WRONG"},{"base_parcel":"412","parcel_no":"412/3","parcel_type":"S","parcel_id":"P-412-3"}],"count":2}"#
    private static let owners = #"""
    {"data":[
      {"owner_info":{"owner_share_char":"7/120"},"owner_description":{"fname_ll":"आशा","mname_ll":"","lname_ll":"परीक्षण","fname_en":"Asha","mname_en":null,"lname_en":"Testperson","guardian_name":"Guardian Example"}},
      {"owner_info":{"owner_share_char":"20/186"},"owner_description":{"fname_ll":"रवि","lname_ll":"अन्य","fname_en":"Ravi","lname_en":"Otherperson","rel_fname_ll":"पिता"}},
      {"owner_info":{},"owner_description":{"fname_en":"MeenaExample"}}
    ],"count":3}
    """#
    private static let parcel = #"{"data":[{"parcel_info":{"extent":0.0850,"ulpin":"00000000000000","land_use_type_description_en":"Agriculture","land_use_type_description_ll":"कृषि"}}]}"#

    private let query = LandRecordQuery(villageID: 900001, place: "Sample village", surveys: [LandSurvey(surveyNo: "412/3")],
                                        lookFor: ["Asha Testperson"])
    private let challenge = CaptchaChallenge(image: BhulekhRecordClientTests.png, timestamp: 1_766_200_000_000)

    private func portal(owners: Reply = Reply(body: BhulekhRecordClientTests.owners, headers: ["X-Captcha-Token": "TOKEN-EXAMPLE"]),
                        parcel: Reply = Reply(body: BhulekhRecordClientTests.parcel)) -> FakeTransport {
        FakeTransport { request in
            switch request.url?.path {
            case BhulekhPortal.surveysPath: Reply(body: Self.surveys)
            case BhulekhPortal.ownersPath: owners
            case BhulekhPortal.parcelPath: parcel
            default: throw URLError(.badURL)
            }
        }
    }
    private typealias Reply = FakeTransport.Reply

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    private func expectError(_ expected: LandRecordError, _ transport: FakeTransport, survey: LandSurvey? = nil,
                             file: StaticString = #filePath, line: UInt = #line) async {
        do {
            let outcome = try await BhulekhRecordClient(transport: transport).check(query, survey: survey ?? query.surveys[0],
                                                                                   challenge: challenge, answer: "AB12C")
            XCTFail("expected \(expected), got \(outcome)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? LandRecordError, expected, "\(error)", file: file, line: line)
        }
    }

    // MARK: The sequence

    func testTheChallengeAsksForAFiveCharacterEasyCaptchaAndReadsTheImageAndItsTimestamp() async throws {
        let transport = FakeTransport { _ in
            Reply(body: #"{"data":{"captcha":"data:image/png;base64,\#(Self.png.base64EncodedString())","timestamp":1766200000123}}"#)
        }
        let got = try await BhulekhRecordClient(transport: transport).challenge()
        XCTAssertEqual(got, CaptchaChallenge(image: Self.png, timestamp: 1_766_200_000_123))
        let sent = await transport.sent
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].url?.absoluteString, "https://webgis2.mpbhulekh.gov.in/captcha/v1/public/generate")
        let json = try body(sent[0])
        XCTAssertEqual(json["complexity"] as? String, "EASY")
        XCTAssertEqual(json["customer"] as? String, "MP")
        XCTAssertEqual(json["length"] as? Int, 5)
        XCTAssertEqual(json["tenant_id"] as? String, "gov.in")
    }

    func testTheSurveyThenTheOwnersThenTheFactsAreAskedInOrderWithTheTokenHandedOn() async throws {
        let transport = portal()
        let outcome = try await BhulekhRecordClient(transport: transport).check(query, survey: query.surveys[0], challenge: challenge, answer: " ab12c ")
        let sent = await transport.sent
        XCTAssertEqual(sent.compactMap { $0.url?.path }, [BhulekhPortal.surveysPath, BhulekhPortal.ownersPath, BhulekhPortal.parcelPath])
        XCTAssertEqual(Set(sent.compactMap { $0.url?.host() }), ["webgis2.mpbhulekh.gov.in"])
        for request in sent {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.timeoutInterval, 40)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://webgis2.mpbhulekh.gov.in")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://webgis2.mpbhulekh.gov.in/")
            XCTAssertEqual(request.value(forHTTPHeaderField: "qp-tc-request-id"), "dNC91D4P-EWIB-WEUIWB-34NJDJBS")
            XCTAssertEqual(request.value(forHTTPHeaderField: "app_v"), "1.1.171-5")
            XCTAssertEqual(try body(request)["tenant_id"] as? String, "gov.in", "every body carries the tenant")
        }
        let survey = try body(sent[0])
        XCTAssertEqual(survey["loc_id"] as? Int, 900001)
        XCTAssertEqual(survey["search_query"] as? String, "412/3")
        XCTAssertEqual(survey["limit"] as? Int, 100)
        XCTAssertEqual(survey["page"] as? Int, 1)
        XCTAssertEqual(survey["module_id"] as? Int, 1)
        XCTAssertNil(sent[0].value(forHTTPHeaderField: "x-captcha-token"), "the survey list takes no captcha")

        let owners = try body(sent[1])
        XCTAssertEqual(owners["parcel_id"] as? String, "P-412-3", "the exact survey number's row, not its prefix match")
        XCTAssertEqual(owners["captcha"] as? String, "AB12C", "upper case and trimmed")
        XCTAssertEqual(owners["captcha_timestamp"] as? Int64, 1_766_200_000_000)
        XCTAssertEqual(owners["module_id"] as? Int, 1)
        XCTAssertEqual(owners["required_information"] as? [String], BhulekhPortal.ownerProperties)
        XCTAssertEqual(sent[1].value(forHTTPHeaderField: "x-captcha-token"), "", "the owners call sends the token header, empty")

        let parcel = try body(sent[2])
        XCTAssertEqual(parcel["parcel_id"] as? String, "P-412-3")
        XCTAssertEqual(parcel["required_information"] as? [String], ["parcel_info"])
        XCTAssertNil(parcel["captcha"], "the captcha is not sent twice")
        XCTAssertEqual(sent[2].value(forHTTPHeaderField: "x-captcha-token"), "TOKEN-EXAMPLE", "the facts call carries the owners reply's token")

        XCTAssertTrue(outcome.listed)
        XCTAssertEqual(outcome.ownerCount, 3)
        XCTAssertEqual(outcome.ownerShare, "7/120")
        XCTAssertEqual(outcome.area, "0.085")
        XCTAssertEqual(outcome.landUse, "Agriculture")
        XCTAssertFalse(outcome.factsUnread)
        XCTAssertEqual(outcome.owners.map(\.displayName), ["आशा परीक्षण", "रवि अन्य", "MeenaExample"])
        XCTAssertEqual(outcome.owners[0].relation, "Guardian Example")
        XCTAssertEqual(outcome.owners[1].relation, "पिता")
    }

    func testAKnownParcelIdSkipsTheSurveyLookup() async throws {
        let transport = portal()
        let known = LandSurvey(surveyNo: "412/3", parcelID: "P-KNOWN")
        _ = try await BhulekhRecordClient(transport: transport).check(query, survey: known, challenge: challenge, answer: "AB12C")
        let sent = await transport.sent
        XCTAssertEqual(sent.compactMap { $0.url?.path }, [BhulekhPortal.ownersPath, BhulekhPortal.parcelPath])
        XCTAssertEqual(try body(sent[0])["parcel_id"] as? String, "P-KNOWN")
    }

    func testAFailedFactsCallKeepsTheOwnersAndMarksTheFactsUnread() async throws {
        for failing in [Reply(body: "{}", status: 500), Reply(body: "not json"), Reply(body: #"{"data":[]}"#),
                        Reply(body: #"{"code":"CAPTCHA_10001"}"#, status: 400)] {
            let outcome = try await BhulekhRecordClient(transport: portal(parcel: failing))
                .check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
            XCTAssertTrue(outcome.listed, "the owners stand")
            XCTAssertEqual(outcome.ownerCount, 3)
            XCTAssertTrue(outcome.factsUnread)
            XCTAssertNil(outcome.area)
            let result = LandRecordSummary.result(outcomes: [outcome], checkedAt: "2026-12-20T04:30:00Z")
            XCTAssertEqual(result.detailUnread, true)
        }
    }

    func testAFactsCallThatIsOfflineIsStillOnlyUnread() async throws {
        let transport = FakeTransport { request in
            if request.url?.path == BhulekhPortal.parcelPath { throw URLError(.timedOut) }
            return request.url?.path == BhulekhPortal.surveysPath ? Reply(body: Self.surveys) : Reply(body: Self.owners)
        }
        let outcome = try await BhulekhRecordClient(transport: transport).check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
        XCTAssertTrue(outcome.factsUnread)
        XCTAssertTrue(outcome.listed)
    }

    func testAMissingTokenStillTriesTheFacts() async throws {
        let transport = portal(owners: Reply(body: Self.owners))
        let outcome = try await BhulekhRecordClient(transport: transport).check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
        let sent = await transport.sent
        XCTAssertEqual(sent[2].value(forHTTPHeaderField: "x-captcha-token"), "")
        XCTAssertFalse(outcome.factsUnread)
    }

    func testAnOwnersListWithoutTheNameIsNotListed() async throws {
        let other = #"{"data":[{"owner_info":{"owner_share_char":"1/1"},"owner_description":{"fname_en":"Ravi","lname_en":"Otherperson"}}],"count":1}"#
        let outcome = try await BhulekhRecordClient(transport: portal(owners: Reply(body: other)))
            .check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
        XCTAssertFalse(outcome.listed)
        XCTAssertNil(outcome.ownerShare)
        XCTAssertEqual(outcome.ownerCount, 1)
    }

    // MARK: Failures

    func testAWrongOrUsedCaptchaIsHTTP400WithACaptchaCode() async {
        await expectError(.wrongCaptcha, portal(owners: Reply(body: #"{"code":"CAPTCHA_10001","message":"x"}"#, status: 400)))
        await expectError(.httpStatus(400), portal(owners: Reply(body: #"{"code":"OTHER_1"}"#, status: 400)))
        await expectError(.httpStatus(400), portal(owners: Reply(body: "bad", status: 400)))
        await expectError(.httpStatus(503), portal(owners: Reply(body: "", status: 503)))
    }

    func testABlankAnswerIsWrongWithoutAskingThePortal() async {
        let transport = portal()
        do {
            _ = try await BhulekhRecordClient(transport: transport).check(query, survey: query.surveys[0], challenge: challenge, answer: "  ")
            XCTFail("a blank code must not be sent")
        } catch {
            XCTAssertEqual(error as? LandRecordError, .wrongCaptcha)
        }
        let sent = await transport.sent
        XCTAssertTrue(sent.isEmpty)
    }

    func testASurveyTheVillageDoesNotListIsNotFound() async {
        await expectError(.surveyNotFound("412/4"), portal(), survey: LandSurvey(surveyNo: "412/4"))
        await expectError(.surveyNotFound("412"), portal(), survey: LandSurvey(surveyNo: "412"))
    }

    func testAnUnexpectedReplyIsAChangedPage() async {
        await expectError(.pageChanged("json"), portal(owners: Reply(body: "<html>maintenance</html>")))
        await expectError(.pageChanged("owner rows"), portal(owners: Reply(body: #"{"data":null}"#)))
        await expectError(.pageChanged("owner rows"), portal(owners: Reply(body: #"{"nodata":[]}"#)))
        await expectError(.pageChanged("owner_description"), portal(owners: Reply(body: #"{"data":[{"owner_info":{}}]}"#)))
        // Renamed name fields must not read as "nobody listed".
        await expectError(.pageChanged("owner names"), portal(owners: Reply(body: #"{"data":[{"owner_description":{"first":"Asha"}}]}"#)))
        let transport = FakeTransport { _ in Reply(body: #"{"data":{"captcha":"nonsense","timestamp":1}}"#) }
        do {
            _ = try await BhulekhRecordClient(transport: transport).challenge()
            XCTFail("a captcha without an image is a changed page")
        } catch {
            XCTAssertEqual(error as? LandRecordError, .pageChanged("captcha image"))
        }
        let list = FakeTransport { _ in Reply(body: #"{"data":{"rows":[]}}"#) }
        do {
            _ = try await BhulekhRecordClient(transport: list).check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
            XCTFail("a survey list that is not a list is a changed page")
        } catch {
            XCTAssertEqual(error as? LandRecordError, .pageChanged("survey list"))
        }
    }

    func testAnOversizedReplyIsNotParsed() async {
        let big = String(repeating: "x", count: BhulekhRecordClient.responseLimit + 1)
        await expectError(.pageChanged("response size"), portal(owners: Reply(body: big)))
    }

    func testTransportFailuresReadAsOfflineAndACancellationIsNotAnError() async {
        await expectError(.offline, FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        do {
            _ = try await BhulekhRecordClient(transport: FakeTransport { _ in throw URLError(.cancelled) })
                .check(query, survey: query.surveys[0], challenge: challenge, answer: "AB12C")
            XCTFail("cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testAnInvalidQueryIsRefusedBeforeAnyCall() async {
        let transport = portal()
        await expectError(.invalidQuery, transport, survey: LandSurvey(surveyNo: "412 3"))
        await expectError(.invalidQuery, transport, survey: LandSurvey(surveyNo: "412/3&x=1"))
        let sent = await transport.sent
        XCTAssertTrue(sent.isEmpty)
    }

    // MARK: Reading

    func testNumbersAndStringsBothReadAsText() {
        XCTAssertEqual(BhulekhRecordClient.text(0.0850 as NSNumber), "0.085")
        XCTAssertEqual(BhulekhRecordClient.text(900_001 as NSNumber), "900001")
        XCTAssertEqual(BhulekhRecordClient.text(" 12 "), "12")
        XCTAssertNil(BhulekhRecordClient.text(""))
        XCTAssertNil(BhulekhRecordClient.text(NSNull()))
        XCTAssertNil(BhulekhRecordClient.text(true as NSNumber), "a boolean is not text")
        XCTAssertEqual(BhulekhRecordClient.integer("1766200000000" as NSString), 1_766_200_000_000)
    }

    func testTheLocalUseIsTheFallbackWhenNoEnglishOneIsGiven() throws {
        let facts = try BhulekhRecordClient.facts(in: [
            "data": [["parcel_info": ["extent": "0.5", "land_use_type_description_ll": "कृषि"]]]])
        XCTAssertEqual(facts, LandParcelFacts(extent: "0.5", landUse: "कृषि"))
    }

    // MARK: Transport

    func testTheSessionKeepsNoCookiesAndFollowsRedirectsOnlyWithinThePortal() {
        let transport = URLSessionBhulekhTransport()
        XCTAssertEqual(transport.configuration.httpCookieAcceptPolicy, .never)
        XCTAssertFalse(transport.configuration.httpShouldSetCookies)
        XCTAssertNil(transport.configuration.urlCache)
        XCTAssertEqual(transport.configuration.timeoutIntervalForRequest, 40)
        XCTAssertTrue(transport.sessionDelegate is BhulekhRedirectGuard)
        XCTAssertTrue(BhulekhRedirectGuard.allows(URL(string: "https://webgis2.mpbhulekh.gov.in/x")))
        XCTAssertFalse(BhulekhRedirectGuard.allows(URL(string: "http://webgis2.mpbhulekh.gov.in/x")), "no downgrade to http")
        XCTAssertFalse(BhulekhRedirectGuard.allows(URL(string: "https://evil.example/x")))
        XCTAssertFalse(BhulekhRedirectGuard.allows(URL(string: "https://webgis2.mpbhulekh.gov.in.evil.example/x")))
        XCTAssertFalse(BhulekhRedirectGuard.allows(nil))
    }

    func testEveryErrorHasAnOwnerReadableSentenceThatNamesNoOwner() {
        let errors: [LandRecordError] = [.wrongCaptcha, .captchaUnreadable, .surveyNotFound("412/3"), .offline, .httpStatus(500),
                                         .pageChanged("owner names"), .invalidQuery]
        for error in errors {
            let text = error.localizedDescription
            XCTAssertTrue(text.hasSuffix("."), text)
            XCTAssertFalse(text.contains("LandRecordError"), text)
            XCTAssertFalse(text.contains("owner names"), "what changed is for the developer, not the screen")
        }
        XCTAssertTrue(LandRecordError.surveyNotFound("412/3").localizedDescription.contains("412/3"))
    }
}
