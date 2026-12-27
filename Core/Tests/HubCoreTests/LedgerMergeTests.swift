import Testing
import Foundation
@testable import HubCore

/// The conflict rule: a field the owner changed on the phone and the sheet does not show yet keeps the phone's
/// value and is sent again; every other field is the sheet's.
@Suite struct LedgerMergeTests {
    static func lead(_ n: Int, status: JobLeadStatus = .new, note: String? = nil, next: String? = nil) -> JobLead {
        JobLead(id: "local-\(n)", company: "Company \(n)", role: "Engineer", link: "https://example.com/jobs/\(n)",
                foundOn: "2026-12-20", status: status, note: note, nextDate: next)
    }
    static func row(_ n: Int, status: String = "new", note: String = "", next: String = "", company: String? = nil,
                    foundOn: String = "2026-12-20") -> LedgerLead {
        LedgerLead(link: "https://www.example.com/jobs/\(n)/", company: company ?? "Company \(n)", role: "Engineer", pay: "",
                   workMode: "unknown", location: "", source: "", foundOn: foundOn, status: status, note: note, nextDate: next,
                   id: "https://example.com/jobs/\(n)", row: n + 1)
    }
    static func answer(_ rows: [LedgerLead], skipped: [LedgerSkippedRow] = [], inbox: [LedgerInboxRow] = []) -> LedgerAnswer {
        LedgerAnswer(sheet: LedgerSheet(name: "Hub ledger", url: "https://docs.google.com/spreadsheets/d/EXAMPLE/edit"),
                     leads: rows, leadsSkipped: skipped, inbox: inbox, inboxSkipped: [])
    }
    static func merge(_ local: [JobLead], _ state: LedgerState, _ answer: LedgerAnswer) -> (leads: [JobLead], state: LedgerState) {
        LedgerMerge.apply(answer, to: local, state: state, at: "2026-12-26T10:00:00Z")
    }
    static func known(_ numbers: Int...) -> LedgerState {
        var state = LedgerState()
        state.known = numbers.map { "https://example.com/jobs/\($0)" }
        return state
    }

    @Test func theSheetIsTheTruthForWhatTheOwnerDidNotChange() {
        let merged = Self.merge([Self.lead(1)], Self.known(1),
                                Self.answer([Self.row(1, status: "applied", note: "Referral", next: "2027-01-05", company: "Renamed")]))
        let lead = merged.leads[0]
        #expect(lead.id == "local-1" && lead.company == "Renamed" && lead.status == .applied)
        #expect(lead.note == "Referral" && lead.nextDate == "2027-01-05")
        #expect(merged.state.lastSyncedAt == "2026-12-26T10:00:00Z" && merged.state.sheetName == "Hub ledger")
    }

    @Test func aRowTheAppDoesNotHaveIsAdded() {
        let merged = Self.merge([], LedgerState(), Self.answer([Self.row(2, status: "shortlisted")]))
        #expect(merged.leads.map(\.company) == ["Company 2"] && merged.leads[0].status == .shortlisted)
        #expect(merged.leads[0].id.hasPrefix("lead-") && merged.state.known == ["https://example.com/jobs/2"])
    }

    @Test func aLeadTheSheetDoesNotHaveIsSentWhole() {
        let prepared = LedgerMerge.prepare([Self.lead(1, status: .applied, note: "two\nlines")], state: LedgerState(),
                                           answer: Self.answer([]))
        #expect(prepared.send.count == 1)
        let sent = prepared.send[0]
        #expect(sent.company == "Company 1" && sent.link == "https://example.com/jobs/1" && sent.status == "applied")
        #expect(sent.note == "two lines" && sent.foundOn == "2026-12-20" && sent.workMode == "unknown" && sent.id == nil)
    }

    @Test func onlyTheChangedFieldsOfARowAreSent() {
        var state = Self.known(1)
        state.noteLeadEdits(before: [Self.lead(1)], after: [Self.lead(1, status: .applied)])
        let answer = Self.answer([Self.row(1, note: "assistant's note")])
        let prepared = LedgerMerge.prepare([Self.lead(1, status: .applied)], state: state, answer: answer)
        #expect(prepared.send == [LedgerLead(link: "https://www.example.com/jobs/1/", status: "applied")])
        // Before the sheet shows it, the phone's value stays; the other fields are the sheet's.
        let merged = Self.merge([Self.lead(1, status: .applied)], state, answer)
        #expect(merged.leads[0].status == .applied && merged.leads[0].note == "assistant's note")
        #expect(merged.state.changes == ["local-1": [.status]])
        // Once the sheet shows it, nothing is left to send.
        let done = Self.merge([Self.lead(1, status: .applied)], state, Self.answer([Self.row(1, status: "applied")]))
        #expect(done.state.changes.isEmpty)
    }

