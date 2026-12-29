import Foundation
import Testing
@testable import HubCore

// Ask Hub's contract shapes, the app-side check of a reply, and the section digests. Every name,
// id, number and amount here is invented.

private let today = "2026-11-26"
/// 16:34 India time on `today`, for the digest's Now line.
private let now: Date = {
    var parts = DateComponents()
    parts.year = 2026; parts.month = 11; parts.day = 26; parts.hour = 16; parts.minute = 34
    return HealthEngine.calendar.date(from: parts)!
}()

private func fixturePlan() -> PlanData {
    var plan = PlanData()
    plan.tasks = [
        JourneyTask(id: "todo-bills", stage: .funds, title: "Send the example bills", detail: "", dueDate: "2026-11-28",
                    reminderID: "REM-EXAMPLE-1"),
        JourneyTask(id: "todo-insure", stage: .handover, title: "Insure the example house", detail: "", dueDate: "2026-12-10"),
        JourneyTask(id: "todo-done", stage: .handover, title: "Finished example", detail: "", complete: true, dueDate: "2026-11-01"),
        JourneyTask(id: "todo-retired", stage: .handover, title: "Retired example", detail: "", dueDate: "2026-11-02", retired: true)
    ]
    plan.homeStatus = HomeStatus(
        asOf: "2026-11-20", headline: "Example house under construction, account 123456789012 noted",
        loan: HomeLoanStatus(lender: "Example Bank", scheme: "Example scheme", sanctionedOn: "2026-10-01", sanctionedAmount: 5_000_000,
                             annualRate: 7.5, rateBasis: "Example", tenureMonths: 240, moratoriumMonths: 12, emi: 40_000,
                             firstEMIDate: "2027-11-10",
                             account: HomeLoanAccount(asOf: "2026-10-31", outstanding: 2_000_000, interest: [
                                HomeLoanInterestEntry(id: "int-sep", appliedOn: "2026-09-30", amount: 1_000, paidOn: "2026-10-02"),
                                HomeLoanInterestEntry(id: "int-oct", appliedOn: "2026-10-31", amount: 12_345.5)
                             ])))
    var finance = FinanceWorkspace()
    finance.roadmap = FinanceRoadmap(asOf: today, events: [
        RoadmapEvent(id: "rm-salary", date: "2026-11-30", title: "Example salary", kind: .salary, direction: .inflow, amount: 100_000),
        RoadmapEvent(id: "rm-far", date: "2027-03-01", title: "Far example payment", kind: .bill, direction: .outflow, amount: 5_000),
        RoadmapEvent(id: "rm-done", date: "2026-11-27", title: "Done example", status: .done)
    ])
    plan.financeWorkspace = finance
    plan.healthWorkspace = HealthWorkspace(
        startDate: "2026-11-26", durationDays: 100,
        habits: [HealthHabit(id: "h-walk", title: "Example walk", time: "06:00", weekdays: [], durationMinutes: 45),
                 HealthHabit(id: "h-gym", title: "Example weights", time: "05:30", weekdays: [2, 4], durationMinutes: 60)],
        milestones: [HealthMilestone(id: "m-1", title: "Example check-in", dayOffset: 6, time: "09:00",
                                     reminderID: "REM-HEALTH-1", calendarEventID: "EVT-HEALTH-1")])
    plan.moveIn = MoveInPlan(month: "2027-02", items: [
        MoveInItem(id: "mi-fridge", category: "Kitchen", title: "Example fridge", budgetINR: 30_000),
        MoveInItem(id: "mi-sofa", category: "Living", title: "Example sofa")
    ])
    return plan
}

private func targets() -> HubAssistantTargets { HubAssistantTargets(plan: fixturePlan(), reminders: nil) }

private func validate(_ actions: [HubProposedAction], allowed: [HubActionKind] = HubActionKind.allCases,
                      answer: String = "Example answer.") throws -> HubAssistantResult {
    try HubAssistantValidator.validate(HubAssistantReply(answer: answer, actions: actions), allowed: allowed,
                                       targets: targets(), today: today)
}

@Suite("Ask Hub contract")
struct HubAssistantContractTests {
    /// The card named a calendar called "Calendar" whatever the plan's was (30 Dec 2026).
    @Test("A new event's card names the calendar it will go to")
    func theCardNamesTheCalendar() throws {
        func target(_ connections: HubConnections?, resolved: String? = nil) throws -> String? {
            var plan = fixturePlan()
            plan.hubConnections = connections
            var targets = HubAssistantTargets(plan: plan, reminders: nil)
            targets.eventCalendarTitle = resolved
            let proposal = HubProposedAction(kind: "createEvent", title: "Example", start: "2027-01-05T08:00", end: "2027-01-05T09:00")
            return try HubAssistantValidator.validate(HubAssistantReply(answer: "Example.", actions: [proposal]),
                                                      allowed: [.createEvent], targets: targets, today: today).actions.first?.target
        }
        var picked = HubConnections()
        picked.chooseEventCalendar("w")
        #expect(try target(nil) == "New event ‘Example’ in the calendar ‘Calendar’")
        #expect(try target(picked) == "New event ‘Example’ in the calendar chosen in Connections")
        #expect(try target(.forNewPlan) == "New event ‘Example’ in your default calendar")
        #expect(try target(picked, resolved: "Example work") == "New event ‘Example’ in the calendar ‘Example work’")
    }

