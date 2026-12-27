import Foundation
import Testing
import HubCore
@testable import Hub

// Siri and Shortcuts pick reminders, events and to-dos by name. The lists come from the plan and a
// reminder table read beforehand, so no EventKit is touched; the voice path's EventKit edit is a
// fake closure. Every title, date and ID is invented.

private func plan(tasks: [JourneyTask] = [], milestones: [HealthMilestone] = []) -> PlanData {
    var plan = PlanData()
    plan.tasks = tasks
    if !milestones.isEmpty {
        plan.healthWorkspace = HealthWorkspace(startDate: "2031-03-03", durationDays: 90, milestones: milestones)
    }
    return plan
}

private func todo(_ id: String, _ title: String, due: String = "", complete: Bool = false, retired: Bool? = nil,
                  reminderID: String? = nil) -> JourneyTask {
    JourneyTask(id: id, stage: .handover, title: title, detail: "", complete: complete, dueDate: due, retired: retired,
                reminderID: reminderID)
}

@Suite("Siri's lists of reminders, events and to-dos")
struct HubVoiceTargetsTests {
    @Test("Reminders come from to-dos and checkpoints; the reminder's own title wins when Hub has read it")
    func remindersAndTitles() {
        let data = plan(tasks: [
            todo("t-1", "Hub title of the call", due: "2031-03-10", reminderID: "REM-1"),
            todo("t-2", "Example unread reminder", due: "2031-03-08", reminderID: "REM-2"),
            todo("t-3", "Example done reminder", due: "2031-03-07", complete: true, reminderID: "REM-3"),
            todo("t-4", "Example retired reminder", due: "2031-03-06", retired: true, reminderID: "REM-4"),
            todo("t-5", "Example plain to-do", due: "2031-03-05")
        ], milestones: [
            HealthMilestone(id: "m-1", title: "Example check-in", dayOffset: 6, time: "09:00", reminderID: "REM-H")
        ])
        let table = LinkedReminderTable(hasAccess: true, reminders: [
            "REM-1": LinkedReminderSnapshot(identifier: "local-1", title: "Call the example builder", dueDate: "2031-03-09")
        ])
        let all = HubVoiceTargets.reminders(plan: data, table: table)
        #expect(Set(all.map(\.id)) == ["REM-1", "REM-2", "REM-3", "REM-H"], "retired and unlinked to-dos are not reminders")
        let offered = HubVoiceTargets.suggested(all)
        #expect(offered.map(\.title) == ["Example unread reminder", "Call the example builder", "Example check-in"],
                "soonest first, the live date and title for REM-1, the done one left out")
        #expect(offered.last?.checkpoint == true)
        #expect(offered.last?.when == "2031-03-09T09:00")
        #expect(HubVoiceTargets.resolving(["REM-3", "REM-gone"], in: all).map(\.title) == ["Example done reminder"],
                "a saved shortcut naming a done reminder still resolves; an unknown ID does not")
    }

    @Test("A reminder ticked in Reminders is not offered even when Hub's to-do is open")
    func liveCompletionHides() {
        let data = plan(tasks: [todo("t-1", "Example pay fee", due: "2031-03-08", reminderID: "REM-1")])
        let table = LinkedReminderTable(hasAccess: true, reminders: [
            "REM-1": LinkedReminderSnapshot(identifier: "l", title: "Example pay fee", dueDate: "2031-03-08", completed: true)
        ])
        #expect(HubVoiceTargets.suggested(HubVoiceTargets.reminders(plan: data, table: table)).isEmpty)
    }

    @Test("Suggestions run soonest first, undated last, titles breaking ties, and stop at twenty")
    func orderingAndLimit() {
        var tasks = (1...24).map { todo("t-\($0)", "Example task \(String(format: "%02d", $0))", due: "2031-04-\(String(format: "%02d", $0))") }
        tasks.append(todo("t-undated", "Example undated"))
        tasks.append(todo("t-tie-b", "Example b tie", due: "2031-03-30"))
        tasks.append(todo("t-tie-a", "Example a tie", due: "2031-03-30"))
        let offered = HubVoiceTargets.suggested(HubVoiceTargets.todos(plan: plan(tasks: tasks), table: LinkedReminderTable()))
        #expect(offered.count == HubVoiceTargets.suggestionLimit)
        #expect(offered.prefix(3).map(\.id) == ["t-tie-a", "t-tie-b", "t-1"])
        #expect(!offered.contains { $0.id == "t-undated" }, "an undated to-do sorts after every dated one")
        let few = HubVoiceTargets.suggested(HubVoiceTargets.todos(plan: plan(tasks: [todo("u", "Example undated"),
                                                                                       todo("d", "Example dated", due: "2031-04-12")]),
                                                                  table: LinkedReminderTable()))
        #expect(few.map(\.id) == ["d", "u"])
    }

    @Test("A spoken name matches without case or accents, best match first")
    func matching() {
        let targets = [
            HubVoiceTarget(id: "a", title: "Book the café table", when: "2031-03-08", done: false, checkpoint: false),
            HubVoiceTarget(id: "b", title: "Café", when: "2031-03-16", done: false, checkpoint: false),
            HubVoiceTarget(id: "c", title: "Cafeteria visit", when: "2031-03-12", done: false, checkpoint: false),
            HubVoiceTarget(id: "d", title: "Pay the decafe bill", when: "2031-03-07", done: false, checkpoint: false),
            HubVoiceTarget(id: "e", title: "Café receipts", when: "2031-03-06", done: true, checkpoint: false),
            HubVoiceTarget(id: "f", title: "Call the example builder", when: "2031-03-09", done: false, checkpoint: false)
        ]
        #expect(HubVoiceTargets.matching("CAFE", in: targets).map(\.id) == ["b", "c", "a", "d"],
                "exact, then the start, then a word's start, then inside a word; the done one never")
        #expect(HubVoiceTargets.matching("call builder", in: targets).map(\.id) == ["f"], "every spoken word somewhere")
        #expect(HubVoiceTargets.matching("  example-builder ", in: targets).map(\.id) == ["f"], "punctuation and spaces fold")
        #expect(HubVoiceTargets.matching("plumber", in: targets).isEmpty)
        #expect(HubVoiceTargets.matching("", in: targets).map(\.id) == ["d", "a", "f", "c", "b"], "nothing said: the suggestions")
    }

    @Test("Events are the checkpoints' calendar events; none linked is an empty list; Family is never offered")
    func events() {
        #expect(HubVoiceTargets.events(plan: plan(), calendarTitles: [:]).isEmpty)
        let noEvents = plan(milestones: [HealthMilestone(title: "Example weigh-in", dayOffset: 7, reminderID: "REM-W")])
        #expect(HubVoiceTargets.suggested(HubVoiceTargets.events(plan: noEvents, calendarTitles: [:])).isEmpty)

        let data = plan(milestones: [
            HealthMilestone(id: "m-1", title: "Example check-in", dayOffset: 6, time: "09:00", calendarEventID: "EVT-1"),
            HealthMilestone(id: "m-2", title: "Example family lunch", dayOffset: 3, calendarEventID: "EVT-FAM"),
            HealthMilestone(id: "m-3", title: "Example done review", dayOffset: 1, completed: true, calendarEventID: "EVT-DONE"),
            HealthMilestone(id: "m-4", title: "Example unread event", dayOffset: 9, calendarEventID: "EVT-UNREAD")
        ])
        let all = HubVoiceTargets.events(plan: data, calendarTitles: ["EVT-1": "Calendar", "EVT-FAM": " family ", "EVT-DONE": "Calendar"])
        #expect(!all.contains { $0.id == "EVT-FAM" }, "an event in Family is left out, whatever the case or spacing")
        #expect(HubVoiceTargets.suggested(all).map(\.id) == ["EVT-1", "EVT-UNREAD"],
                "a completed checkpoint's event is not offered; an event Hub could not read stays")
        #expect(all.allSatisfy { $0.checkpoint })
    }

    @Test("To-dos offered are the open ones, with a linked reminder's live date")
    func todos() {
        let data = plan(tasks: [
            todo("t-open", "Example open", due: "2031-03-17", reminderID: "REM-1"),
            todo("t-done", "Example done", due: "2031-03-08", complete: true),
            todo("t-retired", "Example retired", due: "2031-03-08", retired: true),
            todo("t-plain", "Example plain", due: "2031-03-12")
        ])
        let table = LinkedReminderTable(hasAccess: true, reminders: [
            "REM-1": LinkedReminderSnapshot(identifier: "l", title: "Example open", dueDate: "2031-03-09")
        ])
        let offered = HubVoiceTargets.suggested(HubVoiceTargets.todos(plan: data, table: table))
        #expect(offered.map(\.id) == ["t-open", "t-plain"])
        #expect(offered.first?.when == "2031-03-09")
        #expect(HubVoiceTargets.suggested(HubVoiceTargets.todos(plan: plan(), table: table)).isEmpty)
    }

    @Test("Siri's confirmation names the item and the new date, and says when a checkpoint moves too")
    func confirmation() throws {
        let moment = try #require(HubAssistantMoment("2031-03-12T09:00"))
        let checkpoint = HubVoiceTarget(id: "r", title: "Example check-in", when: nil, done: false, checkpoint: true)
        #expect(HubVoiceTargets.moveQuestion(checkpoint, to: moment)
                == "Move ‘Example check-in’ to Wed 12 Mar 2031, 09:00? Its Health checkpoint in Hub moves with it.")
        let plain = HubVoiceTarget(id: "t", title: "Example to-do", when: nil, done: false, checkpoint: false)
        #expect(HubVoiceTargets.moveQuestion(plain, to: try #require(HubAssistantMoment("2031-03-12")))
                == "Move ‘Example to-do’ to Wed 12 Mar 2031?")
    }
}

