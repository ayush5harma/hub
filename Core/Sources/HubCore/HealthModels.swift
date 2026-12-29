import Foundation

public struct HealthWorkspace: Codable, Equatable, Sendable {
    public var cycleID: String?
    public var startDate: String
    public var durationDays: Int
    public var sourceTitle: String
    public var sourceDate: String
    public var sourceNotes: String
    public var habits: [HealthHabit]
    public var milestones: [HealthMilestone]
    public var logs: [HealthLog]
    public var referenceSections: [HealthReferenceSection]
    public var archivedCycles: [HealthCycleArchive]
    /// Checkpoints removed by hand, so a reminder or block made for one can still be recognised and
    /// offered for removal. Nil until one is removed.
    public var removedCheckpointIDs: [String]?
    /// Cycles taken back with Undo: their reminders are left over, and nothing else remembers them.
    public var retiredCycleIDs: [String]?
    public init(cycleID: String? = nil, startDate: String = "", durationDays: Int = 100, sourceTitle: String = "", sourceDate: String = "", sourceNotes: String = "", habits: [HealthHabit] = [], milestones: [HealthMilestone] = [], logs: [HealthLog] = [], referenceSections: [HealthReferenceSection] = [], archivedCycles: [HealthCycleArchive] = []) {
        self.cycleID=cycleID; self.startDate=startDate; self.durationDays=durationDays; self.sourceTitle=sourceTitle; self.sourceDate=sourceDate; self.sourceNotes=sourceNotes; self.habits=habits; self.milestones=milestones; self.logs=logs; self.referenceSections=referenceSections; self.archivedCycles=archivedCycles
    }
}

public struct HealthHabit: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var time: String
    public var detail: String
    public var category: String
    /// Calendar weekday: 1 Sunday ... 7 Saturday. Empty means daily.
    public var weekdays: [Int]
    public var enabled: Bool
    public var requiresClinicalConfirmation: Bool
    /// Length of the block in minutes. Nil when the plan does not state one: Calendar then uses
    /// `defaultDurationMinutes`, and the app shows no length rather than an invented one. Encoded
    /// only when set, so plans saved before this field encode exactly as they did (a seed patch
    /// tests the saved habits array byte for byte).
    public var durationMinutes: Int?
    public static let defaultDurationMinutes = 15
    public static let durationRange = 5...600
    public var calendarMinutes: Int { durationMinutes ?? Self.defaultDurationMinutes }
    public init(id: String = UUID().uuidString, title: String, time: String = "", detail: String = "", category: String = "Routine", weekdays: [Int] = [], enabled: Bool = true, requiresClinicalConfirmation: Bool = false, durationMinutes: Int? = nil) {
        self.id=id; self.title=title; self.time=time; self.detail=detail; self.category=category; self.weekdays=weekdays; self.enabled=enabled; self.requiresClinicalConfirmation=requiresClinicalConfirmation; self.durationMinutes=durationMinutes
    }
}

/// Which of Apple's own apps already reminds about a routine. The owner chose on 26 Nov 2026 that
/// Hub stops repeating them: medicines live in Health > Medications, sleep and wake in Health's
/// sleep schedule, meals in the nutrition app, stand and movement breaks on the Watch.
public enum HealthAppleCoverage: String, Sendable, CaseIterable {
    case medications, sleepSchedule, meals, standReminders
}

extension HealthHabit {
    private static let sleepCategories: Set<String> = ["sleep", "wake", "bedtime"]
    private static let mealCategories: Set<String> = ["food", "meal", "meals", "diet", "nutrition"]
    private static let medicineWords: Set<String> = ["medication", "medications", "medicine", "medicines",
                                                     "supplement", "supplements", "pill", "pills"]
    private static let breakPhrases = ["movement break", "stand up", "stand break", "standing break", "work break"]

