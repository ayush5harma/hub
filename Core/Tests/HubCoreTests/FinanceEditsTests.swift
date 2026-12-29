import Foundation
import Testing
@testable import HubCore

/// Changes a person makes by hand on the Finance pages. Invented values only.
@Suite("Roadmap edits")
struct RoadmapEditsTests {
    private func line(_ id: String, _ date: String, title: String = "Sample rent", kind: RoadmapKind = .bill,
                      amount: Double? = 10_000, status: RoadmapStatus = .planned, remind: Bool = false) -> RoadmapEvent {
        RoadmapEvent(id: id, date: date, title: title, kind: kind, direction: .outflow, amount: amount, status: status,
                     note: "Sample note \(id)", remind: remind)
    }

    @Test("repeating monthly takes every day from the first one, so a short month does not shift the rest")
    func repeatsMonthly() {
        var number = 0
        let made = RoadmapSeries.monthly(line("a", "2027-01-31", remind: true), months: 4) { number += 1; return "n\(number)" }
        #expect(made.map(\.date) == ["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"])
        #expect(made.map(\.id) == ["a", "n1", "n2", "n3"])
        #expect(made.allSatisfy { $0.title == "Sample rent" && $0.amount == 10_000 && $0.remind })
        #expect(RoadmapSeries.monthly(line("a", "2027-01-31"), months: 1) { "x" }.count == 1)
        #expect(RoadmapSeries.monthly(line("a", "2027-01-05"), months: 9_999) { UUID().uuidString }.count == 120)
    }

    @Test("a run is the same title and kind on the same day of later months, still open")
    func findsTheRun() {
        let roadmap = FinanceRoadmap(events: [
            line("before", "2026-12-31"), line("anchor", "2027-01-31"), line("feb", "2027-02-28"),
            line("mar", "2027-03-31", status: .toConfirm), line("paid", "2027-04-30", status: .done),
            line("skipped", "2027-05-31", status: .skipped), line("otherDay", "2027-06-15"),
            line("otherTitle", "2027-06-30", title: "Sample water"), line("otherKind", "2027-07-31", kind: .emi),
            line("jul", "2027-07-31"),
        ])
        #expect(roadmap.laterInSeries(of: roadmap.events[1]).map(\.id) == ["feb", "mar", "jul"])
    }

    @Test("this and later carries amount, title and day, and never a paid or skipped line")
    func changesThisAndLater() throws {
        let roadmap = FinanceRoadmap(events: [
            line("a", "2027-01-05"), line("b", "2027-02-05"), line("paid", "2027-03-05", status: .done),
            line("skipped", "2027-04-05", status: .skipped), line("c", "2027-05-05"), line("before", "2026-12-05"),
        ])
        var edited = roadmap.events[0]
        edited.amount = 12_000
        edited.title = "Sample rent, new flat"
        edited.date = "2027-01-31"
        edited.note = "Only here"
        edited.kind = .other
        let next = roadmap.savingThisAndLater(edited)
        let byID = Dictionary(uniqueKeysWithValues: next.events.map { ($0.id, $0) })
        #expect(byID["a"] == edited)
        #expect(byID["b"]?.date == "2027-02-28")
        #expect(byID["c"]?.date == "2027-05-31")
        for id in ["b", "c"] {
            #expect(byID[id]?.amount == 12_000)
            #expect(byID[id]?.title == "Sample rent, new flat")
            #expect(byID[id]?.note == "Sample note \(id)", "other fields stay this line's own")
            #expect(byID[id]?.kind == .bill)
        }
        for id in ["paid", "skipped", "before"] {
            #expect(byID[id] == roadmap.events.first { $0.id == id })
        }
        #expect(next.events.count == roadmap.events.count)
    }

    @Test("moving a line to another month moves the later ones as far, so no month holds two")
    func movesTheRunByMonths() {
        let roadmap = FinanceRoadmap(events: [line("a", "2027-01-31"), line("b", "2027-02-28"), line("c", "2027-03-31")])
        var edited = roadmap.events[0]
        edited.date = "2027-02-01"
        #expect(roadmap.savingThisAndLater(edited).events.map(\.date) == ["2027-02-01", "2027-03-01", "2027-04-01"])
        edited.date = "2026-12-31"
        #expect(roadmap.savingThisAndLater(edited).events.map(\.date) == ["2026-12-31", "2027-01-31", "2027-02-28"])
    }

