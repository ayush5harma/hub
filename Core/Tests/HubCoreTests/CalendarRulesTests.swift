import XCTest
@testable import HubCore

/// Which calendars and lists Hub uses is a setting of the plan (30 Dec 2026). A plan saved before the
/// setting keeps the names Hub had built in; a new plan has none.
final class CalendarRulesTests: XCTestCase {
    private typealias Candidate = HubCalendarRules.Candidate
    private let old = HubCalendarRules.beforeSettings
    private let new = HubCalendarRules.generic

    private func calendar(_ id: String, _ title: String, iCloud: Bool = true, writable: Bool = true) -> Candidate {
        Candidate(id: id, title: title, isICloud: iCloud, writable: writable)
    }

    // MARK: which plan is which

    func testAPlanSavedBeforeTheSettingKeepsItsNames() throws {
        let saved = Data(#"{"reminderListID":"","eventCalendarID":"","lastReminderSync":"","lastCalendarSync":"","syncNote":""}"#.utf8)
        let connections = try JSONDecoder().decode(HubConnections.self, from: saved)
        XCTAssertNil(connections.calendarsLeftAlone)
        XCTAssertNil(connections.eventCalendarName)
        XCTAssertNil(connections.reminderListByName)
        XCTAssertEqual(connections.calendarRules, old)
        XCTAssertEqual(old, HubCalendarRules(leftAlone: ["Family"], eventCalendarName: "Calendar", reminderListByName: true))
    }

    /// Ask Hub and Siri added events without Connections ever being opened, so a plan with none is an old one too.
    func testASavedPlanWithNoConnectionsAtAllIsAnOldOne() throws {
        var plan = PlanData.blank(today: "2027-01-05")
        plan.hubConnections = nil
        let read = try PlanData.read(JSONEncoder().encode(plan)).plan
        XCTAssertNil(read.hubConnections)
        XCTAssertEqual(read.calendarRules, old)
    }

    func testANewPlanHasNoNamesAndStillHasNoneAfterSaving() throws {
        let plan = PlanData.blank(today: "2027-01-05")
        XCTAssertEqual(plan.calendarRules, new)
        XCTAssertEqual(new, HubCalendarRules(leftAlone: [], eventCalendarName: "", reminderListByName: false))
        let read = try PlanData.read(JSONEncoder().encode(plan)).plan
        XCTAssertEqual(read.calendarRules, new)
        try PlanValidation.validate(read)
    }

    func testTheTemplatePlanIsANewOne() throws {
        let plan = try PlanData.read(Data(contentsOf: templateProfile.appendingPathComponent("plan/PersonalPlan.json"))).plan
        XCTAssertEqual(plan.calendarRules, new)
    }

    // MARK: the person's choices

    func testChoosingACalendarSendsNewEventsThereToo() {
        var connections = HubConnections()
        connections.chooseEventCalendar("")
        XCTAssertEqual(connections.calendarRules, old, "Automatic is not a choice of calendar")
        connections.chooseEventCalendar("w")
        XCTAssertEqual(connections.eventCalendarID, "w")
        XCTAssertEqual(connections.calendarRules.eventCalendarName, "")
        XCTAssertEqual(connections.calendarRules.leftAlone, ["Family"], "nothing else changes")
        XCTAssertTrue(connections.calendarRules.reminderListByName)
    }

    func testLeavingACalendarAloneAndTakingItBack() {
        var connections = HubConnections()
        connections.leaveAlone("  Example shared  ", true)
        XCTAssertEqual(connections.calendarsLeftAlone, ["Family", "Example shared"])
        connections.leaveAlone("example SHARED", true)
        connections.leaveAlone("   ", true)
        XCTAssertEqual(connections.calendarsLeftAlone, ["Family", "Example shared"], "one of each, never an empty name")
        connections.leaveAlone(" family ", false)
        connections.leaveAlone("Example shared", false)
        XCTAssertEqual(connections.calendarsLeftAlone, [], "written as empty, not as absent")
        XCTAssertEqual(connections.calendarRules.leftAlone, [])
    }

    func testTheOldAssistantRuleShowsOnlyWhenTheChosenCalendarDiffers() {
        var connections = HubConnections()
        connections.eventCalendarID = "w"
        XCTAssertTrue(connections.sendsNewEventsElsewhere(chosenTitle: "Work"))
        XCTAssertFalse(connections.sendsNewEventsElsewhere(chosenTitle: " calendar "))
        XCTAssertFalse(connections.sendsNewEventsElsewhere(chosenTitle: nil), "not loaded: nothing to compare")
        connections.eventCalendarID = ""
        XCTAssertFalse(connections.sendsNewEventsElsewhere(chosenTitle: "Work"))
        var chosen = HubConnections.forNewPlan
        chosen.eventCalendarID = "w"
        XCTAssertFalse(chosen.sendsNewEventsElsewhere(chosenTitle: "Work"))
        connections.eventCalendarID = "w"
        connections.sendNewEventsToTheChosenCalendar()
        XCTAssertFalse(connections.sendsNewEventsElsewhere(chosenTitle: "Work"))
    }

    // MARK: calendars left alone

    func testNamesAreMatchedIgnoringCaseAndOuterSpaces() {
        for title in ["Family", " family ", "FAMILY\n"] { XCTAssertTrue(old.isLeftAlone(title), title) }
        for title in ["Family trips", "Calendar", ""] { XCTAssertFalse(old.isLeftAlone(title), title) }
        XCTAssertFalse(new.isLeftAlone("Family"), "a new plan leaves nothing alone")
        XCTAssertFalse(HubCalendarRules(leftAlone: [""], eventCalendarName: "", reminderListByName: false).isLeftAlone("  "))
    }

    func testThePickerListsWritableCalendarsNotLeftAlone() {
        let all = [calendar("c", "Calendar"), calendar("f", "Family"), calendar("f2", " family "),
                   calendar("w", "Work", iCloud: false), calendar("h", "Holidays", writable: false)]
        XCTAssertEqual(old.destinations(all).map(\.id), ["c", "w"])
        XCTAssertEqual(new.destinations(all).map(\.id), ["c", "f", "f2", "w"])
    }

    // MARK: where Health blocks go

    func testAnOldPlanGoesOnlyToTheICloudCalendarNamedCalendar() throws {
        let all = [calendar("f", "Family"), calendar("local", "Calendar", iCloud: false), calendar("c", "Calendar"),
                   calendar("w", "Work")]
        XCTAssertEqual(try old.destination(all, savedID: "", defaultID: "w")?.id, "c")
        XCTAssertEqual(try old.destination([calendar("c", " calendar ")], savedID: "", defaultID: nil)?.id, "c")
        let noICloud = [calendar("f", "Family"), calendar("local", "Calendar", iCloud: false), calendar("w", "Work")]
        XCTAssertNil(try old.destination(noICloud, savedID: "", defaultID: "w"),
                     "no stand-in: not the default, not another account's Calendar")
        XCTAssertNil(try old.destination([calendar("ro", "Calendar", writable: false)], savedID: "", defaultID: nil))
        XCTAssertThrowsError(try old.destination([calendar("a", "Calendar"), calendar("b", "Calendar")], savedID: "", defaultID: nil)) {
            XCTAssertEqual($0.localizedDescription, "Several iCloud calendars are named Calendar. Choose the intended one in Connections.")
        }
    }

    func testANewPlanGoesToTheDefaultCalendarWithNoneChosen() throws {
        let all = [calendar("c", "Calendar"), calendar("w", "Work", iCloud: false), calendar("h", "Holidays", writable: false)]
        XCTAssertEqual(try new.destination(all, savedID: "", defaultID: "w")?.id, "w")
        XCTAssertNil(try new.destination(all, savedID: "", defaultID: nil), "no default: the person chooses")
        XCTAssertNil(try new.destination(all, savedID: "", defaultID: "h"), "a default that cannot be written")
        let leaving = HubCalendarRules(leftAlone: ["Work"], eventCalendarName: "", reminderListByName: false)
        XCTAssertNil(try leaving.destination(all, savedID: "", defaultID: "w"), "a default that is left alone")
    }

    func testAChosenCalendarIsUsedWhileItIsWritableAndNotLeftAlone() throws {
        let all = [calendar("a", "Calendar"), calendar("b", "Calendar"), calendar("w", "Work", iCloud: false),
                   calendar("f", " Family"), calendar("ro", "Holidays", writable: false)]
        for rules in [old, new] {
            XCTAssertEqual(try rules.destination(all, savedID: "w", defaultID: "a")?.id, "w")
            XCTAssertEqual(try rules.destination(all, savedID: "b", defaultID: "a")?.id, "b")
            XCTAssertThrowsError(try rules.destination(all, savedID: "ro", defaultID: "a"))
            XCTAssertThrowsError(try rules.destination(all, savedID: "gone", defaultID: "a"))
        }
        XCTAssertThrowsError(try old.destination(all, savedID: "f", defaultID: nil)) {
            XCTAssertEqual($0.localizedDescription, "Hub never writes to the Family calendar. Choose Automatic or another calendar.")
        }
        XCTAssertEqual(try new.destination(all, savedID: "f", defaultID: nil)?.id, "f")
    }

    // MARK: where new events from Ask Hub and Siri go

    func testAnOldPlanAddsEventsOnlyToTheICloudCalendarNamedCalendarWhateverIsChosen() throws {
        let all = [calendar("f", "Family"), calendar("x", "Calendar", iCloud: false), calendar("c", "Calendar"), calendar("w", "Work")]
        XCTAssertEqual(try old.newEventCalendar(all, savedID: "w", defaultID: "w").id, "c")
        let refused: [[Candidate]] = [[calendar("f", "Family")], [calendar("x", "Calendar", iCloud: false)],
                                      [calendar("c", "Calendar", writable: false)],
                                      [calendar("a", "Calendar"), calendar("b", "Calendar")]]
        for calendars in refused {
            XCTAssertThrowsError(try old.newEventCalendar(calendars, savedID: "", defaultID: calendars.first?.id))
        }
        XCTAssertThrowsError(try old.newEventCalendar([calendar("w", "Work")], savedID: "", defaultID: "w")) {
            XCTAssertEqual($0.localizedDescription,
                           "Hub adds events only to your iCloud calendar named “Calendar”, and it was not found. Check Settings > Apps > Calendar > Accounts.")
        }
    }

    func testANewPlanAddsEventsToTheChosenCalendarElseTheDefault() throws {
        let all = [calendar("c", "Calendar"), calendar("w", "Work", iCloud: false), calendar("ro", "Holidays", writable: false)]
        XCTAssertEqual(try new.newEventCalendar(all, savedID: "w", defaultID: "c").id, "w")
        XCTAssertEqual(try new.newEventCalendar(all, savedID: "", defaultID: "c").id, "c")
        XCTAssertThrowsError(try new.newEventCalendar(all, savedID: "gone", defaultID: "c"), "no stand-in for a chosen one")
        XCTAssertThrowsError(try new.newEventCalendar(all, savedID: "", defaultID: "ro"))
        XCTAssertThrowsError(try new.newEventCalendar([], savedID: "", defaultID: nil))
    }

    func testTheNamedCalendarLeftAloneIsNotWrittenTo() {
        let rules = HubCalendarRules(leftAlone: ["Calendar"], eventCalendarName: "Calendar", reminderListByName: true)
        let all = [calendar("c", "Calendar")]
        XCTAssertThrowsError(try rules.newEventCalendar(all, savedID: "", defaultID: "c"))
        XCTAssertNil(try rules.destination(all, savedID: "", defaultID: "c"))
    }

    // MARK: the reminder list

    private func list(_ id: String, _ title: String) -> HubCalendarRules.List { HubCalendarRules.List(id: id, title: title) }

    func testAChosenListIsUsedOrRefused() throws {
        let lists = [list("a", "Tasks"), list("m", "Master Plan"), list("h", "Hub Health")]
        for rules in [old, new] {
            XCTAssertEqual(try rules.reminderList(lists, savedID: "a", defaultID: "m"), "a")
            XCTAssertThrowsError(try rules.reminderList(lists, savedID: "gone", defaultID: "a"))
        }
    }

    func testAnOldPlanStillFindsItsListByName() throws {
        XCTAssertEqual(try old.reminderList([list("a", "Tasks"), list("m", "My MASTER plan"), list("h", "Hub Health")],
                                            savedID: "", defaultID: "a"), "m")
        XCTAssertEqual(try old.reminderList([list("a", "Tasks"), list("h", "Hub Health")], savedID: "", defaultID: "a"), "h")
        XCTAssertNil(try old.reminderList([list("a", "Tasks")], savedID: "", defaultID: "a"), "the caller decides, as before")
        XCTAssertThrowsError(try old.reminderList([list("m", "Master Plan"), list("n", "Master plan 2")], savedID: "", defaultID: "m"))
        XCTAssertThrowsError(try old.reminderList([list("h", "Hub Health"), list("i", "Hub Health")], savedID: "", defaultID: "h"))
    }

    func testANewPlanUsesTheDefaultListWhateverTheNames() throws {
        let lists = [list("a", "Tasks"), list("m", "Master Plan"), list("n", "Master plan 2"), list("h", "Hub Health")]
        XCTAssertEqual(try new.reminderList(lists, savedID: "", defaultID: "a"), "a")
        XCTAssertEqual(try new.reminderList(lists, savedID: "", defaultID: nil), "h", "no default: a list Hub made before")
        XCTAssertEqual(try new.reminderList(lists, savedID: "", defaultID: "gone"), "h")
        XCTAssertNil(try new.reminderList([list("m", "Master Plan")], savedID: "", defaultID: nil))
    }

    // MARK: it travels with the plan

    private func customised() -> PlanData {
        var plan = PlanData.blank(today: "2027-01-05")
        plan.hubConnections?.calendarsLeftAlone = ["Example shared"]
        plan.hubConnections?.eventCalendarName = "Example work"
        plan.hubConnections?.reminderListByName = true
        return plan
    }

    func testAnUpdateGroupCanSetAllThree() throws {
        let plan = PlanData.blank(today: "2027-01-05")
        let group = PlanPatchGroup(id: "names", summary: "Example", ops: [
            PlanPatchOp(op: "add", path: "/hubConnections/calendarsLeftAlone", value: .array([.string("Example shared")])),
            PlanPatchOp(op: "add", path: "/hubConnections/eventCalendarName", value: .string("Example work")),
            PlanPatchOp(op: "add", path: "/hubConnections/reminderListByName", value: .bool(true)),
        ])
        let outcome = PlanPatchEngine.apply(groups: [group], to: plan, today: "2027-01-05")
        XCTAssertEqual(outcome.decided.map(\.result), [.applied])
        XCTAssertEqual(outcome.plan.calendarRules, customised().calendarRules)
    }

    func testAnExportedProfileBringsThemBack() throws {
        let scratch = try ScratchProfile(); defer { scratch.remove() }
        let folder = scratch.root.appendingPathComponent("out")
        _ = try ProfileExport(plan: customised(), cards: CardsWorkspace(), today: "2027-01-05").write(to: folder)
        let plan = try XCTUnwrap(ProfileFolder.read(folder).plan)
        XCTAssertEqual(plan.calendarRules, customised().calendarRules)
    }

    /// A restore brings the plan's own file back; only the sync record is the phone's (BackupEngine.keepOwnSync).
    func testSharingRulesKeepThemThroughWritersOfOutsideContent() {
        XCTAssertEqual(customised().keepingSharing(of: PlanData.blank(today: "2027-01-05")).calendarRules, customised().calendarRules)
    }
}
