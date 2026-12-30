@preconcurrency import EventKit
import XCTest

/// Two-way sync against the real EventKit. It works only in a list and a calendar of its own, both named
/// "Hub test (safe to delete)", which it creates and deletes; Hub is launched confined to that name
/// (-HubScheduleOnly, DEBUG builds only) and the run stops before any write if it is connected elsewhere.
/// Items in any other list or calendar are never read or changed.
///
///   simulator: TEST_RUNNER_HUB_EVENTKIT_LIVE=1 (grants as in EventKitLiveFlowTests)
///   device:    TEST_RUNNER_HUB_EVENTKIT_LIVE_DEVICE=1
/// with -only-testing:HubUITests/EventKitSyncLiveTests
///
/// Each scenario may take `allowance` seconds, which xcodebuild enforces only when it is given
/// -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900
/// Every step prints "LIVE <scenario>: <step>", so a failed run says where it was.
@MainActor final class EventKitSyncLiveTests: XCTestCase {
    nonisolated private static let title = "Hub test (safe to delete)"
    /// The longest scenario that passed on a device took 231 s alone (iPad, 29 Dec 2026).
    private static let allowance: TimeInterval = 900

    private var store: EKEventStore!
    private var app: XCUIApplication!

    override func setUp() async throws {
        // Never false here: XCTest then ran the async tear-down inside the failing call, where the main actor could
        // not take it, and the run hung until it was killed with both test containers left behind (spindump, iPad,
        // 30 Dec 2026). Every check in this file throws instead, through check().
        continueAfterFailure = true
        executionTimeAllowance = Self.allowance
        let environment = ProcessInfo.processInfo.environment
        #if targetEnvironment(simulator)
        try XCTSkipUnless(environment["HUB_EVENTKIT_LIVE"] == "1", "Set TEST_RUNNER_HUB_EVENTKIT_LIVE=1.")
        #else
        try XCTSkipUnless(environment["HUB_EVENTKIT_LIVE_DEVICE"] == "1", "Set TEST_RUNNER_HUB_EVENTKIT_LIVE_DEVICE=1.")
        #endif
        say("access")
        store = EKEventStore()
        try await access()
        // Containers of this name left by a run that was killed or timed out: tear-down does not run then, and a
        // second list or calendar of the name makes Hub refuse both.
        guard await removeContainers() else { throw Missing(what: "the last run's test list and calendar removed") }
        say("making the test list and calendar")
        try container(.reminder, preferred: store.defaultCalendarForNewReminders()?.source)
        try container(.event, preferred: store.defaultCalendarForNewEvents?.source)
        store.reset()
        for type in [EKEntityType.reminder, .event] {
            try check(store.calendars(for: type).filter { $0.title == Self.title }.count == 1, "one test container")
        }
        say("launching Hub")
        app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubScheduleOnly", Self.title]
        app.launch()
    }

    /// The test's containers go first, on stores of their own: a tear-down that started with the app hung for 30
    /// minutes after a failure and left both in the person's account (iPad, 30 Dec 2026, "XPC connection was
    /// interrupted" logged about then).
    override func tearDown() async throws {
        guard store != nil else { return }
        say("tear-down")
        _ = await removeContainers()
        terminate()
        say("done")
    }

    /// `terminate()` holds the main thread and can be neither raced nor cancelled, so a runner still inside it
    /// after a minute is ended. Nothing is left to remove by then, and xcodebuild starts it again for the next test.
    private func terminate() {
        guard let app else { return }
        let watchdog = DispatchWorkItem {
            print("LIVE: app.terminate() did not return in 60 s; ending the test runner")
            exit(1)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        app.terminate()
        watchdog.cancel()
    }

    // MARK: - Scenarios

    func testAMoveOutsideShowsInHubAndCanBeUndone() async throws {
        try await applied()
        say("moving a reminder and a block outside Hub")
        XCUIDevice.shared.press(.home)
        // Each is saved as soon as it is fetched: the next read resets the store, which voids what it handed out.
        let reminder = try await reminder("Week 4 weigh-in")
        let reminderDay = try shifted(try XCTUnwrap(reminder.dueDateComponents), days: 2)
        reminder.dueDateComponents = reminderDay
        reminder.startDateComponents = nil
        try store.save(reminder, commit: true)
        let block = try await event("Health checkpoint · Day 50 review")
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 3, to: block.startDate))
        let length = block.endDate.timeIntervalSince(block.startDate)
        block.startDate = start
        block.endDate = start.addingTimeInterval(length)
        try store.save(block, span: .thisEvent, commit: true)
        app.activate()

