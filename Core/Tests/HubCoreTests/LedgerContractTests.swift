import Testing
import Foundation
@testable import HubCore

/// The answers in ledger-answers.json were printed by the real script (tools/hub-ledger/samples.js).
@Suite struct LedgerContractTests {
    static func sample(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "ledger-answers", withExtension: "json", subdirectory: "Fixtures"))
        let all = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try JSONSerialization.data(withJSONObject: try #require(all[name]))
    }

    @Test func claimAndPingAreRead() throws {
        let claim = try LedgerAnswer.read(Self.sample("claim"))
        #expect(claim.key?.count == 64 && claim.version == 2)
        #expect(claim.sheet == LedgerSheet(name: "Hub ledger", url: "https://docs.google.com/spreadsheets/d/EXAMPLE/edit"))
        #expect(try LedgerAnswer.read(Self.sample("ping")).sheet?.name == "Hub ledger")
    }

    @Test func aSyncAnswerIsReadWithItsRowsAndSkippedRows() throws {
        let answer = try LedgerAnswer.read(Self.sample("sync"))
        let leads = try #require(answer.leads)
        #expect(leads.map(\.company) == ["Example Systems", "Contoso"])
        #expect(leads[0].status == "applied" && leads[0].note == "Spoke to the recruiter" && leads[0].row == 2)
        #expect(leads[0].id == "https://example.com/jobs/1" && JobLink.key(leads[0].link) == leads[0].id)
        #expect(answer.leadsSkipped?.map(\.row) == [3])
        #expect(answer.inbox?.map(\.title) == ["Electricity bill", "Renew insurance"])
        #expect(answer.inbox?.first?.id.count == 32 && answer.inbox?.last?.kind == "note")
        #expect(answer.inboxSkipped == [LedgerSkippedRow(row: 4, reason: "Title is empty.")])
    }

    @Test func theSnapshotCountIsRead() throws {
        #expect(try LedgerAnswer.read(Self.sample("snapshot")).wrote?.snapshotRows == 2)
        #expect(try LedgerAnswer.read(Self.sample("sync")).wrote?.snapshotRows == nil, "none was sent")
    }

    @Test func eachErrorCodeBecomesItsOwnError() throws {
        let cases: [(String, (LedgerError) -> Bool)] = [
            ("unauthorized", { $0 == .unauthorized }),
            ("already_claimed", { if case .alreadyClaimed = $0 { true } else { false } }),
            ("layout_changed", { $0 == .layoutChanged("The Leads tab has no \"Status\" column.") }),
            ("too_large", { $0 == .tooLarge("The Leads tab has more than 2000 rows.") }),
            ("bad_request", { $0 == .refused("today must be a date such as 2026-12-25.") }),
        ]
        for (name, matches) in cases {
            let data = try Self.sample(name)
            #expect { try LedgerAnswer.read(data) } throws: { ($0 as? LedgerError).map(matches) == true }
        }
    }

    /// A wrong deployment setting answers with a sign-in page and status 200: never a silent success.
    @Test func anythingElseIsNotAnAnswer() {
        for text in ["<!DOCTYPE html><html>Sign in</html>", "", "{}", "[1]", #"{"ok":"yes"}"#, #"{"ok":false}"#] {
            #expect(throws: LedgerError.self) { try LedgerAnswer.read(Data(text.utf8)) }
        }
        #expect(LedgerError.unexpectedAnswer.errorDescription
                == "The ledger did not answer as expected. Check the deployment's access is set to Anyone.")
    }

    @Test func onlyAWebAppAddressIsAccepted() {
        let good = "https://script.google.com/macros/s/AKfycbx_Example-123/exec"
        #expect(LedgerAddress.url("  \(good)\n")?.absoluteString == good)
        for bad in ["http://script.google.com/macros/s/abc/exec", "https://script.google.com.evil.example/macros/s/abc/exec",
                    "https://evil.example/macros/s/abc/exec", "https://script.google.com/macros/s/abc/dev",
                    "https://script.google.com/macros/s/abc/exec?x=1", "https://script.google.com/macros/s/abc/exec/",
                    "https://user@script.google.com/macros/s/abc/exec", "https://script.google.com:8443/macros/s/abc/exec",
                    "https://script.google.com/macros/s//exec", "https://script.google.com/macros/s/a%2F..%2Fb/exec",
                    "https://script.google.com/macros/s/abc/exec#f", "https://script.google.com/a/macros/x.example/s/abc/exec", ""] {
            #expect(LedgerAddress.url(bad) == nil, "\(bad)")
        }
    }

    /// The field names are the script's; an absent agenda must stay absent, since an empty one clears the tab.
    @Test func requestsEncodeAsTheScriptReadsThem() throws {
        func object(_ request: LedgerRequest) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        }
        #expect(try object(.claim).keys.sorted() == ["op"])
        #expect(try object(.ping(key: "k")).keys.sorted() == ["key", "op"])
        let pull = try object(.sync(key: "k", today: "2026-12-26"))
        #expect(pull.keys.sorted() == ["by", "key", "op", "today"] && pull["by"] as? String == "Hub")
        let push = try object(.sync(key: "k", today: "2026-12-26",
                                    leads: [LedgerLead(link: "https://example.com/1", status: "applied")], agenda: [],
                                    inboxHandled: [LedgerHandled(id: "a", status: .taken)]))
        #expect((push["agenda"] as? [Any])?.isEmpty == true)
        #expect((push["leads"] as? [[String: Any]])?.first?.keys.sorted() == ["link", "status"])
        #expect((push["inboxHandled"] as? [[String: String]]) == [["id": "a", "status": "taken"]])
    }
}
