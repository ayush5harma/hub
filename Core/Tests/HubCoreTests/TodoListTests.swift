import Foundation
import Testing
@testable import HubCore

// Today's "To do": overdue first, then today, then the days ahead, across the three areas. Every
// name and amount is invented.

private let today = "2026-12-25"

private func task(_ id: String, due: String, complete: Bool = false) -> JourneyTask {
    JourneyTask(id: id, stage: .aftercare, title: "Sample \(id)", detail: "", complete: complete, dueDate: due)
}

private func finance(_ events: [RoadmapEvent] = [], settled: String? = nil) -> FinanceWorkspace {
    var finance = FinanceWorkspace()
    if !events.isEmpty { finance.roadmap = FinanceRoadmap(events: events) }
    if let settled { finance.cardDues = 0; finance.asOf = settled }
    return finance
}

private func items(home: HomeStatus? = nil, tasks: [JourneyTask] = [], finance money: FinanceWorkspace = FinanceWorkspace(),
                   health: HealthWorkspace? = nil, cards: CardsWorkspace = CardsWorkspace(),
                   days: Int = TodoList.soonDays) -> [OverdueItem] {
    TodoList.items(home: home, tasks: tasks, repairs: [], finance: money, health: health, cards: cards, today: today, days: days)
}

@Suite("Today's to-do list")
struct TodoListTests {
    @Test func overdueThenTodayThenTheDaysAhead() {
        let home = HomeStatus(asOf: today, questions: [
            HomeQuestion(id: "late", title: "Sample late question", dueDate: "2026-12-20"),
            HomeQuestion(id: "soon", title: "Sample soon question", dueDate: "2026-12-28"),
        ])
        let money = finance([
            RoadmapEvent(id: "today", date: "2026-12-25", title: "Sample premium", direction: .outflow, amount: 100, status: .planned),
            RoadmapEvent(id: "old", date: "2026-12-12", title: "Sample form to send", status: .planned, action: RoadmapAction(why: "Sample reason")),
            // Money coming in, and a bill that is not due yet and has no action, are the plan and not a to-do.
            RoadmapEvent(id: "salary", date: "2026-12-24", title: "Sample salary", direction: .inflow, amount: 500, status: .planned),
            RoadmapEvent(id: "later-bill", date: "2026-12-27", title: "Sample later bill", direction: .outflow, amount: 50, status: .planned),
            RoadmapEvent(id: "done", date: "2026-12-26", title: "Sample done", status: .done),
        ])
        var health = HealthWorkspace()
        health.milestones = [HealthMilestone(id: "scan", title: "Sample scan", fixedDate: "2027-01-01")]
        let list = items(home: home, tasks: [task("tomorrow", due: "2026-12-26"), task("ticked", due: "2026-12-26", complete: true)],
                         finance: money, health: health)
        #expect(list.map(\.id) == ["roadmap:old", "question:late", "roadmap:today", "task:tomorrow", "question:soon",
                                   "checkpoint:scan"])
    }

    @Test func theWindowEndsAfterAWeekAndCanBeWidened() {
        let tasks = [task("week", due: "2027-01-01"), task("after", due: "2027-01-02"), task("undated", due: "")]
        #expect(items(tasks: tasks).map(\.sourceID) == ["week"])
        #expect(items(tasks: tasks, days: 60).map(\.sourceID) == ["week", "after"])
    }

    @Test func aDrawNotDrawnIsListedOnceWhetherLateOrAhead() {
        var home = HomeStatus(asOf: today)
        home.loan = HomeLoanStatus(lender: "Sample bank", scheme: "", sanctionedOn: "2026-10-01", sanctionedAmount: 100,
                                   annualRate: 8, rateBasis: "", tenureMonths: 12, moratoriumMonths: 0, emi: 10,
                                   firstEMIDate: "2027-11-01", draws: [
            HomeDraw(id: "d1", plannedDate: "2026-12-14", amount: 10, status: .unconfirmed),
            HomeDraw(id: "d2", plannedDate: "2026-12-30", amount: 20),
            HomeDraw(id: "d3", plannedDate: "2026-12-29", amount: 30, status: .drawn),
        ])
        #expect(items(home: home).map(\.id) == ["draw:d1", "draw:d2"])
    }

    @Test func cardBillsComeFromTheStatementAndTheSettledDayClearsThem() {
        let profile = CardProfile(id: "a", productKey: "p", nickname: "Sample", statementDay: 12, dueOffsetDays: 20)
        let statement = CardStatement(id: "a-1", cardId: "a", kind: .monthly, statementDate: "2026-12-12",
                                      dueDate: "2027-01-01", totals: CardStatementTotals(totalDue: 500), importedAt: "",
                                      reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        var cards = CardsWorkspace()
        cards.profiles = [profile]
        cards.statements = [statement]
        let list = items(cards: cards)
        #expect(list.map(\.id) == ["cardDue:a"])
        #expect(list.first?.amount == 500)
        #expect(list.first?.estimated == false)
        #expect(items(finance: finance(settled: "2026-12-20"), cards: cards).isEmpty)
    }

    @Test func theHeadlineNamesWhatItCounts() {
        func item(_ date: String) -> OverdueItem { OverdueItem(kind: .task, sourceID: date, title: "Sample", date: date) }
        #expect(TodoList.headline([], today: today) == "Nothing due this week.")
        #expect(TodoList.headline([item("2026-12-20")], today: today) == "1 thing overdue.")
        #expect(TodoList.headline([item("2026-12-20"), item("2026-12-21"), item(today), item("2026-12-28")], today: today)
                == "2 things overdue, 2 more due this week.")
        #expect(TodoList.headline([item(today), item("2026-12-28")], today: today) == "1 thing due today, 1 more this week.")
        #expect(TodoList.headline([item("2026-12-27"), item("2026-12-28")], today: today) == "2 things due this week.")
    }
}

