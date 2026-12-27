import XCTest
import HubCore
@testable import Hub

/// The Health pages' rules without a view: the sprint clock, the day's blocks and "up next", the
/// apps that track each thing, and the wording. Dates are fixed and fictional; "now" is noon IST
/// on Day 27 of a sprint that started on 2026-10-21.
@MainActor
final class HealthPagesTests: XCTestCase {
    /// A date in another year than today's carries its year, so "today" is pinned to the fixtures' year
    /// or the expected wording would change on 1 January.
    override func invokeTest() {
        HubFormat.$todayOverride.withValue("2026-11-16") { super.invokeTest() }
    }

    private let calendar = HealthEngine.calendar
    private var now: Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: HealthEngine.date("2026-11-16")!)! }

    private func workspace(start: String = "2026-10-21") -> HealthWorkspace {
        let habits = [
            HealthHabit(id: "water", title: "Mobility", time: "06:30", category: "Morning", durationMinutes: 10),
            HealthHabit(id: "walk", title: "Walk", time: "07:15", category: "Movement", durationMinutes: 30),
            HealthHabit(id: "lunch", title: "Lunch", time: "13:15", category: "Meals"),
            HealthHabit(id: "walk2", title: "Short walk", time: "13:45", category: "Movement"),
            HealthHabit(id: "care", title: "Clinic session", time: "16:30", category: "Care"),
            HealthHabit(id: "gym", title: "Strength", time: "18:30", category: "Training"),
            HealthHabit(id: "supp", title: "Evening care", time: "21:00", category: "Care", requiresClinicalConfirmation: true),
            HealthHabit(id: "bed", title: "Lights out", time: "22:30", category: "Sleep"),
            HealthHabit(id: "any", title: "Stretch"),
            HealthHabit(id: "off", title: "Paused", time: "08:00", enabled: false),
        ]
        return HealthWorkspace(startDate: start, durationDays: 100, habits: habits, milestones: [
            HealthMilestone(id: "m1", title: "Next", dayOffset: 27),
            HealthMilestone(id: "m2", title: "Clinic", fixedDate: "2026-11-25", time: "09:00", requiresClinicalConfirmation: true),
            HealthMilestone(id: "m3", title: "Missed", dayOffset: 3),
            HealthMilestone(id: "m4", title: "Done", dayOffset: 6, completed: true),
        ])
    }

    /// The restart sheet used to open on the old start, and a restart meant for today saved a day
    /// near it. It now opens on today and saves exactly the picked India-time day, whatever the
    /// time of day in the Date. Fictional dates.
    func testRestartPickerOpensOnTodayAndSavesThePickedDay() throws {
        let old = workspace(start: "2026-10-03")
        let day = HealthEngine.date("2026-12-07")!
        let opened = HealthRestartSheet.initialDate(now: calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day)!)
        XCTAssertEqual(HealthRestartSheet.startDate(for: opened), "2026-12-07")
        for (hour, minute) in [(0, 0), (5, 29), (5, 30), (12, 0), (23, 59)] {
            let picked = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
            XCTAssertEqual(HealthRestartSheet.startDate(for: picked), "2026-12-07", "\(hour):\(minute) IST")
        }
        let restarted = try HealthEngine.restart(old, startDate: HealthRestartSheet.startDate(for: opened))
        XCTAssertEqual(restarted.startDate, "2026-12-07")
        XCTAssertEqual(restarted.archivedCycles.map(\.startDate), ["2026-10-03"])
    }

    func testSprintClockAndBarAgree() {
        let overview = HealthOverview(workspace: workspace(), now: now)
        XCTAssertEqual(overview.phase, .active(day: 27))
        XCTAssertEqual(overview.sprintFraction, 0.27, accuracy: 0.0001)
        XCTAssertEqual(overview.sprintSpan, "21 Oct 2026 to 28 Jan 2027")

        let before = HealthOverview(workspace: workspace(start: "2026-11-20"), now: now)
        XCTAssertEqual(before.phase, .beforeStart(daysUntil: 4))
        XCTAssertEqual(before.sprintFraction, 0)
        XCTAssertFalse(before.habits.isEmpty, "Before Day 1 the list previews the first day")

        let unset = HealthOverview(workspace: workspace(start: ""), now: now)
        XCTAssertEqual(unset.phase, .unset)
        XCTAssertNil(unset.sprintSpan, "An unset start shows no span")

        let finished = HealthOverview(workspace: workspace(start: "2026-06-01"), now: now)
        XCTAssertEqual(finished.phase, .complete)
        XCTAssertEqual(finished.sprintFraction, 1)
    }

    func testBlocksGroupByPartOfDayAndLeaveOutPausedAndApplesOwn() {
        let overview = HealthOverview(workspace: workspace(), now: now)
        XCTAssertEqual(overview.slots.map(\.title), ["Morning", "Afternoon", "Evening", "Anytime"])
        XCTAssertEqual(overview.slots.flatMap(\.habits).map(\.id), ["water", "walk", "walk2", "care", "gym", "supp", "any"],
                       "Paused routines, meals and sleep never appear: Fitia and Health remind about those")
        XCTAssertEqual(overview.slots[3].habits.map(\.id), ["any"], "No time means Anytime")
    }

    /// The owner's data patch empties the stored logs; the pages read nothing from them.
    func testThePagesWorkWithNoLogsAtAll() {
        var stored = workspace()
        stored.logs = [HealthLog(id: "old", date: "2026-11-16", cycleStartDate: "2026-10-21", weightKg: 80, completedHabitIDs: ["walk"])]
        let withOldLogs = HealthOverview(workspace: stored, now: now)
        let empty = HealthOverview(workspace: workspace(), now: now)
        XCTAssertEqual(withOldLogs.blockSlots(withOldLogs.slots, includeDetail: true), empty.blockSlots(empty.slots, includeDetail: true))
        XCTAssertEqual(withOldLogs.upNext(limit: 3).map(\.id), empty.upNext(limit: 3).map(\.id))
    }

    func testUpNextKeepsWholeSlotsOfBlocksStillAhead() {
        // Noon: the morning has started, so up next begins with the afternoon.
        let noon = HealthOverview(workspace: workspace(), now: now)
        XCTAssertEqual(noon.clockTime, "12:00")
        XCTAssertEqual(noon.upNext(limit: 2).map(\.title), ["Afternoon"], "Two blocks ahead sit in the afternoon")
        XCTAssertEqual(noon.upNext(limit: 3).map(\.title), ["Afternoon", "Evening"])
        XCTAssertTrue(noon.upNext(limit: 10).contains { $0.title == "Anytime" }, "An untimed block stays ahead all day")

        let early = HealthOverview(workspace: workspace(), now: calendar.date(bySettingHour: 5, minute: 0, second: 0, of: HealthEngine.date("2026-11-16")!)!)
        XCTAssertEqual(early.upNext(limit: 2).map(\.title), ["Morning"])

        let before = HealthOverview(workspace: workspace(start: "2026-11-20"), now: now)
        XCTAssertEqual(before.upNext(limit: 1).count, before.slots.count, "Before Day 1 the whole first day previews")
    }

    func testDayBlocksCarryCaptionDetailAndClinicalFlag() {
        let overview = HealthOverview(workspace: workspace(), now: now)
        let slots = overview.blockSlots(overview.slots, includeDetail: false)
        let morning = slots[0].blocks
        XCTAssertEqual(morning[0].caption, "6:30 am · 10 min", "A category equal to the slot title is not repeated")
        XCTAssertEqual(morning[1].caption, "7:15 am · 30 min · Movement")
        let evening = slots.first { $0.title == "Evening" }?.blocks ?? []
        XCTAssertEqual(evening.first { $0.id == "supp" }?.clinical, true)
    }

    /// Weight, sleep, steps, food and medicines each open the app that tracks them; one whose app
    /// is missing is left out.
    func testTrackedThingsOpenTheAppThatKeepsThem() {
        XCTAssertEqual(HealthTrackedThing.all.map(\.id), ["body", "sleep", "activity", "food", "medicines"])
        XCTAssertTrue(Set(HealthTrackedThing.all.map(\.appID)).isSubset(of: Set(HealthAppLink.all.map(\.id))),
                      "every thing names an app HealthAppLink knows")
        let apps = HealthAppLink.available { ["x-apple-health", "fitnessapp"].contains($0.scheme ?? "") }
        let rows = HealthTrackedThing.available(apps)
        XCTAssertEqual(rows.map(\.thing.id), ["body", "sleep", "activity", "medicines"], "no Fitia, no food row")
        XCTAssertEqual(rows.first { $0.thing.id == "body" }?.url.absoluteString, "x-apple-health://")
        XCTAssertEqual(rows.first { $0.thing.id == "activity" }?.url.absoluteString, "fitnessapp://")
        XCTAssertTrue(HealthTrackedThing.available([]).isEmpty)
    }

    func testCheckpointsSplitAheadAndOverdue() {
        let overview = HealthOverview(workspace: workspace(), now: now)
        XCTAssertEqual(overview.upcoming.map(\.id), ["m1", "m2"], "Ordered by date; recorded ones are not ahead")
        XCTAssertEqual(overview.overdue.map(\.id), ["m3"])
    }

    func testWording() {
        XCTAssertEqual(HealthFormat.relativeDay("2026-11-16", from: "2026-11-16"), "Today")
        XCTAssertEqual(HealthFormat.relativeDay("2026-11-17", from: "2026-11-16"), "Tomorrow")
        XCTAssertEqual(HealthFormat.relativeDay("2026-11-25", from: "2026-11-16"), "In 9 days")
        XCTAssertEqual(HealthFormat.relativeDay("2026-11-13", from: "2026-11-16"), "3 days ago")
        XCTAssertNil(HealthFormat.relativeDay("not a date", from: "2026-11-16"))
        let milestone = HealthMilestone(id: "x", title: "Clinic", fixedDate: "2026-11-25", time: "09:00")
        XCTAssertEqual(HealthFormat.checkpointWhen(milestone, in: HealthWorkspace(startDate: "2026-10-21")), "Wed, 25 Nov, 9:00 am")
        let unscheduled = HealthMilestone(id: "y", title: "Later")
        XCTAssertEqual(HealthFormat.checkpointWhen(unscheduled, in: HealthWorkspace(startDate: "2026-10-21")), "Date not set")
    }

    func testMarkingACheckpointWritesToTheStoreAndNoLog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("health-pages-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PlanStore(directory: directory)
        store.healthWorkspace = workspace()

        HealthActions.toggleCheckpoint("m1", in: store)
        XCTAssertEqual(store.healthWorkspace.milestones.first { $0.id == "m1" }?.completed, true)
        HealthActions.toggleCheckpoint("m1", in: store)
        XCTAssertEqual(store.healthWorkspace.milestones.first { $0.id == "m1" }?.completed, false)
        XCTAssertTrue(store.healthWorkspace.logs.isEmpty)
    }

    /// The sheet shows the new cycle's last day before saving: a 100-day sprint from a Sunday ends on the
    /// Monday fourteen weeks later, and a start that is not a real day shows nothing.
    func testRestartSheetShowsTheNewLastDay() {
        XCTAssertEqual(HealthRestartSheet.lastDay(start: "2031-02-02", days: 100), "2031-05-12")
        XCTAssertEqual(HealthRestartSheet.lastDay(start: "2031-02-02", days: 1), "2031-02-02")
        XCTAssertNil(HealthRestartSheet.lastDay(start: "2031-02-30", days: 100))
        XCTAssertNil(HealthRestartSheet.lastDay(start: "2031-02-02", days: 0))
    }
}