@Suite("Siri reads back every change and refuses stale picks")
struct HubVoiceSafetyTests {
    @Test("Ticking or adding a note is read back first, with the note as heard")
    func questions() {
        let target = HubVoiceTarget(id: "r", title: "Example call", when: nil, done: false, checkpoint: false)
        #expect(HubVoiceTargets.completeQuestion(target) == "Mark ‘Example call’ done?")
        #expect(HubVoiceTargets.noteQuestion(target, note: "  Ask about the example gate \n")
                == "Add the note “Ask about the example gate” to ‘Example call’?")
    }

    @Test("A move is refused when the item was ticked, retired or removed since Siri listed it")
    func refusals() {
        let listed = HubVoiceTarget(id: "r", title: "Example call", when: "2031-03-12", done: false, checkpoint: false)
        #expect(HubVoiceTargets.moveRefusal(listed, current: [listed]) == nil)
        let ticked = HubVoiceTarget(id: "r", title: "Example call", when: "2031-03-12", done: true, checkpoint: false)
        #expect(HubVoiceTargets.moveRefusal(listed, current: [ticked]) == "‘Example call’ is already done.")
        #expect(HubVoiceTargets.moveRefusal(listed, current: []) == "‘Example call’ is no longer in Hub.")

        let data = plan(tasks: [todo("t-done", "Example ticked", due: "2031-03-12", complete: true),
                                todo("t-retired", "Example retired", due: "2031-03-12", retired: true)])
        let todos = HubVoiceTargets.todos(plan: data, table: LinkedReminderTable())
        let pickedDone = HubVoiceTarget(id: "t-done", title: "Example ticked", when: nil, done: false, checkpoint: false)
        let pickedRetired = HubVoiceTarget(id: "t-retired", title: "Example retired", when: nil, done: false, checkpoint: false)
        #expect(HubVoiceTargets.moveRefusal(pickedDone, current: todos) == "‘Example ticked’ is already done.")
        #expect(HubVoiceTargets.moveRefusal(pickedRetired, current: todos) == "‘Example retired’ is no longer in Hub.")
    }
}

