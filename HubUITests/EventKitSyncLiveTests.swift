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
@MainActor final class EventKitSyncLiveTests: XCTestCase {
    private static let name = "Hub test (safe to delete)"

    private var store: EKEventStore!
    private var app: XCUIApplication!
    private var list: EKCalendar!
    private var calendar: EKCalendar!

    override func setUp() async throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        #if targetEnvironment(simulator)
        try XCTSkipUnless(environment["HUB_EVENTKIT_LIVE"] == "1", "Set TEST_RUNNER_HUB_EVENTKIT_LIVE=1.")
        #else
        try XCTSkipUnless(environment["HUB_EVENTKIT_LIVE_DEVICE"] == "1", "Set TEST_RUNNER_HUB_EVENTKIT_LIVE_DEVICE=1.")
        #endif
        store = EKEventStore()
        try await access()
        // Containers of this name left by a run that was killed.
        try removeContainers()
        list = try container(.reminder, source: store.defaultCalendarForNewReminders()?.source)
        calendar = try container(.event, source: store.defaultCalendarForNewEvents?.source)
        app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubCardsStubBridge", "-HubScheduleOnly", Self.name]
        app.launch()
    }

    override func tearDown() async throws {
        guard store != nil else { return }
        app?.terminate()
        // Without access there is nothing of the test's to remove, and asking EventKit for the lists then waited
        // on the unanswered alert for twenty minutes (iPhone, 29 Dec 2026).
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        try removeContainers()
    }

    // MARK: - Scenarios

    func testAMoveOutsideShowsInHubAndCanBeUndone() async throws {
        try await applied()
        XCUIDevice.shared.press(.home)
        let reminder = try await reminder("Week 4 weigh-in")
        let block = try XCTUnwrap(events("Health checkpoint · Day 50 review").first)
        let reminderDay = try shifted(try XCTUnwrap(reminder.dueDateComponents), days: 2)
        reminder.dueDateComponents = reminderDay
        reminder.startDateComponents = nil
        try store.save(reminder, commit: true)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 3, to: block.startDate))
        block.endDate = start.addingTimeInterval(block.endDate.timeIntervalSince(block.startDate))
        block.startDate = start
        try store.save(block, span: .thisEvent, commit: true)
        app.activate()

        app.openArea("Today")
        let headline = element("today.dates.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 60))
        XCTAssertEqual(headline.label, "2 dates changed in Reminders and Calendar")
        // Each item's other side follows without a preview.
        try await eventually("the weigh-in block follows its reminder") {
            self.day(self.events("Health checkpoint · Week 4 weigh-in").first?.startDate) == self.day(reminderDay)
        }
        try await eventually("the review reminder follows its block") {
            let now = try await self.reminder("Day 50 review")
            return self.day(now.dueDateComponents) == self.day(start)
        }
        try openConnections()
        for (kind, ids) in [("Reminders", ["m1", "m3"]), ("Calendar", ["event-m1", "event-m3"])] {
            try preview(kind)
            for id in ids {
                XCTAssertFalse(["Create", "Update", "Remove", "Complete"].contains(action(id)), "\(id): \(action(id))")
            }
            app.buttons["connections.discardPreview"].tap()
        }

        app.openArea("Today")
        tap("today.dates.undo")
        XCTAssertTrue(headline.waitForNonExistence(timeout: 30))
        try openConnections()
        try preview("Reminders")
        XCTAssertEqual(action("m1"), "Update", "the undone date waits for Apply")
        let held = try await self.reminder("Week 4 weigh-in")
        XCTAssertEqual(day(held.dueDateComponents), day(reminderDay), "Undo writes nothing")
    }

    func testAChangeInHubGoesOutWithoutAPreview() async throws {
        try await applied()
        let before = try await reminder("Week 4 weigh-in")
        let was = day(before.dueDateComponents)
        let wanted = day(try shifted(try XCTUnwrap(before.dueDateComponents), days: 5))
        app.openArea("Health")
        tap("health.edit")
        tap("health.edit.checkpoint.m1")
        let field = element("health.checkpoint.day")
        XCTAssertTrue(app.reveal(field))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let old = (field.value as? String) ?? ""
        let number = try XCTUnwrap(Int(old.filter(\.isNumber)), "the day field reads '\(old)'")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "\(number + 5)")
        tap("health.checkpoint.save")
        try await eventually("the reminder moved from \(was) to \(wanted)") {
            let now = try await self.reminder("Week 4 weigh-in")
            return self.day(now.dueDateComponents) == wanted
        }
        try await eventually("the block moved with it") {
            self.day(self.events("Health checkpoint · Week 4 weigh-in").first?.startDate) == wanted
        }
        // A later pass whose read had not caught up put the old date back: both sides are looked at again.
        try await Task.sleep(for: .seconds(10))
        let settled = try await reminder("Week 4 weigh-in")
        XCTAssertEqual(day(settled.dueDateComponents), wanted)
        XCTAssertEqual(day(events("Health checkpoint · Week 4 weigh-in").first?.startDate), wanted)
        app.openArea("Today")
        XCTAssertFalse(element("today.dates.headline").exists, "Hub took nothing back in")
    }

    func testUndoingATickUnticksTheReminder() async throws {
        try await applied()
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Day 50 review")
        outside.isCompleted = true
        try store.save(outside, commit: true)
        app.activate()
        app.openArea("Today")
        XCTAssertTrue(element("today.dates.headline").waitForExistence(timeout: 60))
        tap("today.dates.undo")
        try await eventually("the reminder is open again") {
            let now = try await self.reminder("Day 50 review")
            return !now.isCompleted
        }
        XCTAssertTrue(element("today.undone.line.0").waitForExistence(timeout: 30))
        XCTAssertTrue(element("today.undone.line.0").label.contains("open again in Reminders"), element("today.undone.line.0").label)
    }

    func testTicksGoBothWays() async throws {
        try await applied()
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Day 50 review")
        outside.isCompleted = true
        try store.save(outside, commit: true)
        app.activate()
        let row = try checkpoint("m3")
        try await eventually("Hub records it") { row.value as? String == "Recorded" }
        row.tap()
        try await eventually("and the reminder is open again") {
            let now = try await self.reminder("Day 50 review")
            return !now.isCompleted
        }
    }

    func testDeletedOutsideIsMarkedAndNotMadeAgain() async throws {
        try await applied()
        XCUIDevice.shared.press(.home)
        try store.remove(try await reminder("Week 4 weigh-in"), commit: true)
        app.activate()
        let row = try checkpoint("m1")
        // Two looks half a minute apart are needed before it is called removed.
        try await eventually("Hub marks it", within: 90) { row.label.contains("Removed in Reminders on ") }
        try openConnections()
        try preview("Reminders")
        XCTAssertEqual(action("m1"), "Removed")
        var named = await reminders().filter { $0.title == "Week 4 weigh-in" }
        XCTAssertEqual(named.count, 0, "not made again on its own")
        tap("connections.addAgain.m1")
        try await eventually("made again on the tap") {
            await self.reminders().filter { $0.title == "Week 4 weigh-in" }.count == 1
        }
        named = await reminders().filter { $0.title == "Week 4 weigh-in" }
        XCTAssertEqual(named.count, 1)
    }

    func testSwitchedOffNothingHappensByItself() async throws {
        try await applied()
        try openConnections()
        let toggle = app.switches["connections.autoSync"].firstMatch
        XCTAssertTrue(app.reveal(toggle))
        app.bringClear(toggle)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        XCUIDevice.shared.press(.home)
        let outside = try await reminder("Week 4 weigh-in")
        let moved = try shifted(try XCTUnwrap(outside.dueDateComponents), days: 2)
        outside.dueDateComponents = moved
        outside.startDateComponents = nil
        try store.save(outside, commit: true)
        app.activate()
        let row = try checkpoint("m1")
        try await Task.sleep(for: .seconds(5))
        XCTAssertFalse(row.label.contains("Date changed"), row.label)
        row.tap()
        try await Task.sleep(for: .seconds(5))
        let after = try await reminder("Week 4 weigh-in")
        XCTAssertFalse(after.isCompleted, "Hub wrote nothing")
        XCTAssertEqual(day(after.dueDateComponents), day(moved))
    }

    /// A money line's reminder and a to-do's, both made to repeat, ticked in Reminders and in Hub.
    func testRepeatingRemindersAreLeftAlone() async throws {
        app.terminate()
        _ = try repeating("Repeating money line", url: URL(string: "hub://finance/roadmap/e-tax-dec"))
        _ = try repeating("Repeating to-do", url: nil)
        app.launchArguments += ["-HubLinkToDo", "Repeating to-do"]
        app.launch()
        try openConnections()
        XCTAssertTrue(app.reveal(element("connections.only")), "the launch is not confined")
        try preview("Reminders")
        let checks = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'connections.row.action.todo-' AND label == 'Check'"))
        XCTAssertTrue(app.reveal(checks.firstMatch), "the to-do says it is left alone")
        app.buttons["connections.discardPreview"].tap()
        agree()

        // Ticked in Reminders: each rolls on to next month, and Hub moves and ticks nothing.
        for title in ["Repeating money line", "Repeating to-do"] {
            let reminder = try await open(title)
            reminder.isCompleted = true
            try store.save(reminder, commit: true)
        }
        let rolled = day(try await open("Repeating money line").dueDateComponents)
        app.activate()
        app.openArea("Today")
        XCTAssertFalse(element("today.dates.headline").waitForExistence(timeout: 10), "nothing was taken in")

        // Ticked in Hub: the line closes there and its reminder is not touched.
        app.openArea("Finance")
        tap("roadmap.card")
        tap("roadmap.todo.roadmap:e-tax-dec")
        XCTAssertTrue(element("linked.check.reminder").waitForExistence(timeout: 30), "the line says why")
        tap("todo.detail.act")
        try await Task.sleep(for: .seconds(8))
        let after = try await open("Repeating money line")
        XCTAssertEqual(day(after.dueDateComponents), rolled, "Hub wrote nothing to it")
        XCTAssertTrue(after.hasRecurrenceRules)
    }

    func testTheWholeSeriesTimeIsTakenIntoTheRoutine() async throws {
        try await applied()
        XCUIDevice.shared.press(.home)
        let next = try XCTUnwrap(events("Health · Morning walk").first { $0.startDate > Date() })
        next.startDate = next.startDate.addingTimeInterval(45 * 60)
        next.endDate = next.endDate.addingTimeInterval(45 * 60)
        try store.save(next, span: .futureEvents, commit: true)
        app.activate()
        app.openArea("Today")
        let headline = element("today.dates.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 60))
        XCTAssertEqual(headline.label, "1 date changed in Calendar")
        try openConnections()
        try preview("Calendar")
        XCTAssertEqual(action("routine-h2"), "Keep", "no series is replaced")
    }

    // MARK: - Steps on screen

    /// Hub's reminders and blocks made in the test containers, after the run has proved that they are the
    /// only ones Hub is connected to.
    private func applied() async throws {
        try openConnections()
        XCTAssertTrue(app.reveal(element("connections.only")), "the launch is not confined; nothing is written")
        for kind in ["Reminders", "Calendar"] {
            try preview(kind)
            let apply = app.buttons["connections.apply"]
            XCTAssertTrue(apply.waitForExistence(timeout: 30))
            apply.tap()
            if kind == "Calendar" {
                let confirm = app.buttons["Add Hub’s blocks"].firstMatch
                XCTAssertTrue(confirm.waitForExistence(timeout: 30))
                confirm.tap()
            }
            XCTAssertTrue(app.buttons["connections.discardPreview"].waitForNonExistence(timeout: 90), "\(kind) applied")
        }
        try await eventually("Hub made its two reminders") { await self.reminders().count >= 2 }
        XCTAssertFalse(events("Health · Morning walk").isEmpty, "Hub made its blocks in the test calendar")
        agree()
    }

    /// Nothing is written without a preview before this.
    private func agree() {
        app.openArea("Today")
        tap("sync.consent.agree")
        XCTAssertTrue(app.buttons["sync.consent.agree"].waitForNonExistence(timeout: 30))
    }

    private func repeating(_ title: String, url: URL?) throws -> EKReminder {
        let reminder = EKReminder(eventStore: store)
        let own = try XCTUnwrap(store.calendars(for: .reminder).first { $0.title == Self.name })
        reminder.calendar = own
        reminder.title = title
        reminder.url = url
        var due = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day],
                                                                   from: Date().addingTimeInterval(7 * 86400))
        due.hour = 9; due.minute = 0
        reminder.dueDateComponents = due
        reminder.recurrenceRules = [EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)]
        try store.save(reminder, commit: true)
        return reminder
    }

    private func open(_ title: String) async throws -> EKReminder {
        let found = await reminders().filter { $0.title == title && !$0.isCompleted }
        return try XCTUnwrap(found.first, "\(title), open")
    }

    private struct Missing: Error { let what: String }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ identifier: String) {
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), identifier)
        XCTAssertTrue(app.reveal(button), "\(identifier) cannot be reached")
        app.bringClear(button)
        button.tap()
    }

    private func openConnections() throws {
        app.openArea("Health")
        tap("health.planApps")
        tap("health.connections")
        guard app.navigationBars["Connections"].waitForExistence(timeout: 30) else { throw Missing(what: "Connections") }
    }

    private func checkpoint(_ id: String) throws -> XCUIElement {
        app.openArea("Health")
        tap("health.sprint")
        let row = element("health.checkpoint.\(id)")
        guard app.reveal(row) else { throw Missing(what: "checkpoint \(id)") }
        app.bringClear(row)
        return row
    }

    /// Stops the run before any write if the preview is for any list or calendar but the test's own.
    private func preview(_ kind: String) throws {
        let discard = app.buttons["connections.discardPreview"]
        if discard.exists {
            discard.tap()
            XCTAssertTrue(discard.waitForNonExistence(timeout: 30))
        }
        tap(kind == "Reminders" ? "connections.previewReminders" : "connections.previewCalendar")
        allowIfAsked()
        guard discard.waitForExistence(timeout: 90) else { throw Missing(what: "\(kind) preview") }
        let destination = element("connections.destination")
        XCTAssertTrue(app.reveal(destination), "the preview's destination")
        guard destination.label.caseInsensitiveCompare("\(kind) preview · \(Self.name)") == .orderedSame else {
            throw Missing(what: "the test's own destination; Hub shows \(destination.label)")
        }
    }

    /// A preview row's action, scrolled to if the list has not drawn it.
    private func action(_ id: String) -> String {
        let label = element("connections.row.action.\(id)")
        return app.reveal(label) ? label.label : "(no row)"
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
            XCTAssertEqual(EKEventStore.authorizationStatus(for: type), .fullAccess, "full access for the test runner")
        }
        store.reset()
    }

    private func container(_ type: EKEntityType, source: EKSource?) throws -> EKCalendar {
        let made = EKCalendar(for: type, eventStore: store)
        made.title = Self.name
        made.source = try XCTUnwrap(source ?? store.sources.first { $0.sourceType == .local })
        try store.saveCalendar(made, commit: true)
        return made
    }

    /// Only containers of the test's own name; removing one removes what is in it.
    private func removeContainers() throws {
        store.reset()
        for type in [EKEntityType.reminder, .event] {
            for item in store.calendars(for: type) where item.title == Self.name {
                try store.removeCalendar(item, commit: true)
            }
        }
    }

    private func reminders() async -> [EKReminder] {
        store.reset()
        guard let own = store.calendars(for: .reminder).first(where: { $0.title == Self.name }) else { return [] }
        let predicate = store.predicateForReminders(in: [own])
        let ids: [String] = await withCheckedContinuation { continuation in
            // EventKit answers on its own queue; an isolated closure would trap there.
            let done: @Sendable ([EKReminder]?) -> Void = { continuation.resume(returning: ($0 ?? []).map(\.calendarItemIdentifier)) }
            store.fetchReminders(matching: predicate, completion: done)
        }
        return ids.compactMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
    }

    private func reminder(_ title: String) async throws -> EKReminder {
        let found = await reminders().filter { $0.title == title }
        return try XCTUnwrap(found.first, "\(title) in the test list")
    }

    private func events(_ title: String) -> [EKEvent] {
        store.reset()
        // An empty list of calendars means every calendar to EventKit, so none is never passed.
        guard let own = store.calendars(for: .event).first(where: { $0.title == Self.name }) else { return [] }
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

    private func eventually(_ what: String, within seconds: Int = 30, _ condition: () async throws -> Bool) async throws {
        for _ in 0..<(seconds * 2) {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail(what)
    }
}