    /// Nil for the sprint's own blocks (training, walks, care sessions, weigh-in). Read from the
    /// category and title, never from an id, so it holds for any plan.
    public var appleCoverage: HealthAppleCoverage? {
        let category = self.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title = self.title.lowercased()
        let words = Set((category + " " + title).split { !$0.isLetter }.map(String.init))
        if Self.sleepCategories.contains(category) { return .sleepSchedule }
        if Self.mealCategories.contains(category) { return .meals }
        if !words.isDisjoint(with: Self.medicineWords) { return .medications }
        if Self.breakPhrases.contains(where: title.contains) { return .standReminders }
        return nil
    }
}

public struct HealthMilestone: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// Day 1 is offset 0. A fixed date takes precedence and is never moved on restart.
    public var dayOffset: Int?
    public var fixedDate: String?
    public var time: String
    public var detail: String
    public var completed: Bool
    public var reminderID: String?
    public var calendarEventID: String?
    public var requiresClinicalConfirmation: Bool
    /// The day the person moved a counted checkpoint to, in Reminders or Calendar. It outlasts a new
    /// sprint start; choosing a day in Hub clears it.
    public var movedDate: String?
    public init(id: String = UUID().uuidString, title: String, dayOffset: Int? = nil, fixedDate: String? = nil, time: String = "", detail: String = "", completed: Bool = false, reminderID: String? = nil, calendarEventID: String? = nil, requiresClinicalConfirmation: Bool = false, movedDate: String? = nil) {
        self.movedDate = movedDate
        self.id=id; self.title=title; self.dayOffset=dayOffset; self.fixedDate=fixedDate; self.time=time; self.detail=detail; self.completed=completed; self.reminderID=reminderID; self.calendarEventID=calendarEventID; self.requiresClinicalConfirmation=requiresClinicalConfirmation
    }
}

/// A day's manual measurements and routine check-offs from builds before 3.1. Hub no longer
/// writes these (the owner moved weight, sleep, steps and the rest to Apple's apps on 26 Nov 2026);
/// the type and the workspace's `logs` stay so every plan saved before then still decodes.
public struct HealthLog: Identifiable, Codable, Equatable, Sendable {
    public var cycleID: String?
    public var id: String
    public var date: String
    /// Empty for legacy observations; current checkoffs are explicitly tied to a cycle.
    public var cycleStartDate: String
    public var weightKg: Double?
    public var muscleKg: Double?
    public var bodyFatPercent: Double?
    public var steps: Int?
    public var sleepHours: Double?
    public var systolicBP: Double?
    public var diastolicBP: Double?
    public var completedHabitIDs: [String]
    public var note: String
    public init(id: String = UUID().uuidString, date: String, cycleID: String? = nil, cycleStartDate: String = "", weightKg: Double? = nil, muscleKg: Double? = nil, bodyFatPercent: Double? = nil, steps: Int? = nil, sleepHours: Double? = nil, systolicBP: Double? = nil, diastolicBP: Double? = nil, completedHabitIDs: [String] = [], note: String = "") {
        self.cycleID=cycleID; self.id=id; self.date=date; self.cycleStartDate=cycleStartDate; self.weightKg=weightKg; self.muscleKg=muscleKg; self.bodyFatPercent=bodyFatPercent; self.steps=steps; self.sleepHours=sleepHours; self.systolicBP=systolicBP; self.diastolicBP=diastolicBP; self.completedHabitIDs=completedHabitIDs; self.note=note
    }
}

public struct HealthReferenceSection: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public init(id: String = UUID().uuidString, title: String, body: String) { self.id=id; self.title=title; self.body=body }
}

public struct HealthCycleArchive: Identifiable, Codable, Equatable, Sendable {
    public var cycleID: String?
    public var id: String
    public var startDate: String
    public var durationDays: Int
    public var milestones: [HealthMilestone]
    public init(id: String = UUID().uuidString, cycleID: String? = nil, startDate: String, durationDays: Int, milestones: [HealthMilestone]) {
        self.cycleID=cycleID; self.id=id; self.startDate=startDate; self.durationDays=durationDays; self.milestones=milestones
    }
}
