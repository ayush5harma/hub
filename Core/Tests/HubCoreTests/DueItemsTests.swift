import Foundation
import Testing
@testable import HubCore

// What Summary and Home call overdue, in what order, and how a day is worded. Every name and amount
// is invented.

private let today = "2026-12-25"

private func task(_ id: String, due: String, complete: Bool = false, retired: Bool? = nil) -> JourneyTask {
    JourneyTask(id: id, stage: .aftercare, title: "Sample \(id)", detail: "", complete: complete, dueDate: due, retired: retired)
}

private func event(_ id: String, _ date: String, status: RoadmapStatus = .planned, amount: Double? = nil) -> RoadmapEvent {
    RoadmapEvent(id: id, date: date, title: "Sample \(id)", amount: amount, status: status)
}

private func repair(_ id: String, due: String, status: SnagStatus = .open, issue: String = "Sample leak") -> SnagItem {
    var item = SnagItem()
    item.id = id
    item.dueDate = due
    item.status = status
    item.issue = issue
    return item
}

private func items(home: HomeStatus? = nil, tasks: [JourneyTask] = [], repairs: [SnagItem] = [], events: [RoadmapEvent] = [],
                   tax: TaxYearRecord? = nil, health: HealthWorkspace? = nil, today day: String = today) -> [OverdueItem] {
    Overdue.items(home: home, tasks: tasks, repairs: repairs, roadmap: events.isEmpty ? nil : FinanceRoadmap(events: events),
                  tax: tax, health: health, today: day)
}

@Suite("Overdue items")
struct OverdueItemsTests {
    @Test("nothing recorded, nothing overdue")
    func empty() {
        #expect(items().isEmpty)
    }

    @Test("an open to-do is overdue only once its day has passed")
    func tasks() {
        let result = items(tasks: [task("late", due: "2026-12-24"), task("today", due: today), task("ahead", due: "2026-12-26"),
                                   task("done", due: "2026-12-01", complete: true), task("gone", due: "2026-12-01", retired: true),
                                   task("undated", due: ""), task("unreal", due: "2026-02-30")])
        #expect(result.map(\.sourceID) == ["late"])
        #expect(result.first?.kind == .task)
        #expect(result.first?.amount == nil)
    }

    @Test("a roadmap item counts while planned or to confirm, and keeps an unknown amount unknown")
    func roadmap() {
        let result = items(events: [event("paid", "2026-12-01", status: .done), event("dropped", "2026-12-01", status: .skipped),
                                    event("planned", "2026-12-10", amount: 52_000), event("ask", "2026-12-15", status: .toConfirm),
                                    event("today", today), event("ahead", "2027-01-10")])
        #expect(result.map(\.sourceID) == ["planned", "ask"])
        #expect(result.map(\.amount) == [52_000, nil])
        #expect(result.allSatisfy { $0.kind == .roadmap })
    }

    @Test("draws are numbered as the draws page numbers them, and past questions and the build target count")
    func house() {
        var status = HomeStatusFixtures.status()
        status.construction?.targetDate = "2026-09-30"
        status.questions = [HomeQuestion(id: "q", title: "Sample question", detail: "", dueDate: "2026-04-01"),
                            HomeQuestion(id: "closed", title: "Closed", detail: "", dueDate: "2026-04-01", resolved: true)]
        let result = items(home: status)
        #expect(result.map(\.kind) == [.draw, .question, .draw, .draw, .constructionTarget])
        #expect(result.first?.title == "Loan draw 2")
        #expect(result.first?.sourceID == "d2")
        #expect(result.first?.amount == 1_500_000)
        #expect(result.map(\.date) == ["2026-03-01", "2026-04-01", "2026-05-01", "2026-08-01", "2026-09-30"])
    }

    @Test("a repair past its day counts until it is accepted")
    func repairs() {
        let result = items(repairs: [repair("open", due: "2026-12-01"), repair("fixed", due: "2026-12-02", status: .repaired),
                                     repair("accepted", due: "2026-12-01", status: .accepted), repair("undated", due: ""),
                                     repair("ahead", due: "2027-01-01"), repair("blank", due: "2026-12-03", issue: "")])
        #expect(result.map(\.sourceID) == ["open", "fixed", "blank"])
        #expect(result.last?.title == "Repair with no description")
    }