    @Test("Everything an action would write is in its preview")
    func thePreviewShowsWhatIsWritten() throws {
        let note = "Line one\nhttps://example.com/pay"
        let result = try validate([
            HubProposedAction(kind: "createReminder", title: "Example", notes: note),
            HubProposedAction(kind: "createEvent", title: "Example", notes: note, start: "2027-01-05T08:00", end: "2027-01-05T09:00"),
            HubProposedAction(kind: "addTodo", title: "Example", notes: note),
            HubProposedAction(kind: "addMoveInItem", itemName: "Lamp", category: "Lights", needs: note)
        ])
        #expect(result.actions.count == 4, "\(result.dropped)")
        for action in result.actions { #expect(action.after.contains(note), "\(action.after)") }
    }

    @Test("Hidden and direction-changing characters are neither shown nor written")
    func hiddenCharacters() throws {
        let hidden = "\u{202E}\u{200B}\u{200D}\u{FEFF}\u{2066}\u{7}\u{E0041}"
        let result = try validate([
            HubProposedAction(kind: "createReminder", why: "Be\(hidden)cause", title: "Pay\(hidden)\nrent \t now",
                              notes: "First\(hidden)\r\n\n\n\n\nLast\u{2028}end"),
            HubProposedAction(kind: "addMoveInItem", itemName: "La\(hidden)mp", category: "Lig\nhts")
        ])
        let reminder = try #require(result.actions.first)
        #expect(reminder.why == "Because")
        #expect(reminder.change == .createReminder(title: "Pay rent now", due: nil, notes: "First\n\nLast\nend"))
        #expect(result.actions.last?.change == .addMoveInItem(itemName: "Lamp", category: "Lig hts", budgetINR: nil, needs: nil))
    }

    private func written(_ title: String) throws -> [Unicode.Scalar] {
        let result = try validate([HubProposedAction(kind: "createReminder", title: title)])
        guard case .createReminder(let saved, _, _) = try #require(result.actions.first).change else { return [] }
        return Array(saved.unicodeScalars)
    }

    @Test("Blank glyphs and variation selectors are removed (2026-12-27)", arguments: [
        "\u{FE0F}", "\u{FE00}", "\u{E0100}", "\u{180B}", "\u{3164}", "\u{115F}", "\u{1160}", "\u{FFA0}", "\u{2800}", "\u{034F}", "\u{17B4}", "\u{17B5}"
    ])
    func blankGlyphs(_ hidden: String) throws {
        #expect(try written("Pay\(hidden) rent") == Array("Pay rent".unicodeScalars))
    }

    @Test("Hindi keeps a joiner that shapes a conjunct, and no other", arguments: [
        "क्\u{200D}ष का बिल", "क्\u{200C}ष का बिल", "महाराष्ट्र की सूर्\u{200D}या"
    ])
    func hindiJoiners(_ title: String) throws {
        #expect(try written(title) == Array(title.unicodeScalars))
    }

    @Test("A joiner that is not between Indic letters goes, in Hindi text too")
    func strayJoiners() throws {
        for (title, saved) in [("\u{200D}दूध\u{200C} लाना\u{200D}", "दूध लाना"), ("दू\u{200B}ध\u{200D}\u{200D}वाला", "दूधवाला"),
                               ("दूध\u{200D}milk", "दूधmilk"), ("।\u{200D}क", "।क")] {
            #expect(try written(title) == Array(saved.unicodeScalars))
        }
    }

    @Test("A request is trimmed and kept to the contract's limits")
    func requestLimits() throws {
        let request = try HubAssistantRequest.make(section: .home, question: "  What is due?  ", today: today,
                                                   context: String(repeating: "x", count: 13_000))
        #expect(request.question == "What is due?")
        #expect(request.context.count == HubAssistantRequest.contextLimit)
        #expect(request.actions == HubAssistantSection.home.allowedActions)
        #expect(throws: HubAssistantError.emptyQuestion) {
            try HubAssistantRequest.make(section: .home, question: " \n", today: today, context: "")
        }
        #expect(throws: HubAssistantError.questionTooLong(2_000)) {
            try HubAssistantRequest.make(section: .home, question: String(repeating: "q", count: 2_001), today: today, context: "")
        }
        #expect(throws: HubAssistantError.invalidToday("2026-02-30")) {
            try HubAssistantRequest.make(section: .home, question: "Hi", today: "2026-02-30", context: "")
        }
    }

    @Test("The request encodes with the contract's field names and wire values")
    func requestEncoding() throws {
        let request = HubAssistantRequest(section: .moveIn, question: "Q", today: today, context: "C",
                                          actions: [.addMoveInItem, .markInterestPaid])
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(object.keys) == ["section", "question", "today", "context", "actions"])
        #expect(object["section"] as? String == "moveIn")
        #expect(object["actions"] as? [String] == ["addMoveInItem", "markInterestPaid"])
    }

    @Test("A reply is read leniently: a bad field or entry costs only itself")
    func lenientReply() throws {
        let json = """
        {"answer":"Example","actions":[
          {"kind":"addMoveInItem","why":"Asked","itemName":"Example lamp","category":"Living","budgetINR":"cheap"},
          "not an action",
          {"kind":"teleport","why":"?"}
        ]}
        """
        let reply = try JSONDecoder().decode(HubAssistantReply.self, from: Data(json.utf8))
        #expect(reply.actions.count == 2)
        #expect(reply.actions[0].itemName == "Example lamp")
        #expect(reply.actions[0].budgetINR == nil)
        #expect(reply.unreadableActions == 1)
        let missing = try JSONDecoder().decode(HubAssistantReply.self, from: Data(#"{"answer":"Only text"}"#.utf8))
        #expect(missing.actions.isEmpty)
        #expect(missing.hubDropped.isEmpty)
    }

    @Test("What the hub dropped is shown with the app's own reasons")
    func hubDropped() throws {
        let json = #"{"answer":"Example","actions":[],"dropped":["unknown kind teleport", " "]}"#
        let reply = try JSONDecoder().decode(HubAssistantReply.self, from: Data(json.utf8))
        #expect(reply.hubDropped == ["unknown kind teleport"])
        let result = try HubAssistantValidator.validate(reply, allowed: HubActionKind.allCases, targets: targets(), today: today)
        #expect(result.dropped == ["Your Hub left out: unknown kind teleport"])
    }

    @Test("Moments are real India-time days with an optional HH:MM",
          arguments: [("2026-11-27", true), ("2026-11-27T09:30", true), ("2026-11-27 09:30", true),
                      ("2026-02-30", false), ("2026-11-27T24:00", false), ("2026-11-27T9:30", false), ("27-11-2026", false), ("", false)])
    func moments(text: String, valid: Bool) {
        #expect((HubAssistantMoment(text) != nil) == valid)
    }

    @Test("A moment reads the same on every device")
    func momentDisplay() throws {
        let moment = try #require(HubAssistantMoment("2026-11-27T09:30"))
        #expect(moment.display == "Fri 27 Nov 2026, 09:30")
        #expect(moment.text == "2026-11-27T09:30")
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: moment.date)
        #expect(parts.hour == 9 && parts.minute == 30)
    }
}

