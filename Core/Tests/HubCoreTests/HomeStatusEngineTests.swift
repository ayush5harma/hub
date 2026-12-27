import Foundation
import Testing
@testable import HubCore

@Suite("Home status summary and edits")
struct HomeStatusEngineTests {
    private let today = "2026-03-15"

    private func summary(_ status: HomeStatus = HomeStatusFixtures.status(),
                         payments: [PaymentMilestone] = HomeStatusFixtures.payments(),
                         today: String? = nil) -> HomeStatusSummary {
        HomeStatusSummary(status: status, payments: payments, today: today ?? self.today)
    }

    // MARK: Summary on the full fixture

    @Test("the current phase is the first one not done")
    func currentPhase() {
        #expect(summary().currentPhase?.id == "build")
        var status = HomeStatusFixtures.status()
        status.phases[0].status = .upcoming
        #expect(summary(status).currentPhase?.id == "purchase")
        for index in status.phases.indices { status.phases[index].status = .done }
        #expect(summary(status).currentPhase == nil)
        #expect(summary(HomeStatus(asOf: today)).currentPhase == nil)
    }

    @Test("loan figures count only draws marked drawn")
    func loanFigures() {
        let result = summary()
        #expect(result.drawnTotal == 3_000_000)
        #expect(result.remainingToDraw == 5_000_000)
        #expect(result.monthlyInterestEstimate == 20_000)
    }

    @Test("the next draw skips an unconfirmed draw that is already past")
    func nextDrawLooksForward() {
        #expect(summary().nextDraw?.id == "d3")
        #expect(summary(today: "2026-05-01").nextDraw?.id == "d3")
        #expect(summary(today: "2026-05-02").nextDraw?.id == "d4")
    }

    @Test("with nothing ahead, the earliest unconfirmed draw is the next one")
    func unconfirmedDrawInThePast() {
        var status = HomeStatusFixtures.status()
        status.loan?.draws = [
            HomeStatusFixtures.draw("a", "2026-01-05", 100, .drawn, drawnOn: "2026-01-06"),
            HomeStatusFixtures.draw("b", "2026-02-10", 100, .unconfirmed),
            HomeStatusFixtures.draw("c", "2026-02-20", 100, .unconfirmed)
        ]
        #expect(summary(status).nextDraw?.id == "b")
    }

    @Test("with every draw made there is no next draw and nothing left to draw")
    func allDrawn() {
        var status = HomeStatusFixtures.status()
        status.loan?.draws = [
            HomeStatusFixtures.draw("a", "2026-02-01", 5_000_000, .drawn, drawnOn: "2026-02-02"),
            HomeStatusFixtures.draw("b", "2026-03-01", 3_000_000, .drawn, drawnOn: "2026-03-02")
        ]
        let result = summary(status)
        #expect(result.nextDraw == nil)
        #expect(result.drawnTotal == 8_000_000)
        #expect(result.remainingToDraw == 0)
    }

    @Test("remaining to draw never goes below zero")
    func remainingIsFloored() {
        var status = HomeStatusFixtures.status()
        status.loan?.draws = [HomeStatusFixtures.draw("a", "2026-02-01", 9_000_000, .drawn, drawnOn: "2026-02-02")]
        #expect(summary(status).remainingToDraw == 0)
    }

    @Test("a loan with no draw schedule has unknown drawn amounts, not zero")
    func loanWithoutDraws() {
        var status = HomeStatusFixtures.status()
        status.loan?.draws = []
        let result = summary(status)
        #expect(result.drawnTotal == nil)
        #expect(result.remainingToDraw == nil)
        #expect(result.monthlyInterestEstimate == nil)
        #expect(result.nextDraw == nil)
    }

    @Test("a schedule with nothing drawn yet is a known zero")
    func nothingDrawnYet() {
        var status = HomeStatusFixtures.status()
        status.loan?.draws = [HomeStatusFixtures.draw("a", "2026-04-01", 100)]
        let result = summary(status)
        #expect(result.drawnTotal == 0)
        #expect(result.monthlyInterestEstimate == 0)
        #expect(result.remainingToDraw == 8_000_000)
    }

    @Test("no loan leaves every loan figure nil")
    func noLoan() {
        var status = HomeStatusFixtures.status()
        status.loan = nil
        let result = summary(status)
        #expect(result.drawnTotal == nil)
        #expect(result.remainingToDraw == nil)
        #expect(result.nextDraw == nil)
        #expect(result.monthlyInterestEstimate == nil)
        #expect(result.currentPhase?.id == "build")
    }

