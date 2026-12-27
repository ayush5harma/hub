import Foundation
import Testing
@testable import HubCore

// "Update with AI" on the Finance pages: the eight roadmap, bank, holding and loan kinds, what refuses
// each, what each writes, undo, the request and its context. Every name, id and amount is invented.

private let today = "2026-12-26"

private func fixturePlan() -> PlanData {
    var plan = PlanData()
    var finance = FinanceWorkspace()
    finance.bankCash = 300_000
    finance.asOf = "2026-12-01"
    finance.cardDues = 4_000
    finance.roadmap = FinanceRoadmap(
        asOf: "2026-12-01", openingBalance: RoadmapBalance(amount: 300_000, asOf: "2026-12-01", source: "You entered"),
        events: [
            RoadmapEvent(id: "rm-premium", date: "2027-01-05", title: "Insurance premium", kind: .insurance,
                         direction: .outflow, amount: 12_000),
            RoadmapEvent(id: "rm-late", date: "2026-12-10", title: "Example water bill", direction: .outflow, amount: 900),
            RoadmapEvent(id: "rm-unpriced", date: "2027-01-20", title: "Example advance tax", kind: .tax, direction: .outflow),
            RoadmapEvent(id: "rm-done", date: "2026-12-02", title: "Done example", status: .done),
            RoadmapEvent(id: "rm-far", date: "2027-06-01", title: "Far example payment", direction: .outflow, amount: 5_000),
            RoadmapEvent(id: "rm-prepay", date: "2027-05-01", title: "Loan prepayment", kind: .prepayment,
                         direction: .outflow, amount: 50_000)
        ])
    plan.financeWorkspace = finance
    plan.holdings = [
        HoldingSnapshot(id: "h-fund", name: "Example Midcap", value: 314_373, invested: 250_000, asOf: "2026-11-30",
                        status: .providerSnapshot, source: "Example statement", note: "Keep", access: .anytime,
                        plannedUse: "House"),
        HoldingSnapshot(id: "h-account", name: "Example folio 123456789012", value: 1_000, asOf: "", status: .reported,
                        source: "Example note")
    ]
    plan.homeStatus = HomeStatus(
        asOf: "2026-12-01", headline: "Example house",
        loan: HomeLoanStatus(lender: "Example Bank", scheme: "Example", sanctionedOn: "2026-10-01",
                             sanctionedAmount: 1_000_000, annualRate: 7.5, rateBasis: "Example", tenureMonths: 240,
                             moratoriumMonths: 12, emi: 9_000, firstEMIDate: "2027-11-10"))
    return plan
}

private func oneAccount(_ amount: String) -> String {
    "Hub's bank balance is all your accounts together. A bank message shows one account. "
        + "Tick this only if \(amount) is the total."
}

private func targets(_ plan: PlanData = fixturePlan()) -> HubAssistantTargets {
    HubAssistantTargets(plan: plan, reminders: nil)
}

private func check(_ action: HubProposedAction, plan: PlanData = fixturePlan()) throws -> HubAssistantResult {
    try HubAssistantValidator.validate(HubAssistantReply(answer: "Example.", actions: [action]),
                                       allowed: HubActionKind.allCases, targets: targets(plan), today: today)
}

private func accepted(_ action: HubProposedAction, plan: PlanData = fixturePlan(),
                      sourceLocation: SourceLocation = #_sourceLocation) throws -> HubAssistantAction {
    let result = try check(action, plan: plan)
    #expect(result.dropped == [], sourceLocation: sourceLocation)
    return try #require(result.actions.first, sourceLocation: sourceLocation)
}

private func refused(_ action: HubProposedAction, _ why: String, plan: PlanData = fixturePlan(),
                     sourceLocation: SourceLocation = #_sourceLocation) throws {
    let result = try check(action, plan: plan)
    #expect(result.actions.isEmpty, sourceLocation: sourceLocation)
    #expect(result.dropped.count == 1 && result.dropped[0].contains(why), "\(result.dropped)", sourceLocation: sourceLocation)
}