@Suite("Ask Hub validation")
struct HubAssistantValidationTests {
    @Test("A to-do move shows the before and after")
    func rescheduleTodo() throws {
        let result = try validate([HubProposedAction(kind: "rescheduleTodo", why: "You asked\nsecond line", due: "2026-12-04",
                                                     todoID: "todo-insure")])
        let action = try #require(result.actions.first)
        #expect(action.change == .rescheduleTodo(todoID: "todo-insure", due: "2026-12-04"))
        #expect(action.target == "To-do ‘Insure the example house’")
        #expect(action.before == "Due Thu 10 Dec 2026")
        #expect(action.after == "Due Fri 4 Dec 2026")
        #expect(action.why == "You asked")
        #expect(result.dropped.isEmpty)
    }

    @Test("Ids that do not exist are dropped with a reason")
    func unknownIDs() throws {
        let result = try validate([
            HubProposedAction(kind: "completeTodo", todoID: "todo-missing"),
            HubProposedAction(kind: "completeTodo", todoID: "todo-retired"),
            HubProposedAction(kind: "rescheduleReminder", due: "2026-12-01", reminderID: "REM-NOPE"),
            HubProposedAction(kind: "moveEvent", start: "2026-12-01T10:00", end: "2026-12-01T11:00", eventID: "EVT-NOPE"),
            HubProposedAction(kind: "markInterestPaid", interestID: "int-nope", paidOn: today)
        ])
        #expect(result.actions.isEmpty)
        #expect(result.dropped.count == 5)
        #expect(result.dropped[0] == "completeTodo: no to-do has that id.")
    }

    @Test("Linked reminders and checkpoint events are valid targets")
    func linkedTargets() throws {
        let result = try validate([
            HubProposedAction(kind: "rescheduleReminder", due: "2026-12-01T10:00", reminderID: "REM-EXAMPLE-1"),
            HubProposedAction(kind: "appendReminderNote", notes: "Example note", reminderID: "REM-HEALTH-1"),
            HubProposedAction(kind: "moveEvent", start: "2026-12-03T08:00", end: "2026-12-03T09:00", eventID: "EVT-HEALTH-1")
        ])
        #expect(result.actions.count == 3)
        #expect(result.actions[0].before == "Due Sat 28 Nov 2026")
        #expect(result.actions[2].before == "Wed 2 Dec 2026, 09:00")
        #expect(result.actions[2].after == "Thu 3 Dec 2026, 08:00 to 09:00; also moves the checkpoint in Hub")
    }

    @Test("Moving a checkpoint's reminder or event says the checkpoint in Hub moves too")
    func checkpointCards() throws {
        let result = try validate([
            HubProposedAction(kind: "rescheduleReminder", due: "2026-12-05T07:30", reminderID: "REM-HEALTH-1"),
            HubProposedAction(kind: "rescheduleReminder", due: "2026-12-05", reminderID: "REM-EXAMPLE-1")
        ])
        #expect(result.actions.map(\.after) == ["Due Sat 5 Dec 2026, 07:30; also moves the checkpoint in Hub",
                                                "Due Sat 5 Dec 2026, 09:00"])
    }

    @Test("A time today must be later than now; a whole day today is still ahead")
    func timesToday() throws {
        let now = try #require(HubAssistantMoment("2026-11-26T10:00")).date
        let proposed = [
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-11-26T09:00"),
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-11-26T10:00"),
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-11-26T11:00"),
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-11-26"),
            HubProposedAction(kind: "rescheduleReminder", due: "2026-11-26T09:59", reminderID: "REM-HEALTH-1"),
            HubProposedAction(kind: "createEvent", title: "Example", start: "2026-11-26T08:00", end: "2026-11-26T12:00"),
            HubProposedAction(kind: "moveEvent", start: "2026-11-26T10:30", end: "2026-11-26T11:00", eventID: "EVT-HEALTH-1")
        ]
        let result = try HubAssistantValidator.validate(HubAssistantReply(answer: "Example answer.", actions: proposed),
                                                        allowed: HubActionKind.allCases, targets: targets(), today: today, now: now)
        #expect(result.actions.map(\.id) == [2, 3, 6])
        #expect(result.dropped.count == 4)
        #expect(result.dropped.allSatisfy { $0.hasSuffix("is in the past.") }, "\(result.dropped)")
        let dayOnly = try validate(proposed)
        #expect(dayOnly.actions.count == 7, "without now only the day is compared")
    }

    @Test("Unknown kinds and kinds the section does not offer are dropped")
    func kinds() throws {
        let result = try validate([HubProposedAction(kind: "teleport"), HubProposedAction(kind: "markInterestPaid", interestID: "int-oct",
                                                                                          paidOn: today)],
                                  allowed: HubAssistantSection.health.allowedActions)
        #expect(result.actions.isEmpty)
        #expect(result.dropped == ["An action of an unknown kind (teleport) was left out.",
                                   "A markInterestPaid action is not offered here and was left out."])
    }

    @Test("Dates must be real, ahead, and an end after its start")
    func dates() throws {
        let result = try validate([
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-02-30"),
            HubProposedAction(kind: "createReminder", title: "Example", due: "2026-11-01"),
            HubProposedAction(kind: "createEvent", title: "Example", start: "2026-12-01T10:00", end: "2026-12-01T09:00"),
            HubProposedAction(kind: "createEvent", title: "Example", start: "2026-12-01T10:00", end: "2026-12-01"),
            HubProposedAction(kind: "createEvent", title: "Example", start: "2026-12-01", end: "2026-12-01"),
            HubProposedAction(kind: "rescheduleTodo", due: nil, todoID: "todo-insure")
        ])
        #expect(result.actions.map(\.kind) == [.createEvent])
        #expect(result.actions.first?.after == "Tue 1 Dec 2026, all day")
        #expect(result.dropped.count == 5)
    }

    @Test("Amounts must be finite and not negative")
    func amounts() throws {
        let result = try validate([
            HubProposedAction(kind: "addMoveInItem", itemName: "Example rug", category: "Living", budgetINR: -1),
            HubProposedAction(kind: "addMoveInItem", itemName: "Example rug", category: "Living", budgetINR: .nan),
            HubProposedAction(kind: "addMoveInItem", itemName: "Example rug", category: "Living", budgetINR: .infinity),
            HubProposedAction(kind: "addMoveInItem", itemName: "Example rug", category: "Living", budgetINR: 4_500)
        ])
        #expect(result.actions.count == 1)
        #expect(result.actions.first?.after == "Adds ‘Example rug’ under Living, budget ₹4,500")
        #expect(result.dropped.count == 3)
    }

    @Test("Interest is marked paid only once, on a day between applied and today")
    func interest() throws {
        let result = try validate([
            HubProposedAction(kind: "markInterestPaid", interestID: "int-sep", paidOn: today),
            HubProposedAction(kind: "markInterestPaid", interestID: "int-oct", paidOn: "2026-12-01"),
            HubProposedAction(kind: "markInterestPaid", interestID: "int-oct", paidOn: "2026-10-01"),
            HubProposedAction(kind: "markInterestPaid", interestID: "int-oct", paidOn: "2026-11-05")
        ])
        #expect(result.actions.map(\.change) == [.markInterestPaid(interestID: "int-oct", paidOn: "2026-11-05")])
        #expect(result.actions.first?.target == "Loan interest of ₹12,345.50 applied Sat 31 Oct 2026")
        #expect(result.dropped.count == 3)
    }

    @Test("Card numbers of every usual shape are cut to their last four", arguments: [
        ("3782 822463 10005", "••••0005"), ("3056 930902 5904", "••••5904"),
        ("4111  1111  1111  1111", "••••1111"), ("4111.1111.1111.1111", "••••1111")
    ])
    func cardShapes(_ number: String, _ masked: String) {
        #expect(HubAssistantDigest.mask("Card \(number) due") == "Card \(masked) due")
    }

    @Test("At most eight actions are shown")
    func limit() throws {
        let many = (0..<10).map { HubProposedAction(kind: "addTodo", title: "Example \($0)") }
        let result = try validate(many)
        #expect(result.actions.count == 8)
        #expect(result.dropped == ["Only the first 8 actions are shown; 2 more were left out."])
    }

    @Test("An empty answer is refused")
    func emptyAnswer() {
        #expect(throws: HubAssistantError.emptyAnswer) { try validate([], answer: "  ") }
    }

    @Test("Done to-dos and completed reminders are not offered again")
    func alreadyDone() throws {
        let result = try validate([HubProposedAction(kind: "completeTodo", todoID: "todo-done")])
        #expect(result.dropped == ["completeTodo: ‘Finished example’ is already done."])
    }
}

