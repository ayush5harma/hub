#if canImport(Vision)
import Foundation
import XCTest
@testable import HubCore

/// Opt-in, for the owner or the session lead only: with the three variables set, runs the real
/// client and CaptchaReader once against the live MP Bhulekh portal (at most two captchas) and
/// prints which fields came back, the owner count and whether the name was found. It never prints a
/// name, a share or the portal's text, so its output is safe to paste anywhere. Skipped without the
/// variables, so `swift test` never reaches the portal.
///
///   HUB_BHULEKH_LIVE_VILLAGE=<village_id> HUB_BHULEKH_LIVE_SURVEY=<survey no> HUB_BHULEKH_LIVE_NAME=<name> \
///     swift test --package-path Core --filter BhulekhLiveCheckTests
final class BhulekhLiveCheckTests: XCTestCase {
    static let villageVariable = "HUB_BHULEKH_LIVE_VILLAGE"
    static let surveyVariable = "HUB_BHULEKH_LIVE_SURVEY"
    static let nameVariable = "HUB_BHULEKH_LIVE_NAME"

    private func name(_ error: any Error) -> String {
        guard let error = error as? LandRecordError else { return String(describing: type(of: error)) }
        // The case name only: .pageChanged names a field, .surveyNotFound would echo the survey.
        return switch error {
        case .wrongCaptcha: "wrongCaptcha"
        case .captchaUnreadable: "captchaUnreadable"
        case .surveyNotFound: "surveyNotFound"
        case .offline: "offline"
        case .httpStatus(let code): "httpStatus(\(code))"
        case .pageChanged(let what): "pageChanged(\(what))"
        case .invalidQuery: "invalidQuery"
        }
    }

    func testTheLivePortalAnswersWithOwnersForASurvey() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let village = environment[Self.villageVariable].flatMap({ Int($0) }), let survey = environment[Self.surveyVariable], !survey.isEmpty,
              let person = environment[Self.nameVariable], !person.isEmpty else {
            throw XCTSkip("Set \(Self.villageVariable), \(Self.surveyVariable) and \(Self.nameVariable) to check the live portal once.")
        }
        let query = LandRecordQuery(villageID: village, surveys: [LandSurvey(surveyNo: survey)], lookFor: [person])
        let client = BhulekhRecordClient()
        var outcome: LandSurveyOutcome?
        var lastFailure = "none"
        for attempt in 1...2 where outcome == nil {
            do {
                let challenge = try await client.challenge()
                guard let code = CaptchaReader.read(challenge.image) else {
                    lastFailure = "captchaUnreadable"
                    print("Bhulekh live check: attempt \(attempt): the code could not be read")
                    continue
                }
                outcome = try await client.check(query, survey: query.surveys[0], challenge: challenge, answer: code)
                print("Bhulekh live check: attempt \(attempt): the portal took the code")
            } catch {
                lastFailure = name(error)
                print("Bhulekh live check: attempt \(attempt): FAIL \(lastFailure)")
                if lastFailure != "wrongCaptcha" { break }
            }
        }
        guard let outcome else {
            XCTFail("Bhulekh live check failed: \(lastFailure)")
            return
        }
        let fields: [(String, Bool)] = [("ownerRows", outcome.ownerCount > 0), ("ownerShare", outcome.ownerShare != nil),
                                        ("area", outcome.area != nil), ("landUse", outcome.landUse != nil)]
        print("Bhulekh live check: present: " + fields.filter(\.1).map(\.0).joined(separator: ", "))
        print("Bhulekh live check: absent: " + fields.filter { !$0.1 }.map(\.0).joined(separator: ", "))
        print("Bhulekh live check: owner count: \(outcome.ownerCount)")
        print("Bhulekh live check: parcel facts read: \(outcome.factsUnread ? "no" : "yes")")
        print("Bhulekh live check: name listed: \(outcome.listed)")
        XCTAssertGreaterThan(outcome.ownerCount, 0, "a survey with no owner rows is not what this test expects")
    }
}
#endif