private func apply(_ action: HubProposedAction, plan: PlanData = fixturePlan()) throws -> PlanData {
    var ids = 0
    return try plan.applyingUpdates([try accepted(action, plan: plan).change]) { ids += 1; return "0000\(ids)" }
}

private func event(_ plan: PlanData, _ id: String) -> RoadmapEvent? {
    plan.financeWorkspace?.roadmap?.events.first { $0.id == id }
}

@Suite("Update with AI: decoding")
struct HubUpdateDecodingTests {
    @Test("Every new field is read from the hub's reply")
    func fields() throws {
        let json = """
        {"answer":"A","actions":[
          {"kind":"setHoldingValue","why":"w","holdingID":"h-fund","valueINR":320100,"asOf":"2026-12-26"},
          {"kind":"addRoadmapItem","title":"T","due":"2027-01-02","direction":"out","amountINR":10,"notes":"n"},
          {"kind":"completeRoadmapItem","itemID":"rm-late","doneOn":"2026-12-20"},
          {"kind":"addHolding","title":"H","valueINR":5,"asOf":"2026-12-01","access":"locked"}
        ]}
        """
        let actions = try JSONDecoder().decode(HubAssistantReply.self, from: Data(json.utf8)).actions
        #expect(actions.count == 4)
        #expect(actions[0].holdingID == "h-fund" && actions[0].valueINR == 320_100 && actions[0].asOf == "2026-12-26")
        #expect(actions[1].direction == "out" && actions[1].amountINR == 10)
        #expect(actions[2].itemID == "rm-late" && actions[2].doneOn == "2026-12-20")
        #expect(actions[3].access == "locked")
    }

    @Test("An optional field of the wrong type drops the action instead of being ignored",
          arguments: [#"{"kind":"completeRoadmapItem","itemID":"rm-late","doneOn":5}"#,
                      #"{"kind":"addRoadmapItem","title":"T","due":"2027-01-02","direction":"out","amountINR":"ten"}"#,
                      #"{"kind":"addHolding","title":"H","valueINR":5,"asOf":"2026-12-01","access":true}"#])
    func wrongType(json: String) throws {
        let action = try JSONDecoder().decode(HubProposedAction.self, from: Data(json.utf8))
        try refused(action, "could not be read")
    }

    @Test("The wire names are the contract's")
    func wireNames() {
        #expect(HubActionKind.allCases.suffix(8).map(\.rawValue) == [
            "completeRoadmapItem", "rescheduleRoadmapItem", "setRoadmapAmount", "addRoadmapItem", "setBankBalance",
            "setHoldingValue", "addHolding", "addLoanPrepayment"])
    }

    @Test("Ask Hub's sections do not offer the update kinds, so an older hub still answers them")
    func sectionsUnchanged() {
        let update = Set(HubActionKind.allCases.suffix(8))
        for section in HubAssistantSection.allCases {
            #expect(update.isDisjoint(with: section.allowedActions))
        }
    }
}