@Suite("Ask Hub digests")
struct HubAssistantDigestTests {
    @Test("Account and card numbers keep only their last 4; dates and amounts stay",
          arguments: [("Account 123456789012 open", "Account ••••9012 open"),
                      ("Card 4111 1111 1111 1234", "Card ••••1234"),
                      ("Card 4111-1111-1111-1234 due", "Card ••••1234 due"),
                      ("Paid on 2026-11-26 and 2026-11-30", "Paid on 2026-11-26 and 2026-11-30"),
                      ("Rs 40,28,536.99 outstanding", "Rs 40,28,536.99 outstanding"),
                      ("XXXX XXXX 0001", "XXXX XXXX 0001")])
    func masking(input: String, expected: String) {
        #expect(HubAssistantDigest.mask(input) == expected)
    }

    @Test("Home names to-dos, linked reminders, unpaid interest and the move-in list")
    func home() {
        let text = HubAssistantDigest.build(.home, plan: fixturePlan(), today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("todoID todo-bills: Send the example bills; due 2026-11-28 (Sat); reminderID REM-EXAMPLE-1"))
        #expect(text.contains("todoID todo-insure"))
        #expect(!text.contains("todo-done") && !text.contains("todo-retired"))
        #expect(text.contains("UNPAID: interestID int-oct, ₹12,345.50 applied 2026-10-31 (Sat)"))
        #expect(text.contains("Example fridge, Example sofa"))
        #expect(text.contains("account ••••9012"))
        #expect(!text.contains("123456789012"))
    }

    @Test("Finance keeps the next 60 days of open roadmap items and card dues with the last 4")
    func finance() {
        var cards = CardsWorkspace()
        cards.profiles = [CardProfile(id: "card-a", productKey: "example", nickname: "Example card", last4: "4321",
                                      statementDay: 10, dueOffsetDays: 20)]
        let text = HubAssistantDigest.build(.finance, plan: fixturePlan(), cards: cards, today: today, now: now,
                                            budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("2026-11-30 (Mon) Example salary: in ₹1,00,000"))
        #expect(!text.contains("Far example payment"))
        #expect(!text.contains("Done example"))
        #expect(text.contains("Example card ending 4321"))
        #expect(text.contains("EMI ₹40,000"))
    }

    @Test("Summary and Finance carry the loan's rate, since when, the last check, the EMI and what is drawn or owed")
    func loanEverywhere() {
        var plan = fixturePlan()
        plan.homeStatus?.loan?.rateChanges = [HomeLoanRateChange(id: "r1", effectiveFrom: "2026-11-01", annualRate: 8.25)]
        plan.homeStatus?.loan?.rateCheckedOn = "2026-11-20"
        plan.homeStatus?.loan?.draws = [HomeDraw(id: "d1", plannedDate: "2026-10-05", amount: 1_200_000, status: .drawn, drawnOn: "2026-10-05"),
                                       HomeDraw(id: "d2", plannedDate: "2026-12-20", amount: 800_000)]
        for section in [HubAssistantSection.summary, .finance, .home] {
            let text = HubAssistantDigest.build(section, plan: plan, today: today, now: now, budget: HubAssistantDigest.hubBudget)
            #expect(text.contains("8.25% a year (sanctioned at 7.5%, 8.25% since 2026-11-01 (Sun))"), "\(section)")
            #expect(text.contains("EMI ₹40,000 from 2027-11-10 (Wed)"), "\(section)")
            #expect(text.contains("Loan rate last checked with the lender on 2026-11-20 (Fri)."), "\(section)")
            #expect(text.contains("outstanding ₹20,00,000"), "\(section)")
            #expect(text.contains("Drawn so far ₹12,00,000 of ₹50,00,000 sanctioned."), "\(section)")
            // The month's interest is the app's one figure (LoanPlan), not a second working of it.
            let month = LoanPlan(loan: plan.homeStatus?.loan, finance: plan.financeWorkspace, today: today).interestThisMonth
            #expect(month?.isBank == false, "the fixture's bank entry is October's")
            #expect(text.contains("This month's loan interest: about \(HubAssistantDigest.rupees(month?.amount.rounded() ?? -1))"),
                    "\(section)")
        }
        plan.homeStatus?.loan?.rateChanges = nil
        let sanctioned = HubAssistantDigest.build(.summary, plan: plan, today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(sanctioned.contains("7.5% a year (the sanction's rate)"))
    }