// The rest of the list: what was missing, what is merged, and the one entry every screen calls.

private func loanHome(draws: [HomeDraw] = [], interest: [HomeLoanInterestEntry] = [],
                      questions: [HomeQuestion] = []) -> HomeStatus {
    var home = HomeStatus(asOf: today, questions: questions)
    var loan = HomeLoanStatus(lender: "Sample bank", scheme: "", sanctionedOn: "2026-10-01", sanctionedAmount: 1_000,
                              annualRate: 8, rateBasis: "", tenureMonths: 12, moratoriumMonths: 0, emi: 10,
                              firstEMIDate: "2027-11-01", draws: draws)
    loan.account = HomeLoanAccount(asOf: today, outstanding: 0, interest: interest)
    home.loan = loan
    return home
}

/// The loan with its rate check left out, which is not what these cases are about.
private func listed(_ items: [OverdueItem]) -> [String] { items.map(\.id).filter { $0 != "loanRate:rate" } }

@Suite("The to-do list: merged and added items")
struct TodoListMergeTests {
    @Test func aQuestionAskingAboutADrawIsThatDraw() {
        let home = loanHome(draws: [HomeDraw(id: "d1", plannedDate: "2026-12-14", amount: 10, status: .unconfirmed)],
                            questions: [HomeQuestion(id: "q", title: "Was the second draw released?")])
        let list = items(home: home).filter { $0.kind != .loanRate }
        #expect(list.map(\.id) == ["draw:d1"])
        #expect(list.first?.title == "Was the second draw released?")
        #expect(list.first?.merged == [TodoRef(kind: .question, sourceID: "q")])
        #expect(list.first?.amount == 10)
    }