    @Test("a checkpoint past its day counts until it is recorded")
    func checkpoints() {
        let health = HealthWorkspace(startDate: "2026-12-01", milestones: [
            HealthMilestone(id: "late", title: "Sample weigh-in", dayOffset: 6),
            HealthMilestone(id: "recorded", title: "Recorded", dayOffset: 6, completed: true),
            HealthMilestone(id: "ahead", title: "Ahead", dayOffset: 60),
        ])
        let result = items(health: health)
        #expect(result.map(\.sourceID) == ["late"])
        #expect(result.first?.date == "2026-12-07")
    }

    @Test("tax appears once an instalment's day has passed with money still owed")
    func tax() {
        let source = TaxSource(kind: .manual, importedOn: "2026-12-01")
        let salary = TaxSalary(taxableIncome: 2_400_000, taxForYear: 0, taxCutToDate: 0, asOfMonth: "2026-11", source: source)
        let record = TaxYearRecord(year: "2026-27", salary: salary)
        let result = items(tax: record)
        let action = TaxEngine.estimate(record, today: today)?.nextAction
        #expect(result.map(\.kind) == [.tax])
        #expect(result.first?.date == "2026-12-15")
        #expect(result.first?.amount == action?.amount)
        #expect(result.first?.title == "Advance tax")
        #expect(items(tax: record, today: "2026-04-01").isEmpty)
        #expect(items(tax: TaxYearRecord(year: "2026-27")).isEmpty)
    }

    @Test("oldest first across every source")
    func order() {
        let result = items(tasks: [task("t", due: "2026-11-20")], repairs: [repair("r", due: "2026-11-01")],
                           events: [event("e", "2026-12-10")])
        #expect(result.map(\.sourceID) == ["r", "t", "e"])
        #expect(Set(result.map(\.id)).count == 3)
    }

    @Test("an unreadable today reports nothing rather than everything")
    func unreadableToday() {
        #expect(items(tasks: [task("late", due: "2026-12-24")], today: "soon").isEmpty)
    }
}

@Suite("Day wording")
struct DayWordingTests {
    @Test("the near days have their own words, the rest count")
    func relative() {
        #expect(DayWording.relative(today, today: today) == "Today")
        #expect(DayWording.relative("2026-12-26", today: today) == "Tomorrow")
        #expect(DayWording.relative("2026-12-24", today: today) == "Yesterday")
        #expect(DayWording.relative("2027-01-03", today: today) == "In 9 days")
        #expect(DayWording.relative("2026-12-22", today: today) == "3 days ago")
        #expect(DayWording.relative("", today: today) == nil)
        #expect(DayWording.relative("2027-02-30", today: today) == nil)
    }

    /// Review finding A2, 27 Dec 2026: "-4.65 L on 5 Jan" was 5 Jan 2029 and read as nine days away.
    /// Any other calendar year is now written, near or far.
    @Test("a day in any other year carries its year")
    func year() {
        #expect(!DayWording.needsYear("2026-12-01", today: today))
        #expect(DayWording.needsYear("2027-01-03", today: today), "Nine days off and still another year")
        #expect(DayWording.needsYear("2029-01-05", today: today))
        #expect(DayWording.needsYear("2025-12-20", today: today))
        #expect(!DayWording.needsYear("2026-01-05", today: today), "This year, however long ago")
        #expect(!DayWording.needsYear("", today: today))
    }

    @Test("the short day is the one wording: day and month, the year only for another year")
    func short() {
        #expect(DayWording.short("2026-12-14", today: today) == "14 Dec")
        #expect(DayWording.short("2029-01-05", today: today) == "5 Jan 2029")
        #expect(DayWording.short("2027-02-30", today: today) == nil)
        #expect(HubAssistantMoment.shortDay("2029-01-05", today: today) == "5 Jan 2029")
    }
}

@Suite("Due line")
struct DueLineTests {
    @Test("a to-do that no longer applies is never late")
    func noLongerApplies() {
        #expect(DueLine.noLongerApplies.text == "No longer applies")
        #expect(DueLine.noLongerApplies.state == .done && !DueLine.noLongerApplies.isLate)
    }

    private func line(_ day: String?, estimated: Bool = false, done: Bool = false, ifNotPaid: Bool = false) -> DueLine {
        DueLine(day: day, today: today, estimated: estimated, done: done, ifNotPaid: ifNotPaid)
    }