    /// Draws planned but none drawn make a drawn total of zero, not nil, and the line read "Drawn so far
    /// ₹0 ... about ₹0 a month" (review of 6dca152, Dec 2026): it waits for the first draw.
    @Test("No drawn estimate before the first draw, only the planned draws")
    func noEstimateBeforeADraw() {
        var plan = fixturePlan()
        plan.homeStatus?.loan?.draws = [HomeDraw(id: "d1", plannedDate: "2026-12-20", amount: 800_000)]
        for section in [HubAssistantSection.summary, .finance, .home] {
            let text = HubAssistantDigest.build(section, plan: plan, today: today, now: now, budget: HubAssistantDigest.hubBudget)
            #expect(!text.contains("Drawn so far"), "\(section)")
            #expect(text.contains("- Planned loan draw ₹8,00,000 on 2026-12-20 (Sun)."), "\(section)")
        }
    }

    @Test("Summary keeps every open roadmap item to the end of this month, past its five-item limit")
    func monthEnd() {
        var plan = fixturePlan()
        plan.financeWorkspace?.roadmap?.events = (0..<6).map {
            RoadmapEvent(id: "rm-bill-\($0)", date: "2026-11-27", title: "Example bill \($0)", kind: .bill, direction: .outflow, amount: 100)
        } + [RoadmapEvent(id: "rm-interest", date: "2026-11-30", title: "Example loan interest", kind: .emi, direction: .outflow, amount: 9_000),
             RoadmapEvent(id: "rm-dec", date: "2026-12-05", title: "Example December bill", kind: .bill, direction: .outflow, amount: 200)]
        let text = HubAssistantDigest.build(.summary, plan: plan, today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("2026-11-30 (Mon) Example loan interest: out ₹9,000"), "this month's loan interest stays")
        #expect(text.contains("Example bill 5"))
        #expect(!text.contains("Example December bill"), "past the month, the limit still holds")
    }

    @Test("In December the month's end is the 31st, and January's items still wait behind the limit")
    func decemberMonthEnd() {
        #expect(HubAssistantDigest.monthEnd("2026-12-24") == "2026-12-31")
        #expect(HubAssistantDigest.monthEnd("2026-12-31") == "2026-12-31")
        var plan = fixturePlan()
        plan.financeWorkspace?.roadmap?.events = (0..<6).map {
            RoadmapEvent(id: "rm-bill-\($0)", date: "2026-12-26", title: "Example bill \($0)", kind: .bill, direction: .outflow, amount: 100)
        } + [RoadmapEvent(id: "rm-interest", date: "2026-12-31", title: "Example loan interest", kind: .emi, direction: .outflow, amount: 9_000),
             RoadmapEvent(id: "rm-jan", date: "2027-01-02", title: "Example January bill", kind: .bill, direction: .outflow, amount: 200)]
        let text = HubAssistantDigest.build(.summary, plan: plan, today: "2026-12-24", now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("2026-12-31 (Thu) Example loan interest: out ₹9,000"))
        #expect(text.contains("Example bill 5"))
        #expect(!text.contains("Example January bill"), "the next year's first days are past the month")
    }

    /// The first of a busy month on the on-device limit: the month's items are capped at ten (with the
    /// month's loan item kept past them), and the loan's detail follows the card dues, so neither
    /// pushes out the checkpoints or the card dues (review of c70a372, Dec 2026).
    @Test("Summary on a small limit at the start of a busy month keeps the checkpoints and card dues")
    func busyMonthSummary() {
        var plan = fixturePlan()
        plan.financeWorkspace?.roadmap?.events = (0..<30).map {
            RoadmapEvent(id: "rm-dec-\($0)", date: "2026-12-\(String(format: "%02d", 2 + $0 % 20))", title: "Example December bill \($0)",
                         kind: .bill, direction: .outflow, amount: 1_000)
        } + [RoadmapEvent(id: "rm-interest", date: "2026-12-31", title: "Example loan interest", kind: .emi, direction: .outflow, amount: 9_000)]
        plan.homeStatus?.loan?.rateCheckedOn = "2026-10-20"
        var cards = CardsWorkspace()
        cards.profiles = [CardProfile(id: "card-a", productKey: "example", nickname: "Example card", last4: "4321",
                                      statementDay: 10, dueOffsetDays: 20)]
        let text = HubAssistantDigest.build(.summary, plan: plan, cards: cards, today: "2026-12-01", now: now,
                                            budget: HubAssistantDigest.onDeviceBudget)
        #expect(text.contains("Card payments due:") && text.contains("Example card ending 4321"), "card dues stay")
        #expect(text.contains("Example check-in on 2026-12-02 (Wed)"), "checkpoints stay")
        #expect(text.contains("2026-12-31 (Thu) Example loan interest: out ₹9,000"), "the month's loan item stays past the cap")
        #expect(text.components(separatedBy: "Example December bill").count - 1 == 10, "ten of the month's items")
        #expect(text.contains("Home loan: Example Bank"), "the loan's first line stays ahead")
        // The digest is cut from the end, so the overdue check must sit ahead of the card dues, beside
        // the loan's first line, not among the lines that go first (review of 7385825, Dec 2026).
        let check = "Loan rate last checked with the lender on 2026-10-20 (Tue); a check is due."
        let checkAt = text.range(of: check)?.lowerBound, duesAt = text.range(of: "Card payments due:")?.lowerBound
        #expect(checkAt != nil && duesAt != nil && checkAt! < duesAt!, "the rate check leads the card dues")
    }