@Suite("Update with AI: checks")
struct HubUpdateValidationTests {
    @Test("Complete: the preview says the old date; a given day is shown")
    func complete() throws {
        let plain = try accepted(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium"))
        #expect(plain.preview == "Insurance premium: to do on 5 Jan 2027 → done")
        #expect(plain.change == .completeRoadmapItem(itemID: "rm-premium", doneOn: nil))
        let dated = try accepted(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium", doneOn: "2026-12-24"))
        #expect(dated.preview == "Insurance premium: to do on 5 Jan 2027 → done on 24 Dec")
    }

    @Test("Complete refuses an unknown id, an unreal or future day, and an item already done")
    func completeRefusals() throws {
        try refused(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-nope"), "no roadmap item matches")
        try refused(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-late", doneOn: "2026-02-30"), "not a real date")
        try refused(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-late", doneOn: "2026-12-27"), "in the future")
        try refused(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-done"), "no change")
    }

    @Test("Reschedule: before and after dates")
    func reschedule() throws {
        let action = try accepted(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-01-12", itemID: "rm-premium"))
        #expect(action.preview == "Insurance premium: 5 Jan 2027 → 12 Jan 2027")
        #expect(action.change == .rescheduleRoadmapItem(itemID: "rm-premium", date: "2027-01-12", time: nil))
    }

    @Test("Reschedule refuses an unknown id, a missing, unreal or past date, and the same date")
    func rescheduleRefusals() throws {
        try refused(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-01-12", itemID: "x"), "no roadmap item matches")
        try refused(HubProposedAction(kind: "rescheduleRoadmapItem", itemID: "rm-premium"), "not a real date")
        try refused(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-13-01", itemID: "rm-premium"), "not a real date")
        try refused(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2026-12-01", itemID: "rm-premium"), "in the past")
        try refused(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-01-05", itemID: "rm-premium"), "no change")
    }

    @Test("Amount: before and after, and an unset amount is said")
    func amount() throws {
        let action = try accepted(HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-premium", amountINR: 13_500))
        #expect(action.preview == "Insurance premium: ₹12,000 → ₹13,500")
        let unset = try accepted(HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-unpriced", amountINR: 100))
        #expect(unset.preview == "Example advance tax: no amount → ₹100")
    }

    @Test("Amount refuses an unknown id, a missing, zero, negative or endless amount, and the same amount")
    func amountRefusals() throws {
        try refused(HubProposedAction(kind: "setRoadmapAmount", itemID: "x", amountINR: 1), "no roadmap item matches")
        for bad in [nil, 0, -1, .infinity, 2e12] as [Double?] {
            try refused(HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-premium", amountINR: bad), "above zero")
        }
        try refused(HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-premium", amountINR: 12_000), "no change")
    }

    @Test("Add item: title, date, amount and direction")
    func addItem() throws {
        let action = try accepted(HubProposedAction(kind: "addRoadmapItem", title: "Car service", due: "2027-01-12",
                                                    notes: "Example garage", amountINR: 4_000, direction: "out"))
        #expect(action.preview == "New: Car service, 12 Jan 2027, ₹4,000 out\nNote: Example garage")
        #expect(action.change == .addRoadmapItem(title: "Car service", date: "2027-01-12", time: nil, direction: .outflow,
                                                 amountINR: 4_000, notes: "Example garage"))
        let bare = try accepted(HubProposedAction(kind: "addRoadmapItem", title: "Call the agent", due: "2027-01-12",
                                                  direction: "none"))
        #expect(bare.preview == "New: Call the agent, 12 Jan 2027")
        // The time is saved, and in or out decides where the item is listed, so both show without an amount.
        let timed = try accepted(HubProposedAction(kind: "addRoadmapItem", title: "Pay", due: "2027-01-12T03:15",
                                                   direction: "in"))
        #expect(timed.preview == "New: Pay, 12 Jan 2027, 03:15, money in, amount not set")
        let aside = try accepted(HubProposedAction(kind: "addRoadmapItem", title: "Note the sum", due: "2027-01-12",
                                                   amountINR: 500, direction: "none"))
        #expect(aside.preview == "New: Note the sum, 12 Jan 2027, ₹500, neither in nor out")
    }

    @Test("Add item refuses no title, no real date, a direction outside its choices, a bad amount and a repeat")
    func addItemRefusals() throws {
        try refused(HubProposedAction(kind: "addRoadmapItem", due: "2027-01-12", direction: "out"), "needs a title")
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "T", direction: "out"), "not a real date")
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "T", due: "2027-01-12"), "in, out or none")
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "T", due: "2027-01-12", direction: "up"), "in, out or none")
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "T", due: "2027-01-12", amountINR: -5, direction: "out"), "above zero")
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "insurance premium", due: "2027-01-05", direction: "out"),
                    "already on the roadmap")
        var bare = fixturePlan()
        bare.financeWorkspace?.roadmap = nil
        try refused(HubProposedAction(kind: "addRoadmapItem", title: "T", due: "2027-01-12", direction: "out"),
                    "no money roadmap", plan: bare)
    }

    @Test("Bank balance: before and after with their dates; zero is a balance")
    func bank() throws {
        let action = try accepted(HubProposedAction(kind: "setBankBalance", amountINR: 312_000, asOf: "2026-12-26"))
        #expect(action.preview == "Bank balance: ₹3,00,000 (1 Dec) → ₹3,12,000 (26 Dec)")
        #expect(action.caution == oneAccount("₹3,12,000"))
        #expect(try accepted(HubProposedAction(kind: "setBankBalance", amountINR: 0, asOf: "2026-12-26")).preview
                == "Bank balance: ₹3,00,000 (1 Dec) → ₹0 (26 Dec)")
        var empty = fixturePlan()
        empty.financeWorkspace?.bankCash = nil
        empty.financeWorkspace?.roadmap?.openingBalance = nil
        #expect(try accepted(HubProposedAction(kind: "setBankBalance", amountINR: 5, asOf: "2026-12-26"), plan: empty).preview
                == "Bank balance: not set → ₹5 (26 Dec)")
    }

    @Test("A newer balance leaves the card dues on the day they were read, so no bill turns paid")
    func bankKeepsDues() throws {
        var plan = fixturePlan()
        plan.financeWorkspace?.cardDues = 0
        let action = try accepted(HubProposedAction(kind: "setBankBalance", amountINR: 5, asOf: "2026-12-26"), plan: plan)
        #expect(action.caution == oneAccount("₹5"))
    }

    /// Hub's balance is the total of every account and a bank message gives one, so the owner has to say so.
    @Test("A bank balance starts unticked and always says why; every other change starts ticked")
    func bankStartsUnticked() throws {
        let result = try HubAssistantValidator.validate(
            HubAssistantReply(answer: "A", actions: [
                HubProposedAction(kind: "setBankBalance", amountINR: 312_000, asOf: "2026-12-26"),
                HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium"),
                HubProposedAction(kind: "setHoldingValue", asOf: "2026-12-26", holdingID: "h-fund", valueINR: 1),
                HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 1)
            ]), allowed: HubActionKind.allCases, targets: targets(), today: today)
        #expect(result.actions.map(\.startsTicked) == [false, true, true, true])
    }