    @Test("a later line with another amount is not part of the run")
    func anotherAmountIsAnotherRun() {
        let roadmap = FinanceRoadmap(events: [line("a", "2027-01-05"), line("b", "2027-02-05", amount: 99), line("c", "2027-03-05")])
        var edited = roadmap.events[0]
        edited.title = "Sample new title"
        let next = roadmap.savingThisAndLater(edited)
        #expect(next.events.map(\.title) == ["Sample new title", "Sample rent", "Sample new title"])
        #expect(next.events[1] == roadmap.events[1])
        #expect(roadmap.savingThisAndLater(line("gone", "2027-01-05")) == roadmap)
    }

    /// Every prepayment Hub adds has one title and the EMI's day, so only the amount tells two runs apart.
    @Test("changing one monthly run leaves another with the same title and day alone")
    func twoRunsStayApart() {
        let roadmap = FinanceRoadmap(events: [
            line("small-1", "2027-01-05", amount: 500), line("large-1", "2027-01-05", amount: 900),
            line("small-2", "2027-02-05", amount: 500), line("large-2", "2027-02-05", amount: 900),
        ])
        var edited = roadmap.events[0]
        edited.amount = 600
        #expect(roadmap.savingThisAndLater(edited).events.map(\.amount) == [600, 900, 600, 900])
    }

    @Test("two lines alike in a month leave no telling which run is meant, so only this one is offered")
    func alikeRunsOfferNothing() {
        let sameMonthLater = FinanceRoadmap(events: [line("a", "2027-01-05"), line("b", "2027-02-05"), line("c", "2027-02-05")])
        #expect(sameMonthLater.laterInSeries(of: sameMonthLater.events[0]).isEmpty)
        let sameMonthAsThis = FinanceRoadmap(events: [line("a", "2027-01-05"), line("twin", "2027-01-05"), line("b", "2027-02-05")])
        #expect(sameMonthAsThis.laterInSeries(of: sameMonthAsThis.events[0]).isEmpty)
    }

    @Test("a deleted line that is put back is no longer recorded as deleted")
    func returnedLineIsNotDeleted() throws {
        let gone = FinanceRoadmap(events: [line("a", "2027-01-05", remind: true)]).removingEvent(id: "a").removingEvent(id: "x")
        #expect(gone.deletedEventIDs == ["a"])
        var appended = gone
        appended.events.append(line("a", "2027-01-05", remind: true))
        #expect(appended.deletedEventIDs == nil)
        #expect(appended.retiredReminder(eventID: "a") == nil)
        let read = try JSONDecoder().decode(FinanceRoadmap.self, from: JSONEncoder().encode(
            FinanceRoadmap(events: [line("b", "2027-01-05")], deletedEventIDs: ["a", "b"])))
        #expect(read.deletedEventIDs == ["a"])
    }