@Suite("Siri's moves share Ask Hub's checkpoint rule", .serialized)
@MainActor
struct HubVoiceMoveTests {
    private func store() throws -> PlanStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hub-voice-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = PlanStore(directory: folder)
        store.healthWorkspace = HealthWorkspace(startDate: "2031-03-03", durationDays: 90, milestones: [
            HealthMilestone(id: "m-1", title: "Example check-in", dayOffset: 6, time: "18:00",
                            reminderID: "REM-HEALTH-1", calendarEventID: "EVT-HEALTH-1")
        ])
        return store
    }

    /// India time, as Siri's dates are read.
    private func date(_ text: String) throws -> Date { try #require(HubAssistantMoment(text)).date }

    @Test("A spoken midnight is the day alone; any other time is kept")
    func spokenDates() throws {
        #expect(HubIntentDates.spoken(try date("2031-03-12")).text == "2031-03-12")
        #expect(HubIntentDates.spoken(try date("2031-03-12T07:30")).text == "2031-03-12T07:30")
        #expect(HubIntentDates.moment(try date("2031-03-12T07:30"), allDay: true).text == "2031-03-12")
        #expect(HubIntentDates.reminderMoment(HubIntentDates.spoken(try date("2031-03-12"))).text == "2031-03-12T09:00")
    }

    @Test("Moving a checkpoint's reminder by voice moves the checkpoint, as Apply does")
    func reminderMovesCheckpoint() async throws {
        let store = try store()
        var moved: [(String, Date)] = []
        let line = try await HubActionRunner.rescheduleReminder(
            "REM-HEALTH-1", to: HubIntentDates.spoken(try date("2031-03-12")), store: store,
            move: { id, due in moved.append((id, due)); return "Moved ‘Example check-in’ to Wed 12 Mar 2031." })
        #expect(moved.map(\.0) == ["REM-HEALTH-1"])
        let nineAM = try date("2031-03-12T09:00")
        #expect(moved.first?.1 == nineAM, "a day alone gets the 09:00 default in Reminders")
        #expect(line == "Moved ‘Example check-in’ to Wed 12 Mar 2031. The checkpoint ‘Example check-in’ in Hub moved with it.")
        let checkpoint = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: checkpoint, in: store.healthWorkspace) == "2031-03-12")
        #expect(checkpoint.time == "18:00", "no time was said, so the checkpoint keeps its own")

        _ = try await HubActionRunner.rescheduleReminder("REM-HEALTH-1", to: HubIntentDates.spoken(try date("2031-03-14T07:15")),
                                                         store: store, move: { _, _ in "Moved." })
        let again = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: again, in: store.healthWorkspace) == "2031-03-14")
        #expect(again.time == "07:15")
    }

    @Test("Moving a checkpoint's event by voice moves the checkpoint; an all-day move keeps its time")
    func eventMovesCheckpoint() async throws {
        let store = try store()
        var calls: [(String, Bool)] = []
        let line = try await HubActionRunner.moveEvent("EVT-HEALTH-1", start: try date("2031-03-15T08:00"),
                                                       end: try date("2031-03-15T09:00"), allDay: false, store: store,
                                                       move: { id, _, _, allDay in calls.append((id, allDay)); return "Moved." })
        #expect(calls.map(\.0) == ["EVT-HEALTH-1"])
        #expect(line.hasSuffix(" The checkpoint ‘Example check-in’ in Hub moved with it."))
        var checkpoint = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: checkpoint, in: store.healthWorkspace) == "2031-03-15")
        #expect(checkpoint.time == "08:00")

        _ = try await HubActionRunner.moveEvent("EVT-HEALTH-1", start: try date("2031-03-17"), end: try date("2031-03-17"),
                                                allDay: true, store: store, move: { _, _, _, _ in "Moved." })
        checkpoint = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: checkpoint, in: store.healthWorkspace) == "2031-03-17")
        #expect(checkpoint.time == "08:00")
    }

    @Test("An event start and end both at midnight are a whole day; the checkpoint keeps its own time")
    func eventMidnightIsWholeDay() async throws {
        #expect(HubIntentDates.spokenAllDay(start: try date("2031-03-15"), end: try date("2031-03-16"), allDay: false))
        #expect(!HubIntentDates.spokenAllDay(start: try date("2031-03-15"), end: try date("2031-03-15T01:00"), allDay: false))
        #expect(HubIntentDates.spokenAllDay(start: try date("2031-03-15T07:00"), end: try date("2031-03-15T08:00"), allDay: true))

        let store = try store()
        var wholeDays: [Bool] = []
        _ = try await MoveHubEventIntent.runSpoken(eventID: "EVT-HEALTH-1", start: try date("2031-03-15"),
                                                   end: try date("2031-03-15"), allDay: false, store: store,
                                                   move: { _, _, _, allDay in wholeDays.append(allDay); return "Moved." })
        #expect(wholeDays == [true], "the event moves as a whole day, not to 00:00")
        var checkpoint = try #require(store.healthWorkspace.milestones.first)
        #expect(HealthEngine.scheduledDate(for: checkpoint, in: store.healthWorkspace) == "2031-03-15")
        #expect(checkpoint.time == "18:00")

        _ = try await MoveHubEventIntent.runSpoken(eventID: "EVT-HEALTH-1", start: try date("2031-03-16T07:00"),
                                                   end: try date("2031-03-16T08:00"), allDay: false, store: store,
                                                   move: { _, _, _, allDay in wholeDays.append(allDay); return "Moved." })
        #expect(wholeDays == [true, false], "a time that was said is kept")
        checkpoint = try #require(store.healthWorkspace.milestones.first)
        #expect(checkpoint.time == "07:00")
    }

    @Test("A failed move in Reminders leaves the checkpoint where it was")
    func failureLeavesCheckpoint() async throws {
        let store = try store()
        let before = store.healthWorkspace
        let day = try #require(HubAssistantMoment("2031-03-12"))
        await #expect(throws: HubScheduleError.self) {
            try await HubActionRunner.rescheduleReminder("REM-HEALTH-1", to: day, store: store,
                                                         move: { _, _ in throw HubScheduleError.message("gone") })
        }
        #expect(store.healthWorkspace == before)
    }

    @Test("A move of an item no checkpoint links to changes nothing in the plan")
    func unlinked() async throws {
        let store = try store()
        let before = store.healthWorkspace
        let line = try await HubActionRunner.rescheduleReminder("REM-OTHER", to: try #require(HubAssistantMoment("2031-03-12")),
                                                                store: store, move: { _, _ in "Moved." })
        #expect(line == "Moved.")
        #expect(store.healthWorkspace == before)
    }
}