    @Test("Bank balance refuses a missing or negative amount, an unreal, future or older date, and no change")
    func bankRefusals() throws {
        try refused(HubProposedAction(kind: "setBankBalance", asOf: "2026-12-26"), "zero or more")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: -1, asOf: "2026-12-26"), "zero or more")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: 1), "not a real date")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: 1, asOf: "2026-11-31"), "not a real date")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: 1, asOf: "2026-12-27"), "in the future")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: 1, asOf: "2026-11-30"), "older than")
        try refused(HubProposedAction(kind: "setBankBalance", amountINR: 300_000, asOf: "2026-12-01"), "no change")
        // The same figure on a later day is news: the balance is fresher.
        _ = try accepted(HubProposedAction(kind: "setBankBalance", amountINR: 300_000, asOf: "2026-12-26"))
    }

    @Test("Holding value: before and after with their dates")
    func holding() throws {
        let action = try accepted(HubProposedAction(kind: "setHoldingValue", asOf: "2026-12-26", holdingID: "h-fund",
                                                    valueINR: 320_100))
        #expect(action.preview == "Example Midcap: ₹3,14,373 (30 Nov) → ₹3,20,100 (26 Dec)")
        let undated = try accepted(HubProposedAction(kind: "setHoldingValue", asOf: "2026-12-26", holdingID: "h-account",
                                                     valueINR: 2_000))
        #expect(undated.preview == "Example folio 123456789012: ₹1,000 (no date) → ₹2,000 (26 Dec)")
    }

    @Test("Holding value refuses an unknown id, a bad value or date, and no change")
    func holdingRefusals() throws {
        func action(_ id: String, _ value: Double?, _ asOf: String?) -> HubProposedAction {
            HubProposedAction(kind: "setHoldingValue", asOf: asOf, holdingID: id, valueINR: value)
        }
        try refused(action("h-nope", 1, "2026-12-26"), "no holding matches")
        try refused(action("h-fund", nil, "2026-12-26"), "above zero")
        try refused(action("h-fund", 0, "2026-12-26"), "above zero")
        try refused(action("h-fund", 1, "soon"), "not a real date")
        try refused(action("h-fund", 1, "2027-01-01"), "in the future")
        try refused(action("h-fund", 1, "2026-11-01"), "older than")
        try refused(action("h-fund", 314_373, "2026-11-30"), "no change")
    }

    @Test("Add holding")
    func addHolding() throws {
        let action = try accepted(HubProposedAction(kind: "addHolding", title: "Example gold", asOf: "2026-12-26",
                                                    valueINR: 50_000, access: "anytime"))
        #expect(action.preview == "New holding: Example gold, ₹50,000 (26 Dec), can sell any time")
        #expect(try accepted(HubProposedAction(kind: "addHolding", title: "Example bond", asOf: "2026-12-26", valueINR: 1)).preview
                == "New holding: Example bond, ₹1 (26 Dec)")
    }

    @Test("Add holding refuses no name, a bad value, date or group, and a name already held")
    func addHoldingRefusals() throws {
        try refused(HubProposedAction(kind: "addHolding", asOf: "2026-12-26", valueINR: 1), "needs a name")
        try refused(HubProposedAction(kind: "addHolding", title: "G", asOf: "2026-12-26", valueINR: 0), "above zero")
        try refused(HubProposedAction(kind: "addHolding", title: "G", valueINR: 1), "not a real date")
        try refused(HubProposedAction(kind: "addHolding", title: "G", asOf: "2027-12-26", valueINR: 1), "in the future")
        try refused(HubProposedAction(kind: "addHolding", title: "G", asOf: "2026-12-26", valueINR: 1, access: "maybe"),
                    "anytime or locked")
        try refused(HubProposedAction(kind: "addHolding", title: " example midcap ", asOf: "2026-12-26", valueINR: 1),
                    "already")
    }

    @Test("Loan prepayment")
    func prepayment() throws {
        let action = try accepted(HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 25_000))
        #expect(action.preview == "New loan prepayment: ₹25,000 on 15 Jan 2027")
    }

    @Test("Loan prepayment refuses a bad date or amount, a repeat, and a plan with no loan or roadmap")
    func prepaymentRefusals() throws {
        try refused(HubProposedAction(kind: "addLoanPrepayment", amountINR: 5), "not a real date")
        try refused(HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 0), "above zero")
        try refused(HubProposedAction(kind: "addLoanPrepayment", due: "2027-05-01", amountINR: 50_000), "already on the roadmap")
        var noLoan = fixturePlan()
        noLoan.homeStatus = nil
        try refused(HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 5), "no home loan", plan: noLoan)
    }

    @Test("The same change listed twice is shown once")
    func repeated() throws {
        let one = HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 25_000)
        let result = try HubAssistantValidator.validate(HubAssistantReply(answer: "A", actions: [one, one]),
                                                        allowed: HubActionKind.allCases, targets: targets(), today: today)
        #expect(result.actions.count == 1)
        #expect(result.dropped.count == 1 && result.dropped[0].contains("listed twice"))
    }
}