        say("waiting for Today to say what moved")
        app.openArea("Today")
        let headline = element("today.dates.headline")
        try check(headline.waitForExistence(timeout: 60), "Today says what moved")
        try check(headline.label == "2 dates changed in Reminders and Calendar", headline.label)
        // Each item's other side follows without a preview.
        try await eventually("the weigh-in block follows its reminder") {
            self.day(self.events("Health checkpoint · Week 4 weigh-in").first?.startDate) == self.day(reminderDay)
        }
        try await eventually("the review reminder follows its block") {
            let now = try await self.named("Day 50 review").first
            return self.day(now?.dueDateComponents) == self.day(start)
        }
        say("previewing: nothing left to write")
        try openConnections()
        for (kind, ids) in [("Reminders", ["m1", "m3"]), ("Calendar", ["event-m1", "event-m3"])] {
            try preview(kind)
            for id in ids {
                let found = try action(id)
                try check(!["Create", "Update", "Remove", "Complete"].contains(found), "\(id): \(found)")
            }
            app.buttons["connections.discardPreview"].tap()
        }

        say("undoing on Today")
        app.openArea("Today")
        try tap("today.dates.undo")
        try check(headline.waitForNonExistence(timeout: 30), "the notice leaves Today")
        try openConnections()
        try preview("Reminders")
        let undone = try action("m1")
        try check(undone == "Update", "the undone date waits for Apply: \(undone)")
        let held = try await self.reminder("Week 4 weigh-in")
        try check(day(held.dueDateComponents) == day(reminderDay), "Undo writes nothing")
    }

    func testAChangeInHubGoesOutWithoutAPreview() async throws {
        try await applied()
        let before = try await reminder("Week 4 weigh-in")
        let was = day(before.dueDateComponents)
        let wanted = day(try shifted(try XCTUnwrap(before.dueDateComponents), days: 5))
        say("moving the checkpoint's day in Hub")
        app.openArea("Health")
        try tap("health.edit")
        try tap("health.edit.checkpoint.m1")
        let field = element("health.checkpoint.day")
        try check(find(field), "the day field")
        let old = (field.value as? String) ?? ""
        let number = try XCTUnwrap(Int(old.filter(\.isNumber)), "the day field reads '\(old)'")
        let typed = "\(number + 5)"
        // Where a tap leaves the cursor is not fixed: the first tap put it before the digits ("3328"), later taps
        // after them, and a double tap selected nothing ("33283333...", iPad, 30 Dec 2026). So the field is emptied
        // by what it reads: tap, delete more characters than it holds, and only when it reads empty are the new
        // digits typed. Tapping in a different place each round moves the cursor when deletes changed nothing.
        func digits() -> String { ((field.value as? String) ?? "").filter(\.isNumber) }
        let places: [CGFloat] = [0.5, 0.98, 0.9, 0.02]
        var round = 0
        try await eventually("the day field should read \(typed), it reads '\(field.value ?? "")'") {
            if digits() == typed { return true }
            field.coordinate(withNormalizedOffset: CGVector(dx: places[round % places.count], dy: 0.5)).tap()
            round += 1
            let held = digits()
            if !held.isEmpty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: held.count + 2))
            }
            guard digits().isEmpty else { return false }
            field.typeText(typed)
            return digits() == typed
        }
        // On iPad the number pad is a popover that covers the sheet's Save button (same recording): a tap on the
        // sheet's title puts it away. Save is in that bar, so it is not scrolled to.
        app.navigationBars["Edit checkpoint"].firstMatch.tap()
        let save = app.buttons["health.checkpoint.save"].firstMatch
        try check(save.waitForExistence(timeout: 30), "Save")
        save.tap()
        try check(save.waitForNonExistence(timeout: 30), "the checkpoint was not saved")
        say("waiting for the reminder and the block to move")
        try await eventually("the reminder moved from \(was) to \(wanted)") {
            let now = try await self.named("Week 4 weigh-in").first
            return self.day(now?.dueDateComponents) == wanted
        }
        try await eventually("the block moved with it") {
            self.day(self.events("Health checkpoint · Week 4 weigh-in").first?.startDate) == wanted
        }
        // A later pass whose read had not caught up put the old date back: both sides are looked at again.
        try await Task.sleep(for: .seconds(10))
        let settled = try await reminder("Week 4 weigh-in")
        try check(day(settled.dueDateComponents) == wanted, "the reminder went back to \(day(settled.dueDateComponents))")
        let block = day(events("Health checkpoint · Week 4 weigh-in").first?.startDate)
        try check(block == wanted, "the block went back to \(block)")
        app.openArea("Today")
        try check(!element("today.dates.headline").exists, "Hub took nothing back in")
    }

    func testUndoingATickUnticksTheReminder() async throws {
        try await applied()
        say("ticking in Reminders")
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Day 50 review")
        outside.isCompleted = true
        try store.save(outside, commit: true)
        app.activate()
        app.openArea("Today")
        try check(element("today.dates.headline").waitForExistence(timeout: 60), "Today says what was ticked")
        say("undoing the tick on Today")
        try tap("today.dates.undo")
        try await eventually("the reminder is open again") {
            try await self.named("Day 50 review").first?.isCompleted == false
        }
        let line = element("today.undone.line.0")
        try check(line.waitForExistence(timeout: 30), "the line saying what was undone")
        try check(line.label.contains("open again in Reminders"), line.label)
    }

    func testTicksGoBothWays() async throws {
        try await applied()
        say("ticking in Reminders")
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Day 50 review")
        outside.isCompleted = true
        try store.save(outside, commit: true)
        app.activate()
        let row = try checkpoint("m3")
        try await eventually("Hub records it") { row.exists && row.value as? String == "Recorded" }
        say("unticking in Hub")
        // A recorded checkpoint moves to another group, further down or in the other column.
        try check(find(row), "the checkpoint's row")
        clear(row)
        row.tap()
        try await eventually("and the reminder is open again") {
            try await self.named("Day 50 review").first?.isCompleted == false
        }
    }

    func testDeletedOutsideIsMarkedAndNotMadeAgain() async throws {
        try await applied()
        say("deleting the reminder outside Hub")
        XCUIDevice.shared.press(.home)
        try store.remove(try await reminder("Week 4 weigh-in"), commit: true)
        app.activate()
        let row = try checkpoint("m1")
        say("waiting for two looks half a minute apart")
        try await eventually("Hub marks it", within: 150) { row.exists && row.label.contains("Removed in Reminders on ") }
        try openConnections()
        try preview("Reminders")
        let marked = try action("m1")
        try check(marked == "Removed", marked)
        let before = try await named("Week 4 weigh-in")
        try check(before.isEmpty, "not made again on its own")
        say("adding it again")
        try tap("connections.addAgain.m1")
        try await eventually("made again on the tap") { try await self.named("Week 4 weigh-in").count == 1 }
        // A second one would come from a pass that had not caught up with the first.
        try await Task.sleep(for: .seconds(10))
        let after = try await named("Week 4 weigh-in")
        try check(after.count == 1, "\(after.count) reminders after adding it again")
    }

    func testSwitchedOffNothingHappensByItself() async throws {
        try await applied()
        say("turning keeping in step off")
        try openConnections()
        let toggle = app.switches["connections.autoSync"].firstMatch
        try check(find(toggle), "the switch")
        clear(toggle)
        try check(toggle.value as? String == "1", "keeping in step was not on")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        try await eventually("the switch is off") { toggle.value as? String == "0" }
        say("moving the reminder outside Hub")
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Week 4 weigh-in")
        let moved = try shifted(try XCTUnwrap(outside.dueDateComponents), days: 2)
        outside.dueDateComponents = moved
        outside.startDateComponents = nil
        try store.save(outside, commit: true)
        app.activate()
        let row = try checkpoint("m1")
        try await Task.sleep(for: .seconds(5))
        try check(!row.label.contains("Date changed"), row.label)
        say("ticking in Hub")
        try check(find(row), "the checkpoint's row")
        clear(row)
        row.tap()
        try await Task.sleep(for: .seconds(5))
        let after = try await reminder("Week 4 weigh-in")
        try check(!after.isCompleted, "Hub wrote nothing")
        try check(day(after.dueDateComponents) == day(moved), "Hub wrote nothing: \(day(after.dueDateComponents))")
    }

    /// A money line's reminder and a to-do's, both made to repeat, ticked in Reminders and in Hub.
    ///
    /// The line is November's instalment: it asks for a reminder and is six days overdue in the seed on any day, so
    /// the to-do list has it. The advance tax line used before is a future one with no action, which the list never
    /// holds (TodoList.roadmapActions).
    func testRepeatingRemindersAreLeftAlone() async throws {
        let money = "Repeating money line", todo = "Repeating to-do"
        say("making two repeating reminders")
        // launch() below replaces the running app.
        let made = try repeating(money, url: URL(string: "hub://finance/roadmap/e-emi-nov"))
        _ = try repeating(todo, url: nil)
        app.launchArguments += ["-HubLinkToDo", todo]
        app.launch()
        try openConnections()
        try confined()
        try preview("Reminders")
        let checks = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'connections.row.action.todo-' AND label == 'Check'"))
        try check(find(checks.firstMatch), "the to-do says it is left alone")
        app.buttons["connections.discardPreview"].tap()
        try agree()

        say("ticking both in Reminders")
        for title in [money, todo] {
            let reminder = try await open(title)
            reminder.isCompleted = true
            try store.save(reminder, commit: true)
        }
        // Each rolls on to next month, and Hub moves and ticks nothing.
        var rolled = "-"
        for title in [todo, money] {
            try await eventually("\(title) rolls on") {
                let next = try await self.named(title).first { !$0.isCompleted }
                rolled = self.day(next?.dueDateComponents)
                return next != nil && rolled != made
            }
        }
        app.activate()
        app.openArea("Today")
        try check(!element("today.dates.headline").waitForExistence(timeout: 10), "nothing was taken in")

        say("ticking the money line in Hub")
        // Ticked in Hub: the line closes there and its reminder is not touched.
        app.openArea("Finance")
        try tap("roadmap.card")
        let line = "roadmap.todo.roadmap:e-emi-nov"
        // Only the first five overdue rows are drawn until the rest are asked for.
        if !app.buttons[line].firstMatch.waitForExistence(timeout: 30) { try tap("roadmap.todo.moreOverdue") }
        try tap(line)
        try check(element("linked.check.reminder").waitForExistence(timeout: 30), "the line says why")
        try tap("todo.detail.act")
        try await Task.sleep(for: .seconds(8))
        let after = try await open(money)
        try check(day(after.dueDateComponents) == rolled, "Hub wrote nothing to it: \(day(after.dueDateComponents))")
        try check(after.hasRecurrenceRules, "it still repeats")
    }

    func testTheWholeSeriesTimeIsTakenIntoTheRoutine() async throws {
        try await applied()
        say("moving the whole series outside Hub")
        XCUIDevice.shared.press(.home)
        let next = try await event("Health · Morning walk") { $0.startDate > Date() }
        let start: Date = next.startDate, end: Date = next.endDate
        next.startDate = start.addingTimeInterval(45 * 60)
        next.endDate = end.addingTimeInterval(45 * 60)
        try store.save(next, span: .futureEvents, commit: true)
        app.activate()
        app.openArea("Today")
        let headline = element("today.dates.headline")
        try check(headline.waitForExistence(timeout: 60), "Today says what moved")
        try check(headline.label == "1 date changed in Calendar", headline.label)
        try openConnections()
        try preview("Calendar")
        let series = try action("routine-h2")
        try check(series == "Keep", "no series is replaced: \(series)")
    }

    // MARK: - Steps on screen

    /// Hub's reminders and blocks made in the test containers, after the run has proved that they are the
    /// only ones Hub is connected to.
    private func applied() async throws {
        try openConnections()
        try confined()
        for kind in ["Reminders", "Calendar"] {
            try preview(kind)
            say("applying \(kind)")
            let apply = app.buttons["connections.apply"]
            try check(apply.waitForExistence(timeout: 30), "Apply")
            apply.tap()
            if kind == "Calendar" {
                let confirm = app.buttons["Add Hub’s blocks"].firstMatch
                try check(confirm.waitForExistence(timeout: 30), "the confirmation")
                confirm.tap()
            }
            if !app.buttons["connections.discardPreview"].waitForNonExistence(timeout: 90) {
                try check(false, "\(kind) not applied: \(screenError())")
            }
        }
        say("waiting for what Hub made")
        try await eventually("Hub made its two reminders") { try await self.reminders().count >= 2 }
        try await eventually("Hub made its blocks in the test calendar") { !self.events("Health · Morning walk").isEmpty }
        try agree()
    }

    /// Nothing is written before this: the launch says it is confined to the test's own list and calendar.
    private func confined() throws {
        let only = app.staticTexts["connections.only"].firstMatch
        try check(find(only), "the launch is not confined; nothing is written")
        try check(only.label.contains(Self.title), only.label)
    }

    /// Nothing is written without a preview before this.
    private func agree() throws {
        say("saying yes on Today")
        app.openArea("Today")
        try tap("sync.consent.agree")
        try check(app.buttons["sync.consent.agree"].waitForNonExistence(timeout: 30), "the yes was not taken")
    }

    /// Returns the day it is due.
    private func repeating(_ title: String, url: URL?) throws -> String {
        let reminder = EKReminder(eventStore: store)
        let own = try XCTUnwrap(store.calendars(for: .reminder).first { $0.title == Self.title })
        reminder.calendar = own
        reminder.title = title
        reminder.url = url
        var due = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day],
                                                                   from: Date().addingTimeInterval(7 * 86400))
        due.hour = 9; due.minute = 0
        reminder.dueDateComponents = due
        reminder.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)]
        try store.save(reminder, commit: true)
        return day(due)
    }

    private func open(_ title: String) async throws -> EKReminder {
        try await eventually("\(title), open") { try await self.named(title).contains { !$0.isCompleted } }
        let found = try await named(title).first { !$0.isCompleted }
        return try XCTUnwrap(found, "\(title), open")
    }

    private func say(_ step: String) {
        // "-[EventKitSyncLiveTests testX]"
        print("LIVE \(name.split(separator: " ").last?.dropLast() ?? ""): \(step)")
        // Piped output is buffered, and a runner stopped at its time allowance would take the last lines with it.
        fflush(nil)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls until the element can be tapped. A List (Connections) keeps no element for a row far off screen, so
    /// waiting for one never ends: the calendar preview button after Apply (iPad, 30 Dec 2026). Each drag is 40% of
    /// the window and holds before lifting, so no row is flung past unseen, and the legs grow, so a row is found
    /// above or below. In two columns one scroll view holds both.
    @discardableResult
    private func find(_ element: XCUIElement, timeout: TimeInterval = 30) -> Bool {
        func shows() -> Bool { element.exists && element.isHittable }
        let end = Date().addingTimeInterval(timeout)
        _ = element.waitForExistence(timeout: 5)
        repeat {
            for (way, drags) in [(-1.0, 3), (1, 6), (-1, 9), (1, 12), (-1, 18), (1, 24)] {
                for _ in 0..<drags {
                    if shows() { return true }
                    drag(way * 0.4)
                }
            }
            if shows() { return true }
            _ = element.waitForExistence(timeout: 2)
        } while Date() < end
        return shows()
    }

    /// Moves the page by a fraction of the window's height; negative shows what is further down.
    private func drag(_ fraction: CGFloat) {
        let height = app.windows.firstMatch.frame.height
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: fraction * height)),
                    withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.2)
    }

    /// Out from under the bars, including the Apply bar over the end of the Connections list, which isHittable
    /// does not tell of.
    private func clear(_ element: XCUIElement) {
        app.bringClear(element)
        let bar = app.buttons["connections.discardPreview"]
        for _ in 0..<4 where bar.exists && element.frame.maxY > bar.frame.minY - 8 {
            drag(max(-0.4, (bar.frame.minY - element.frame.maxY - 40) / app.windows.firstMatch.frame.height))
        }
    }

    private func tap(_ identifier: String) throws {
        let button = app.buttons[identifier].firstMatch
        try check(find(button), "\(identifier) cannot be reached")
        clear(button)
        button.tap()
    }

    private func openConnections() throws {
        say("opening Connections")
        app.openArea("Health")
        try tap("health.planApps")
        try tap("health.connections")
        guard app.navigationBars["Connections"].waitForExistence(timeout: 30) else { throw Missing(what: "Connections") }
    }

    private func checkpoint(_ id: String) throws -> XCUIElement {
        say("opening checkpoint \(id)")
        app.openArea("Health")
        try tap("health.sprint")
        let row = element("health.checkpoint.\(id)")
        guard find(row) else { throw Missing(what: "checkpoint \(id)") }
        clear(row)
        return row
    }

    /// Stops the run before any write if the preview is for any list or calendar but the test's own.
    private func preview(_ kind: String) throws {
        say("previewing \(kind)")
        let discard = app.buttons["connections.discardPreview"]
        if discard.exists {
            discard.tap()
            try check(discard.waitForNonExistence(timeout: 30), "the last preview closes")
        }
        try tap(kind == "Reminders" ? "connections.previewReminders" : "connections.previewCalendar")
        // Hub's own access alert can come late, and the preview waits for its answer.
        let end = Date().addingTimeInterval(90)
        repeat { allowIfAsked() } while !discard.exists && Date() < end
        guard discard.exists else { throw Missing(what: "\(kind) preview: \(screenError())") }
        let destination = element("connections.destination")
        try check(find(destination), "the preview's destination")
        guard destination.label.caseInsensitiveCompare("\(kind) preview · \(Self.title)") == .orderedSame else {
            throw Missing(what: "the test's own destination; Hub shows \(destination.label)")
        }
    }

    private func screenError() -> String {
        let error = element("connections.error")
        return find(error, timeout: 0) ? error.label : "no error on the page"
    }

    /// A preview row's action, scrolled to if the list has not drawn it. A row that is not there fails the test.
    private func action(_ id: String) throws -> String {
        let label = element("connections.row.action.\(id)")
        try check(find(label), "no preview row \(id)")
        return label.label
    }

    private func allowIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Only a Reminders or Calendar access alert: on a device any other alert is not this test's to answer.
        // The allow button is found by its identifier ("kTCCServiceReminders-allow-button",
        // "kTCCServiceCalendar-allow-button"): the Reminders alert's button is not labelled "Allow Full Access",
        // which left that alert up on an iPhone until a person tapped it (iOS 27.3, 29 Dec 2026). The alert holds
        // the button twice, one inside the other, hence firstMatch.
        let alert = springboard.alerts.matching(NSPredicate(format: "label CONTAINS[c] 'reminders' OR label CONTAINS[c] 'calendar'")).firstMatch
        guard alert.waitForExistence(timeout: 2) else { return }
        let byIdentifier = alert.buttons.matching(NSPredicate(format: "identifier ENDSWITH 'allow-button'")).firstMatch
        let byLabel = alert.buttons["Allow Full Access"].firstMatch
        if byIdentifier.exists { byIdentifier.tap() } else if byLabel.exists { byLabel.tap() } else {
            print("ACCESS alert buttons: \(alert.buttons.allElementsBoundByIndex.map { "\($0.identifier)|\($0.label)" })")
        }
    }

    // MARK: - The test's own list and calendar, read and written by the runner

    private func access() async throws {
        for type in [EKEntityType.reminder, .event] where EKEventStore.authorizationStatus(for: type) != .fullAccess {
            // iOS shows the alert only for the app in front. On a device the runner was not always there (a second
            // run on an iPhone asked and no alert came in 77 s), so it is brought forward before it asks.
            if let runner = Bundle.main.bundleIdentifier { XCUIApplication(bundleIdentifier: runner).activate() }
            // The request's answer waits for the alert, so it is tapped while the request is open.
            let done: @Sendable (Bool, (any Error)?) -> Void = { granted, error in
                print("ACCESS \(type == .reminder ? "reminders" : "calendar") answered: \(granted) \(String(describing: error))")
            }
            if type == .reminder { store.requestFullAccessToReminders(completion: done) }
            else { store.requestFullAccessToEvents(completion: done) }
            for _ in 0..<30 where EKEventStore.authorizationStatus(for: type) == .notDetermined { allowIfAsked() }
            if EKEventStore.authorizationStatus(for: type) != .fullAccess {
                let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                print("ACCESS \(type == .reminder ? "reminders" : "calendar") status \(EKEventStore.authorizationStatus(for: type).rawValue); alerts on screen: \(springboard.alerts.allElementsBoundByIndex.map(\.label)); runner state \(Bundle.main.bundleIdentifier.map { XCUIApplication(bundleIdentifier: $0).state.rawValue } ?? 99)")
            }
            try check(EKEventStore.authorizationStatus(for: type) == .fullAccess, "full access for the test runner")
        }
        store.reset()
    }

    /// An account may refuse new lists or calendars, so the default one's source is only tried first.
    private func container(_ type: EKEntityType, preferred: EKSource?) throws {
        let iCloud = store.sources.filter { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud") }
        let local = store.sources.filter { $0.sourceType == .local }
        var seen = Set<String>(), refused: [String] = []
        let sources = (([preferred].compactMap { $0 }) + iCloud + local).map(\.sourceIdentifier).filter { seen.insert($0).inserted }
        for identifier in sources {
            guard let source = store.source(withIdentifier: identifier) else { continue }
            let made = EKCalendar(for: type, eventStore: store)
            made.title = Self.title
            made.source = source
            do {
                try store.saveCalendar(made, commit: true)
                return
            } catch {
                refused.append("\(source.title): \(error.localizedDescription)")
                store.reset()
            }
        }
        throw Missing(what: "an account that takes a new \(type == .reminder ? "list" : "calendar"): \(refused)")
    }

    /// Only containers of the test's own name; removing one removes what is in it. Each kind has a store and a time
    /// limit of its own, and says what became of it. False when one could not be removed.
    private func removeContainers() async -> Bool {
        var clean = true
        for type in [EKEntityType.reminder, .event] {
            let kind = type == .reminder ? "reminder list" : "calendar"
            // Without access there is nothing of the test's to remove, and asking EventKit for the lists then waited
            // on the unanswered alert for twenty minutes (iPhone, 29 Dec 2026).
            guard EKEventStore.authorizationStatus(for: type) == .fullAccess else {
                say("no access, no \(kind) looked for")
                continue
            }
            do {
                let count = try await Self.limited(30) {
                    let own = EKEventStore()
                    let found = own.calendars(for: type).filter { $0.title == Self.title }
                    for item in found { try own.removeCalendar(item, commit: true) }
                    return found.count
                }
                say("removed \(count) test \(kind)(s)")
            } catch {
                clean = false
                say("COULD NOT REMOVE the \(kind) '\(Self.title)', remove it by hand: \(error)")
            }
        }
        return clean
    }

    /// An EventKit call blocks its thread and cannot be cancelled, so it runs on a queue of its own and the test
    /// goes on without it after `seconds`.
    nonisolated private static func limited<T: Sendable>(_ seconds: Int,
                                                         _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            DispatchQueue.global(qos: .userInitiated).async { once.finish(Result { try work() }) }
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds)) {
                once.finish(.failure(Missing(what: "EventKit's answer within \(seconds) s")))
            }
        }
    }

    /// A fetch that fails or never answers throws: read as empty, it would pass "not made again".
    private func reminders() async throws -> [EKReminder] {
        store.reset()
        guard let own = store.calendars(for: .reminder).first(where: { $0.title == Self.title }) else { return [] }
        let predicate = store.predicateForReminders(in: [own])
        let ids: [String] = try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            // EventKit answers on its own queue; an isolated closure would trap there.
            let done: @Sendable ([EKReminder]?) -> Void = {
                guard let found = $0 else { return once.finish(.failure(Missing(what: "the test list's reminders"))) }
                once.finish(.success(found.map(\.calendarItemIdentifier)))
            }
            store.fetchReminders(matching: predicate, completion: done)
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(30)) {
                once.finish(.failure(Missing(what: "the test list's reminders within 30 s")))
            }
        }
        return ids.compactMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
    }

    private func named(_ title: String) async throws -> [EKReminder] {
        try await reminders().filter { $0.title == title }
    }

    /// Waited for: what Hub saved need not be in the runner's store at once.
    private func reminder(_ title: String) async throws -> EKReminder {
        try await eventually("\(title) in the test list") { try await !self.named(title).isEmpty }
        let found = try await named(title).first
        return try XCTUnwrap(found, "\(title) in the test list")
    }

    private func event(_ title: String, where wanted: (EKEvent) -> Bool = { _ in true }) async throws -> EKEvent {
        try await eventually("\(title) in the test calendar") { self.events(title).contains(where: wanted) }
        return try XCTUnwrap(events(title).first(where: wanted), "\(title) in the test calendar")
    }

    private func events(_ title: String) -> [EKEvent] {
        store.reset()
        // An empty list of calendars means every calendar to EventKit, so none is never passed.
        guard let own = store.calendars(for: .event).first(where: { $0.title == Self.title }) else { return [] }
        let predicate = store.predicateForEvents(withStart: Date().addingTimeInterval(-60 * 86400),
                                                 end: Date().addingTimeInterval(500 * 86400), calendars: [own])
        return store.events(matching: predicate).filter { $0.title == title }.sorted { $0.startDate < $1.startDate }
    }

    private func shifted(_ parts: DateComponents, days: Int) throws -> DateComponents {
        var moved = parts
        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)))
        let later = try XCTUnwrap(calendar.date(byAdding: .day, value: days, to: date))
        let day = calendar.dateComponents([.year, .month, .day], from: later)
        moved.year = day.year; moved.month = day.month; moved.day = day.day
        moved.weekday = nil; moved.weekOfYear = nil; moved.yearForWeekOfYear = nil
        return moved
    }

    private func day(_ parts: DateComponents?) -> String {
        guard let parts, let year = parts.year, let month = parts.month, let day = parts.day else { return "-" }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private func day(_ date: Date?) -> String {
        date.map { day(Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: $0)) } ?? "-"
    }

    /// The failure is recorded at the caller's line and then thrown, which stops the scenario and leaves the main
    /// actor free for the tear-down.
    private func check(_ passed: Bool, _ what: @autoclosure () -> String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        if passed { return }
        let failure = Failed(what: what())
        XCTFail(failure.what, file: file, line: line)
        throw failure
    }

    /// Bounded by the clock: what one side saves reaches the other when iCloud's daemons get to it.
    private func eventually(_ what: @autoclosure () -> String, within seconds: TimeInterval = 60,
                            file: StaticString = #filePath, line: UInt = #line,
                            _ condition: () async throws -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(500))
        } while Date() < end
        try check(false, "\(what()): not within \(Int(seconds)) s", file: file, line: line)
    }
}

private struct Failed: Error {
    let what: String
}

private struct Missing: Error, CustomStringConvertible {
    let what: String
    var description: String { "missing: \(what)" }
}

/// Resumes a continuation with whichever comes first, the answer or the time limit.
private final class Once<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?

    init(_ continuation: CheckedContinuation<Value, any Error>) { self.continuation = continuation }

    func finish(_ result: Result<Value, any Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