    @Test("construction figures sum only the listed payments")
    func constructionFigures() {
        let result = summary()
        #expect(result.constructionPaid == 1_200_000)
        #expect(result.constructionPlannedUnpaid == 500_000)
        #expect(result.constructionRemaining == 1_800_000)
        #expect(result.nextStage?.id == "s2")
    }

    @Test("payments that are not paid count as planned, and the whole contract remains")
    func paymentsNotPaid() {
        let unpaid = [HomeStatusFixtures.payment("pay-a", 1_000_000, paid: false),
                      HomeStatusFixtures.payment("pay-b", 200_000, paid: false)]
        let result = summary(payments: unpaid)
        #expect(result.constructionPaid == 0)
        #expect(result.constructionPlannedUnpaid == 1_200_000)
        #expect(result.constructionRemaining == 3_000_000)
    }

    @Test("payment ids that are missing leave the figures unknown, and partial matches count what exists")
    func idsMissing() {
        let none = summary(payments: [HomeStatusFixtures.payment("unrelated", 5, paid: true)])
        #expect(none.constructionPaid == nil)
        #expect(none.constructionPlannedUnpaid == nil)
        #expect(none.constructionRemaining == nil)
        #expect(summary(payments: []).constructionPaid == nil)
        let some = summary(payments: [HomeStatusFixtures.payment("pay-b", 200_000, paid: true)])
        #expect(some.constructionPaid == 200_000)
        #expect(some.constructionPlannedUnpaid == 0)
        #expect(some.constructionRemaining == 2_800_000)
        var status = HomeStatusFixtures.status()
        status.construction?.paymentIDs = []
        #expect(summary(status).constructionPaid == nil)
    }

    @Test("a duplicated payment id is counted once and overpayment floors the remainder at zero")
    func duplicateIDsAndOverpayment() {
        var status = HomeStatusFixtures.status()
        status.construction?.paymentIDs = ["pay-a", "pay-a"]
        #expect(summary(status).constructionPaid == 1_000_000)
        status.construction?.paymentIDs = ["big"]
        let result = summary(status, payments: [HomeStatusFixtures.payment("big", 4_000_000, paid: true)])
        #expect(result.constructionPaid == 4_000_000)
        #expect(result.constructionRemaining == 0)
    }

    @Test("no construction leaves every construction figure nil")
    func noConstruction() {
        var status = HomeStatusFixtures.status()
        status.construction = nil
        let result = summary(status)
        #expect(result.constructionPaid == nil)
        #expect(result.constructionPlannedUnpaid == nil)
        #expect(result.constructionRemaining == nil)
        #expect(result.nextStage == nil)
        #expect(result.daysToTarget == nil)
    }

    @Test("the next stage is the first not complete, and none when all are")
    func nextStage() {
        var status = HomeStatusFixtures.status()
        status.construction?.stages[1].status = .notStarted
        #expect(summary(status).nextStage?.id == "s2")
        for index in status.construction!.stages.indices { status.construction?.stages[index].status = .complete }
        #expect(summary(status).nextStage == nil)
    }

    @Test("days to the target count calendar days and go negative once it has passed")
    func daysToTarget() {
        #expect(summary().daysToTarget == 199)
        #expect(summary(today: "2026-09-30").daysToTarget == 0)
        #expect(summary(today: "2026-10-02").daysToTarget == -2)
        var status = HomeStatusFixtures.status()
        status.construction?.targetDate = nil
        #expect(summary(status).daysToTarget == nil)
        #expect(summary(today: "garbage").daysToTarget == nil)
    }

    @Test("open questions keep their order and leave out resolved ones")
    func openQuestions() {
        #expect(summary().openQuestions.map(\.id) == ["q-receipts", "q-signed", "q-open"])
    }

    // MARK: Dated items

    @Test("upcoming lists dated open items inside the window, soonest first, and never past ones")
    func upcoming() {
        #expect(summary().upcoming(within: 30).map(\.id) == ["question:q-receipts"])
        #expect(summary().upcoming(within: 60).map(\.id) == ["question:q-receipts", "draw:d3"])
        let long = summary().upcoming(within: 199)
        #expect(long.map(\.id) == ["question:q-receipts", "draw:d3", "draw:d4", "stage:target"])
        #expect(long[1].amount == 2_000_000)
        #expect(long[1].kind == .draw)
        #expect(long.last?.date == "2026-09-30")
        #expect(summary().upcoming(within: 198).contains { $0.id == "stage:target" } == false)
        #expect(summary().upcoming(within: 0).isEmpty)
        #expect(summary().upcoming(within: -5).isEmpty)
    }