    @Test func aQuestionNamesItsDrawOutright() {
        let draws = [HomeDraw(id: "d1", plannedDate: "2026-12-14", amount: 10, status: .drawn),
                     HomeDraw(id: "d2", plannedDate: "2026-12-30", amount: 20)]
        let home = loanHome(draws: draws, questions: [
            HomeQuestion(id: "answered", title: "Sample first", dueDate: "2026-12-20", drawID: "d1"),
            HomeQuestion(id: "asked", title: "Sample second", dueDate: "2026-12-20", drawID: "d2"),
        ])
        let list = items(home: home).filter { $0.kind != .loanRate }
        #expect(list.map(\.id) == ["draw:d2"])
        #expect(list.first?.date == "2026-12-20", "the earlier day, so merging hides no lateness")
    }

    @Test func withTwoDrawsWaitingNothingIsGuessed() {
        let draws = [HomeDraw(id: "d1", plannedDate: "2026-12-14", amount: 10, status: .unconfirmed),
                     HomeDraw(id: "d2", plannedDate: "2026-12-15", amount: 20, status: .unconfirmed)]
        let home = loanHome(draws: draws, questions: [HomeQuestion(id: "q", title: "Was the draw released?",
                                                                   dueDate: "2026-12-20")])
        #expect(listed(items(home: home)) == ["draw:d1", "draw:d2", "question:q"])
    }

    @Test func unpaidInterestStaysUntilPaid() {
        var home = loanHome(interest: [HomeLoanInterestEntry(id: "oct", appliedOn: "2026-10-31", amount: 500),
                                       HomeLoanInterestEntry(id: "nov", appliedOn: "2026-11-30", amount: 600, paidOn: "2026-12-01")])
        let list = items(home: home).filter { $0.kind == .loanInterest }
        #expect(list.map(\.sourceID) == ["oct"])
        #expect(list.first?.title == "Loan interest for October")
        #expect(list.first?.amount == 500)
        #expect(list.first?.isLate(on: today) == true)
        // The Home page's overdue list names it too.
        let onHome = Overdue.items(home: home, tasks: [], repairs: [], roadmap: nil, tax: nil, health: nil, today: today)
        #expect(onHome.map(\.id) == ["loanInterest:oct"])
        home.loan?.account?.interest[0].paidOn = "2026-12-24"
        #expect(items(home: home).allSatisfy { $0.kind != .loanInterest })
    }

    @Test func aRoadmapLineForTheSameInterestIsNotListedTwice() {
        let home = loanHome(interest: [HomeLoanInterestEntry(id: "oct", appliedOn: "2026-10-31", amount: 500)])
        let money = finance([RoadmapEvent(id: "pay", date: "2026-10-31", title: "Sample interest", direction: .outflow,
                                          amount: 500, status: .planned)])
        let list = items(home: home, finance: money).filter { $0.kind != .loanRate }
        #expect(list.map(\.id) == ["loanInterest:oct"])
        #expect(list.first?.merged == [TodoRef(kind: .roadmap, sourceID: "pay")])
    }

    @Test func aCardBillOnTheRoadmapIsOneToDo() {
        let profile = CardProfile(id: "a", productKey: "p", nickname: "Sample", statementDay: 12, dueOffsetDays: 20)
        let statement = CardStatement(id: "a-1", cardId: "a", kind: .monthly, statementDate: "2026-12-12",
                                      dueDate: "2026-12-30", totals: CardStatementTotals(totalDue: 500), importedAt: "",
                                      reconciliation: CardImporter.reconcile(opening: nil, debits: 0, credits: 0, printed: nil))
        var cards = CardsWorkspace()
        cards.profiles = [profile]
        cards.statements = [statement]
        var event = RoadmapEvent(id: "bill", date: "2026-12-30", title: "Sample card payment", direction: .outflow,
                                 amount: 500, status: .planned, action: RoadmapAction())
        let list = items(finance: finance([event]), cards: cards)
        #expect(list.map(\.id) == ["roadmap:bill"])
        #expect(list.first?.merged == [TodoRef(kind: .cardDue, sourceID: "a")])
        event.status = .done
        #expect(items(finance: finance([event]), cards: cards).isEmpty, "paid on the roadmap, so paid")
    }

