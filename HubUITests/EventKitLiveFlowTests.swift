@preconcurrency import EventKit
import XCTest

/// Reminders and Calendar against the real EventKit of a simulator, whose store is its own and empty.
/// The other screen tests swap in `-HubScheduleStub`; until 29 Dec 2026 the code that moves and removes
/// records had run only against fakes. What the app did is read back here by the runner's own
/// EKEventStore, not from what the app says.
///
/// Off unless asked, so CI and ordinary runs never touch EventKit, and never on a device:
///   xcrun simctl privacy <udid> grant reminders io.github.ayush5harma.hub
///   xcrun simctl privacy <udid> grant calendar io.github.ayush5harma.hub
///   (the same two for io.github.ayush5harma.hubUITests.xctrunner)
///   TEST_RUNNER_HUB_EVENTKIT_LIVE=1 xcodebuild test ... -only-testing:HubUITests/EventKitLiveFlowTests
/// TEST_RUNNER_HUB_E2E_LOG=<folder> also writes each test's previews and store dumps to a file.
///
/// It runs on the fictional -HubDemoRich plan: the "Look around" sample refuses EventKit, and only
/// -HubDemoRich has checkpoints and routines. That plan is new on every launch, so each test keeps one
/// launch and starts by emptying the simulator's store.
@MainActor final class EventKitLiveFlowTests: XCTestCase {
    private static let calendarName = "E2E Calendar"
    private static let writingActions = ["Create", "Update", "Replace future", "Remove future", "Remove", "Complete"]