    @Test("a passed day counts how late it is")
    func late() {
        #expect(line("2026-12-12").text == "12 Dec · 13 days late")
        #expect(line("2026-12-24").text == "24 Dec · 1 day late")
        #expect(line("2025-12-20").text == "20 Dec 2025 · 370 days late")
        #expect(line("2026-12-12").isLate && line("2026-12-24").state == .late)
        #expect(line("2026-12-12", ifNotPaid: true).text == "12 Dec · 13 days late, if not paid")
    }

    @Test("today and tomorrow are words; later days count forward")
    func ahead() {
        #expect(line(today).text == "Today" && !line(today).isLate)
        #expect(line("2026-12-26").text == "Tomorrow")
        #expect(line("2026-12-29").text == "29 Dec · in 4 days")
        #expect(line("2029-01-05").text == "5 Jan 2029 · in 742 days")
        #expect(line("2027-01-04", estimated: true).text == "About 4 Jan 2027 · in 10 days")
        #expect(line("2026-12-26", estimated: true).text == "About tomorrow")
        #expect(line("2026-12-29").state == .upcoming && line(today).state == .today)
    }

    @Test("a closed item is never late, and a missing day is said rather than guessed")
    func closedAndUndated() {
        #expect(line("2026-12-12", done: true).text == "12 Dec · done")
        #expect(!line("2026-12-12", done: true).isLate && line("2026-12-12", done: true).state == .done)
        #expect(line(nil).text == "No date" && line("soon").state == .undated)
        #expect(line(nil, done: true).text == "Done")
    }
}

@Suite("Draws to mark and unpaid interest")
struct DrawsToMarkTests {
    private func loan(_ draws: [HomeDraw]) -> HomeLoanStatus { HomeStatusFixtures.loan(draws: draws) }

    @Test("an undrawn draw past its planned day is overdue; drawn and future ones are not")
    func overdue() {
        #expect(HomeStatusFixtures.draw("a", "2026-12-24", 1).isOverdue(today: today))
        #expect(HomeStatusFixtures.draw("a", "2026-12-24", 1, .unconfirmed).isOverdue(today: today))
        #expect(!HomeStatusFixtures.draw("a", "2026-12-24", 1, .drawn).isOverdue(today: today))
        #expect(!HomeStatusFixtures.draw("a", today, 1).isOverdue(today: today))
    }

    @Test("a missed draw takes the button, and a later one does not")
    func missedFirst() {
        let ids = loan([HomeStatusFixtures.draw("missed", "2026-12-01", 1), HomeStatusFixtures.draw("soon", "2027-01-01", 1)])
            .drawsToMark(today: today)
        #expect(ids == ["missed"])
    }

    @Test("with nothing missed, only a draw due within a month takes the button")
    func nextSoon() {
        #expect(loan([HomeStatusFixtures.draw("soon", "2027-01-20", 1), HomeStatusFixtures.draw("later", "2027-01-22", 1)])
            .drawsToMark(today: today) == ["soon"])
        #expect(loan([HomeStatusFixtures.draw("far", "2027-03-15", 1)]).drawsToMark(today: today).isEmpty)
    }

    @Test("a draw recorded as not confirmed keeps the button whatever its day")
    func unconfirmed() {
        #expect(loan([HomeStatusFixtures.draw("ask", "2027-03-15", 1, .unconfirmed)]).drawsToMark(today: today) == ["ask"])
    }

    @Test("unpaid months are listed oldest first with what is still owed of each")
    func unpaidInterest() {
        let account = HomeLoanAccount(asOf: "2026-11-30", outstanding: 1, source: nil, interest: [
            HomeLoanInterestEntry(id: "nov", appliedOn: "2026-11-30", amount: 2_000),
            HomeLoanInterestEntry(id: "paid", appliedOn: "2026-09-30", amount: 500, paidOn: "2026-10-03"),
            HomeLoanInterestEntry(id: "oct", appliedOn: "2026-10-31", amount: 1_000.50),
        ])
        #expect(account.unpaidInterest.map(\.entry.id) == ["oct", "nov"])
        #expect(account.unpaidInterest.map(\.owed) == [1_000.50, 2_000])
    }
}