    @Test("an item due today is upcoming, not overdue")
    func dueToday() {
        let result = summary(today: "2026-03-20")
        #expect(result.upcoming(within: 0).map(\.id) == ["question:q-receipts"])
        #expect(result.overdue.map(\.id) == ["draw:d2", "question:q-signed"])
    }

    @Test("overdue lists past dated open items, including a draw nobody confirmed")
    func overdue() {
        #expect(summary().overdue.map(\.id) == ["draw:d2", "question:q-signed"])
    }

    @Test("a finished build has no target item, and resolved questions never appear")
    func finishedItemsDropOut() {
        var status = HomeStatusFixtures.status()
        for index in status.construction!.stages.indices { status.construction?.stages[index].status = .complete }
        #expect(summary(status).upcoming(within: 400).contains { $0.kind == .stage } == false)
        #expect(summary().upcoming(within: 400).contains { $0.id == "question:q-done" } == false)
    }

    @Test("an unreadable today gives no dated answers rather than wrong ones")
    func unreadableToday() {
        let result = summary(today: "tomorrow")
        #expect(result.upcoming(within: 365).isEmpty)
        #expect(result.overdue.isEmpty)
        #expect(result.nextDraw?.id == "d2")
        #expect(result.daysToTarget == nil)
    }

    @Test("a Date is read as the owner's calendar day")
    func dateInitialiser() throws {
        let noon = try #require(HealthEngine.date("2026-03-15")).addingTimeInterval(12 * 3600)
        #expect(HomeStatusSummary(status: HomeStatusFixtures.status(), payments: [], today: noon).daysToTarget == 199)
    }

    // MARK: Edits return new values

    @Test("marking a draw drawn records the day, and un-marking clears it")
    func settingDrawStatus() throws {
        let original = HomeStatusFixtures.status()
        let drawn = original.settingDrawStatus(id: "d2", status: .drawn, on: "2026-03-04")
        let d2 = try #require(drawn.loan?.draws.first { $0.id == "d2" })
        #expect(d2.status == .drawn)
        #expect(d2.drawnOn == "2026-03-04")
        #expect(HomeStatusSummary(status: drawn, payments: [], today: today).drawnTotal == 4_500_000)
        let undone = drawn.settingDrawStatus(id: "d2", status: .unconfirmed, on: nil)
        #expect(undone == original)
        #expect(original.loan?.draws[1].status == .unconfirmed)
    }

    @Test("a drawn status without a usable day keeps the day it had")
    func drawnWithoutDay() throws {
        let original = HomeStatusFixtures.status()
        let again = original.settingDrawStatus(id: "d1", status: .drawn, on: nil)
        #expect(again == original)
        let bad = original.settingDrawStatus(id: "d2", status: .drawn, on: "yesterday")
        #expect(bad == original)
    }

    @Test("edits to ids that do not exist change nothing")
    func missingIDs() {
        let original = HomeStatusFixtures.status()
        #expect(original.settingDrawStatus(id: "nope", status: .drawn, on: "2026-03-04") == original)
        #expect(original.settingStageStatus(id: "nope", status: .complete) == original)
        #expect(original.settingQuestionResolved(id: "nope", resolved: true) == original)
        var bare = original
        bare.loan = nil
        bare.construction = nil
        #expect(bare.settingDrawStatus(id: "d1", status: .planned, on: nil) == bare)
        #expect(bare.settingStageStatus(id: "s1", status: .complete) == bare)
    }

    @Test("stage and question edits touch only their own record")
    func stageAndQuestionEdits() throws {
        let original = HomeStatusFixtures.status()
        let staged = original.settingStageStatus(id: "s3", status: .inProgress)
        #expect(staged.construction?.stages.map(\.status) == [.complete, .inProgress, .inProgress, .notStarted])
        #expect(HomeStatusSummary(status: staged, payments: [], today: today).nextStage?.id == "s2")
        let resolved = original.settingQuestionResolved(id: "q-open", resolved: true)
        #expect(resolved.questions.map(\.resolved) == [false, false, true, true])
        #expect(HomeStatusSummary(status: resolved, payments: [], today: today).openQuestions.map(\.id)
                == ["q-receipts", "q-signed"])
        #expect(resolved.settingQuestionResolved(id: "q-open", resolved: false) == original)
    }
}