    @Test func heldMoneyIsAToDoOnlyOnceADayToReturnItIsSet() {
        var entry = HeldMoney(id: "h", person: "Example Relative", accountLabel: "Sample", principal: 1_000,
                              heldFrom: "2026-01-01", taxRatePercent: 0)
        var money = FinanceWorkspace()
        money.heldMoney = [entry]
        #expect(items(finance: money).isEmpty)
        entry.returnBy = "2026-12-20"
        money.heldMoney = [entry]
        let list = items(finance: money)
        #expect(list.map(\.id) == ["held:h"])
        #expect(list.first?.title == "Return money to Example Relative")
        #expect((list.first?.amount ?? 0) >= 1_000)
        entry.returnBy = "2027-03-01"
        money.heldMoney = [entry]
        #expect(items(finance: money).isEmpty, "beyond the week")
    }

    @Test func jobDatesAreListedUntilTheLeadIsClosed() {
        var money = FinanceWorkspace()
        money.jobSwitch = JobSwitchWorkspace(leads: [
            JobLead(id: "a", company: "Example Co", role: "Role", link: "", foundOn: nil, status: .interviewing, nextDate: "2026-12-20"),
            JobLead(id: "b", company: "Sample Ltd", role: "Role", link: "", foundOn: nil, status: .rejected, nextDate: "2026-12-26"),
            JobLead(id: "c", company: "Other Co", role: "Role", link: "", foundOn: nil, status: .offer, nextDate: "2026-12-28"),
        ])
        let list = items(finance: money)
        #expect(list.map(\.title) == ["Interview at Example Co", "Answer the offer from Other Co"])
        #expect(list.map(\.area) == [.finance, .finance])
    }

    @Test func holdingChoresComeLastAndAreNeverLate() {
        var plan = PlanData()
        plan.holdings = [HoldingSnapshot(id: "x", name: "Sample fund", value: 100, asOf: "2026-08-01", status: .reported,
                                         source: "Sample")]
        plan.tasks = [task("soon", due: "2026-12-28")]
        let list = TodoList.items(plan: plan, cards: CardsWorkspace(), today: today)
        #expect(list.map(\.id) == ["task:soon", "holdingsSort:sort", "holdingsStale:old"])
        #expect(list.filter { $0.isLate(on: today) }.isEmpty)
        #expect(TodoList.headline(list, today: today) == "1 thing due this week.")
    }

    @Test func recordsSavedBeforeTheNewFieldsStillLoad() throws {
        let question = try JSONDecoder().decode(HomeQuestion.self, from: Data(
            #"{"id":"q","title":"Sample","detail":"","resolved":false}"#.utf8))
        #expect(question.drawID == nil)
        let held = try JSONDecoder().decode(HeldMoney.self, from: Data(
            #"{"id":"h","person":"Example Relative","accountLabel":"Sample","principal":1000,"heldFrom":"2026-01-01","taxRatePercent":0}"#.utf8))
        #expect(held.returnBy == nil)
    }

    @Test func thePlanEntryLeavesOutAreasSwitchedOff() {
        var plan = PlanData()
        plan.tasks = [task("house", due: "2026-12-20")]
        var money = finance([RoadmapEvent(id: "m", date: "2026-12-21", title: "Sample", status: .planned, action: RoadmapAction())])
        money.jobSwitch = JobSwitchWorkspace(leads: [JobLead(id: "a", company: "Example Co", role: "Role", link: "",
                                                             foundOn: nil, status: .applied, nextDate: "2026-12-22")])
        plan.financeWorkspace = money
        func list(_ hidden: Set<HubArea>) -> [String] {
            TodoList.items(plan: plan, cards: CardsWorkspace(), areas: HubAreas(hidden: hidden), today: today).map(\.id)
        }
        #expect(list([]) == ["task:house", "roadmap:m", "jobStep:a"])
        #expect(list([.money]) == ["task:house"])
        #expect(list([.jobSwitch, .home]) == ["roadmap:m"])
    }
}