    @Test("a plan update that adds a deleted line brings it back and clears the record")
    func updateBringsALineBack() throws {
        var plan = try PlanData.read(Data(contentsOf: templateProfile.appendingPathComponent("plan/PersonalPlan.json"))).plan
        let id = try #require(plan.financeWorkspace?.roadmap?.events.first?.id)
        let back = try #require(plan.financeWorkspace?.roadmap?.events.first)
        let without = plan.financeWorkspace?.roadmap?.removingEvent(id: id)
        plan.financeWorkspace?.roadmap = without
        let value = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(back))
        let group = PlanPatchGroup(id: "sample-return", summary: "Sample",
                                   ops: [PlanPatchOp(op: "add", path: "/financeWorkspace/roadmap/events/-", value: value)])
        let applied = PlanPatchEngine.apply(groups: [group], to: plan, today: "2027-01-15")
        #expect(applied.decided.map(\.result) == [.applied])
        #expect(applied.plan.financeWorkspace?.roadmap?.events.contains { $0.id == id } == true)
        #expect(applied.plan.financeWorkspace?.roadmap?.deletedEventIDs == nil)
    }

    @Test("a deleted line leaves, and only it has its reminder completed")
    func deletes() {
        let roadmap = FinanceRoadmap(events: [line("a", "2027-01-05", remind: true), line("b", "2027-02-05", remind: true)])
        let next = roadmap.removingEvent(id: "a")
        #expect(next.events.map(\.id) == ["b"])
        #expect(next.retiredReminder(eventID: "a") == .deleted)
        #expect(next.retiredReminder(eventID: "never-here") == nil)
        #expect(next.retiredReminder(eventID: "b") == nil)
        #expect(next.removingEvent(id: "a") == next)
    }

    @Test("a reminder is completed once its line is done, skipped or has its alert off")
    func retiresReminders() {
        let roadmap = FinanceRoadmap(events: [
            line("done", "2027-01-05", status: .done, remind: true), line("skipped", "2027-01-05", status: .skipped, remind: true),
            line("off", "2027-01-05"), line("late", "2020-01-05", remind: true),
        ])
        #expect(roadmap.retiredReminder(eventID: "done") == .done)
        #expect(roadmap.retiredReminder(eventID: "skipped") == .skipped)
        #expect(roadmap.retiredReminder(eventID: "off") == .alertOff)
        #expect(roadmap.retiredReminder(eventID: "late") == nil, "overdue but still asking for it")
    }

    @Test("an assumption is added, changed in place and deleted")
    func assumptions() {
        let roadmap = FinanceRoadmap(assumptions: [RoadmapAssumption(id: "a", text: "Sample one"),
                                                   RoadmapAssumption(id: "b", text: "Sample two")])
        var changed = roadmap.savingAssumption(RoadmapAssumption(id: "a", text: "Sample new", status: .confirmed))
        #expect(changed.assumptions.map(\.text) == ["Sample new", "Sample two"])
        #expect(changed.assumptions[0].status == .confirmed)
        changed = changed.savingAssumption(RoadmapAssumption(id: "c", text: "Sample three"))
        #expect(changed.assumptions.map(\.id) == ["a", "b", "c"])
        #expect(changed.removingAssumption(id: "b").assumptions.map(\.id) == ["a", "c"])
    }

    @Test("a roadmap saved before deletions were kept still loads")
    func olderRoadmapLoads() throws {
        let data = Data(#"{"asOf":"","title":"Money roadmap","assumptions":[],"events":[]}"#.utf8)
        let roadmap = try JSONDecoder().decode(FinanceRoadmap.self, from: data)
        #expect(roadmap.deletedEventIDs == nil)
        #expect(roadmap.retiredReminder(eventID: "x") == nil)
    }
}

@Suite("Loan prepayments on the roadmap")
struct PrepaymentDirectionTests {
    private func sample() throws -> PlanData {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Hub/Resources/DemoRichPlan.json").standardized
        return try PlanData.read(Data(contentsOf: file)).plan
    }

    /// A plan written before 3.9 can hold planned part payments marked as no money movement, because the
    /// bank forecast does not model the surplus that funds them. They must go on shortening the loan; the
    /// sample plan holds none, so this adds one. The form saves a new part payment as money out.
    @Test("a planned part payment marked as no money movement still shortens the loan")
    func neutralLinesStillCount() throws {
        let plan = try sample()
        var finance = try #require(plan.financeWorkspace)
        let before = LoanPlan(loan: plan.homeStatus?.loan, finance: finance, today: "2026-12-29")
        finance.roadmap?.events.append(RoadmapEvent(id: "older-neutral", date: "2027-03-01", title: "Loan prepayment",
                                                    kind: .prepayment, direction: .neutral, amount: 400_000))
        let after = LoanPlan(loan: plan.homeStatus?.loan, finance: finance, today: "2026-12-29")
        #expect(after.events.count == before.events.count + 1)
        #expect(after.applied.contains { $0.amount == 400_000 })
        let was = try #require(before.onPlan?.closedOn), now = try #require(after.onPlan?.closedOn)
        #expect(now < was)
    }

