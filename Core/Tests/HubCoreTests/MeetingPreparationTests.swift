import Foundation
import XCTest
@testable import HubCore

final class MeetingPreparationTests: XCTestCase {
    func testLegacyPlanDecodesWithoutMeetingModule() throws {
        let encoded = try JSONEncoder().encode(PlanData())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "meetingPreparation")
        let oldBytes = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(PlanData.self, from: oldBytes)
        XCTAssertNil(decoded.meetingPreparation)
        try PlanValidation.validate(decoded)
    }

    func testMeetingReferencesRoundTripAndValidate() throws {
        var plan = PlanData()
        var meeting = MeetingPreparation()
        meeting.referenceBrief = [MeetingReference(id: "ref-1", title: "Planning source", summary: "Confirm at meeting", asOf: "2026-10-18", status: .pending, source: "Example", url: "https://example.com")]
        meeting.outcome = "Awaiting response"
        plan.meetingPreparation = meeting
        let decoded = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(plan))
        try PlanValidation.validate(decoded)
        XCTAssertEqual(decoded.meetingPreparation?.referenceBrief.first?.status, .pending)
        XCTAssertEqual(decoded.meetingPreparation?.outcome, "Awaiting response")
    }
}
