import XCTest
@testable import HubCore

/// The 3.1 data patch removes `eventCalendarID` from the saved connections so the phone uses the
/// automatic destination (the iCloud "Calendar", never "Family"). A missing key must decode as
/// "Automatic", not fail the whole plan.
final class HubConnectionsDecodingTests: XCTestCase {
    func testMissingKeysDecodeAsEmpty() throws {
        let saved = Data(#"{"reminderListID":"list-1","lastReminderSync":"","lastCalendarSync":"","syncNote":""}"#.utf8)
        let connections = try JSONDecoder().decode(HubConnections.self, from: saved)
        XCTAssertEqual(connections.reminderListID, "list-1")
        XCTAssertEqual(connections.eventCalendarID, "")
        let empty = try JSONDecoder().decode(HubConnections.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.reminderListID, "")
    }

    func testEveryKeyStillRoundTrips() throws {
        var connections = HubConnections()
        connections.reminderListID = "r"; connections.eventCalendarID = "c"
        connections.lastReminderSync = "a"; connections.lastCalendarSync = "b"; connections.syncNote = "n"
        let restored = try JSONDecoder().decode(HubConnections.self, from: JSONEncoder().encode(connections))
        XCTAssertEqual([restored.reminderListID, restored.eventCalendarID, restored.lastReminderSync, restored.lastCalendarSync, restored.syncNote],
                       ["r", "c", "a", "b", "n"])
    }
}