    /// Editing one of those older lines, say to change its amount, must not start taking it out of the bank
    /// forecast as well: that would move the lowest balance ahead without the person asking.
    @Test("a new part payment is money out, and an existing one keeps the direction it had")
    func savedDirection() {
        let older = RoadmapEvent(id: "p", date: "2027-03-01", title: "Loan prepayment", kind: .prepayment, direction: .neutral, amount: 100)
        let bill = RoadmapEvent(id: "b", date: "2027-03-01", title: "Sample", kind: .bill, direction: .neutral, amount: 100)
        #expect(RoadmapSeries.savedDirection(kind: .prepayment, chosen: .neutral, editing: nil) == .outflow)
        #expect(RoadmapSeries.savedDirection(kind: .prepayment, chosen: .inflow, editing: older) == .neutral)
        #expect(RoadmapSeries.savedDirection(kind: .prepayment, chosen: .neutral, editing: bill) == .outflow)
        #expect(RoadmapSeries.savedDirection(kind: .bill, chosen: .inflow, editing: older) == .inflow)
    }

    @Test("a prepayment saved with no direction still counts")
    func olderLinesCount() throws {
        let data = Data(#"{"id":"p","date":"2027-03-01","title":"Loan prepayment","kind":"prepayment","amount":100}"#.utf8)
        // Read as on main: no direction is no money movement, so the bank forecast is unchanged.
        let older = try JSONDecoder().decode(RoadmapEvent.self, from: data)
        #expect(older.direction == .neutral)
        var finance = try #require(try sample().financeWorkspace)
        finance.roadmap?.events = [older]
        #expect(LoanPlan(loan: nil, finance: finance, today: "2026-12-29").events.map(\.id) == ["p"])
        let other = Data(#"{"id":"b","date":"2027-03-01","title":"Sample","kind":"bill"}"#.utf8)
        #expect(try JSONDecoder().decode(RoadmapEvent.self, from: other).direction == .neutral)
    }

    @Test("the sample plan's payoff month counts every prepayment it did before")
    func samplePlanUnchanged() throws {
        let plan = try sample()
        let loan = LoanPlan(loan: plan.homeStatus?.loan, finance: plan.financeWorkspace, today: "2026-12-29")
        let every = RoadmapEngine.sorted(plan.financeWorkspace?.roadmap?.events ?? [])
            .filter { $0.kind == .prepayment && $0.status != .skipped }
        #expect(!every.isEmpty)
        #expect(loan.events == every)
        #expect(loan.onPlan?.closedOn != nil)
    }
}

@Suite("What a delete changes besides the line")
struct DeletionEffectTests {
    private let today = "2026-12-29"

    private func plan(_ events: [RoadmapEvent], tax: Bool = false) -> PlanData {
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: events)
        if tax {
            finance.taxYear = TaxYearRecord(year: "2026-27", salary: TaxSalary(
                taxableIncome: 2_400_000, taxForYear: 0, taxCutToDate: 0, asOfMonth: "2026-11",
                source: TaxSource(kind: .manual, importedOn: "2026-12-01")))
        }
        var plan = PlanData.blank(today: today)
        plan.financeWorkspace = finance
        return plan
    }

    private func effects(_ plan: PlanData, _ id: String) -> [String] {
        RoadmapDeletionEffects.sentences(deleting: id, plan: plan, cards: CardsWorkspace(), today: today)
    }

    @Test("deleting a line that stood for a bill says the bill comes back")
    func billReturns() {
        let done = RoadmapEvent(id: "adv-tax-dec", date: "2026-12-15", title: "Sample advance tax", kind: .tax,
                                direction: .outflow, status: .done)
        #expect(effects(plan([done], tax: true), "adv-tax-dec") == ["The to-do \u{201C}Advance tax\u{201D} will be listed again."])
        let covering = RoadmapEvent(id: "own", date: "2027-03-01", title: "Sample plan", direction: .outflow,
                                    covers: [RoadmapCover(kind: .tax, sourceID: "2026-27")])
        #expect(effects(plan([covering], tax: true), "own") == ["The to-do \u{201C}Advance tax\u{201D} will be listed again."])
    }

    @Test("deleting a prepayment says how the debt-free month moves")
    func payoffMoves() throws {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Hub/Resources/DemoRichPlan.json").standardized
        let sample = try PlanData.read(Data(contentsOf: file)).plan
        let said = effects(sample, "demo-prepay-1")
        #expect(said.count == 1)
        #expect(said.first?.hasPrefix("Your debt-free month moves from ") == true, "\(said)")
    }

    @Test("nothing is added when nothing else changes")
    func plainLine() {
        let line = RoadmapEvent(id: "own", date: "2027-03-01", title: "Sample dues", direction: .outflow, amount: 10)
        #expect(effects(plan([line], tax: true), "own").isEmpty)
        #expect(effects(plan([line]), "missing").isEmpty)
    }
}

@Suite("Job lead edits")
struct JobLeadEditsTests {
    private let today = "2027-01-15"

