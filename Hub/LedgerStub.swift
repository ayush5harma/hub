#if DEBUG
import Foundation
import HubCore

/// -HubLedgerStub: a small stand-in for the sheet, for UI tests. It starts with one lead and one suggestion,
/// both invented, and keeps what is pushed to it for the length of the launch.
final class LedgerStub: LedgerTransport, @unchecked Sendable {
    static let argument = "-HubLedgerStub"

    private let lock = NSLock()
    private var leads = [LedgerLead(link: "https://example.com/careers/900", company: "Sheet Example Works", role: "Staff Engineer",
                                    pay: "", workMode: "remote", location: "India", source: "Assistant", foundOn: "2026-12-20",
                                    status: "new", note: "", nextDate: "", row: 2)]
    private var inbox = [LedgerInboxRow(id: "0123456789abcdef0123456789abcdef", addedOn: "2026-12-20", addedBy: "Example assistant",
                                        kind: "bill", title: "Pay the sample water bill", date: nil, amount: "Rs 640",
                                        detail: "A sample row", link: "https://example.com/bill", row: 2)]

    func send(_ request: LedgerRequest, to url: URL) async throws -> LedgerAnswer {
        try await Task.sleep(for: .milliseconds(150))
        return lock.withLock {
            let sheet = LedgerSheet(name: "Hub ledger", url: "https://docs.google.com/spreadsheets/d/EXAMPLE/edit")
            if request.op == "claim" { return LedgerAnswer(key: "stub-key", sheet: sheet) }
            if request.op == "ping" { return LedgerAnswer(sheet: sheet) }
            for sent in request.leads ?? [] {
                if let index = leads.firstIndex(where: { JobLink.key($0.link) == JobLink.key(sent.link) }) {
                    if let status = sent.status { leads[index].status = status }
                    if let note = sent.note { leads[index].note = note }
                    if let next = sent.nextDate { leads[index].nextDate = next }
                } else if sent.company != nil {
                    var added = sent
                    added.row = leads.count + 2
                    leads.append(added)
                }
            }
            let handled = Set((request.inboxHandled ?? []).map(\.id))
            inbox.removeAll { handled.contains($0.id) }
            // A suggestion dated a week ahead, so accepting it shows on Home.
            let soon = HealthEngine.calendar.date(byAdding: .day, value: 7, to: Date()) ?? Date()
            let rows = inbox.map { row in
                var dated = row
                dated.date = HealthEngine.dateString(soon)
                return dated
            }
            return LedgerAnswer(sheet: sheet, leads: leads, leadsSkipped: [LedgerSkippedRow(row: 9, reason: "Company is empty.")],
                                inbox: rows, inboxSkipped: [],
                                wrote: LedgerWrote(snapshotRows: request.snapshot?.count))
        }
    }
}
#endif