@Suite("Update with AI: applying")
struct HubUpdateApplyTests {
    @Test("Complete marks done, and moves the date only when a day is given")
    func complete() throws {
        let plain = try apply(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium"))
        #expect(event(plain, "rm-premium")?.status == .done)
        #expect(event(plain, "rm-premium")?.date == "2027-01-05")
        let dated = try apply(HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium", doneOn: "2026-12-24"))
        #expect(event(dated, "rm-premium")?.status == .done)
        #expect(event(dated, "rm-premium")?.date == "2026-12-24")
    }

    /// A re-dated line must go on standing for the to-do it covers, or the record's late row comes back.
    @Test("An edit to a roadmap line keeps what it covers")
    func editsKeepCovers() throws {
        var plan = fixturePlan()
        let covers = [RoadmapCover(kind: .tax, sourceID: "2026-27")]
        let index = try #require(plan.financeWorkspace?.roadmap?.events.firstIndex { $0.id == "rm-premium" })
        plan.financeWorkspace?.roadmap?.events[index].covers = covers
        for action in [HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-01-12", itemID: "rm-premium"),
                       HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-premium", amountINR: 13_500),
                       HubProposedAction(kind: "completeRoadmapItem", itemID: "rm-premium", doneOn: "2026-12-24")] {
            #expect(event(try apply(action, plan: plan), "rm-premium")?.covers == covers)
        }
    }

    @Test("Reschedule and amount write only their own field")
    func rescheduleAndAmount() throws {
        let moved = try apply(HubProposedAction(kind: "rescheduleRoadmapItem", due: "2027-01-12", itemID: "rm-premium"))
        #expect(event(moved, "rm-premium")?.date == "2027-01-12")
        #expect(event(moved, "rm-premium")?.amount == 12_000)
        #expect(event(moved, "rm-premium")?.status == .planned)
        let priced = try apply(HubProposedAction(kind: "setRoadmapAmount", itemID: "rm-premium", amountINR: 13_500))
        #expect(event(priced, "rm-premium")?.amount == 13_500)
        #expect(event(priced, "rm-premium")?.date == "2027-01-05")
    }

    @Test("A new item is planned, says where it came from, and money out or no money is something to do")
    func addItem() throws {
        let next = try apply(HubProposedAction(kind: "addRoadmapItem", title: "Car service", due: "2027-01-12",
                                               notes: "Example garage", amountINR: 4_000, direction: "out"))
        let added = try #require(event(next, "own-00001"))
        #expect(added.title == "Car service" && added.date == "2027-01-12" && added.amount == 4_000)
        #expect(added.direction == .outflow && added.status == .planned && added.note == "Example garage")
        #expect(added.source == "Added with Ask Hub")
        #expect(added.action != nil)
        let income = try apply(HubProposedAction(kind: "addRoadmapItem", title: "Refund", due: "2027-01-12", direction: "in"))
        #expect(event(income, "own-00001")?.direction == .inflow)
        #expect(event(income, "own-00001")?.action == nil)
    }

    @Test("Bank balance writes what the balance sheet and the starting balance sheet write")
    func bank() throws {
        let next = try apply(HubProposedAction(kind: "setBankBalance", amountINR: 312_000, asOf: "2026-12-26"))
        let finance = try #require(next.financeWorkspace)
        #expect(finance.bankCash == 312_000)
        #expect(finance.asOf == "2026-12-26")
        #expect(finance.roadmap?.openingBalance == RoadmapBalance(amount: 312_000, asOf: "2026-12-26",
                                                                  source: "Ask Hub, from what you pasted"))
        #expect(finance.cardDues == 4_000)
        #expect(next.inputs.bankCash == fixturePlan().inputs.bankCash)
    }