    /// The ten-item month cap cut silently on every budget, so a bill late in the month could vanish
    /// with room to spare (review of 7385825, Dec 2026): the hub's budget keeps the whole month, and a
    /// smaller one says how many it left out.
    @Test("Summary keeps the whole month on the hub's budget and names what the cap leaves out below it")
    func monthCapSaysSo() {
        var plan = fixturePlan()
        plan.financeWorkspace?.roadmap?.events = (0..<12).map {
            RoadmapEvent(id: "rm-dec-\($0)", date: "2026-12-\(String(format: "%02d", 2 + $0 * 2))", title: "Example December bill \($0)",
                         kind: .bill, direction: .outflow, amount: 1_000)
        }
        let whole = HubAssistantDigest.build(.summary, plan: plan, today: "2026-12-01", now: now, budget: HubAssistantDigest.hubBudget)
        #expect(whole.components(separatedBy: "Example December bill").count - 1 == 12, "the whole month on the hub's budget")
        #expect(whole.contains("2026-12-24 (Thu) Example December bill 11"))
        #expect(!whole.contains("more open item"))
        let small = HubAssistantDigest.build(.summary, plan: plan, today: "2026-12-01", now: now, budget: HubAssistantDigest.onDeviceBudget)
        #expect(small.components(separatedBy: "Example December bill").count - 1 == 10)
        #expect(small.contains("- +2 more open items this month, not listed to fit."))
    }

    /// A busy roadmap and the Which card ranking on a limit with no room for the ranking: it is left
    /// out whole rather than pushing out card balances and Money to-dos (review of c70a372, Dec 2026).
    @Test("Finance on a small limit keeps every Money to-do id and drops a ranking that does not fit")
    func financeKeepsMoneyTodos() throws {
        var plan = fixturePlan()
        plan.tasks += (0..<4).map { JourneyTask(id: "todo-money-\($0)", stage: $0 % 2 == 0 ? .funds : .sanction,
                                                title: "Example money step \($0)", detail: "", dueDate: "2026-12-0\($0 + 1)") }
        plan.financeWorkspace?.roadmap?.events += (0..<25).map {
            RoadmapEvent(id: "rm-busy-\($0)", date: "2026-12-\(String(format: "%02d", 1 + $0))", title: "Example busy item \($0)",
                         kind: .bill, direction: .outflow, amount: 500)
        }
        let seed = try CardsSeed.bundledExample()
        var cards = CardsWorkspace()
        cards.profiles = seed.profiles
        let catalog = try CardRulesCatalog.bundled()
        // The digest without any ranking, at exactly its own length: nothing else may be left out.
        let bare = HubAssistantDigest.build(.finance, plan: plan, cards: cards, today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(!bare.contains("left out to fit]"))
        let text = HubAssistantDigest.build(.finance, plan: plan, cards: cards, catalog: catalog, today: today, now: now, budget: bare.count)
        for id in ["todo-bills"] + (0..<4).map({ "todo-money-\($0)" }) {
            #expect(text.contains("todoID \(id):"), "Money to-do \(id) is missing")
        }
        #expect(!text.contains("Which card"), "a ranking with no room is left out")
        #expect(text == bare)
    }

    @Test("Finance says what to pay each person whose money is held, after the loan lines and Money to-dos, and only whole")
    func heldMoneyLine() throws {
        var plan = fixturePlan()
        let entry = HeldMoney(id: "held-1", person: "Example Person", accountLabel: "Example savings", principal: 100_000,
                              heldFrom: "2026-11-01", taxRatePercent: 31.2,
                              rateTables: [HeldMoneyRateTable(effectiveFrom: "2026-01-01", slabs: [
                                HeldMoneySlab(upTo: 100_000, ratePercent: 3.65), HeldMoneySlab(upTo: nil, ratePercent: 7.3)])])
        plan.financeWorkspace?.heldMoney = [entry]
        // 1 to 25 November on her money alone (no statement): 10 a day, 250 before tax, 172 after.
        let line = "Held for Example Person: ₹1,00,172 to pay today, of which interest ₹172 after tax (an estimate)."
        let text = HubAssistantDigest.build(.finance, plan: plan, today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains(line))
        let loan = HubAssistantDigest.loanLines(plan, today: today)
        let lastLoanLine = try #require(loan.last)
        let lastLoan = try #require(text.range(of: lastLoanLine))
        let held = try #require(text.range(of: line))
        #expect(held.lowerBound > lastLoan.upperBound)
        let todo = try #require(text.range(of: "todoID todo-bills:"))
        #expect(held.lowerBound > todo.upperBound, "after the Money to-dos")

        // On a budget that only just fits the digest without the line, the line is what gives way, whole:
        // nothing else is left out and no left-out note takes a to-do's room. One more line's room brings it in.
        var without = plan
        without.financeWorkspace?.heldMoney = nil
        let bare = HubAssistantDigest.build(.finance, plan: without, today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(!bare.contains("left out to fit]"))
        let tight = HubAssistantDigest.build(.finance, plan: plan, today: today, now: now, budget: bare.count)
        #expect(tight == bare)
        for loanLine in loan { #expect(tight.contains(loanLine), "\(loanLine) was displaced") }
        let roomy = HubAssistantDigest.build(.finance, plan: plan, today: today, now: now, budget: bare.count + line.count + 1)
        #expect(roomy.contains(line))
    }

    @Test("Finance ranks the cards for each spend as Which card does, top two, and only the best when space is short")
    func whichCard() throws {
        let seed = try CardsSeed.bundledExample()
        var cards = CardsWorkspace()
        cards.profiles = seed.profiles
        let catalog = try CardRulesCatalog.bundled()
        let advice = CardAdvisor.adviseAll(workspace: cards, catalog: catalog, today: today).filter { !$0.best.isEmpty }
        let ranked = try #require(advice.first { $0.best.count == 2 && $0.best.allSatisfy { $0.valuePer100INR != nil } })

        let text = HubAssistantDigest.build(.finance, plan: fixturePlan(), cards: cards, catalog: catalog, today: today, now: now,
                                            budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("Which card for ₹100 of spend today, after caps used this cycle (top two):"))
        let label = ranked.spendType.rawValue.replacingOccurrences(of: "-", with: " ")
        let line = "- \(label): " + ranked.best.map { "\($0.nickname) \(Rupees.text($0.valuePer100INR!))" }.joined(separator: "; ")
        #expect(text.contains(line), "expected \(line)")
        #expect(text.range(of: #"\d{9,}"#, options: .regularExpression) == nil, "no long number survives masking")

        // One character short of the whole digest with two cards a spend: the best card alone then fits.
        let small = HubAssistantDigest.build(.finance, plan: fixturePlan(), cards: cards, catalog: catalog, today: today, now: now,
                                             budget: text.count - 1)
        #expect(small.contains("Which card for ₹100 of spend today, after caps used this cycle (best card only, to fit):"))
        #expect(small.contains("- \(label): \(ranked.best[0].nickname) \(Rupees.text(ranked.best[0].valuePer100INR!))\n")
                || small.hasSuffix("- \(label): \(ranked.best[0].nickname) \(Rupees.text(ranked.best[0].valuePer100INR!))"))
        #expect(!small.contains("left out to fit]"), "the shorter ranking makes the rest fit")
        let none = HubAssistantDigest.build(.finance, plan: fixturePlan(), cards: cards, today: today, now: now,
                                            budget: HubAssistantDigest.hubBudget)
        #expect(!none.contains("Which card"), "without the rules catalog nothing is ranked")
    }

    @Test("Health gives the sprint day, the week's blocks and checkpoints with their ids")
    func health() {
        let text = HubAssistantDigest.build(.health, plan: fixturePlan(), today: "2026-11-30", now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("day 5 of 100"))
        #expect(text.contains("- 05:30 Example weights, 60 min, Mon Wed"))
        #expect(text.contains("- 06:00 Example walk, 45 min, daily"))
        #expect(text.contains("Today's plan: 05:30 Example weights; 06:00 Example walk"))
        #expect(text.contains("Example check-in on 2026-12-02 (Wed) 09:00; reminderID REM-HEALTH-1; eventID EVT-HEALTH-1"))
    }

    @Test("Move-in lists items with status and budget")
    func moveIn() {
        let text = HubAssistantDigest.build(.moveIn, plan: fixturePlan(), today: today, now: now, budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("- Example fridge: toResearch, budget ₹30,000"))
        #expect(text.contains("Kitchen:"))
    }

    @Test("Every digest fits its budget and says what it left out",
          arguments: HubAssistantSection.allCases)
    func budgets(section: HubAssistantSection) {
        var plan = fixturePlan()
        plan.tasks += (0..<200).map { JourneyTask(id: "todo-\($0)", stage: .funds, title: "Example filler task \($0)", detail: "",
                                                  dueDate: "2026-12-15") }
        plan.moveIn?.items += (0..<200).map { MoveInItem(id: "mi-\($0)", category: "Extra", title: "Example filler \($0)") }
        for budget in [HubAssistantDigest.onDeviceBudget, HubAssistantDigest.privateCloudBudget, HubAssistantDigest.hubBudget] {
            let text = HubAssistantDigest.build(section, plan: plan, today: today, now: now, budget: budget)
            #expect(text.count <= budget)
            #expect(text.hasPrefix("Today: Thu 26 Nov 2026 (2026-11-26)"))
            #expect(text.split(separator: "\n").dropFirst().first == "Now: Thu 26 Nov 2026, 16:34", "the time of day, on every digest")
        }
        let small = HubAssistantDigest.build(.home, plan: plan, today: today, now: now, budget: HubAssistantDigest.onDeviceBudget)
        #expect(small.contains("left out to fit]"))
    }

    @Test("The instructions name today, the section and only the allowed actions")
    func instructions() {
        let text = HubAssistantPrompt.instructions(section: .health, today: today, actions: HubAssistantSection.health.allowedActions)
        #expect(text.contains("Thu 26 Nov 2026 (2026-11-26)"))
        #expect(text.contains("Health section"))
        #expect(text.contains("moveEvent {eventID, start, end}"))
        #expect(!text.contains("markInterestPaid"))
        #expect(text.contains("Propose actions only when the owner asked for a change"))
    }
}

@Suite("Ask Hub moves a checkpoint with its reminder or event")
struct HubCheckpointMoveTests {
    private func workspace() -> HealthWorkspace { fixturePlan().healthWorkspace! }

    @Test("A checkpoint counted from the start keeps counting from it, and takes the new time")
    func relative() throws {
        let moved = try #require(HealthEngine.movingMilestone(linkedTo: " REM-HEALTH-1 ", .reminder, to: "2026-12-05", time: "07:30",
                                                              in: workspace()))
        let milestone = moved.workspace.milestones[0]
        #expect(moved.title == "Example check-in")
        #expect(milestone.dayOffset == 9 && milestone.fixedDate == nil && milestone.time == "07:30")
        #expect(HealthEngine.scheduledDate(for: milestone, in: moved.workspace) == "2026-12-05")
        try HealthEngine.validate(moved.workspace)
    }

