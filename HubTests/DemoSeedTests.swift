import XCTest
import HubCore
@testable import Hub

/// The fictional rich seed behind -HubDemoRich: it must load (a failed decode or validation would
/// silently fall back to the example and the tour would shoot empty screens) and its dates must
/// move with the day the tour runs.
final class DemoSeedTests: XCTestCase {
    func testTheBundledSeedDecodesValidatesAndFillsTheEmptyScreens() throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor), "DemoRichPlan.json must be bundled, decode and validate")
        XCTAssertNoThrow(try PlanValidation.validate(plan))
        XCTAssertFalse(plan.evidence.isEmpty)
        XCTAssertFalse(plan.payments.isEmpty)
        XCTAssertFalse(plan.banks.isEmpty)
        XCTAssertNotNil(plan.financeWorkspace?.repayment.principal)
        let health = try XCTUnwrap(plan.healthWorkspace)
        XCTAssertEqual(HealthEngine.dayNumber(in: health, on: try XCTUnwrap(HealthEngine.date(DemoSeed.anchor))), 27)
        // 3.1: the demo sprint is a week plan with no manual logs; the day it opens on has blocks.
        XCTAssertTrue(health.logs.isEmpty)
        XCTAssertFalse(HealthEngine.habits(in: health, on: try XCTUnwrap(HealthEngine.date(DemoSeed.anchor))).isEmpty)
        // The Home pages need a status whose construction payments exist and an overdue item to show.
        let status = try XCTUnwrap(plan.homeStatus)
        XCTAssertTrue(Set(status.construction?.paymentIDs ?? []).isSubset(of: Set(plan.payments.map(\.id))))
        let summary = HomeStatusSummary(status: status, payments: plan.payments, today: DemoSeed.anchor)
        XCTAssertNotNil(summary.constructionPaid)
        XCTAssertFalse(summary.overdue.isEmpty)
        XCTAssertFalse(summary.upcoming(within: 30).isEmpty)
        // Held money: the page and HeldMoneyFlowTests need the entry, and the figure the UI test reads
        // (worked by hand there) must be what the engine gives, with only the days past the statement flagged.
        let held = try XCTUnwrap(plan.financeWorkspace?.heldMoney?.first)
        let settlement = HeldMoneyEngine.settlement(held, payOn: DemoSeed.anchor)
        XCTAssertEqual(settlement.amountToPay, 200_950)
        XCTAssertEqual(settlement.interestGross, 1_381.18, accuracy: 0.01)
        XCTAssertEqual(settlement.warnings, [.estimatedDays(count: 3, after: "2026-11-12")])
    }

    func testTheDemoWalkthroughHasFourRoomsAndItsClipShipsInTheApp() throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor))
        let moveIn = try XCTUnwrap(plan.moveIn)
        let walkthrough = try XCTUnwrap(moveIn.walkthrough)
        XCTAssertEqual(walkthrough.rooms.count, 4)
        XCTAssertNotNil(HouseMedia.url(for: walkthrough.file, mediaFolder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        XCTAssertEqual(moveIn.inHouseItems.count, 1)
        XCTAssertEqual(moveIn.items.filter { $0.seenAt != nil && $0.houseNote != nil }.count, 3, "the in-house item and two more carry a note and a moment")
        // The UI test opens a linked item from a room; it must exist.
        XCTAssertFalse(moveIn.items(inRoom: "bathroom").isEmpty)
    }

    /// The tax page and TaxYearFlowTests need the record; its figures are worked by hand in that test.
    func testTheDemoTaxYearHasTheFiguresThePageTestReads() throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor))
        let record = try XCTUnwrap(plan.financeWorkspace?.taxYear)
        XCTAssertEqual(record.year, "2026-27")
        XCTAssertEqual(record.salary?.source.kind, .document(.payrollStatement))
        XCTAssertEqual(record.payments.map(\.kind), [.advanceTax])
        XCTAssertEqual(record.lines.filter { $0.source.kind == .manual }.map(\.id), ["hand:line-1"])
        XCTAssertGreaterThanOrEqual(Set(record.lines.map(\.source.kind)).count, 4)
        let estimate = try XCTUnwrap(TaxEngine.estimate(record, today: "2026-12-25"))
        XCTAssertEqual(estimate.totalTax.rounded(), 362_648)
        XCTAssertEqual(estimate.leftToPay.rounded(), 40_648)
        XCTAssertEqual(estimate.warnings, [], "the fictional figures agree with the rules")
        let offer = TaxPage.advanceOffer(record, roadmap: plan.financeWorkspace?.roadmap, today: "2026-12-25")
        XCTAssertEqual(offer?.eventID, "adv-tax-mar")
        XCTAssertEqual(offer?.amount, 40_648)
    }

    /// The roadmap's To do is what a screenshot of the demo opens on: every section has something.
    func testTheDemoRoadmapHasActionsInEveryState() throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor))
        let roadmap = try XCTUnwrap(plan.financeWorkspace?.roadmap)
        let groups = RoadmapTodos.groups(roadmap, today: DemoSeed.anchor)
        XCTAssertFalse(groups.overdue.isEmpty || groups.thisWeek.isEmpty || groups.later.isEmpty || groups.done.isEmpty)
        XCTAssertTrue(RoadmapTodos.actions(roadmap).allSatisfy { !($0.action?.why ?? "").isEmpty && !($0.action?.steps ?? []).isEmpty })
        XCTAssertTrue(RoadmapTodos.actions(roadmap).compactMap { $0.action?.link }.allSatisfy { RoadmapAction(link: $0).url != nil })
        XCTAssertTrue(roadmap.assumptions.allSatisfy { $0.title != nil })
    }

    /// Tax figures count only inside their year, so the day shift that keeps the sprint in place leaves them.
    func testTheDemoTaxFiguresAndRemindersAreNotMovedWithTheDay() throws {
        let anchored = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor))
        let later = try XCTUnwrap(DemoSeed.plan(today: "2027-08-02"))
        XCTAssertEqual(later.financeWorkspace?.taxYear, anchored.financeWorkspace?.taxYear)
        func reminders(_ plan: PlanData) -> [RoadmapEvent] {
            plan.financeWorkspace?.roadmap?.events.filter { $0.id.hasPrefix("adv-tax-") } ?? []
        }
        XCTAssertEqual(reminders(later), reminders(anchored))
        XCTAssertFalse(reminders(later).isEmpty)
    }

    /// The sample is read from the demo file alone, so a tour or screenshot run never draws the
    /// owner's figures.
    @MainActor func testTheSampleSeedIsNeverAPersonalOne() throws {
        let seed = try PlanStore.seed(for: .sample)
        XCTAssertFalse(seed.isPersonal)
        XCTAssertTrue(seed.plan.propertyName.localizedCaseInsensitiveContains("fictional"))
        XCTAssertFalse(try CardsStore.seed(for: .sample).isPersonal)
    }

    func testRebasingMovesEveryDateByTheSameDaysAndLeavesOtherStringsAlone() {
        let json = #"{"a":"2026-11-16","b":"2026-10-31","c":"2026-11","d":"not-a-date","e":"2026-02-30"}"#
        let moved = DemoSeed.rebased(json, from: "2026-11-16", to: "2026-12-01")
        XCTAssertEqual(moved, #"{"a":"2026-12-01","b":"2026-11-15","c":"2026-11","d":"not-a-date","e":"2026-02-30"}"#)
        XCTAssertEqual(DemoSeed.rebased(json, from: "2026-11-16", to: "2026-11-16"), json)
    }

    func testTheSeedKeepsTheSprintOnTheSameDayAfterRebasing() throws {
        let later = "2027-03-02"
        let plan = try XCTUnwrap(DemoSeed.plan(today: later))
        let health = try XCTUnwrap(plan.healthWorkspace)
        XCTAssertEqual(HealthEngine.dayNumber(in: health, on: try XCTUnwrap(HealthEngine.date(later))), 27)
        let clinic = try XCTUnwrap(health.milestones.first { $0.fixedDate != nil })
        XCTAssertEqual(clinic.fixedDate, HealthEngine.dateString(HealthEngine.calendar.date(byAdding: .day, value: 9, to: try XCTUnwrap(HealthEngine.date(later)))!))
    }
}