    @Test("A holding's value keeps everything but the figure, its date, source and status")
    func holding() throws {
        let next = try apply(HubProposedAction(kind: "setHoldingValue", asOf: "2026-12-26", holdingID: "h-fund",
                                               valueINR: 320_100))
        let holding = try #require(next.holdings.first { $0.id == "h-fund" })
        #expect(holding.value == 320_100 && holding.asOf == "2026-12-26")
        #expect(holding.source == "Ask Hub, from what you pasted" && holding.status == .reported)
        #expect(holding.invested == 250_000 && holding.access == .anytime && holding.plannedUse == "House" && holding.note == "Keep")
        #expect(next.holdings.count == 2)
    }

    @Test("A new holding")
    func addHolding() throws {
        let next = try apply(HubProposedAction(kind: "addHolding", title: "Example gold", asOf: "2026-12-26",
                                               valueINR: 50_000, access: "locked"))
        let holding = try #require(next.holdings.first { $0.id == "own-00001" })
        #expect(holding.name == "Example gold" && holding.value == 50_000 && holding.access == .locked)
        #expect(holding.source == "Ask Hub, from what you pasted" && holding.status == .reported && holding.invested == nil)
    }

    @Test("A prepayment is the event the Home loan page writes")
    func prepayment() throws {
        let next = try apply(HubProposedAction(kind: "addLoanPrepayment", due: "2027-01-15", amountINR: 25_000))
        let added = try #require(next.financeWorkspace?.roadmap?.events.first { $0.id.hasPrefix("loan-prepay-2027-01-15-") })
        #expect(added == LoanPlan.event(date: "2027-01-15", amount: 25_000, id: added.id))
    }