    @Test("By event id with a whole day, the time stays; a fixed date is replaced")
    func eventAndFixed() throws {
        var start = workspace()
        start.milestones[0].fixedDate = "2026-12-02"
        let moved = try #require(HealthEngine.movingMilestone(linkedTo: "EVT-HEALTH-1", .event, to: "2026-12-10", time: nil, in: start))
        #expect(moved.workspace.milestones[0].fixedDate == "2026-12-10")
        #expect(moved.workspace.milestones[0].time == "09:00")
        #expect(HealthEngine.scheduledDate(for: moved.workspace.milestones[0], in: moved.workspace) == "2026-12-10")
    }

    @Test("A day before the sprint start becomes the fixed date")
    func beforeStart() throws {
        let moved = try #require(HealthEngine.movingMilestone(linkedTo: "REM-HEALTH-1", .reminder, to: "2026-11-20", time: nil,
                                                              in: workspace()))
        #expect(HealthEngine.scheduledDate(for: moved.workspace.milestones[0], in: moved.workspace) == "2026-11-20")
    }

    @Test("Ids no checkpoint links to, or of the other kind, change nothing")
    func unlinked() {
        #expect(HealthEngine.movingMilestone(linkedTo: "REM-EXAMPLE-1", .reminder, to: "2026-12-05", time: nil, in: workspace()) == nil)
        #expect(HealthEngine.movingMilestone(linkedTo: "REM-HEALTH-1", .event, to: "2026-12-05", time: nil, in: workspace()) == nil)
        #expect(HealthEngine.movingMilestone(linkedTo: "REM-HEALTH-1", .reminder, to: "2026-02-30", time: nil, in: workspace()) == nil)
    }
}