    private func lead(_ id: String = "lead-1", company: String = "Sample Company", link: String = "https://example.com/jobs/1") -> JobLead {
        JobLead(id: id, company: company, role: "Sample role", payText: "Sample pay", link: link, foundOn: "2027-01-10",
                status: .shortlisted)
    }

    private func finance(_ leads: [JobLead]) -> FinanceWorkspace {
        var finance = FinanceWorkspace()
        finance.jobSwitch = JobSwitchWorkspace(leads: leads)
        return finance
    }

    private func row(_ link: String, company: String = "Sample Company") -> LedgerLead {
        LedgerLead(link: link, company: company, role: "Sheet role", pay: "Sheet pay", status: "new")
    }

    @Test("a job added again after deleting keeps the phone's status and note over the old row's")
    func retypedIsNew() throws {
        let link = "https://example.com/jobs/1"
        let gone = finance([lead()]).removingJobLead(id: "lead-1", today: today)
        var draft = JobLeadDraft()
        draft.company = "Sample Company"
        draft.role = "Sample role"
        draft.link = link
        let typed = gone.savingJobLead(draft, today: today)
        let pasted = gone.addingJobLeads([lead("lead-9")], today: today)
        for next in [typed, pasted] {
            let record = try #require(next.jobSwitch)
            #expect(record.removedLinks == nil)
            var state = LedgerState()
            state.known = [try #require(JobLink.key(link))]
            state.noteLeadEdits(before: [], after: record.leads, removed: Set(gone.jobSwitch?.removedLinks ?? []))
            var old = row(link)
            old.status = "rejected"
            old.note = "Sample old note"
            let merged = LedgerMerge.apply(LedgerAnswer(leads: [old], inbox: []), to: record.leads, state: state, at: today)
            #expect(merged.leads.map(\.status) == record.leads.map(\.status))
            #expect(merged.leads.map(\.note) == [nil])
            #expect(merged.leads.map(\.company) == ["Sample Company"])
        }
        // A job that was never deleted takes the sheet's marks as before.
        var state = LedgerState()
        state.noteLeadEdits(before: [], after: [lead()], removed: [])
        #expect(state.changes.isEmpty)
    }

    @Test("a typed job needs a company, a role and a new web address")
    func draftProblems() {
        var draft = JobLeadDraft()
        #expect(draft.problem(among: []) == "Enter the company.")
        draft.company = "Sample Company"
        #expect(draft.problem(among: []) == "Enter the role.")
        draft.role = "Sample role"
        #expect(draft.problem(among: []) == "Enter the posting's link.")
        draft.link = "not a link"
        #expect(draft.problem(among: []) == "That is not a full web address.")
        draft.link = "https://www.example.com/jobs/1/"
        #expect(draft.problem(among: [lead()]) == "That job is already in your list.")
        #expect(draft.problem(among: []) == nil)
        #expect(JobLeadDraft(lead()).problem(among: [lead()]) == nil, "its own address is not a duplicate")
    }

    @Test("adding by hand files a new job, and pay left empty stays unknown")
    func adds() {
        var draft = JobLeadDraft()
        draft.company = " Sample Company "
        draft.role = "Sample role"
        draft.link = "https://example.com/jobs/2"
        let next = finance([lead()]).savingJobLead(draft, today: today)
        let added = next.jobSwitch?.leads.last
        #expect(next.jobSwitch?.leads.count == 2)
        #expect(added?.company == "Sample Company")
        #expect(added?.payText == nil)
        #expect(added?.status == .new)
        #expect(added?.foundOn == today)
        #expect(added?.source == JobLeadDraft.ownerSource)
        #expect(added?.ownFields == ["company", "role"], "typed, but no pay was, so the sheet may fill that")
    }

    @Test("a job typed again after deleting is not written over by the row the sheet kept")
    func retypedBeatsOldRow() throws {
        let gone = finance([lead()]).removingJobLead(id: "lead-1", today: today)
        var draft = JobLeadDraft()
        draft.company = "Sample Typed"
        draft.role = "Sample typed role"
        draft.payText = "Sample typed pay"
        draft.link = "https://example.com/jobs/1"
        let record = try #require(gone.savingJobLead(draft, today: today).jobSwitch)
        var state = LedgerState()
        state.known = [try #require(JobLink.key(draft.link))]
        let merged = LedgerMerge.apply(LedgerAnswer(leads: [row(draft.link, company: "Sample Old")], inbox: []),
                                       to: record.leads, state: state, at: today, removed: Set(record.removedLinks ?? []))
        #expect(merged.leads.map(\.company) == ["Sample Typed"])
        #expect(merged.leads.map(\.role) == ["Sample typed role"])
        #expect(merged.leads.map(\.payText) == ["Sample typed pay"])
    }

    @Test("a job moved to another address takes its marks along")
    func movedKeepsMarks() {
        var state = LedgerState()
        var before = lead()
        before.note = "Sample note"
        var after = before
        after.link = "https://example.com/jobs/9"
        state.noteLeadEdits(before: [before], after: [after])
        #expect(state.changes == ["lead-1": [.note, .status]])
    }

    @Test("saving after a sync changed the job keeps what the sync brought in")
    func savingKeepsWhatSyncChanged() throws {
        var draft = JobLeadDraft(lead())
        draft.payText = "Sample new pay"
        let synced = finance([lead(company: "Sample Company From Sheet")])
        let next = try #require(synced.savingJobLead(draft, today: today).jobSwitch?.leads.first)
        #expect(next.company == "Sample Company From Sheet")
        #expect(next.payText == "Sample new pay")
        #expect(next.ownFields == ["pay"])
    }

    @Test("a deleted job stays deleted through a sheet sync and a search, and a paste brings it back")
    func deletedStaysDeleted() throws {
        let record = finance([lead()]).removingJobLead(id: "lead-1", today: today)
        #expect(record.jobSwitch?.leads == [])
        let removed = Set(record.jobSwitch?.removedLinks ?? [])
        #expect(removed == [try #require(JobLink.key("https://example.com/jobs/1"))])

        let answer = LedgerAnswer(leads: [row("https://www.example.com/jobs/1/?utm_source=x")], inbox: [])
        let merged = LedgerMerge.apply(answer, to: [], state: LedgerState(), at: today, removed: removed)
        #expect(merged.leads == [])
        #expect(LedgerMerge.apply(answer, to: [], state: LedgerState(), at: today).leads.count == 1,
                "without the mark it would have come back")

        let posting = JobFoundLead(company: "Sample Company", role: "Sample role", link: "https://example.com/jobs/1")
        #expect(record.recordingJobSearch([posting], remarks: [], at: "2027-01-15T04:30:00Z", today: today).jobSwitch?.leads == [])

        let pasted = record.addingJobLeads([lead()], today: today)
        #expect(pasted.jobSwitch?.leads.map(\.id) == ["lead-1"])
        #expect(pasted.jobSwitch?.removedLinks == nil)
    }

    @Test("deleting a lead forgets what it owed the sheet")
    func deletingClearsOwedMarks() {
        var state = LedgerState()
        state.changes = ["lead-1": [.status], "lead-2": [.note]]
        state.noteLeadEdits(before: [lead(), lead("lead-2", link: "https://example.com/jobs/2")],
                            after: [lead("lead-2", link: "https://example.com/jobs/2")])
        #expect(state.changes == ["lead-2": [.note]])
    }

    @Test("company, role and pay changed on the phone survive a sync, the rest is the sheet's")
    func ownFieldsSurviveSync() throws {
        var draft = JobLeadDraft(lead())
        draft.company = "Sample Company Renamed"
        draft.payText = ""
        let edited = try #require(finance([lead()]).savingJobLead(draft, today: today).jobSwitch?.leads.first)
        #expect(edited.ownFields == ["company", "pay"])
        var state = LedgerState()
        state.known = [try #require(JobLink.key(edited.link))]
        let merged = LedgerMerge.apply(LedgerAnswer(leads: [row(edited.link)], inbox: []), to: [edited], state: state, at: today)
        let after = try #require(merged.leads.first)
        #expect(merged.leads.count == 1)
        #expect(after.company == "Sample Company Renamed")
        #expect(after.payText == nil)
        #expect(after.role == "Sheet role", "not changed here, so the sheet's")
        #expect(after.ownFields == ["company", "pay"])
    }

    @Test("a changed link does not leave the old row to come back as a second job")
    func changedLink() throws {
        var draft = JobLeadDraft(lead())
        draft.link = "https://example.com/jobs/9"
        let record = try #require(finance([lead()]).savingJobLead(draft, today: today).jobSwitch)
        #expect(record.leads.map(\.link) == ["https://example.com/jobs/9"])
        #expect(record.leads.map(\.id) == ["lead-1"])
        let merged = LedgerMerge.apply(LedgerAnswer(leads: [row("https://example.com/jobs/1")], inbox: []),
                                       to: record.leads, state: LedgerState(), at: today,
                                       removed: Set(record.removedLinks ?? []))
        #expect(merged.leads.map(\.link) == ["https://example.com/jobs/9"])
    }

    @Test("a save with a problem, or that changes nothing, leaves the record")
    func refusedAndUnchanged() {
        let before = finance([lead()])
        var draft = JobLeadDraft(lead())
        #expect(before.savingJobLead(draft, today: today) == before)
        draft.role = " "
        #expect(before.savingJobLead(draft, today: today) == before)
    }

    @Test("a job record saved before deletions were kept still loads")
    func olderRecordLoads() throws {
        let data = Data(#"{"leads":[{"id":"a","company":"Sample","role":"Sample","link":"https://example.com/1"}]}"#.utf8)
        let record = try JSONDecoder().decode(JobSwitchWorkspace.self, from: data)
        #expect(record.removedLinks == nil)
        #expect(record.leads.first?.ownFields == nil)
    }
}

@Suite("Holding edits")
struct HoldingEditsTests {
    private let today = "2027-01-15"
    private let holding = HoldingSnapshot(id: "h", name: "Sample fund", value: 1_000, invested: 900, asOf: "2026-12-01",
                                          status: .providerSnapshot, source: "Sample statement", note: "Sample note")

    @Test("name, invested, status, source and note can be changed, and unknown invested is not zero")
    func edits() throws {
        var draft = HoldingDraft(holding)
        draft.name = " Sample fund two "
        draft.invested = nil
        draft.note = ""
        draft.setStatus(.documentVerified)
        draft.setSource("Sample passbook")
        let next = try #require(draft.applied(to: [holding]).first)
        #expect(next.name == "Sample fund two")
        #expect(next.invested == nil)
        #expect(next.note == "")
        #expect(next.status == .documentVerified)
        #expect(next.source == "Sample passbook")
        #expect(next.value == 1_000)
        #expect(next.asOf == "2026-12-01")
    }

    @Test("renaming alone leaves where the figure came from")
    func renameKeepsSource() throws {
        var draft = HoldingDraft(holding)
        draft.name = "Sample other"
        let next = try #require(draft.applied(to: [holding]).first)
        #expect(next.status == .providerSnapshot)
        #expect(next.source == "Sample statement")
    }

    @Test("a new figure is the owner's in the sheet before Save, unless they chose otherwise")
    func newFigure() throws {
        var draft = HoldingDraft(holding)
        draft.setValue(2_000, today: today)
        #expect(draft.status == .reported)
        #expect(draft.source == HoldingSnapshot.ownerSource)
        draft.setValue(1_000, today: today)
        #expect(draft.status == .providerSnapshot, "typed back, so it is the statement's again")
        #expect(draft.source == "Sample statement")
        draft.setStatus(.scenario)
        draft.setValue(3_000, today: today)
        #expect(draft.status == .scenario)
        #expect(draft.source == HoldingSnapshot.ownerSource)
    }

    @Test("a new holding keeps what was typed for it")
    func newHolding() throws {
        var draft = HoldingDraft(today: today)
        draft.name = "Sample bond"
        draft.setValue(5, today: today)
        draft.invested = 4
        draft.note = "Sample"
        let made = try #require(draft.applied(to: [], newID: "n").first)
        #expect(made.invested == 4)
        #expect(made.note == "Sample")
        #expect(made.status == .reported)
        #expect(made.source == HoldingSnapshot.ownerSource)
        draft.invested = .infinity
        #expect(draft.problem == "That invested amount is too large.")
    }
}

@Suite("Held money payment edits")
struct HeldPaymentEditsTests {
    @Test("saving a payment under its id changes it in place and keeps the list in date order")
    func editsPayment() {
        let entry = HeldMoney(id: "h", person: "Sample", accountLabel: "Savings", principal: 1_000, heldFrom: "2027-01-01",
                              taxRatePercent: 31.2, payments: [
                                  HeldMoneyPayment(id: "p1", date: "2027-01-05", amount: 10),
                                  HeldMoneyPayment(id: "p2", date: "2027-01-10", amount: 20, note: "Sample"),
                              ])
        let next = entry.recordingPayment(HeldMoneyPayment(id: "p1", date: "2027-01-20", amount: 15))
        #expect(next.payments.map(\.id) == ["p2", "p1"])
        #expect(next.payments.map(\.amount) == [20, 15])
    }
}

/// The three stored fields these edits add: absent from an older plan, carried by an export and an import,
/// and settable by an update group.
@Suite("Finance edits: stored fields")
struct FinanceEditsStorageTests {
    @Test("an older plan loads without them, an update sets them and they survive being written and read")
    func travels() throws {
        let file = templateProfile.appendingPathComponent("plan/PersonalPlan.json")
        let older = try PlanData.read(Data(contentsOf: file)).plan
        #expect(older.financeWorkspace?.roadmap?.deletedEventIDs == nil)
        #expect(older.financeWorkspace?.jobSwitch?.removedLinks == nil)
        #expect(older.financeWorkspace?.jobSwitch?.leads.first?.ownFields == nil)

        let group = PlanPatchGroup(id: "sample-finance-fields", summary: "Sample", ops: [
            PlanPatchOp(op: "add", path: "/financeWorkspace/roadmap/deletedEventIDs", value: .array([.string("sample-line")])),
            PlanPatchOp(op: "add", path: "/financeWorkspace/jobSwitch/removedLinks",
                        value: .array([.string("https://example.com/jobs/9")])),
            PlanPatchOp(op: "add", path: "/financeWorkspace/jobSwitch/leads/0/ownFields", value: .array([.string("pay")])),
        ])
        let applied = PlanPatchEngine.apply(groups: [group], to: older, today: "2027-01-15")
        #expect(applied.decided.map(\.result) == [.applied])

        // What Export plan writes and Import plan reads; a backup carries the same file byte for byte.
        let read = try PlanData.read(JSONEncoder().encode(applied.plan))
        #expect(read.replaced == [])
        try PlanValidation.validate(read.plan)
        #expect(read.plan.financeWorkspace?.roadmap?.deletedEventIDs == ["sample-line"])
        #expect(read.plan.financeWorkspace?.jobSwitch?.removedLinks == ["https://example.com/jobs/9"])
        #expect(read.plan.financeWorkspace?.jobSwitch?.leads.first?.ownFields == ["pay"])
    }
}
