import Testing
import Foundation
@testable import HubCore

/// The Swift encoding against the real script, served by tools/hub-ledger/serve.js on this Mac. Run by hand:
///   node tools/hub-ledger/serve.js 8787
///   HUB_LEDGER_URL=http://127.0.0.1:8787/exec swift test --package-path Core --filter LedgerEndToEnd
@Suite struct LedgerEndToEndTests {
    static let address = ProcessInfo.processInfo.environment["HUB_LEDGER_URL"].flatMap(URL.init)

    static func send(_ request: LedgerRequest, to url: URL) async throws -> LedgerAnswer {
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONEncoder().encode(request)
        let (data, _) = try await URLSession(configuration: .ephemeral).data(for: post)
        return try LedgerAnswer.read(data)
    }

    /// The sheet as the server holds it, to check what actually reached the cells.
    static func sheet(_ url: URL) async throws -> [String: [[String]]] {
        let (data, _) = try await URLSession.shared.data(from: url.deletingLastPathComponent().appendingPathComponent("sheet"))
        return try JSONDecoder().decode([String: [[String]]].self, from: data)
    }

    @Test(.enabled(if: address != nil)) func claimSyncAStatusChangeAndAnAcceptedSuggestion() async throws {
        let url = try #require(Self.address)
        let key = try #require(try await Self.send(.claim, to: url).key)
        await #expect(throws: LedgerError.alreadyClaimed) { try await Self.send(.claim, to: url) }
        #expect(try await Self.send(.ping(key: key), to: url).sheet?.name == "Hub ledger")

        var plan = PlanData()
        plan.financeWorkspace = FinanceWorkspace()
        plan.financeWorkspace?.jobSwitch = JobSwitchWorkspace(leads: [
            JobLead(id: "local-1", company: "Example Systems", role: "Engineer", payText: "=40 lakh", workMode: .remote,
                    link: "https://www.example.com/jobs/1/?utm_source=x", foundOn: "2026-12-20", note: "two\nlines")])
        plan.ledger = LedgerState()

        func sync(agenda: Bool = false) async throws {
            var answer = try await Self.send(.sync(key: key, today: "2026-12-26", inboxHandled: plan.ledger!.handled), to: url)
            let prepared = LedgerMerge.prepare(plan.financeWorkspace!.jobSwitch!.leads, state: plan.ledger!, answer: answer)
            plan.ledger = prepared.state
            let items = agenda ? LedgerAgenda.items(plan: plan, cards: CardsWorkspace(), today: "2026-12-26", includeAmounts: false) : nil
            if !prepared.send.isEmpty || items != nil {
                answer = try await Self.send(.sync(key: key, today: "2026-12-26", leads: prepared.send, agenda: items), to: url)
            }
            let merged = LedgerMerge.apply(answer, to: plan.financeWorkspace!.jobSwitch!.leads, state: plan.ledger!, at: "now")
            plan.financeWorkspace!.jobSwitch!.leads = merged.leads
            plan.ledger = merged.state
        }

        try await sync()
        var rows = try await Self.sheet(url)["Leads"]!
        #expect(rows.count == 2)
        #expect(rows[1] == ["Example Systems", "Engineer", "=40 lakh", "remote", "", "https://www.example.com/jobs/1/?utm_source=x",
                            "", "2026-12-20", "new", "two lines", "", "2026-12-26", "Hub"])

        // A status change and a next date go back as two cells; the suggestion is accepted and stamped.
        let before = plan.financeWorkspace!.jobSwitch!.leads
        plan.financeWorkspace!.jobSwitch!.leads[0].status = .interviewing
        plan.financeWorkspace!.jobSwitch!.leads[0].nextDate = "2027-01-12"
        plan.ledger!.noteLeadEdits(before: before, after: plan.financeWorkspace!.jobSwitch!.leads)
        let suggestion = try #require(plan.ledger!.suggestions.first)
        #expect(suggestion.title == "Electricity bill" && suggestion.date == "2027-01-05")
        plan.acceptSuggestion(suggestion.id)
        plan.ledger!.setAgendaSharing(true)
        try await sync(agenda: true)

        let sheet = try await Self.sheet(url)
        rows = sheet["Leads"]!
        #expect(rows.count == 2 && rows[1][8] == "interviewing" && rows[1][10] == "2027-01-12" && rows[1][9] == "two lines")
        #expect(Array(sheet["Inbox"]![1][8...]) == ["taken", "2026-12-26"])
        #expect(sheet["Agenda"]!.dropFirst().map { $0[3] } == ["Electricity bill", "Example Systems, Engineer"])
        #expect(plan.ledger!.changes.isEmpty && plan.ledger!.decisions.isEmpty && plan.ledger!.suggestions.isEmpty)
        #expect(plan.tasks.map(\.title) == ["Electricity bill"])

        // The Snapshot tab: made by the script, filled, then cleared once the switch is off.
        plan.financeWorkspace!.bankCash = 100_000
        plan.financeWorkspace!.asOf = "2026-12-20"
        func sendSnapshot() async throws -> (sent: [LedgerSnapshotRow]?, written: Int?) {
            let rows = plan.ledger!.snapshot { LedgerSnapshot.rows(plan: plan, cards: CardsWorkspace(), today: "2026-12-26") }
            let answer = try await Self.send(.sync(key: key, today: "2026-12-26", snapshot: rows), to: url)
            if let rows { plan.ledger!.snapshotSent(rows, written: answer.wrote?.snapshotRows) }
            return (rows, answer.wrote?.snapshotRows)
        }
        plan.ledger!.setSnapshotSharing(true)
        let first = try await sendSnapshot()
        #expect(first.written == first.sent?.count && first.written != nil)
        #expect(try await Self.sheet(url)["Snapshot"]!.contains(["Finance", "Bank", "Bank balance", "Rs 1,00,000", "2026-12-20", ""]))
        plan.ledger!.setSnapshotSharing(false)
        let cleared = try await sendSnapshot()
        #expect(cleared.sent == [] && cleared.written == 0 && !plan.ledger!.snapshotNeedsClearing)
        #expect(try await Self.sheet(url)["Snapshot"]!.filter { $0.joined() != "" }.count == 1)
    }
}
