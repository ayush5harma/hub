import XCTest
@testable import HubCore

final class HealthEngineTests: XCTestCase {
    override func invokeTest() {
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) { super.invokeTest() }
    }

    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testDayOneStartsAtIndianMidnightAndDayHundredIsInclusive() {
        let workspace = HealthWorkspace(startDate: "2030-10-17")
        XCTAssertEqual(HealthEngine.dayNumber(in: workspace, on: instant("2030-10-16T18:29:59Z")), 0)
        XCTAssertEqual(HealthEngine.dayNumber(in: workspace, on: instant("2030-10-16T18:30:00Z")), 1)
        XCTAssertEqual(HealthEngine.endDate(in: workspace), "2031-01-24")
        XCTAssertEqual(HealthEngine.dayNumber(in: workspace, on: instant("2031-01-24T18:29:59Z")), 100)
        XCTAssertEqual(HealthEngine.dayNumber(in: workspace, on: instant("2031-01-24T18:30:00Z")), 101)
    }

    func testUnstartedCycleRemainsUnknown() {
        let workspace = HealthWorkspace()
        XCTAssertNil(HealthEngine.dayNumber(in: workspace, on: instant("2030-10-17T08:00:00Z")))
        XCTAssertNil(HealthEngine.endDate(in: workspace))
        XCTAssertNil(HealthEngine.scheduledDate(for: HealthMilestone(title: "Check", dayOffset: 42), in: workspace))
    }

    func testRelativeCheckpointsAndLeapDay() {
        let workspace = HealthWorkspace(startDate: "2032-02-28")
        XCTAssertEqual(HealthEngine.scheduledDate(for: HealthMilestone(title: "Day 1", dayOffset: 0), in: workspace), "2032-02-28")
        XCTAssertEqual(HealthEngine.scheduledDate(for: HealthMilestone(title: "Day 2", dayOffset: 1), in: workspace), "2032-02-29")
        XCTAssertEqual(HealthEngine.scheduledDate(for: HealthMilestone(title: "Day 100", dayOffset: 99), in: workspace), "2032-06-06")
    }

    func testRestartPreservesObservationsArchivesCompletionAndOnlyResetsRelativeMilestones() throws {
        let workspace = HealthWorkspace(startDate: "2030-01-01", milestones: [
            HealthMilestone(id: "relative", title: "Checkpoint", dayOffset: 42, completed: true, reminderID: "existing-reminder"),
            HealthMilestone(id: "fixed", title: "Course review", dayOffset: 42, fixedDate: "2030-03-01", completed: true, calendarEventID: "existing-event"),
            HealthMilestone(id: "undated", title: "Past enrolment", completed: true)
        ], logs: [HealthLog(id: "old", date: "2030-01-02", weightKg: 70, completedHabitIDs: ["walk"])])
        let result = try HealthEngine.restart(workspace, startDate: "2030-02-01")
        XCTAssertEqual(result.logs.count, 1)
        XCTAssertEqual(result.logs[0].weightKg, 70)
        XCTAssertEqual(result.logs[0].completedHabitIDs, ["walk"])
        XCTAssertEqual(result.logs[0].cycleStartDate, "2030-01-01")
        XCTAssertEqual(result.archivedCycles[0].milestones, workspace.milestones)
        XCTAssertFalse(result.milestones[0].completed)
        XCTAssertEqual(result.milestones[0].reminderID, "existing-reminder")
        XCTAssertTrue(result.milestones[1].completed)
        XCTAssertEqual(result.milestones[1].calendarEventID, "existing-event")
        XCTAssertEqual(HealthEngine.scheduledDate(for: result.milestones[1], in: result), "2030-03-01")
        XCTAssertTrue(result.milestones[2].completed)
        XCTAssertEqual(HealthEngine.scheduledDate(for: result.milestones[0], in: result), "2030-03-15")
        XCTAssertEqual(try HealthEngine.restart(result, startDate: "2030-02-01"), result)
    }

    func testReturningToPreviousStartDateCreatesFreshCycle() throws {
        let original = HealthWorkspace(startDate: "2030-01-01", logs: [
            HealthLog(id: "original", date: "2030-01-02", cycleStartDate: "2030-01-01", completedHabitIDs: ["walk"])
        ])
        let second = try HealthEngine.restart(original, startDate: "2030-02-01")
        let returned = try HealthEngine.restart(second, startDate: "2030-01-01")
        XCTAssertNotEqual(returned.cycleID, second.cycleID)
        XCTAssertNotEqual(returned.cycleID, returned.logs[0].cycleID)
        let day = instant("2030-01-02T08:00:00Z")
        XCTAssertNil(HealthEngine.log(in: returned, on: day))
    }

    func testSameDateInNewCycleDoesNotReadAHistoricalObservation() {
        let old = HealthLog(id: "old", date: "2030-02-02", cycleStartDate: "2030-01-01", weightKg: 70)
        let workspace = HealthWorkspace(startDate: "2030-02-01", logs: [old])
        XCTAssertNil(HealthEngine.log(in: workspace, on: instant("2030-02-02T08:00:00Z")))
    }

    func testHabitWeekdayUsesIndiaAndExcludesDisabledRoutines() {
        // UTC Saturday evening is Sunday in India.
        let workspace = HealthWorkspace(startDate: "2030-10-17", habits: [
            HealthHabit(id: "sunday", title: "Reset", time: "08:00", weekdays: [1]),
            HealthHabit(id: "saturday", title: "Review", weekdays: [7]),
            HealthHabit(id: "daily", title: "Daily", time: "06:00"),
            HealthHabit(id: "off", title: "Off", enabled: false)
        ])
        XCTAssertEqual(HealthEngine.habits(in: workspace, on: instant("2030-10-19T19:00:00Z")).map(\.id), ["daily", "sunday"])
    }

    func testNoRoutineCheckoffsOutsideActiveSprint() {
        let workspace = HealthWorkspace(startDate: "2030-10-17", habits: [HealthHabit(title: "Walk")])
        XCTAssertTrue(HealthEngine.habits(in: workspace, on: instant("2030-10-16T18:29:59Z")).isEmpty)
        XCTAssertEqual(HealthEngine.habits(in: workspace, on: instant("2030-10-16T18:30:00Z")).count, 1)
        XCTAssertEqual(HealthEngine.habits(in: workspace, on: instant("2031-01-24T18:29:59Z")).count, 1)
        XCTAssertTrue(HealthEngine.habits(in: workspace, on: instant("2031-01-24T18:30:00Z")).isEmpty)
    }

    func testUnknownMeasurementsSurviveCodableRoundTrip() throws {
        let workspace = HealthWorkspace(logs: [HealthLog(date: "2030-01-01")])
        let restored = try JSONDecoder().decode(HealthWorkspace.self, from: JSONEncoder().encode(workspace))
        XCTAssertNil(restored.logs[0].weightKg)
        XCTAssertNil(restored.logs[0].steps)
        XCTAssertNil(restored.logs[0].sleepHours)
        XCTAssertNil(restored.logs[0].systolicBP)
        XCTAssertEqual(restored, workspace)
        XCTAssertNoThrow(try HealthEngine.validate(restored))
    }

    func testRejectsInvalidDatesTimesIDsAndDurations() {
        XCTAssertNil(HealthEngine.date("2031-02-29"))
        XCTAssertNil(HealthEngine.date("2030-1-01"))
        XCTAssertNil(HealthEngine.date("2030-13-01"))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(startDate: "2030-02-30")))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(durationDays: 0)))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(habits: [HealthHabit(title: "Invalid", time: "24:00")])))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(habits: [HealthHabit(title: "Invalid", weekdays: [0])])))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(milestones: [HealthMilestone(title: "Invalid", dayOffset: -1)])))
        XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(logs: [HealthLog(id: "same", date: "2030-01-01"), HealthLog(id: "same", date: "2030-01-02")])))
    }

    func testRoutineLengthIsOptionalAndOnlyEncodedWhenStated() throws {
        // A habit saved before durationMinutes existed has no key; it must decode as unknown and
        // encode back without the key, or a seed patch testing the saved array would never match.
        let legacy = Data(#"{"id":"walk","title":"Walk","time":"06:30","detail":"","category":"Movement","weekdays":[],"enabled":true,"requiresClinicalConfirmation":false}"#.utf8)
        let habit = try JSONDecoder().decode(HealthHabit.self, from: legacy)
        XCTAssertNil(habit.durationMinutes)
        XCTAssertEqual(habit.calendarMinutes, 15, "Calendar falls back to a 15-minute block")
        let reencoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(habit)) as? [String: Any]
        XCTAssertEqual(reencoded.map { Set($0.keys) }, Set(["id", "title", "time", "detail", "category", "weekdays", "enabled", "requiresClinicalConfirmation"]))

        let stated = try JSONDecoder().decode(HealthHabit.self, from: Data(#"{"id":"gym","title":"Gym","time":"05:30","detail":"","category":"Movement","weekdays":[],"enabled":true,"requiresClinicalConfirmation":false,"durationMinutes":60}"#.utf8))
        XCTAssertEqual(stated.durationMinutes, 60)
        XCTAssertEqual(stated.calendarMinutes, 60)
        XCTAssertEqual(try JSONDecoder().decode(HealthHabit.self, from: JSONEncoder().encode(stated)), stated)
    }

    func testRoutineLengthMustBeFiveToSixHundredMinutes() {
        func workspace(_ minutes: Int?) -> HealthWorkspace {
            HealthWorkspace(habits: [HealthHabit(id: "h", title: "Block", time: "05:30", durationMinutes: minutes)])
        }
        for valid in [nil, 5, 60, 90, 600] { XCTAssertNoThrow(try HealthEngine.validate(workspace(valid)), "\(String(describing: valid))") }
        for invalid in [-15, 0, 4, 601] { XCTAssertThrowsError(try HealthEngine.validate(workspace(invalid)), "\(invalid)") }
    }

    /// Hub no longer writes logs, but a plan saved before 3.1 may still carry them: a bad one
    /// must still fail validation rather than load.
    func testStoredLogsWithNonfiniteNegativeOrOutOfRangeValuesFailValidation() {
        for invalid in [
            HealthLog(date: "2030-01-02", weightKg: -.infinity),
            HealthLog(date: "2030-01-02", bodyFatPercent: 101),
            HealthLog(date: "2030-01-02", steps: -1),
            HealthLog(date: "2030-01-02", sleepHours: 25),
            HealthLog(date: "2030-01-02", systolicBP: 0)
        ] {
            XCTAssertThrowsError(try HealthEngine.validate(HealthWorkspace(logs: [invalid])))
        }
        let workspace = HealthWorkspace(logs: [HealthLog(id: "original", date: "2030-01-01", weightKg: 70)])
        XCTAssertThrowsError(try HealthEngine.restart(workspace, startDate: "tomorrow"))
    }

    func testAnEmptiedLogDecodesAndRestartsCleanly() throws {
        let saved = Data(#"{"startDate":"2030-01-01","durationDays":100,"sourceTitle":"","sourceDate":"","sourceNotes":"","habits":[],"milestones":[],"logs":[],"referenceSections":[],"archivedCycles":[]}"#.utf8)
        let workspace = try JSONDecoder().decode(HealthWorkspace.self, from: saved)
        let restarted = try HealthEngine.restart(workspace, startDate: "2030-02-01")
        XCTAssertTrue(restarted.logs.isEmpty)
        XCTAssertEqual(restarted.archivedCycles.map(\.startDate), ["2030-01-01"])
    }
}