    private var store: EKEventStore!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HUB_EVENTKIT_LIVE"] == "1",
                          "Set TEST_RUNNER_HUB_EVENTKIT_LIVE=1 to run against a simulator's real EventKit.")
        #if !targetEnvironment(simulator)
        throw XCTSkip("Never on a device: this test deletes every reminder and event it can see.")
        #endif
    }

    // MARK: - Scenarios

    /// 1: first set-up, then a second Preview and a second Apply.
    func test1SetUpThenASecondPreview() async throws {
        try await begin("1-setup")
        try openConnections()
        try chooseCalendar()

        let first = try preview("Reminders")
        XCTAssertEqual(actions(first), ["m1": "Create", "m2": "Skip", "m3": "Create", "m4": "Skip"])
        try applyPreview("Reminders")
        await dump("after first reminders Apply")

        let firstCalendar = try preview("Calendar")
        XCTAssertEqual(firstCalendar.filter { $0.action == "Create" }.count, 9, "7 routines and 2 checkpoint blocks")
        try applyPreview("Calendar")
        let applied = await dump("after first calendar Apply")
        XCTAssertEqual(applied.reminders.count, 2)
        XCTAssertEqual(applied.series(prefix: "Health · ").count, 7)
        XCTAssertEqual(applied.series(prefix: "Health checkpoint · ").count, 2)

        let second = try preview("Reminders")
        XCTAssertEqual(second.filter { Self.writingActions.contains($0.action) }.map(\.summary), [],
                       "a second Preview has nothing to do (reminders)")
        if second.contains(where: { Self.writingActions.contains($0.action) }) {
            try applyPreview("Reminders")
        }
        let secondCalendar = try preview("Calendar")
        XCTAssertEqual(secondCalendar.filter { Self.writingActions.contains($0.action) }.map(\.summary), [],
                       "a second Preview has nothing to do (calendar)")
        if secondCalendar.contains(where: { Self.writingActions.contains($0.action) }) {
            try applyPreview("Calendar")
        }
        let again = await dump("after applying the second previews")
        XCTAssertEqual(again.reminders.count, applied.reminders.count, "no duplicate reminders")
        XCTAssertEqual(again.events.count, applied.events.count, "no duplicate events")
        XCTAssertEqual(Set(again.reminders.map(\.id)), Set(applied.reminders.map(\.id)), "the same reminders")
        XCTAssertEqual(Set(again.events.map(\.seriesID)), Set(applied.events.map(\.seriesID)), "the same events")
    }

    /// 2, 3 and 5: the person's own look-alikes, a later sprint start, Apply, then Undo.
    func test2RestartThenUndoLeavesTheOwnersItemsAlone() async throws {
        try await begin("2-restart-undo")
        try await setUpApplied()
        let original = await dump("applied")
        let hand = try await addHandItems()
        await dump("with the hand-made items")

        try restartToday()
        let moved = try moveRows()
        XCTAssertFalse(moved.isEmpty)
        try applyMove()
        let restarted = await dump("after restart Apply")
        await assertHand(hand, "restart")
        checkCounts(restarted, reminders: 3, routines: 7, blocks: 3, "after restart")
        for title in ["Week 4 weigh-in", "Day 50 review"] {
            let before = original.reminders.first { $0.title == title }, after = restarted.hubReminders.first { $0.title == title }
            XCTAssertEqual(before?.id, after?.id, "\(title) is moved, not made again")
            XCTAssertNotEqual(before?.due, after?.due, "\(title) has a new date")
        }
        tap("health.move.done")
        try openConnections()
        try recordSecondPreviews("after restart")

        // 5: Undo, from the page that shows the start.
        try openCheckpoints()
        tap("health.undoRestart")
        let undo = app.alerts.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 30))
        undo.tap()
        let back = try moveRows()
        XCTAssertTrue(back.contains { $0.detail.hasPrefix("Week 1 check-in, Remove, Dated ") },
                      "the reminder only the restart made is listed for removal, with its date")
        try applyMove()
        let undone = await dump("after undo Apply")
        await assertHand(hand, "undo")
        func held(_ items: [Reminder]) -> [String] { items.map { "\($0.id) \($0.title) \($0.due) \($0.completed) \($0.url)" } }
        XCTAssertEqual(held(undone.hubReminders), held(original.reminders), "the reminders are as before the restart")
        for reminder in original.reminders {
            let now = undone.hubReminders.filter { $0.title == reminder.title }
            XCTAssertEqual(now.map(\.due), [reminder.due], "\(reminder.title) is back on its date, once")
        }
        for item in original.series(prefix: "Health checkpoint · ") {
            let now = undone.hubSeries.filter { $0.title == item.title }
            XCTAssertEqual(now.map(\.first), [item.first], "\(item.title) block is back on its date, once")
        }
        checkCounts(undone, reminders: 2, routines: 7, blocks: 2, "after undo")
        tap("health.move.done")
        try openConnections()
        try recordSecondPreviews("after undo")
        await assertHand(hand, "end")
    }

    /// 4: removing one checkpoint removes only its own reminder and block.
    func test3RemovingACheckpointRemovesOnlyItsOwn() async throws {
        try await begin("3-remove")
        try await setUpApplied()
        let hand = try await addHandItems()
        let before = await dump("applied, with the hand-made items")

        try removeCheckpoint("m1")
        try openConnections()
        let rows = try preview("Reminders")
        XCTAssertEqual(rows.filter { $0.action == "Remove" }.map(\.title), ["Week 4 weigh-in"])
        try applyPreview("Reminders")
        let calendarRows = try preview("Calendar")
        XCTAssertEqual(calendarRows.filter { $0.action.hasPrefix("Remove") }.map(\.title), ["Health checkpoint · Week 4 weigh-in"])
        try applyPreview("Calendar")
        let after = await dump("after removing the checkpoint")
        await assertHand(hand, "remove")
        XCTAssertEqual(Set(before.reminders.map(\.id)).subtracting(after.reminders.map(\.id)),
                       Set(before.hubReminders.filter { $0.title == "Week 4 weigh-in" }.map(\.id)), "only that reminder goes")
        XCTAssertEqual(Set(before.events.map(\.key)).subtracting(after.events.map(\.key)),
                       Set(before.events.filter { $0.title == "Health checkpoint · Week 4 weigh-in" && !$0.url.isEmpty }.map(\.key)),
                       "only that block goes")
        try recordSecondPreviews("after remove")
    }

    /// 6a: a checkpoint block the person made repeating and moved one occurrence of is never deleted.
    func test4ARepeatingEditedCheckpointBlockIsKept() async throws {
        try await begin("4-repeating-block")
        try await setUpApplied()
        let title = "Health checkpoint · Day 50 review"
        let block = try XCTUnwrap(events(titled: title).first)
        block.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 4)))
        try store.save(block, span: .futureEvents, commit: true)
        store.reset()
        let second = try XCTUnwrap(events(titled: title).dropFirst().first)
        second.startDate = second.startDate.addingTimeInterval(2 * 3600)
        second.endDate = second.endDate.addingTimeInterval(2 * 3600)
        try store.save(second, span: .thisEvent, commit: true)
        let edited = await dump("block made repeating, second occurrence moved").events.filter { $0.title == title }
        XCTAssertEqual(edited.count, 4)

        try openConnections()
        let rows = try preview("Calendar")
        XCTAssertEqual(rows.filter { $0.id == "event-m3" }.map(\.action), ["Check"], "the edited block is only pointed out")
        XCTAssertEqual(rows.filter { $0.title.contains("Day 50 review") }.count, 1, "one row for the whole block")
        XCTAssertTrue(rows.first { $0.id == "event-m3" }?.detail.contains("You made this block repeat; Hub leaves it alone.") == true)
        let occurrences = await read().events.count
        // Nothing else has changed since set-up, so the edited block must leave nothing to write at all.
        XCTAssertEqual(rows.filter { Self.writingActions.contains($0.action) }.map(\.summary), [], "nothing is left to write")
        let apply = app.buttons["connections.apply"]
        XCTAssertFalse(apply.exists && apply.isEnabled, "so no Apply is offered")
        var now = await dump("after Preview with the edited block").events.filter { $0.title == title }
        XCTAssertEqual(now.map(\.fingerprint), edited.map(\.fingerprint), "no occurrence changed")

        try removeCheckpoint("m3")
        try openConnections()
        let removal = try preview("Calendar")
        XCTAssertEqual(removal.filter { $0.action.hasPrefix("Remove") }.map(\.summary), [], "nothing of the person's edit is deleted")
        XCTAssertEqual(removal.filter { $0.title.contains("Day 50 review") }.map(\.action), ["Check"], "still pointed out")
        if removal.contains(where: { Self.writingActions.contains($0.action) }) { try applyPreview("Calendar") }
        now = await dump("after removing the checkpoint of the edited block").events.filter { $0.title == title }
        XCTAssertEqual(now.map(\.fingerprint), edited.map(\.fingerprint), "every occurrence is still there")
        let left = await read().events.count
        XCTAssertEqual(left, occurrences, "no occurrence anywhere was removed")
    }

    /// 6b: a routine whose next occurrence the person moved, then a restart: the old series must end
    /// and the new one exist once.
    func test5ARoutineWithAMovedOccurrenceThenARestart() async throws {
        try await begin("5-moved-routine")
        try await setUpApplied()
        let title = "Health · Morning walk"
        let next = try XCTUnwrap(events(titled: title).first)
        next.startDate = next.startDate.addingTimeInterval(3600)
        next.endDate = next.endDate.addingTimeInterval(3600)
        try store.save(next, span: .thisEvent, commit: true)
        // And one further on: "this and future" takes a later changed one by itself, never an earlier one.
        store.reset()
        let later = try XCTUnwrap(events(titled: title).dropFirst(3).first)
        later.startDate = later.startDate.addingTimeInterval(3600)
        later.endDate = later.endDate.addingTimeInterval(3600)
        try store.save(later, span: .thisEvent, commit: true)
        // One moved to yesterday, though first dated after those above, and one made an appointment.
        store.reset()
        let gone = try XCTUnwrap(events(titled: title).dropFirst(6).first)
        gone.startDate = Date().addingTimeInterval(-86400)
        gone.endDate = gone.startDate.addingTimeInterval(1800)
        try store.save(gone, span: .thisEvent, commit: true)
        store.reset()
        let second = try XCTUnwrap(events(titled: title).filter { $0.startDate > Date() }.dropFirst().first)
        second.title = "Doctor instead"
        try store.save(second, span: .thisEvent, commit: true)
        store.reset()
        let annotated = try XCTUnwrap(events(titled: title).filter { $0.startDate > Date() && !$0.isDetached }.dropFirst(4).first)
        annotated.notes = "Ask about the knee."
        let annotatedStart = text(annotated.startDate)
        try store.save(annotated, span: .thisEvent, commit: true)
        let started = text(Date())
        let start = await dump("two Morning walks moved, one moved to yesterday, one renamed").events
        let edited = start.filter { $0.title == title }
        let doctor = start.filter { $0.title == "Doctor instead" }
        let past = edited.filter { $0.start < started }
        let noted = edited.filter { $0.start == annotatedStart }
        let moved = edited.filter { $0.detached && $0.start >= started && $0.start != annotatedStart }
        XCTAssertEqual([doctor.count, past.count, moved.count, noted.count], [1, 1, 2, 1])

        try openConnections()
        let shown = try preview("Calendar")
        XCTAssertEqual(shown.filter { $0.action == "Conflict" }.map(\.summary), [], "one series with changed occurrences is one series")
        XCTAssertEqual(shown.first { $0.id == "routine-h2" }?.action, "Keep")
        let own = shown.filter { $0.title == "Doctor instead" }
        XCTAssertEqual(own.map(\.action), ["Check"])
        XCTAssertTrue(own.first?.detail.contains("You renamed this occurrence; Hub leaves it.") == true, own.first?.detail ?? "")
        XCTAssertTrue(shown.contains { $0.action == "Check" && $0.detail.contains("You changed this occurrence's notes; Hub leaves it.") },
                      "the annotated walk is pointed out")
        try restartToday()
        let moving = try moveRows()
        let ends = moving.filter { $0.detail.hasPrefix("Health · Morning walk, Remove future,") }
        XCTAssertEqual(ends.count, 1, "one row ends the series")
        let named = "Also removes what you moved: " + moved.map { "\($0.day) \(title)" }.joined(separator: ", ") + "."
        XCTAssertTrue(ends.first?.detail.contains(named) == true, "\(named) in \(ends.first?.detail ?? "")")
        XCTAssertTrue(moving.contains { $0.detail.hasPrefix("Doctor instead, Check, ") }, "listed, not removed")
        try applyMove()
        let after = await dump("after restart Apply").events
        XCTAssertEqual(after.filter { $0.title == "Doctor instead" }.map(\.fingerprint), doctor.map(\.fingerprint),
                       "the appointment survives")
        let old = Set(edited.map(\.url))
        XCTAssertEqual(after.filter { old.contains($0.url) && $0.title == title }.map(\.fingerprint), (past + noted).map(\.fingerprint),
                       "of the old walks only the past one and the annotated one are left")
        let ahead = after.filter { $0.title == title && $0.start >= started && !old.contains($0.url) }
        XCTAssertEqual(Set(ahead.map(\.url)).count, 1, "one Morning walk cycle ahead")
        XCTAssertEqual(Set(ahead.map(\.day)).count, ahead.count, "no day holds two Morning walks")
        tap("health.move.done")
        try openConnections()
        let again = try preview("Calendar")
        XCTAssertEqual(again.filter { $0.action == "Conflict" }.map(\.summary), [], "the survivor does not compete with the new series")
        XCTAssertEqual(again.first { $0.id == "routine-h2" }?.action, "Keep")
        XCTAssertEqual(again.filter { $0.title == "Doctor instead" }.map(\.action), ["Check"])
        XCTAssertEqual(again.filter { Self.writingActions.contains($0.action) }.map(\.summary), [], "nothing left to do")
    }

    /// Every series a fresh Apply makes starts today or later, so ending one with occurrences behind it
    /// needs them backdated here. They must stay: they are the person's record of what happened.
    func test6PastOccurrencesStayWhenASeriesEnds() async throws {
        try await begin("6-past-occurrences")
        try await setUpApplied()
        let title = "Health · Evening walk"
        // What an Apply made a week ago would have left: Hub's own series, link and notes, begun then.
        // Moving the first occurrence with .futureEvents only detached that one (iOS 27.0, 29 Dec 2026).
        let first = try XCTUnwrap(events(titled: title).first)
        let older = EKEvent(eventStore: store)
        older.calendar = first.calendar
        older.title = first.title
        older.url = first.url
        older.notes = first.notes
        older.timeZone = first.timeZone
        older.startDate = first.startDate.addingTimeInterval(-7 * 86400)
        older.endDate = first.endDate.addingTimeInterval(-7 * 86400)
        older.alarms = (first.alarms ?? []).map { EKAlarm(relativeOffset: $0.relativeOffset) }
        let until = try XCTUnwrap(first.recurrenceRules?.first?.recurrenceEnd?.endDate)
        older.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(end: until)))
        try store.remove(first, span: .futureEvents, commit: false)
        try store.save(older, span: .thisEvent, commit: false)
        try store.commit()
        store.reset()
        // And the Afternoon walk taken over: one occurrence moved, then Hub's link cleared from the series.
        let other = "Health · Afternoon walk"
        let third = try XCTUnwrap(events(titled: other).dropFirst(2).first)
        third.startDate = third.startDate.addingTimeInterval(3600)
        third.endDate = third.endDate.addingTimeInterval(3600)
        try store.save(third, span: .thisEvent, commit: true)
        store.reset()
        let series = try XCTUnwrap(events(titled: other).first)
        XCTAssertFalse(series.isDetached)
        series.url = nil
        try store.save(series, span: .futureEvents, commit: true)
        store.reset()
        let taken = await dump("Afternoon walk link cleared").events.filter { $0.title == other }
        note("LINKED after clearing: \(taken.filter { !$0.url.isEmpty }.map { "\($0.start) detached \($0.detached)" })")
        let started = Date()
        let past = await dump("Evening walk backdated a week").events.filter { $0.title == title && $0.start < text(started) }
        XCTAssertGreaterThanOrEqual(past.count, 6)
        let renamed = try XCTUnwrap(events(titled: title).filter { $0.startDate > started }.dropFirst(2).first)
        renamed.title = "Cinema instead"
        try store.save(renamed, span: .thisEvent, commit: true)
        let cinema = await dump("one Evening walk renamed").events.filter { $0.title == "Cinema instead" }
        XCTAssertEqual(cinema.count, 1)

        try restartToday()
        let moving = try moveRows()
        XCTAssertFalse(moving.contains { $0.detail.hasPrefix("\(other), Remove future,") }, "it is no longer Hub's to end")
        if taken.contains(where: { !$0.url.isEmpty }) {
            XCTAssertTrue(moving.contains { $0.detail.hasPrefix("\(other), Check, ") }, "the linked occurrence is pointed out")
        }
        try applyMove()
        let state = await dump("after restart Apply")
        let still = Set(state.events.map(\.fingerprint))
        XCTAssertEqual(taken.filter { !still.contains($0.fingerprint) }.map(\.start), [], "every Afternoon walk taken over stays")
        let after = state.events.filter { $0.title == title }
        XCTAssertEqual(after.filter { $0.start < text(started) }.map(\.fingerprint), past.map(\.fingerprint), "the past stays as it was")
        XCTAssertEqual(Set(after.filter { $0.start >= text(started) }.map(\.url)).count, 1, "one cycle ahead")
        XCTAssertEqual(Set(after.map(\.day)).count, after.count, "no day holds two Evening walks")

        tap("health.move.done")
        tap("health.undoRestart")
        let undo = app.alerts.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 30))
        undo.tap()
        let back = try moveRows()
        XCTAssertTrue(back.contains { $0.detail.hasPrefix("Evening walk, Create, ") }, "the walks are made again, not called existing")
        try applyMove()
        let restored = await dump("after undo Apply").events
        XCTAssertEqual(restored.filter { $0.title == "Cinema instead" }.map(\.fingerprint), cinema.map(\.fingerprint), "still there")
        let walks = restored.filter { $0.title == title && $0.start >= text(started) }
        XCTAssertGreaterThan(walks.count, 30, "the walks ahead are there")
        XCTAssertEqual(Set(walks.map(\.url)), Set(past.map(\.url)), "of the sprint the plan is back on")
    }

    // MARK: - Steps on screen

    private func begin(_ name: String) async throws {
        logName = name
        logLines = []
        store = EKEventStore()
        XCTAssertEqual(EKEventStore.authorizationStatus(for: .reminder), .fullAccess, "grant reminders to the test runner")
        XCTAssertEqual(EKEventStore.authorizationStatus(for: .event), .fullAccess, "grant calendar to the test runner")
        try await wipe()
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = Self.calendarName
        calendar.source = try XCTUnwrap(store.sources.first { $0.sourceType == .local } ?? store.defaultCalendarForNewEvents?.source)
        try store.saveCalendar(calendar, commit: true)
        app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge"]
        app.launch()
    }

    private func setUpApplied() async throws {
        try openConnections()
        try chooseCalendar()
        _ = try preview("Reminders")
        try applyPreview("Reminders")
        _ = try preview("Calendar")
        try applyPreview("Calendar")
    }

    private struct Missing: Error { let what: String }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier].firstMatch
        _ = button.waitForExistence(timeout: 30)
        XCTAssertTrue(app.reveal(button), "\(identifier) cannot be reached", file: file, line: line)
        app.bringClear(button)
        button.tap()
    }

    private func openConnections() throws {
        app.openArea("Health")
        let planApps = app.buttons["health.planApps"]
        XCTAssertTrue(app.reveal(planApps))
        app.bringClear(planApps)
        planApps.tap()
        tap("health.connections")
        guard app.navigationBars["Connections"].waitForExistence(timeout: 30) else { throw Missing(what: "Connections") }
    }

    private func openCheckpoints() throws {
        app.openArea("Health")
        tap("health.sprint")
        guard app.navigationBars["Checkpoints"].waitForExistence(timeout: 30) else { throw Missing(what: "Checkpoints") }
    }

    private func chooseCalendar() throws {
        tap("Allow access & load calendars")
        allowIfAsked()
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Destination calendar'")).firstMatch
        XCTAssertTrue(app.reveal(picker), "the calendar picker")
        app.bringClear(picker)
        picker.tap()
        let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Self.calendarName + " · ")).firstMatch
        guard choice.waitForExistence(timeout: 30) else { throw Missing(what: "E2E Calendar in the picker") }
        choice.tap()
    }

    /// A permission dialog despite simctl's grant would sit over every later step.
    private func allowIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow Full Access", "Allow", "OK"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 2) { note("A system permission dialog appeared; tapped \(label)."); button.tap(); return }
        }
    }

    private struct Row: Equatable {
        var id: String
        var title = ""
        var action = ""
        var detail = ""
        var summary: String { "\(action) \(id) \(title)" }
    }

    private func actions(_ rows: [Row]) -> [String: String] { Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.action) }) }

    /// Every element of the screen as identifier and label, from one snapshot: a query per row is too slow.
    private func screen() throws -> [(identifier: String, label: String)] {
        var found: [(String, String)] = []
        func walk(_ node: XCUIElementSnapshot) {
            if !node.identifier.isEmpty { found.append((node.identifier, node.label)) }
            node.children.forEach(walk)
        }
        walk(try app.snapshot())
        return found
    }

    private func drag(up: Bool) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.72 : 0.3))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.72))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(500), thenHoldForDuration: 0.3)
    }

    /// A list keeps only the rows near the screen, so it is read while being dragged to its end.
    private func collect(_ take: ([(identifier: String, label: String)]) -> Void) throws {
        var last = "", still = 0
        for _ in 0..<60 where still < 2 {
            let elements = try screen()
            take(elements)
            let now = elements.map { $0.identifier + $0.label }.joined()
            still = now == last ? still + 1 : 0
            last = now
            drag(up: true)
        }
    }

    private func preview(_ kind: String) throws -> [Row] {
        // An earlier preview's Discard and Apply bar floats over the page, and `bringClear` does not know
        // it: the tap meant for the Calendar button under it landed on Discard (29 Dec 2026). Left up, its
        // Discard would also pass for the new preview's below.
        let discard = app.buttons["connections.discardPreview"]
        if discard.exists {
            discard.tap()
            XCTAssertTrue(discard.waitForNonExistence(timeout: 30), "the earlier preview went")
        }
        tap(kind == "Reminders" ? "connections.previewReminders" : "connections.previewCalendar")
        allowIfAsked()
        if !discard.waitForExistence(timeout: 60) {
            let shown = try screen().filter { $0.identifier == "connections.error" }.map(\.label)
            note("\(kind) preview did not appear. \(shown)")
            throw Missing(what: "\(kind) preview \(shown)")
        }
        var rows: [String: Row] = [:], order: [String] = [], headline = ""
        try collect { elements in
            for element in elements {
                if element.identifier == "connections.headline" { headline = element.label }
                for (part, path) in [("title", \Row.title), ("action", \Row.action), ("detail", \Row.detail)] {
                    let prefix = "connections.row.\(part)."
                    guard element.identifier.hasPrefix(prefix) else { continue }
                    let id = String(element.identifier.dropFirst(prefix.count))
                    if rows[id] == nil { rows[id] = Row(id: id); order.append(id) }
                    rows[id]?[keyPath: path] = element.label
                }
            }
        }
        let result = order.compactMap { rows[$0] }
        XCTAssertTrue(headline.hasSuffix("· \(result.count) items reviewed") || headline.hasSuffix("· \(result.count) item reviewed"),
                      "read every row: \(result.count) against '\(headline)'")
        note("PREVIEW \(kind): \(headline)")
        for row in result { note("    [\(row.action)] \(row.id) | \(row.title) | \(row.detail)") }
        return result
    }

    private func applyPreview(_ kind: String) throws {
        let apply = app.buttons["connections.apply"]
        guard apply.waitForExistence(timeout: 30), apply.isEnabled else { throw Missing(what: "Apply for \(kind)") }
        apply.tap()
        if kind == "Calendar" {
            let confirm = app.buttons["Add Hub’s blocks"].firstMatch
            guard confirm.waitForExistence(timeout: 30) else { throw Missing(what: "the Calendar confirmation") }
            confirm.tap()
        }
        _ = app.buttons["connections.discardPreview"].waitForNonExistence(timeout: 60)
        // The list shrinks when the preview goes, so the result can be on either side of where it stops.
        var shown: [String] = []
        for step in 0..<30 where shown.isEmpty {
            shown = try screen().filter { ["connections.result", "connections.error"].contains($0.identifier) }
                .map { "\($0.identifier): \($0.label)" }
            if shown.isEmpty { drag(up: step >= 10) }
        }
        note("APPLY \(kind): \(shown)")
        XCTAssertTrue(shown.first?.hasPrefix("connections.result") == true, "\(kind) Apply: \(shown)")
    }

    private func restartToday() throws {
        try openCheckpoints()
        tap("health.restart")
        guard element("health.restart.newCycle").waitForExistence(timeout: 30) else { throw Missing(what: "the sprint start sheet") }
        app.navigationBars.buttons["Continue"].tap()
        let save = app.buttons["Save sprint start"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30))
        save.tap()
        allowIfAsked()
    }

    /// The move list after a restart or an undo.
    private func moveRows() throws -> [Row] {
        guard element("health.move.headline").waitForExistence(timeout: 60) else {
            let problems = try screen().filter { $0.identifier.hasPrefix("health.move.") }.map(\.label)
            note("No move list: \(problems)")
            throw Missing(what: "the move list \(problems)")
        }
        var rows: [String: String] = [:], order: [String] = [], head: [String] = []
        try collect { elements in
            for element in elements {
                if ["health.move.headline", "health.move.problem"].contains(element.identifier), !head.contains(element.label) {
                    head.append(element.label)
                }
                guard element.identifier.hasPrefix("health.move.row.") else { continue }
                let id = String(element.identifier.dropFirst("health.move.row.".count))
                if rows[id] == nil { order.append(id) }
                rows[id] = element.label
            }
        }
        note("MOVE LIST: \(head)")
        for id in order { note("    \(id) | \(rows[id] ?? "")") }
        return order.map { Row(id: $0, detail: rows[$0] ?? "") }
    }

    private func applyMove() throws {
        var results: [String] = []
        for attempt in 1...3 {
            let apply = app.buttons["health.move.apply"]
            guard apply.waitForExistence(timeout: attempt == 1 ? 30 : 5) else { break }
            apply.tap()
            allowIfAsked()
            sleep(5)
            // Back to the sheet's top and no further: a drag down there would close the sheet.
            for _ in 0..<10 where !element("health.move.start").exists { drag(up: false) }
            try collect { elements in
                for element in elements where ["health.move.result", "health.move.problem"].contains(element.identifier) {
                    let text = "tap \(attempt) \(element.identifier): \(element.label)"
                    if !results.contains(where: { $0.hasSuffix(element.label) }) { results.append(text) }
                }
            }
        }
        note("MOVE APPLY: \(results)")
        XCTAssertFalse(results.contains { $0.contains("health.move.problem") }, "Apply on the move list: \(results)")
        XCTAssertFalse(app.buttons["health.move.apply"].exists, "nothing left to apply on the sheet")
    }

    private func recordSecondPreviews(_ step: String) throws {
        for kind in ["Reminders", "Calendar"] {
            let rows = try preview(kind)
            XCTAssertEqual(rows.filter { Self.writingActions.contains($0.action) }.map(\.summary), [],
                           "second Preview \(step), \(kind)")
            app.buttons["connections.discardPreview"].tap()
        }
    }

    private func removeCheckpoint(_ id: String) throws {
        app.openArea("Health")
        tap("health.edit")
        tap("health.edit.checkpoint.\(id)")
        tap("health.checkpoint.remove")
        let confirm = app.buttons["Remove checkpoint"].firstMatch
        guard confirm.waitForExistence(timeout: 30) else { throw Missing(what: "the removal confirmation") }
        confirm.tap()
        XCTAssertTrue(app.buttons["health.edit.checkpoint.\(id)"].waitForNonExistence(timeout: 30))
    }

    // MARK: - The store, read and written by the runner itself

    private struct Reminder {
        let id, list, title, url, due: String
        let completed: Bool
        let fingerprint: String
    }
    private struct Occurrence {
        let seriesID, calendar, title, url, day, start: String
        let repeats, detached: Bool
        let fingerprint: String
        var key: String { "\(seriesID)@\(start)" }
    }
    private struct Series {
        let title, url, first, last: String
        let count, detached: Int
        let repeats: Bool
    }
    private struct Dump {
        var reminders: [Reminder]
        var events: [Occurrence]
        /// Hub's own, known by the link it wrote.
        var hubReminders: [Reminder] { reminders.filter { $0.url.hasPrefix("hub://health/") } }
        var hubSeries: [Series] { Self.group(events.filter { $0.url.hasPrefix("hub://health/") }) }
        func series(prefix: String) -> [Series] { hubSeries.filter { $0.title.hasPrefix(prefix) } }
        static func group(_ events: [Occurrence]) -> [Series] {
            Dictionary(grouping: events, by: { "\($0.seriesID)|\($0.url)|\($0.title)" }).values.map { items in
                let sorted = items.sorted { $0.start < $1.start }
                return Series(title: sorted[0].title, url: sorted[0].url, first: sorted[0].start, last: sorted[sorted.count - 1].start,
                              count: sorted.count, detached: sorted.filter(\.detached).count, repeats: sorted.contains(where: \.repeats))
            }.sorted { ($0.title, $0.first) < ($1.title, $1.first) }
        }
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private func text(_ date: Date?) -> String { date.map(Self.stamp.string(from:)) ?? "-" }
    private func text(_ parts: DateComponents?) -> String {
        guard let parts, let year = parts.year, let month = parts.month, let day = parts.day else { return "-" }
        return String(format: "%04d-%02d-%02d %02d:%02d", year, month, day, parts.hour ?? 0, parts.minute ?? 0)
    }
    private func shared(_ item: EKCalendarItem) -> String {
        let alarms = (item.alarms ?? []).map { "\($0.relativeOffset)/\(text($0.absoluteDate))" }.sorted().joined(separator: ",")
        let rules = (item.recurrenceRules ?? []).map { "\($0.frequency.rawValue)x\($0.interval)" }.joined(separator: ",")
        return "title=\(item.title ?? "")|notes=\(item.notes ?? "")|url=\(item.url?.absoluteString ?? "")|alarms=\(alarms)|rules=\(rules)|list=\(item.calendar?.title ?? "")"
    }

    private func reminders() async -> [EKReminder] {
        let predicate = store.predicateForReminders(in: nil)
        let ids: [String] = await withCheckedContinuation { continuation in
            // EventKit answers on its own queue; an isolated closure would trap there.
            let done: @Sendable ([EKReminder]?) -> Void = { continuation.resume(returning: ($0 ?? []).map(\.calendarItemIdentifier)) }
            store.fetchReminders(matching: predicate, completion: done)
        }
        return ids.compactMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
    }

    private func allEvents() -> [EKEvent] {
        let writable = store.calendars(for: .event).filter(\.allowsContentModifications)
        let predicate = store.predicateForEvents(withStart: Date().addingTimeInterval(-60 * 86400),
                                                 end: Date().addingTimeInterval(500 * 86400), calendars: writable)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    }

    private func events(titled title: String) -> [EKEvent] { allEvents().filter { $0.title == title } }

    private func read() async -> Dump {
        store.reset()
        let reminders = await reminders().map { item in
            Reminder(id: item.calendarItemIdentifier, list: item.calendar?.title ?? "", title: item.title ?? "",
                     url: item.url?.absoluteString ?? "", due: text(item.dueDateComponents), completed: item.isCompleted,
                     fingerprint: shared(item) + "|due=\(text(item.dueDateComponents))|start=\(text(item.startDateComponents))|done=\(item.isCompleted)|modified=\(item.lastModifiedDate?.timeIntervalSince1970 ?? 0)")
        }.sorted { ($0.title, $0.due) < ($1.title, $1.due) }
        let events = allEvents().map { item in
            Occurrence(seriesID: item.calendarItemIdentifier, calendar: item.calendar?.title ?? "", title: item.title ?? "",
                       url: item.url?.absoluteString ?? "", day: String(text(item.startDate).prefix(10)), start: text(item.startDate),
                       repeats: item.hasRecurrenceRules, detached: item.isDetached,
                       fingerprint: shared(item) + "|start=\(text(item.startDate))|end=\(text(item.endDate))|detached=\(item.isDetached)")
        }
        return Dump(reminders: reminders, events: events)
    }

    @discardableResult private func dump(_ step: String) async -> Dump {
        let state = await read()
        note("STORE \(step): \(state.reminders.count) reminders, \(state.events.count) occurrences in \(Dump.group(state.events).count) groups")
        for item in state.reminders {
            note("    R \(item.list) | \(item.title) | due \(item.due) | done \(item.completed) | \(item.url) | \(item.id.prefix(8))")
        }
        for series in Dump.group(state.events) {
            note("    E \(series.title) | \(series.first) .. \(series.last) | n=\(series.count) detached=\(series.detached) repeats=\(series.repeats) | \(series.url)")
        }
        return state
    }

    private func wipe() async throws {
        for reminder in await reminders() { try store.remove(reminder, commit: false) }
        for list in store.calendars(for: .reminder) where list.title == "Hub Health" { try store.removeCalendar(list, commit: false) }
        for calendar in store.calendars(for: .event) where calendar.title == Self.calendarName {
            try store.removeCalendar(calendar, commit: false)
        }
        try store.commit()
        store.reset()
        for event in allEvents() { try? store.remove(event, span: .futureEvents, commit: true) }
        store.reset()
        let left = await reminders().count + allEvents().count
        XCTAssertEqual(left, 0, "the simulator's store starts empty")
    }

    /// What the person has of their own: titles Hub also uses, without its link, and series of theirs.
    private struct Hand {
        let ids: Set<String>
        let fingerprints: [String]
    }

    private func addHandItems() async throws -> Hand {
        store.reset()
        let list = try XCTUnwrap(store.calendars(for: .reminder).first { $0.title == "Hub Health" }, "the list Hub made")
        let calendar = try XCTUnwrap(store.calendars(for: .event).first { $0.title == Self.calendarName })
        let current = await reminders()
        let hubReminder = try XCTUnwrap(current.first { $0.title == "Week 4 weigh-in" })
        let hubBlock = try XCTUnwrap(events(titled: "Health checkpoint · Week 4 weigh-in").first)
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = "Week 4 weigh-in"
        reminder.dueDateComponents = hubReminder.dueDateComponents
        reminder.notes = "My own, typed by hand."
        try store.save(reminder, commit: true)
        func event(_ title: String, _ start: Date, _ frequency: EKRecurrenceFrequency?) throws -> EKEvent {
            let item = EKEvent(eventStore: store)
            item.calendar = calendar
            item.title = title
            item.startDate = start
            item.endDate = start.addingTimeInterval(1800)
            item.notes = "My own."
            if let frequency { item.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil)) }
            try store.save(item, span: .thisEvent, commit: true)
            return item
        }
        let tomorrow = Date().addingTimeInterval(86400)
        let items = [
            try event("Health checkpoint · Week 4 weigh-in", hubBlock.startDate, nil),
            try event("Yoga with Sam", tomorrow.addingTimeInterval(3 * 3600), .weekly),
            // A routine's title at another time, so it is not adopted as that routine.
            try event("Health · Morning walk", tomorrow.addingTimeInterval(4 * 3600), .daily)
        ]
        let ids = Set([reminder.calendarItemIdentifier] + items.map(\.calendarItemIdentifier))
        let state = await read()
        return Hand(ids: ids, fingerprints: fingerprints(state, ids))
    }

    private func fingerprints(_ state: Dump, _ ids: Set<String>) -> [String] {
        state.reminders.filter { ids.contains($0.id) }.map(\.fingerprint)
            + state.events.filter { ids.contains($0.seriesID) }.map(\.fingerprint)
    }

    private func assertHand(_ hand: Hand, _ step: String) async {
        let now = fingerprints(await read(), hand.ids)
        let changed = Set(hand.fingerprints).symmetricDifference(now).sorted()
        note("HAND-MADE after \(step): \(hand.fingerprints.count) records, \(now.count) now, \(changed.count) differences")
        for line in changed.prefix(8) { note("    differs: \(line)") }
        XCTAssertEqual(now, hand.fingerprints, "the person's own items are untouched after \(step)")
    }

    private func checkCounts(_ state: Dump, reminders: Int, routines: Int, blocks: Int, _ step: String) {
        XCTAssertEqual(state.hubReminders.count, reminders, "Hub reminders \(step)")
        XCTAssertEqual(state.series(prefix: "Health · ").count, routines, "Hub routine series \(step)")
        XCTAssertEqual(state.series(prefix: "Health checkpoint · ").count, blocks, "Hub checkpoint blocks \(step)")
    }

    // MARK: - Log

    private var logName = ""
    private var logLines: [String] = []

    private func note(_ line: String) {
        logLines.append(line)
        print("E2E \(line)")
        guard let folder = ProcessInfo.processInfo.environment["HUB_E2E_LOG"] else { return }
        try? logLines.joined(separator: "\n").write(to: URL(fileURLWithPath: folder).appendingPathComponent(logName + ".txt"),
                                                    atomically: true, encoding: .utf8)
    }
}