/// The preview is what the person agrees to, so each value Apply writes has to be readable on it
/// (2026-12-27: a roadmap item's time and a reminder's default time were saved and not shown).
@Suite("Ask Hub shows every field it writes")
struct HubWrittenFieldTests {
    private func plan() -> PlanData {
        var plan = fixturePlan()
        plan.holdings = [HoldingSnapshot(id: "hold-1", name: "Example fund", value: 1_000, asOf: "2026-11-01", status: .reported, source: "Example")]
        return plan
    }

    private func proposal(_ kind: HubActionKind) -> HubProposedAction {
        let k = kind.rawValue
        let day = "2026-12-04", start = "2026-12-04T08:00", end = "2026-12-04T09:00", note = "Example note"
        return switch kind {
        case .createReminder: HubProposedAction(kind: k, title: "Example call", due: day, notes: note)
        case .rescheduleReminder: HubProposedAction(kind: k, due: day, reminderID: "REM-EXAMPLE-1")
        case .completeReminder: HubProposedAction(kind: k, reminderID: "REM-EXAMPLE-1")
        case .appendReminderNote: HubProposedAction(kind: k, notes: note, reminderID: "REM-EXAMPLE-1")
        case .createEvent: HubProposedAction(kind: k, title: "Example visit", notes: note, start: start, end: end)
        case .moveEvent: HubProposedAction(kind: k, start: start, end: end, eventID: "EVT-HEALTH-1")
        case .addTodo: HubProposedAction(kind: k, title: "Example task", due: "2026-12-04T15:00", notes: note)
        case .rescheduleTodo: HubProposedAction(kind: k, due: day, todoID: "todo-insure")
        case .completeTodo: HubProposedAction(kind: k, todoID: "todo-insure")
        case .addMoveInItem: HubProposedAction(kind: k, itemName: "Example lamp", category: "Lights", budgetINR: 4_500, needs: note)
        case .markInterestPaid: HubProposedAction(kind: k, interestID: "int-oct", paidOn: "2026-11-25")
        case .completeRoadmapItem: HubProposedAction(kind: k, itemID: "rm-salary", doneOn: "2026-11-25")
        case .rescheduleRoadmapItem: HubProposedAction(kind: k, due: "2027-03-05T03:15", itemID: "rm-far")
        case .setRoadmapAmount: HubProposedAction(kind: k, itemID: "rm-far", amountINR: 6_000)
        case .addRoadmapItem:
            HubProposedAction(kind: k, title: "Example fee", due: "2027-01-12T03:15", notes: note, amountINR: 4_000, direction: "out")
        case .setBankBalance: HubProposedAction(kind: k, amountINR: 12_000, asOf: "2026-11-25")
        case .setHoldingValue: HubProposedAction(kind: k, asOf: "2026-11-25", holdingID: "hold-1", valueINR: 2_000)
        case .addHolding: HubProposedAction(kind: k, title: "Example deposit", asOf: "2026-11-25", valueINR: 2_000, access: "locked")
        case .addLoanPrepayment: HubProposedAction(kind: k, due: "2027-02-01", amountINR: 50_000)
        }
    }

    /// The values Apply saves, as a preview words them. Exhaustive, so a new kind has to be listed.
    private func written(_ change: HubActionChange) -> [String] {
        func short(_ day: String) -> String { HubAssistantMoment.shortDay(day, today: today) }
        func long(_ day: String) -> String { HubAssistantMoment.displayDay(day) }
        let bills = "Send the example bills", insure = "Insure the example house"
        let values: [String?] = switch change {
        case .createReminder(let title, let due, let notes): [title, due?.asReminder.display, notes]
        case .rescheduleReminder(_, let due): [bills, due.asReminder.display]
        case .completeReminder: [bills, "Completed"]
        case .appendReminderNote(_, let notes): [bills, notes]
        case .createEvent(let title, let start, let end, let notes): [title, start.display, end.time, notes]
        case .moveEvent(_, let start, let end): ["Example check-in", start.display, end.time]
        case .addTodo(let title, let due, let notes): [title, due.map(long), notes]
        case .rescheduleTodo(_, let due): [insure, long(due)]
        case .completeTodo: [insure, "Done"]
        case .addMoveInItem(let name, let category, let budget, let needs): [name, category, budget.map(Rupees.text), needs]
        case .markInterestPaid(_, let paidOn): ["Paid", long(paidOn)]
        case .completeRoadmapItem(_, let doneOn): ["Example salary", "done", doneOn.map(short)]
        case .rescheduleRoadmapItem(_, let date, let time): ["Far example payment", short(date), time]
        case .setRoadmapAmount(_, let amount): ["Far example payment", Rupees.text(amount)]
        case .addRoadmapItem(let title, let date, let time, let direction, let amount, let notes):
            [title, short(date), time, amount.map(Rupees.text), direction == .outflow ? " out" : nil, notes]
        case .setBankBalance(let amount, let asOf): ["Bank balance", Rupees.text(amount), short(asOf)]
        case .setHoldingValue(_, let value, let asOf): ["Example fund", Rupees.text(value), short(asOf)]
        case .addHolding(let title, let value, let asOf, let access):
            [title, Rupees.text(value), short(asOf), access == .locked ? "locked" : nil]
        case .addLoanPrepayment(let date, let amount): [short(date), Rupees.text(amount)]
        }
        return values.compactMap { $0 }
    }

    @Test(arguments: HubActionKind.allCases)
    func everyWrittenFieldIsShown(_ kind: HubActionKind) throws {
        let result = try HubAssistantValidator.validate(
            HubAssistantReply(answer: "Example answer.", actions: [proposal(kind)]), allowed: HubActionKind.allCases,
            targets: HubAssistantTargets(plan: plan(), reminders: nil), today: today)
        let action = try #require(result.actions.first, "\(result.dropped)")
        #expect(action.kind == kind)
        let shown = action.target + "\n" + action.after
        for value in written(action.change) {
            #expect(shown.contains(value), "\(kind): ‘\(value)’ is written and not shown in ‘\(shown)’")
        }
    }
}
