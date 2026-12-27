import XCTest
@testable import HubCore

/// Routines Apple's own apps already remind about leave Hub's day (owner, 26 Nov 2026). The rule
/// reads a routine's category and title, never an id, so it holds for any plan. Synthetic routines.
final class HealthAppleCoverageTests: XCTestCase {
    private func habit(_ title: String, _ category: String, time: String = "07:00") -> HealthHabit {
        HealthHabit(id: title, title: title, time: time, category: category)
    }

    func testSleepMealsMedicinesAndBreaksAreCoveredByApplesApps() {
        XCTAssertEqual(habit("Wind down", "Sleep").appleCoverage, .sleepSchedule)
        XCTAssertEqual(habit("Wake & prepare", " sleep ").appleCoverage, .sleepSchedule)
        XCTAssertEqual(habit("Breakfast", "Food").appleCoverage, .meals)
        XCTAssertEqual(habit("Lunch", "Meals").appleCoverage, .meals)
        XCTAssertEqual(habit("Morning dose", "Medication").appleCoverage, .medications)
        XCTAssertEqual(habit("Medicine schedule review", "Clinical review").appleCoverage, .medications)
        XCTAssertEqual(habit("Vitamin", "Supplements").appleCoverage, .medications)
        XCTAssertEqual(habit("Workday movement breaks", "Routine").appleCoverage, .standReminders)
        XCTAssertEqual(habit("Stand up every hour", "Routine").appleCoverage, .standReminders)
    }

    func testTheSprintsOwnBlocksStay() {
        for kept in [habit("Weight training", "Movement"), habit("Morning walk", "Movement"),
                     habit("Weekly weigh-in", "Check-in"), habit("Spa session", "Care"),
                     habit("Facial", "Skin care"), habit("Evening care", "Care"),
                     habit("Breakfast walk", "Movement"), habit("Standard stretch", "Training")] {
            XCTAssertNil(kept.appleCoverage, kept.title)
        }
    }

    func testTheDayLeavesOutCoveredAndDisabledRoutines() {
        let workspace = HealthWorkspace(startDate: "2030-10-17", habits: [
            habit("Walk", "Movement", time: "06:00"),
            habit("Dinner", "Food", time: "20:00"),
            habit("Lights out", "Sleep", time: "22:00"),
            HealthHabit(id: "off", title: "Paused walk", time: "07:00", category: "Movement", enabled: false)
        ])
        let day = HealthEngine.date("2030-10-18")!
        XCTAssertEqual(HealthEngine.habits(in: workspace, on: day).map(\.id), ["Walk"])
    }
}
