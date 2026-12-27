import Foundation
import Testing
@testable import HubCore

/// The hub (claude-for-safari app-jobs) reports `dropped` as a number; a list of lines must still be read.
@Suite("Assistant reply: the hub's dropped count")
struct HubAssistantDroppedCountTests {
    @Test("a numeric dropped count becomes one line, zero adds nothing")
    func numericCount() throws {
        let two = try JSONDecoder().decode(HubAssistantReply.self, from: Data(#"{"answer":"ok","actions":[],"dropped":2}"#.utf8))
        #expect(two.hubDropped == ["2 suggested changes that did not meet its rules"])
        let one = try JSONDecoder().decode(HubAssistantReply.self, from: Data(#"{"answer":"ok","actions":[],"dropped":1}"#.utf8))
        #expect(one.hubDropped == ["1 suggested change that did not meet its rules"])
        let none = try JSONDecoder().decode(HubAssistantReply.self, from: Data(#"{"answer":"ok","actions":[],"dropped":0}"#.utf8))
        #expect(none.hubDropped.isEmpty)
    }

    @Test("a list of lines is still read")
    func listOfLines() throws {
        let reply = try JSONDecoder().decode(HubAssistantReply.self, from: Data(#"{"answer":"ok","dropped":["a reason"]}"#.utf8))
        #expect(reply.hubDropped == ["a reason"])
    }
}