    @Test("A batch is all or nothing")
    func batch() throws {
        let changes: [HubActionChange] = [.setRoadmapAmount(itemID: "rm-premium", amountINR: 1),
                                          .setHoldingValue(holdingID: "gone", valueINR: 1, asOf: "2026-12-26")]
        #expect(throws: HubUpdateError.missing) { try fixturePlan().applyingUpdates(changes) }
        #expect(throws: HubUpdateError.notAnUpdate) {
            try fixturePlan().applyingUpdates([.completeTodo(todoID: "x")])
        }
    }

    @Test("Undo puts the money records back, and refuses once they have changed again")
    func undo() throws {
        let before = fixturePlan()
        let after = try before.applyingUpdates([.setRoadmapAmount(itemID: "rm-premium", amountINR: 1),
                                                .setHoldingValue(holdingID: "h-fund", valueINR: 1, asOf: "2026-12-26")])
        let undo = HubUpdateUndo(before: before, after: after)
        var meanwhile = after
        meanwhile.generalNotes = "Edited elsewhere"
        let back = try #require(undo.undone(meanwhile))
        #expect(back.financeWorkspace == before.financeWorkspace)
        #expect(back.holdings == before.holdings)
        #expect(back.generalNotes == "Edited elsewhere")
        var changed = after
        changed.holdings[0].value = 2
        #expect(undo.undone(changed) == nil)
    }

    @Test("What is applied is a plan that loads again")
    func stillLoads() throws {
        let changes: [HubActionChange] = [
            .addRoadmapItem(title: "T", date: "2027-01-01", time: "10:30", direction: .neutral, amountINR: nil, notes: nil),
            .addHolding(title: "H", valueINR: 1, asOf: "2026-12-26", access: nil),
            .addLoanPrepayment(date: "2027-01-02", amountINR: 1),
            .setBankBalance(amountINR: 0, asOf: "2026-12-26")
        ]
        let next = try fixturePlan().applyingUpdates(changes)
        try PlanValidation.validate(next)
        let reloaded = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(next))
        #expect(reloaded.financeWorkspace == next.financeWorkspace)
        #expect(reloaded.holdings == next.holdings)
    }
}

