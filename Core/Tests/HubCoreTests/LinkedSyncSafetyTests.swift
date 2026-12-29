import XCTest
@testable import HubCore

/// What a second review of the sync found it could get wrong (29 Dec 2026), and what no test had held it to.
/// Plain values and invented data; nothing here touches EventKit.
final class LinkedSyncSafetyTests: XCTestCase {
    private typealias Rules = LinkedSync
    private typealias Record = LinkedSync.Record
    private let week4 = LinkedItem(.checkpoint, "week4")
    private let todo = LinkedItem(.todo, "papers")
    private let fee = LinkedItem(.roadmap, "fee")
    private let walk = LinkedItem(.routine, "walk")
    private let today = "2031-03-05"
    private let feeLink = "hub://finance/roadmap/fee"
    private let weekLink = "hub://health/milestone/week4/c1"
    private let blockLink = "hub://health/milestone/week4"
    private let india = TimeZone(identifier: "Asia/Kolkata")!
    private let london = TimeZone(identifier: "Europe/London")!

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.healthWorkspace = HealthWorkspace(cycleID: "c1", startDate: "2031-03-01", durationDays: 100,
            habits: [HealthHabit(id: "walk", title: "Walk", time: "06:30", category: "Movement")],
            milestones: [HealthMilestone(id: "week4", title: "Week 4", dayOffset: 27, time: "07:00")])
        var finance = FinanceWorkspace()
        finance.roadmap = FinanceRoadmap(events: [RoadmapEvent(id: "fee", date: "2031-05-02", title: "Pay the fee",
                                                               amount: 1_000, status: .toConfirm, remind: true)])
        plan.financeWorkspace = finance
        plan.tasks = [JourneyTask(id: "papers", stage: .meeting, title: "Collect papers", detail: "",
                                  dueDate: "2031-06-03", reminderID: "EXT-9")]
        return plan
    }
    private func seen(_ app: LinkedApp, _ item: LinkedItem, _ moment: String?, link: String? = nil, done: Bool? = nil,
                      title: String? = nil, writable: Bool = true, place: String = "list",
                      repeats: Bool = false) -> Rules.Observation {
        .init(key: LinkedKey(app, item),
              found: .init(link: link ?? "\(app.rawValue)-\(item.id)", moment: moment.flatMap(LinkedMoment.init(text:)),
                           done: done, title: title, writable: writable, place: place, repeats: repeats))
    }
    private func pass(_ plan: PlanData, _ observed: [Rules.Observation], mode: AppleSync.Mode = .on) -> Rules.Result {
        Rules.reconcile(plan, observed: observed, today: today, mode: mode)
    }
    private func state(_ plan: PlanData, _ app: LinkedApp, _ item: LinkedItem) -> LinkedState? { plan.linkedState(app, item) }
    private func record(_ id: String, _ url: String = "", _ moment: String = "2031-03-28 07:00", title: String = "Week 4",
                        done: Bool? = false, external: String = "", repeats: Bool = false, detached: Bool = false,
                        zone: String? = nil, place: String = "list") -> Record {
        Record(id: id, externalID: external, url: url, title: title, moment: LinkedMoment(text: moment), done: done,
               repeats: repeats, detached: detached, zone: zone, place: place)
    }
    private func observe(_ plan: PlanData, reminders: [Record]? = [], events: [Record]? = []) -> [Rules.Observation] {
        Rules.observe(plan, reminders: reminders, events: events, today: today) { "₹\(Int($0))" }
    }
    private func inZone<T>(_ zone: TimeZone, _ body: () throws -> T) rethrows -> T {
        try HubCalendar.$pinnedTimeZone.withValue(zone, operation: body)
    }

    // MARK: A repeating reminder or event is never written and never taken in

    func testARepeatingMoneyReminderIsNeitherWrittenNorTakenIn() {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")]).plan
        var ticked = agreed
        ticked.financeWorkspace?.roadmap?.events[0].status = .done
        let observed = observe(ticked, reminders: [record("F", feeLink, "2031-05-02 09:00", title: "Pay the fee · ₹1000",
                                                          external: "reminder-fee", repeats: true)])
        XCTAssertEqual(observed.first { $0.key == LinkedKey(.reminders, fee) }?.found?.repeats, true)
        let result = pass(ticked, observed)
        XCTAssertTrue(result.writes.isEmpty, "a tick on it would roll it to next month")
        XCTAssertNotNil(state(result.plan, .reminders, fee)?.check)
        // Rolled over and open again, with next month's date.
        let rolled = pass(result.plan, [seen(.reminders, fee, "2031-06-02 09:00", done: false, title: "Pay the fee", repeats: true)])
        XCTAssertEqual(rolled.plan.financeWorkspace?.roadmap?.events[0].status, .done, "the line is not reopened")
        XCTAssertEqual(rolled.plan.financeWorkspace?.roadmap?.events[0].date, "2031-05-02", "nor re-dated")
        XCTAssertTrue(rolled.writes.isEmpty)
    }

    func testRepeatingRemindersAndEventsOfEveryKindAreOnlyPointedOut() {
        // The copy a tick leaves behind may carry the identifier too: the repeating one is the one that counts.
        let todoSeen = observe(plan(), reminders: [record("COPY", external: "EXT-9"), record("T", external: "EXT-9", repeats: true)])
        XCTAssertEqual(todoSeen.first { $0.key == LinkedKey(.reminders, todo) }?.found?.repeats, true, "a to-do")
        let checkpoint = observe(plan(), reminders: [record("R", weekLink, repeats: true)])
        XCTAssertEqual(checkpoint.first { $0.key == LinkedKey(.reminders, week4) }?.found?.repeats, true, "a checkpoint")
        // A repeating block is read as its occurrences, all under one identifier.
        let block = observe(plan(), events: [record("V", blockLink, repeats: true),
                                             record("V", blockLink, "2031-04-04 07:00", repeats: true)])
        XCTAssertEqual(block.first { $0.key == LinkedKey(.calendar, week4) }?.found?.repeats, true, "a block")
        for (app, item) in [(LinkedApp.reminders, todo), (.reminders, week4), (.calendar, week4)] {
            let agreed = pass(plan(), [seen(app, item, "2031-03-28 07:00")]).plan
            let moved = pass(agreed, [seen(app, item, "2031-04-09 07:00", done: app == .reminders ? true : nil,
                                           title: "Other", repeats: true)])
            XCTAssertEqual(moved.plan.linkedMoment(item), plan().linkedMoment(item), "\(app) \(item.kind)")
            XCTAssertEqual(moved.plan.linkedDone(item), plan().linkedDone(item), "\(app) \(item.kind)")
            XCTAssertEqual(moved.plan.linkedTitle(item), plan().linkedTitle(item), "\(app) \(item.kind)")
            XCTAssertTrue(moved.writes.isEmpty, "\(app) \(item.kind)")
            XCTAssertEqual(Rules.override(moved.plan, LinkedKey(app, item))?.action, "Check", "\(app) \(item.kind)")
        }
    }

    // MARK: Time zones

    private func agreedInIndia() -> PlanData {
        inZone(india) {
            pass(plan(), observe(plan(), reminders: [record("R", weekLink, zone: india.identifier)],
                                 events: [record("V", blockLink, zone: india.identifier)])).plan
        }
    }

    func testTravellingMovesNothingOnEitherSide() {
        let agreed = agreedInIndia()
        inZone(london) {
            let result = pass(agreed, observe(agreed, reminders: [record("R", weekLink, zone: india.identifier)],
                                              events: [record("V", blockLink, zone: india.identifier)]))
            XCTAssertTrue(result.writes.isEmpty)
            XCTAssertEqual(result.plan.linkedMoment(week4)?.text, "2031-03-28 07:00")
            XCTAssertNil(state(result.plan, .reminders, week4)?.check)
            XCTAssertNil(state(result.plan, .calendar, week4)?.check)
            XCTAssertTrue(result.plan.linkedNotices().isEmpty)
        }
    }

    func testAMoveMadeAbroadComesInAsThePhonesOwnTime() {
        let agreed = agreedInIndia()
        inZone(london) {
            // 14:00 in India is 08:30 in London on 28 March 2031, before the clocks go forward.
            for (app, id, url) in [(LinkedApp.reminders, "R", weekLink), (.calendar, "V", blockLink)] {
                let moved = record(id, url, "2031-03-28 14:00", zone: india.identifier)
                let observed = app == .reminders ? observe(agreed, reminders: [moved], events: nil)
                    : observe(agreed, reminders: nil, events: [moved])
                let result = pass(agreed, observed)
                XCTAssertEqual(result.plan.linkedMoment(week4)?.text, "2031-03-28 08:30", "\(app)")
            }
        }
    }

    func testAChangeMadeAbroadIsWrittenInThePhonesZone() {
        var changed = agreedInIndia()
        changed.healthWorkspace?.milestones[0].time = "09:00"
        inZone(london) {
            let observed = observe(changed, reminders: [record("R", weekLink, zone: india.identifier)],
                                   events: [record("V", blockLink, zone: india.identifier)])
            let result = pass(changed, observed)
            XCTAssertEqual(result.writes.map(\.moment?.text), ["2031-03-28 09:00", "2031-03-28 09:00"])
            var old = DateComponents(year: 2031, month: 3, day: 28, hour: 7, minute: 0, second: 0)
            old.timeZone = india
            let due = Rules.dueComponents(result.writes[0].moment!, replacing: old)
            XCTAssertEqual(due?.hour, 9)
            XCTAssertEqual(due?.timeZone?.identifier, london.identifier, "it rings at nine where the phone is")
            var nine = Calendar(identifier: .gregorian)
            nine.timeZone = london
            let expected = nine.date(from: DateComponents(year: 2031, month: 3, day: 28, hour: 9))
            XCTAssertEqual(due.flatMap(Rules.instant), expected)
            XCTAssertEqual(Rules.eventStart(result.writes[1].moment!, allDay: false), expected)
            // Read back as Hub wrote it, nothing further happens.
            let written = Rules.wrote(result.plan, result.writes, today: today)
            let after = pass(written, observe(written, reminders: [record("R", weekLink, "2031-03-28 09:00", zone: london.identifier)],
                                              events: [record("V", blockLink, "2031-03-28 09:00", zone: london.identifier)]))
            XCTAssertTrue(after.writes.isEmpty)
            XCTAssertNil(state(after.plan, .reminders, week4)?.check)
        }
    }

    func testAnAllDayItemStaysADate() {
        inZone(london) {
            let due = Rules.dueComponents(LinkedMoment(day: "2031-04-02", time: "07:00"),
                                          replacing: DateComponents(year: 2031, month: 3, day: 28))
            XCTAssertEqual(due?.day, 2)
            XCTAssertNil(due?.hour)
            XCTAssertNil(due?.timeZone)
        }
        let agreed = inZone(india) { pass(plan(), observe(plan(), reminders: [record("R", weekLink, "2031-03-28")])).plan }
        inZone(london) {
            let result = pass(agreed, observe(agreed, reminders: [record("R", weekLink, "2031-03-28")]))
            XCTAssertTrue(result.writes.isEmpty)
            XCTAssertNil(state(result.plan, .reminders, week4)?.check)
        }
    }

    // MARK: Removed, or out of sight

    private func looked(_ plan: PlanData, places: Set<String>, stillThere: Bool = false) -> PlanData {
        var observed = observe(plan, reminders: [], events: [])
        var suspected: Set<LinkedKey> = []
        var result = plan
        for _ in 0..<2 {
            let looked = Rules.confirmGone(observed, plan: result, places: places, stillThere: { _ in stillThere },
                                           suspected: suspected)
            suspected = looked.suspected
            result = pass(result, looked.observed).plan
            observed = observe(result, reminders: [], events: [])
        }
        return result
    }

    private func linked() -> PlanData {
        pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00"), seen(.reminders, fee, "2031-05-02 09:00"),
                      seen(.reminders, todo, "2031-06-03", link: "EXT-9"),
                      seen(.calendar, walk, "06:30", link: "c1", place: "cal")]).plan
    }

    func testAnItemWhoseListCannotBeSeenIsNotRemoved() {
        let away = looked(linked(), places: ["another list"])
        for (app, item) in [(LinkedApp.reminders, week4), (.reminders, fee), (.reminders, todo), (.calendar, walk)] {
            XCTAssertNil(state(away, app, item)?.removed, "\(item.kind)")
            XCTAssertEqual(state(away, app, item)?.check?.hasPrefix("Cannot be checked right now"), true, "\(item.kind)")
        }
        XCTAssertEqual(away.linkedMoment(week4), linked().linkedMoment(week4), "nothing else changes")
        let gone = looked(linked(), places: ["list", "cal"])
        for (app, item) in [(LinkedApp.reminders, week4), (.reminders, fee), (.reminders, todo), (.calendar, walk)] {
            XCTAssertEqual(state(gone, app, item)?.removed, today, "\(item.kind)")
        }
    }

    func testOneFoundElsewhereIsNoLongerRemoved() {
        let gone = looked(linked(), places: ["list", "cal"])
        let back = looked(gone, places: ["list", "cal"], stillThere: true)
        XCTAssertNil(state(back, .reminders, week4)?.removed)
        XCTAssertNil(state(back, .calendar, walk)?.removed)
    }

    func testARoutinesSeriesIsLookedForByItsLinkNotItsSprint() {
        let routine = Rules.lookups(linked(), LinkedKey(.calendar, walk))
        XCTAssertEqual(routine.url, "hub://health/routine/walk/c1")
        XCTAssertEqual(routine.identifiers, [], "the sprint's name is not an identifier")
        XCTAssertEqual(Rules.lookups(linked(), LinkedKey(.reminders, week4)).identifiers, ["reminder-week4"])
        XCTAssertEqual(Rules.lookups(linked(), LinkedKey(.reminders, todo)).identifiers, ["EXT-9"])
    }

    func testAddItAgainLooksAgainFirst() {
        let key = LinkedKey(.reminders, week4)
        let gone = looked(linked(), places: ["list", "cal"])
        XCTAssertEqual(Rules.addAgain(gone, key, stillThere: true, places: ["list"]), .backAlready)
        XCTAssertEqual(Rules.addAgain(gone, key, stillThere: false, places: []), .cannotCheck)
        XCTAssertEqual(Rules.addAgain(gone, key, stillThere: false, places: ["list"]), .make)
        XCTAssertEqual(Rules.addAgain(linked(), key, stillThere: false, places: ["list"]), .backAlready, "a pass found it")
        XCTAssertNil(state(Rules.relinked(gone, key), .reminders, week4)?.removed)
    }

    func testAListThatIsGoneForGoodCanBeSaidToBeGone() {
        let key = LinkedKey(.reminders, week4)
        let away = looked(linked(), places: ["another list"])
        XCTAssertEqual(Rules.lines(away, week4).map(\.kind), [.unseen])
        XCTAssertEqual(Rules.addAgain(away, key, stillThere: false, places: ["another list"]), .cannotCheck)
        XCTAssertEqual(Rules.addAgain(away, key, stillThere: false, places: ["another list"], listIsGone: true), .make)
        XCTAssertEqual(Rules.addAgain(away, key, stillThere: true, places: ["another list"], listIsGone: true), .backAlready)
        XCTAssertEqual(Rules.addAgain(linked(), key, stillThere: false, places: ["list"], listIsGone: true), .backAlready,
                       "one that is being seen is not made twice")
    }

    func testOneFoundElsewhereIsRememberedWhereItNowIs() {
        var observed = observe(linked(), reminders: [], events: [])
        observed = Rules.confirmGone(observed, plan: linked(), places: ["list", "cal", "family"], stillThere: { _ in true },
                                     placeOf: { _ in "family" }, suspected: []).observed
        let moved = pass(linked(), observed).plan
        XCTAssertEqual(state(moved, .calendar, walk)?.place, "family")
        let hidden = looked(moved, places: ["list", "cal"])
        XCTAssertNil(state(hidden, .calendar, walk)?.removed, "its calendar is what cannot be seen")
        XCTAssertEqual(state(hidden, .calendar, walk)?.check?.hasPrefix("Cannot be checked right now"), true)
        let back = Rules.relinked(looked(linked(), places: ["list", "cal"]), LinkedKey(.reminders, week4), place: "family")
        XCTAssertEqual(state(back, .reminders, week4)?.place, "family")
    }

    // MARK: After Undo

    private func feeAgreed() -> PlanData {
        pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")]).plan
    }

    func testRenamingAfterUndoDoesNotSendTheUndoneDate() {
        var changed = pass(feeAgreed(), [seen(.reminders, fee, "2031-05-09 09:00", done: false, title: "Pay the fee")]).plan
        changed.undoLinkedChanges()
        changed.financeWorkspace?.roadmap?.events[0].title = "Pay fees"
        let renamed = pass(changed, [seen(.reminders, fee, "2031-05-09 09:00", done: false, title: "Pay the fee")])
        XCTAssertEqual(renamed.writes, [.init(key: LinkedKey(.reminders, fee), title: "Pay fees")])
        let written = Rules.wrote(renamed.plan, renamed.writes, today: today)
        let after = pass(written, [seen(.reminders, fee, "2031-05-09 09:00", done: false, title: "Pay fees")])
        XCTAssertTrue(after.writes.isEmpty, "the undone date still waits in the preview")
        XCTAssertEqual(after.plan.financeWorkspace?.roadmap?.events[0].date, "2031-05-02")
        // A date chosen afterwards goes out, and going back to the undone one later is an edit like any other.
        var chosen = after.plan
        chosen.financeWorkspace?.roadmap?.events[0].date = "2031-05-20"
        let sent = pass(chosen, [seen(.reminders, fee, "2031-05-09 09:00", done: false, title: "Pay fees")])
        XCTAssertEqual(sent.writes.first?.moment?.day, "2031-05-20")
        var again = Rules.wrote(sent.plan, sent.writes, today: today)
        again = pass(again, [seen(.reminders, fee, "2031-05-20 09:00", done: false, title: "Pay fees")]).plan
        again.financeWorkspace?.roadmap?.events[0].date = "2031-05-02"
        let resent = pass(again, [seen(.reminders, fee, "2031-05-20 09:00", done: false, title: "Pay fees")])
        XCTAssertEqual(resent.writes.first?.moment?.day, "2031-05-02")
    }

    func testRenamingAfterUndoDoesNotUntickTheReminder() {
        var changed = pass(feeAgreed(), [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay the fee")]).plan
        changed.undoLinkedChanges()
        changed.financeWorkspace?.roadmap?.events[0].title = "Pay fees"
        let renamed = pass(changed, [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay the fee")])
        XCTAssertEqual(renamed.writes, [.init(key: LinkedKey(.reminders, fee), title: "Pay fees")])
        let written = Rules.wrote(renamed.plan, renamed.writes, today: today)
        let after = pass(written, [seen(.reminders, fee, "2031-05-02 09:00", done: true, title: "Pay fees")])
        XCTAssertTrue(after.writes.isEmpty)
        XCTAssertEqual(after.plan.financeWorkspace?.roadmap?.events[0].status, .toConfirm)
    }

    // MARK: Titles as Apple's apps give them back

    func testATitleWithUntidySpacingIsStillTheSameTitle() {
        let long = String(repeating: "a", count: 250)
        for title in ["Pay  the fee ", long] {
            var mine = plan()
            mine.financeWorkspace?.roadmap?.events[0].title = title
            mine.tasks[0].title = title
            let observed = observe(mine, reminders: [
                record("F", feeLink, "2031-05-02 09:00", title: "\(title) · ₹1000"),
                record("T", "", "2031-06-03", title: title, external: "EXT-9"),
            ])
            let result = pass(mine, observed)
            for item in [fee, todo] {
                XCTAssertNil(state(result.plan, .reminders, item)?.check, "\(item.kind) \(title.count)")
                XCTAssertEqual(result.plan.linkedTitle(item), title, "nothing is renamed")
            }
            XCTAssertTrue(result.writes.isEmpty)
        }
    }

    func testALongOrUntidyTitleIsWrittenAndUndoneAsHubHoldsIt() {
        let long = "Pay  the " + String(repeating: "a", count: 240)
        var renamed = feeAgreed()
        renamed.financeWorkspace?.roadmap?.events[0].title = long
        let result = pass(renamed, [seen(.reminders, fee, "2031-05-02 09:00", done: false, title: "Pay the fee")])
        XCTAssertEqual(result.writes.first?.title, long, "cleaned only to compare, never cut on the way out")
        var mine = plan()
        mine.financeWorkspace?.roadmap?.events[0].title = "Pay  the fee"
        let agreed = pass(mine, [seen(.reminders, fee, "2031-05-02 09:00", title: "Pay the fee")]).plan
        var taken = pass(agreed, [seen(.reminders, fee, "2031-05-02 09:00", title: "Pay rent")]).plan
        taken.undoLinkedChanges()
        XCTAssertEqual(taken.linkedTitle(fee), "Pay  the fee")
    }

    // MARK: The one-time yes, and off

    func testNothingIsWrittenBeforeTheYes() {
        var changed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00")]).plan
        changed.healthWorkspace?.milestones[0].time = "08:00"
        let asking = pass(changed, [seen(.reminders, week4, "2031-03-28 07:00")], mode: .ask)
        XCTAssertTrue(asking.writes.isEmpty)
        XCTAssertEqual(asking.pending, [.init(key: LinkedKey(.reminders, week4), moment: LinkedMoment(text: "2031-03-28 08:00"))])
        XCTAssertEqual(Rules.describe(asking.pending[0], asking.plan),
                       "Week 4 (Reminders): \(Rules.words(LinkedMoment(day: "2031-03-28", time: "08:00")))")
        XCTAssertEqual(pass(changed, [seen(.reminders, week4, "2031-03-28 07:00")]).writes, asking.pending)
        XCTAssertEqual(AppleSync().mode, .ask)
        XCTAssertEqual(AppleSync(agreed: true).mode, .on)
        XCTAssertEqual(AppleSync(automatic: false, agreed: true).mode, .off)
    }

    private func switchedOff(_ plan: PlanData) -> PlanData {
        var next = plan
        var connections = next.hubConnections ?? HubConnections()
        var sync = connections.sync ?? AppleSync()
        sync.automatic = false
        connections.sync = sync
        next.hubConnections = connections
        return next
    }

    func testWithTheSwitchOffADifferenceDoesNotHoldUpThePreview() {
        let key = LinkedKey(.reminders, week4)
        let agreed = switchedOff(pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00")]).plan)
        let moved = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00")], mode: .off)
        XCTAssertNil(Rules.override(moved.plan, key), "Preview offers its own row, as with no syncing at all")
        XCTAssertEqual(Rules.note(moved.plan, key)?.contains("does not change either by itself"), true)
        XCTAssertEqual(Rules.lines(moved.plan, week4).first?.kind, .check, "the item's page still says so")
        // Nothing was ever agreed, as after a restore or an import.
        let never = pass(switchedOff(plan()), [seen(.reminders, week4, "2031-04-02 07:00")], mode: .off)
        XCTAssertNil(Rules.override(never.plan, key))
        XCTAssertEqual(Rules.note(never.plan, key)?.contains("Make them match"), false)
        // One that repeats is never written, so the switch changes nothing for it.
        let repeating = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00", repeats: true)], mode: .off)
        XCTAssertEqual(Rules.override(repeating.plan, key)?.action, "Check")
        XCTAssertNil(Rules.note(repeating.plan, key))
    }

    func testAHeldUpRowSaysHowToSendHubsOwn() {
        let key = LinkedKey(.reminders, week4)
        let never = pass(plan(), [seen(.reminders, week4, "2031-04-02 07:00")]).plan
        XCTAssertEqual(Rules.override(never, key)?.detail.contains("turn off Keep in step automatically"), true)
        XCTAssertNil(Rules.note(never, key), "the row is the check itself")
        let repeating = pass(plan(), [seen(.reminders, week4, "2031-04-02 07:00", repeats: true)]).plan
        XCTAssertEqual(Rules.override(repeating, key)?.detail.contains("turn off"), false)
    }

    func testOffTakesNothingInAndWritesNothingAndSaysWhatDiffers() {
        let agreed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false)]).plan
        let outside = pass(agreed, [seen(.reminders, week4, "2031-04-02 07:00", done: true)], mode: .off)
        XCTAssertEqual(outside.plan.linkedMoment(week4)?.day, "2031-03-28")
        XCTAssertEqual(outside.plan.linkedDone(week4), false)
        XCTAssertTrue(outside.writes.isEmpty && outside.pending.isEmpty)
        XCTAssertNotNil(state(outside.plan, .reminders, week4)?.check)
        var inside = agreed
        inside.healthWorkspace?.milestones[0].time = "08:00"
        let waiting = pass(inside, [seen(.reminders, week4, "2031-03-28 07:00", done: false)], mode: .off)
        XCTAssertNil(state(waiting.plan, .reminders, week4)?.check, "a change made in Hub stays for the preview to offer")
        let missing = pass(agreed, [.init(key: LinkedKey(.reminders, week4), found: nil)], mode: .off)
        XCTAssertNil(state(missing.plan, .reminders, week4)?.removed)
    }

    // MARK: A tick from Reminders

    func testATickFromRemindersIsNamedAndUndone() {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false)]).plan
        let result = pass(agreed, [seen(.reminders, fee, "2031-05-02 09:00", done: true)])
        XCTAssertEqual(result.plan.financeWorkspace?.roadmap?.events[0].status, .done)
        let notices = result.plan.linkedNotices()
        XCTAssertEqual(notices.map(\.kind), [.done])
        XCTAssertEqual(Rules.line(notices[0]), "Marked done in Reminders: Pay the fee. No payment is recorded.")
        XCTAssertEqual(Rules.headline(notices), "1 marked done in Reminders")
        var undone = result.plan
        undone.undoLinkedChanges()
        XCTAssertEqual(undone.financeWorkspace?.roadmap?.events[0].status, .toConfirm, "back to what it was")
        XCTAssertTrue(undone.linkedNotices().isEmpty)
        let next = pass(undone, [seen(.reminders, fee, "2031-05-02 09:00", done: true)])
        XCTAssertTrue(next.writes.isEmpty, "Undo writes nothing")
        XCTAssertEqual(next.plan.financeWorkspace?.roadmap?.events[0].status, .toConfirm, "nor is the tick taken in again")
        let checkpoint = pass(pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false)]).plan,
                              [seen(.reminders, week4, "2031-03-28 07:00", done: true)])
        XCTAssertEqual(checkpoint.plan.linkedNotices().map(Rules.line), ["Marked done in Reminders: Week 4"])
    }

    func testTickThenUntickLeavesAMoneyLineAsItWas() {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", done: false)]).plan
        let ticked = pass(agreed, [seen(.reminders, fee, "2031-05-02 09:00", done: true)]).plan
        let unticked = pass(ticked, [seen(.reminders, fee, "2031-05-02 09:00", done: false)]).plan
        XCTAssertEqual(unticked.financeWorkspace?.roadmap?.events[0].status, .toConfirm)
        XCTAssertTrue(unticked.linkedNotices().isEmpty, "there is nothing left to say")
    }

    // MARK: The preview, the backups and what is read

    func testAChangedAmountIsNotKeptWithTheOldFigure() {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00")]).plan
        let moved = pass(agreed, [seen(.reminders, fee, "2031-05-04 09:00")]).plan
        let key = LinkedKey(.reminders, fee)
        XCTAssertTrue(Rules.keepsOutsideDate(moved, key, holds: "Pay the fee · ₹1000", wanted: "Pay the fee · ₹1000"))
        XCTAssertFalse(Rules.keepsOutsideDate(moved, key, holds: "Pay the fee · ₹1000", wanted: "Pay the fee · ₹1200"))
    }

    func testOnlyTheOldestSyncBackupsGo() {
        let made = (0..<23).map { ("sync-\($0).json", Date(timeIntervalSince1970: Double($0))) }
        let others = [("calendar-old.json", Date(timeIntervalSince1970: 0))]
        XCTAssertEqual(Rules.prunable(made + others).sorted(), ["sync-0.json", "sync-1.json", "sync-2.json"])
        XCTAssertEqual(Rules.prunable(Array(made.prefix(20))), [])
    }

    func testOnlyTheDaysOfLinkedItemsAreReadFromCalendars() throws {
        try inZone(india) {
            let now = try XCTUnwrap(HealthEngine.date(today))
            let window = try XCTUnwrap(Rules.eventWindow(linked(), today: now))
            XCTAssertEqual(HealthEngine.dateString(window.from), "2030-12-05", "ninety days before the earliest")
            XCTAssertEqual(HealthEngine.dateString(window.through), "2031-09-06", "and after the sprint's last day")
            XCTAssertNil(Rules.eventWindow(PlanData(), today: now), "nothing linked to a calendar, nothing read")
        }
    }

    // MARK: Content from outside

    private func with(_ sync: AppleSync?) -> PlanData {
        var result = plan()
        var connections = HubConnections(); connections.sync = sync
        result.hubConnections = connections
        return result
    }

    private let theirs = AppleSync(agreed: true, items: ["reminder/todo/papers": LinkedState(link: "R", when: "2031-06-03")])

    /// An import, a profile import and a reset all take the plan's place through `keepingSharing`.
    func testAFileTakingThePlansPlaceCannotSwitchAutomaticWritingOn() {
        XCTAssertEqual(with(theirs).keepingSharing(of: with(AppleSync(automatic: false))).hubConnections?.sync,
                       AppleSync(automatic: false))
        XCTAssertNil(with(theirs).keepingSharing(of: plan()).hubConnections?.sync, "a new phone has said yes to nothing")
        let mine = AppleSync(agreed: true, items: ["reminder/todo/papers": LinkedState(link: "M")])
        XCTAssertEqual(with(nil).keepingSharing(of: with(mine)).hubConnections?.sync, AppleSync(agreed: true))
        XCTAssertNil(plan().keepingSharing(of: plan()).hubConnections, "nothing to keep adds nothing")
    }

    func testAnUpdateGroupCannotTurnItOnAndKeepsWhatWasAgreed() {
        let mine = AppleSync(automatic: false, items: ["reminder/todo/papers": LinkedState(link: "M")])
        let group = PlanPatchGroup(id: "g", summary: "", ops: [
            PlanPatchOp(op: "remove", path: "/hubConnections/sync/automatic", value: nil),
            PlanPatchOp(op: "add", path: "/hubConnections/sync/agreed", value: .bool(true)),
            PlanPatchOp(op: "replace", path: "/hubConnections/sync/items", value: .object([:]))])
        let outcome = PlanPatchEngine.apply(groups: [group], to: with(mine), today: today)
        XCTAssertEqual(outcome.plan.hubConnections?.sync, mine)
    }

    // MARK: What no test held the rules to

    func testOneMoneyLineWithTwoRemindersIsLeftAlone() {
        let observed = observe(plan(), reminders: [record("A", feeLink), record("B", feeLink)])
        XCTAssertNil(observed.first { $0.key == LinkedKey(.reminders, fee) })
    }

    func testATickIsWrittenOnlyWhereTheItemMayBeWritten() {
        var ticked = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: false)]).plan
        ticked.healthWorkspace?.milestones[0].completed = true
        XCTAssertTrue(pass(ticked, [seen(.reminders, week4, "2031-03-28 07:00", done: false, writable: false)]).writes.isEmpty)
        XCTAssertEqual(pass(ticked, [seen(.reminders, week4, "2031-03-28 07:00", done: false)]).writes.map(\.done), [true])
    }

    func testAFinishedItemIsNotReDated() {
        var finished = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", done: true),
                                     seen(.calendar, week4, "2031-03-28 07:00")]).plan
        finished.healthWorkspace?.milestones[0].completed = true
        let moved = pass(finished, [seen(.reminders, week4, "2031-04-02 07:00", done: true),
                                    seen(.calendar, week4, "2031-03-28 07:00")])
        XCTAssertEqual(moved.plan.linkedMoment(week4)?.day, "2031-03-28")
        XCTAssertTrue(moved.writes.isEmpty)
        finished.healthWorkspace?.milestones[0].dayOffset = 30
        XCTAssertTrue(pass(finished, [seen(.reminders, week4, "2031-03-28 07:00", done: true),
                                      seen(.calendar, week4, "2031-03-28 07:00")]).writes.isEmpty)
    }

    func testACheckpointsTitleIsNeverWritten() {
        var renamed = pass(plan(), [seen(.reminders, week4, "2031-03-28 07:00", title: "Week 4")]).plan
        renamed.healthWorkspace?.milestones[0].title = "Week 4 weigh-in"
        let result = pass(renamed, [seen(.reminders, week4, "2031-03-28 07:00", title: "Week 4")])
        XCTAssertTrue(result.writes.isEmpty)
        XCTAssertEqual(result.plan.linkedTitle(week4), "Week 4 weigh-in")
    }

    func testANewIdentifierForgetsWhatWasAgreed() {
        let agreed = pass(plan(), [seen(.reminders, fee, "2031-05-02 09:00", title: "Pay the fee")]).plan
        let other = pass(agreed, [seen(.reminders, fee, "2031-05-09 09:00", link: "another", title: "Pay the fee")])
        XCTAssertEqual(other.plan.linkedMoment(fee)?.day, "2031-05-02", "its date is not taken for a move")
        XCTAssertNotNil(state(other.plan, .reminders, fee)?.check)
    }
}