    @Test func aClearedNoteIsSentAsEmptyText() {
        var state = Self.known(1)
        state.noteLeadEdits(before: [Self.lead(1, note: "old")], after: [Self.lead(1)])
        let prepared = LedgerMerge.prepare([Self.lead(1)], state: state, answer: Self.answer([Self.row(1, note: "old")]))
        #expect(prepared.send == [LedgerLead(link: "https://www.example.com/jobs/1/", note: "")])
    }

    /// Connecting a phone that already has statuses must not lose them, nor overwrite what the sheet has.
    @Test func onFirstSightTheOwnersValuesFillOnlyTheSheetsEmptyOnes() {
        let local = [Self.lead(1, status: .applied, note: "mine"), Self.lead(2, status: .skipped)]
        let answer = Self.answer([Self.row(1, note: "theirs"), Self.row(2, status: "offer")])
        let prepared = LedgerMerge.prepare(local, state: LedgerState(), answer: answer)
        #expect(prepared.send == [LedgerLead(link: "https://www.example.com/jobs/1/", status: "applied")])
        let merged = Self.merge(local, prepared.state, answer)
        #expect(merged.leads[0].note == "theirs" && merged.leads[1].status == .offer)
    }

    /// A row the sheet cannot read gives no link, so a lead already seen there is left alone rather than
    /// written over the cell the owner or an assistant is in the middle of.
    @Test func aKeptLeadWhoseRowCannotBeReadStaysAndIsNotSentAgain() {
        let skipped = [LedgerSkippedRow(row: 2, reason: "Status is not one of: new.")]
        let answer = Self.answer([], skipped: skipped)
        let prepared = LedgerMerge.prepare([Self.lead(1)], state: Self.known(1), answer: answer)
        #expect(prepared.send.isEmpty)
        let merged = Self.merge([Self.lead(1)], Self.known(1), answer)
        #expect(merged.leads.count == 1)
        #expect(merged.state.notices == [LedgerRowNotice(tab: .leads, row: 2, reason: "Status is not one of: new.")])
        // With every row readable, a lead the sheet does not have is sent, as the sheet never deletes rows.
        #expect(LedgerMerge.prepare([Self.lead(1)], state: Self.known(1), answer: Self.answer([])).send.count == 1)
    }

    @Test func untrustedCellsAreRefusedOrLeftOutNeverGuessed() {
        var bad = Self.row(3); bad.link = "https://localhost/x"
        var undated = Self.row(4, next: "next week", foundOn: "yesterday")
        undated.note = "a\u{202E}b\u{0007}" + String(repeating: "n", count: 3000)
        let merged = Self.merge([], LedgerState(), Self.answer([bad, undated]))
        #expect(merged.leads.map(\.company) == ["Company 4"])
        #expect(merged.leads[0].foundOn == nil && merged.leads[0].nextDate == nil)
        #expect(merged.leads[0].note?.hasPrefix("abn") == true && merged.leads[0].note?.count == 2000)
        #expect(merged.state.notices.map(\.row) == [4, 5, 5])
        var record = JobSwitchWorkspace(); record.leads = merged.leads
        #expect(throws: Never.self) { try record.validate() }
    }

    /// The record's own check trims more than spaces; a cell it would call empty must not get that far and
    /// stop every later sync.
    @Test func aCellOfOnlySeparatorsIsEmptyNotACompany() {
        let merged = Self.merge([], LedgerState(), Self.answer([Self.row(1, company: "\u{2028}\u{200B}")]))
        #expect(merged.leads.isEmpty && merged.state.notices.map(\.row) == [2])
    }

    @Test func thePendingStateSurvivesARestart() throws {
        var state = Self.known(1)
        state.changes = ["local-1": [.note, .status]]
        state.decisions = ["abc": .declined]
        state.shareAgenda = true
        let again = try JSONDecoder().decode(LedgerState.self, from: JSONEncoder().encode(state))
        #expect(again == state)
        #expect(try JSONDecoder().decode(LedgerState.self, from: Data("{}".utf8)) == LedgerState())
    }
}