@Suite("Update with AI: request and context")
struct HubUpdateRequestTests {
    @Test("Each page sends its own fixed question and kinds")
    func pages() {
        let money: [HubActionKind] = [.completeRoadmapItem, .rescheduleRoadmapItem, .setRoadmapAmount, .addRoadmapItem,
                                      .setBankBalance]
        #expect(HubUpdatePage.finance.actions == money)
        #expect(HubUpdatePage.moneyRoadmap.actions == money)
        #expect(HubUpdatePage.investments.actions == [.setHoldingValue, .addHolding])
        #expect(HubUpdatePage.homeLoan.actions == [.addLoanPrepayment])
        #expect(HubUpdatePage.finance.question == "Update my money records from what I pasted: roadmap items done, moved or changed, new items, and my bank balance only if what I pasted gives the total across all my accounts.")
        #expect(HubUpdatePage.moneyRoadmap.question == HubUpdatePage.finance.question)
        #expect(HubUpdatePage.investments.question == "Update my holdings from what I pasted: new values with their date, and any holding that is not listed yet. "
            + "When one of my holdings covers several pasted rows (for example all my ETFs, or all my US shares), "
            + "add those rows up for it, and do not add a pasted row as a new holding when it is already inside one of mine.")
        #expect(HubUpdatePage.homeLoan.question == "Add the loan prepayments mentioned in what I pasted.")
    }

    @Test("The pasted text travels in its own field, masked, under the finance section")
    func request() throws {
        let request = try HubAssistantRequest.update(.investments, pasted: "  Folio 123456789012 is worth 320100  ",
                                                     today: today, context: "C")
        #expect(request.section == .finance)
        #expect(request.question == HubUpdatePage.investments.question)
        #expect(request.actions == HubUpdatePage.investments.actions)
        #expect(request.pasted == "Folio ••••9012 is worth 320100")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(object.keys) == ["section", "question", "today", "context", "actions", "pasted"])
        #expect(throws: HubAssistantError.emptyQuestion) {
            try HubAssistantRequest.update(.finance, pasted: " \n ", today: today, context: "")
        }
    }

    @Test("Pasted text is cut at 8,000 characters as the hub counts them, never inside one")
    func cut() throws {
        #expect(!HubAssistantRequest.isPasteCut(String(repeating: "a", count: 8_000)))
        #expect(HubAssistantRequest.isPasteCut(String(repeating: "a", count: 8_001)))
        // An emoji is two of the hub's units.
        let wide = String(repeating: "a", count: 7_999) + "🙂tail"
        #expect(HubAssistantRequest.isPasteCut(wide))
        let request = try HubAssistantRequest.update(.finance, pasted: wide, today: today, context: "")
        #expect(request.pasted == String(repeating: "a", count: 7_999))
    }

    private func digest(_ plan: PlanData, budget: Int = HubAssistantDigest.hubBudget) -> String {
        HubAssistantDigest.updates(plan: plan, today: today, budget: budget)
    }

    @Test("The context names every record an update can point at, with its id")
    func context() {
        let text = digest(fixturePlan())
        #expect(text.contains("Bank balance, all accounts together: ₹3,00,000 as of 2026-12-01."))
        #expect(text.contains("itemID rm-late: 2026-12-10 (Thu), Example water bill, out ₹900, overdue"))
        #expect(text.contains("itemID rm-premium: 2027-01-05 (Tue), Insurance premium, out ₹12,000"))
        #expect(text.contains("itemID rm-unpriced: 2027-01-20 (Wed), Example advance tax, out, amount not set"))
        #expect(!text.contains("rm-done"))
        #expect(!text.contains("rm-far"))
        #expect(text.contains("holdingID h-fund: Example Midcap, ₹3,14,373, as of 2026-11-30"))
        #expect(text.contains("holdingID h-account: Example folio ••••9012, ₹1,000, no date"))
        #expect(!text.contains("123456789012"))
        // Past the 60 days, but a prepayment to come is listed all the same, once.
        #expect(text.contains("itemID rm-prepay: 2027-05-01 (Sat), ₹50,000"))
        #expect(text.components(separatedBy: "rm-prepay").count == 2)
    }

    @Test("An empty plan says what is not there")
    func empty() {
        let text = digest(PlanData())
        #expect(text.contains("Bank balance, all accounts together: not set."))
        #expect(text.contains("Holdings: none recorded."))
        #expect(text.contains("Money roadmap: none on this phone."))
    }

    @Test("When it would overflow, the dates nearest today stay and the rest are counted")
    func overflow() {
        var plan = fixturePlan()
        plan.financeWorkspace?.roadmap?.events = (0..<60).map { offset in
            RoadmapEvent(id: "rm-\(offset)", date: HubAssistantDigest.addingDays(offset, to: today),
                         title: "Example item with a fairly long title number \(offset)", direction: .outflow, amount: 1)
        }
        let text = digest(plan, budget: 1_500)
        #expect(text.count <= 1_500)
        #expect(text.contains("itemID rm-0:"))
        #expect(!text.contains("itemID rm-59:"))
        #expect(text.contains("holdingID h-fund"))
        let listed = text.components(separatedBy: "itemID rm-").count - 1
        #expect(text.contains("[\(60 - listed) more roadmap items, further from today, left out to fit]"))
    }
}
