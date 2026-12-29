import Foundation
import Testing
@testable import HubCore

/// Changing and taking away, in the app, what was typed or came with the plan. Every name, amount and day
/// here is invented.
@Suite("Home edits and deletes")
struct HomeEditTests {
    private let today = "2026-03-10"

    private func plan() throws -> PlanData {
        var plan = PlanData()
        plan.homeStatus = nil
        plan.moveIn = nil
        plan.tasks = []
        plan.payments = []
        plan.financeWorkspace = nil
        return try plan.settingUpHome(name: "Sample House", template: .plotAndBuild, currentPhaseID: "loan", today: today)
    }

    private func payment(_ id: String, _ amount: Double = 100_000) -> PaymentMilestone {
        var payment = PaymentMilestone()
        payment.id = id
        payment.title = id
        payment.grossAmount = amount
        return payment
    }

    private func built() throws -> PlanData {
        var entry = HomeConstructionEntry()
        entry.builder = "Sample Builders"
        entry.agreementDate = "2026-02-01"
        return try plan().savingConstruction(entry, today: today)
    }

    // MARK: To-dos

    @Test("a to-do is taken off the plan, whether typed or brought by the plan, and the others stay")
    func removingATask() throws {
        var plan = try plan()
        plan.tasks = [JourneyTask(id: "from-plan", stage: .registration, title: "Register", detail: ""),
                      JourneyTask(id: "todo-typed", stage: .funds, title: "Call", detail: "")]
        let after = try plan.removingTask(id: "from-plan")
        #expect(after.tasks.map(\.id) == ["todo-typed"])
        #expect(throws: HomeSetupError.notFound) { _ = try after.removingTask(id: "from-plan") }
    }

    // MARK: Payments

    @Test("a payment can be recorded before any construction agreement, and stays when one is added")
    func paymentWithoutAgreement() throws {
        let paid = try plan().savingPayment(payment("token"), today: today)
        #expect(paid.payments.map(\.id) == ["token"])
        #expect(paid.homeStatus?.construction == nil)
        try PlanValidation.validate(paid)
        #expect(throws: HomeSetupError.badAmount("amount")) { _ = try plan().savingPayment(payment("zero", 0), today: today) }
    }

    @Test("saving a payment again replaces it and does not link it to the agreement")
    func savingPaymentReplaces() throws {
        let plan = try built().savingPayment(payment("token"), today: today).savingPayment(payment("token", 5), today: today)
        #expect(plan.payments.map(\.grossAmount) == [5])
        #expect(plan.homeStatus?.construction?.paymentIDs == [])
    }

    @Test("deleting a payment takes it off the list and off the agreement's count")
    func removingAPayment() throws {
        let plan = try built().savingConstructionPayment(payment("first"), today: today)
            .savingConstructionPayment(payment("second"), today: today)
        let after = try plan.removingPayment(id: "first", today: today)
        #expect(after.payments.map(\.id) == ["second"])
        #expect(after.homeStatus?.construction?.paymentIDs == ["second"])
        try PlanValidation.validate(after)
        #expect(throws: HomeSetupError.notFound) { _ = try after.removingPayment(id: "first", today: today) }
    }

    @Test("a payment made before the agreement can be counted against it, and taken out again")
    func countingAPayment() throws {
        var entry = HomeConstructionEntry()
        entry.builder = "Sample Builders"
        entry.agreementDate = "2026-02-01"
        let plan = try plan().savingPayment(payment("token"), today: today).savingConstruction(entry, today: today)
        let counted = try plan.countingPayment(id: "token", againstAgreement: true, today: today)
        #expect(counted.homeStatus?.construction?.paymentIDs == ["token"])
        let again = try counted.countingPayment(id: "token", againstAgreement: true, today: today)
        #expect(again.homeStatus?.construction?.paymentIDs == ["token"])
        #expect(try counted.countingPayment(id: "token", againstAgreement: false, today: today).homeStatus?.construction?.paymentIDs == [])
        #expect(throws: HomeSetupError.notFound) { _ = try plan.countingPayment(id: "no", againstAgreement: true, today: today) }
    }

    @Test("deleting a payment on a plan with no house record makes none")
    func removingAPaymentWithoutAHome() throws {
        var bare = PlanData()
        bare.homeStatus = nil
        bare.payments = [payment("token")]
        #expect(try bare.removingPayment(id: "token", today: today).homeStatus == nil)
    }

    // MARK: Open questions

    @Test("a question is added, its words changed without losing the answer, and deleted")
    func questions() throws {
        let added = try plan().savingQuestion(HomeQuestion(id: "q-1", title: "  Who pays the fee? ", detail: " Ask. "), today: today)
        #expect(added.homeStatus?.questions == [HomeQuestion(id: "q-1", title: "Who pays the fee?", detail: "Ask.")])
        var changed = try #require(added.homeStatus?.questions.first)
        changed.resolved = true
        changed.drawID = "draw-1"
        changed.title = "Who pays the registration fee?"
        changed.dueDate = ""
        let saved = try added.savingQuestion(changed, today: today)
        let question = try #require(saved.homeStatus?.questions.first)
        #expect(question.title == "Who pays the registration fee?")
        #expect(question.resolved && question.drawID == "draw-1")
        #expect(question.dueDate == nil)
        #expect(saved.homeStatus?.questions.count == 1)
        try PlanValidation.validate(saved)
        #expect(try saved.removingQuestion(id: "q-1", today: today).homeStatus?.questions.isEmpty == true)
    }

    @Test("a question without words, with a day that is not one, or already gone is refused")
    func questionRefusals() throws {
        #expect(throws: HomeSetupError.missing("question")) {
            _ = try plan().savingQuestion(HomeQuestion(id: "q", title: " "), today: today)
        }
        #expect(throws: HomeSetupError.badDate("due date")) {
            _ = try plan().savingQuestion(HomeQuestion(id: "q", title: "A?", dueDate: "2026-02-30"), today: today)
        }
        #expect(throws: HomeSetupError.notFound) { _ = try plan().removingQuestion(id: "q", today: today) }
    }

    // MARK: Headline and construction progress

    @Test("the headline is changed only when it is given, and can be emptied")
    func headline() throws {
        let written = try plan().updatingHomePhases(current: nil, dates: [:], headline: "  Loan sanctioned  ", today: today)
        #expect(written.homeStatus?.headline == "Loan sanctioned")
        let kept = try written.updatingHomePhases(current: nil, dates: [:], today: today)
        #expect(kept.homeStatus?.headline == "Loan sanctioned")
        let emptied = try written.updatingHomePhases(current: nil, dates: [:], headline: "", today: today)
        #expect(emptied.homeStatus?.headline == "")
    }

    @Test("a step's day is removed as well as set")
    func clearingAPhaseDate() throws {
        let dated = try plan().updatingHomePhases(current: nil, dates: ["loan": "2026-04-01"], today: today)
        let cleared = try dated.updatingHomePhases(current: nil, dates: ["loan": ""], today: today)
        #expect(cleared.homeStatus?.phases.first { $0.id == "loan" }?.date == nil)
    }

    @Test("the latest progress and its day are saved with the agreement, kept on a later edit, and removable")
    func progress() throws {
        let plan = try built()
        var entry = HomeConstructionEntry(construction: try #require(plan.homeStatus?.construction))
        entry.lastProgress = "  Plinth poured.  "
        entry.lastProgressDate = "2026-03-01"
        let saved = try plan.savingConstruction(entry, today: today)
        #expect(saved.homeStatus?.construction?.lastProgress == "Plinth poured.")
        #expect(saved.homeStatus?.construction?.lastProgressDate == "2026-03-01")

        var again = HomeConstructionEntry(construction: try #require(saved.homeStatus?.construction))
        again.builder = "Other Builders"
        #expect(try saved.savingConstruction(again, today: today).homeStatus?.construction?.lastProgress == "Plinth poured.")

        again.lastProgress = ""
        let cleared = try saved.savingConstruction(again, today: today)
        #expect(cleared.homeStatus?.construction?.lastProgress == nil)
        #expect(cleared.homeStatus?.construction?.lastProgressDate == nil, "a day with no words says nothing")

        again.lastProgress = "Roof."
        again.lastProgressDate = "2026-13-01"
        #expect(throws: HomeSetupError.badDate("progress date")) { _ = try saved.savingConstruction(again, today: today) }
    }

    // MARK: Move-in

    private func list() throws -> MoveInPlan {
        var list = try #require(try plan().startingShoppingList(month: "2026-12", city: "Sampletown").moveIn)
        list.items = [MoveInItem(id: "sofa", category: "Sofa", title: "Sofa", budgetINR: 40_000,
                                 options: [MoveInOption(id: "a", name: "Model A", priceINR: 30_000)]),
                      MoveInItem(id: "lamp", category: "Lamp", title: "Lamp", research: MoveInResearch(state: .pending))]
        return list
    }

    @Test("the month and city of the list change and the items stay")
    func changingTheList() throws {
        var plan = try plan()
        plan.moveIn = try list()
        let changed = try plan.changingShoppingList(month: "2027-02", city: "  ")
        #expect(changed.moveIn?.month == "2027-02" && changed.moveIn?.city == "")
        #expect(changed.moveIn?.items.map(\.id) == ["sofa", "lamp"])
        #expect(throws: HomeSetupError.badDate("month")) { _ = try plan.changingShoppingList(month: "2027-13", city: "") }
    }

    @Test("a typed price counts in place of the chosen option's, and an unknown one stays unknown")
    func typedPrice() throws {
        var list = try list().choosingOption(itemID: "sofa", optionID: "a")
        #expect(list.totals.chosenINR == 30_000)
        list = list.settingPriceAndNote(itemID: "sofa", priceINR: 28_000, note: "  Ask for delivery  ")
        #expect(list.item("sofa")?.priceINR == 28_000)
        #expect(list.item("sofa")?.note == "Ask for delivery")
        #expect(list.totals.chosenINR == 28_000)
        #expect(list.totals.itemsWithoutChosenPrice == 1)
        list = list.settingPriceAndNote(itemID: "sofa", priceINR: nil, note: " ")
        #expect(list.item("sofa")?.priceINR == nil && list.item("sofa")?.note == nil)
        #expect(list.totals.chosenINR == 30_000)
        #expect(list.settingPriceAndNote(itemID: "sofa", priceINR: -1, note: nil) == list)
        #expect(list.settingPriceAndNote(itemID: "sofa", priceINR: .infinity, note: nil) == list)
    }

    @Test("an option typed by hand is added, changed and deleted; deleting the chosen one clears the choice")
    func typedOptions() throws {
        var list = try list()
        let typed = MoveInOption(id: "mine", name: "  Shop sofa ", priceINR: 25_000, seller: " ")
        list = list.savingOption(itemID: "lamp", option: typed, today: today)
        #expect(list.item("lamp")?.options == [MoveInOption(id: "mine", name: "Shop sofa", priceINR: 25_000, checkedOn: today)])
        #expect(list.item("lamp")?.research == nil, "Hub does not keep waiting to research what the owner filled in")
        list = list.choosingOption(itemID: "lamp", optionID: "mine")
        list = list.savingOption(itemID: "lamp", option: MoveInOption(id: "mine", name: "Shop lamp", priceINR: nil, seller: "Corner"),
                                 today: today)
        #expect(list.item("lamp")?.options.count == 1)
        #expect(list.item("lamp")?.chosenOption?.name == "Shop lamp")
        list = list.removingOption(itemID: "lamp", optionID: "mine")
        #expect(list.item("lamp")?.options.isEmpty == true)
        #expect(list.item("lamp")?.chosenOptionID == nil)
        #expect(list.savingOption(itemID: "lamp", option: MoveInOption(id: "x", name: " "), today: today) == list)
        #expect(list.savingOption(itemID: "lamp", option: MoveInOption(id: "x", name: "A", priceINR: -5), today: today) == list)
    }

    @Test("an option changed by hand is no longer verified; one saved unchanged stays as it was")
    func editingAVerifiedOption() throws {
        var list = try list()
        let found = MoveInOption(id: "v", name: "Model V", priceINR: 30_000, seller: "Shop", checkedOn: "2026-01-05", verified: true)
        list.items[0].options = [found]
        #expect(list.savingOption(itemID: "sofa", option: found, today: today) == list)

        var renamed = found
        renamed.seller = "Other shop"
        let other = list.savingOption(itemID: "sofa", option: renamed, today: today).item("sofa")?.options.first
        #expect(other?.verified == false)
        #expect(other?.checkedOn == "2026-01-05", "the price was not looked at again")

        var cheaper = found
        cheaper.priceINR = 5_000
        let option = list.savingOption(itemID: "sofa", option: cheaper, today: today).item("sofa")?.options.first
        #expect(option?.verified == false && option?.checkedOn == today)
    }

    @Test("a typed option ends a research that checked no price, and keeps one that did")
    func typedOptionAndResearch() throws {
        for (state, kept) in [(MoveInResearchState.pending, false), (.suggested, false), (.failed, false),
                              (.researching, false), (.checked, true)] {
            var list = try list()
            list.items[1].research = MoveInResearch(state: state)
            let saved = list.savingOption(itemID: "lamp", option: MoveInOption(id: "mine", name: "A"), today: today)
            #expect((saved.item("lamp")?.research != nil) == kept, "\(state)")
        }
    }

    @Test("an update group sets the typed price, and the plan keeps it through its file")
    func priceByUpdateAndRoundTrip() throws {
        var plan = try plan()
        plan.moveIn = try list()
        let group = PlanPatchGroup(id: "g", summary: "Price the sofa", ops: [
            PlanPatchOp(op: "test", path: "/moveIn/items/0/id", value: .string("sofa")),
            PlanPatchOp(op: "add", path: "/moveIn/items/0/priceINR", value: .number(29_000)),
        ])
        let outcome = PlanPatchEngine.apply(groups: [group], to: plan, today: today)
        #expect(outcome.decided.first?.result == .applied)
        #expect(outcome.plan.moveIn?.item("sofa")?.priceINR == 29_000)
        #expect(try PlanData.read(JSONEncoder().encode(outcome.plan)).plan.moveIn == outcome.plan.moveIn)
    }

    @Test("a plan saved before items carried a typed price still loads, and writes no price key")
    func olderItem() throws {
        let old = #"{"id":"sofa","category":"Sofa","title":"Sofa","status":"toResearch","options":[]}"#
        let item = try JSONDecoder().decode(MoveInItem.self, from: Data(old.utf8))
        #expect(item.priceINR == nil)
        #expect(!String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("priceINR"))
        var plan = try plan()
        plan.moveIn = MoveInPlan(month: "2026-12", items: [item])
        try PlanValidation.validate(plan)
        plan.moveIn?.items[0].priceINR = -1
        #expect(throws: (any Error).self) { try PlanValidation.validate(plan) }
    }

    @Test("a typed price belongs to the choice it was typed for, and goes when the choice changes or is deleted")
    func typedPriceFollowsItsChoice() throws {
        let other = MoveInOption(id: "b", name: "Model B", priceINR: 90_000)
        let both = try list().savingOption(itemID: "sofa", option: other, today: today)
        let typed = both.choosingOption(itemID: "sofa", optionID: "a")
            .settingPriceAndNote(itemID: "sofa", priceINR: 28_000, note: nil)
        #expect(typed.choosingOption(itemID: "sofa", optionID: "a").item("sofa")?.priceINR == 28_000)
        #expect(typed.choosingOption(itemID: "sofa", optionID: "gone").item("sofa")?.priceINR == 28_000)
        let changed = typed.choosingOption(itemID: "sofa", optionID: "b")
        #expect(changed.item("sofa")?.priceINR == nil && changed.totals.chosenINR == 90_000)
        #expect(typed.choosingOption(itemID: "sofa", optionID: nil).item("sofa")?.priceINR == nil)
        #expect(typed.removingOption(itemID: "sofa", optionID: "a").item("sofa")?.priceINR == nil)
        #expect(typed.removingOption(itemID: "sofa", optionID: "b").item("sofa")?.priceINR == 28_000)
        let research = MoveInResearch(state: .checked, on: today)
        #expect(typed.settingOptions(itemID: "sofa", options: [other], research: research).item("sofa")?.priceINR == nil)
        let kept = typed.item("sofa")?.options ?? []
        #expect(typed.settingOptions(itemID: "sofa", options: kept, research: research).item("sofa")?.priceINR == 28_000)
    }

    @Test("a price typed before anything was chosen stays through the first choice")
    func typedPriceSurvivesTheFirstChoice() throws {
        let unpriced = MoveInOption(id: "c", name: "Model C", priceINR: nil)
        let typed = try list().savingOption(itemID: "sofa", option: unpriced, today: today)
            .settingPriceAndNote(itemID: "sofa", priceINR: 28_000, note: nil)
        let chosen = typed.choosingOption(itemID: "sofa", optionID: "c")
        #expect(chosen.item("sofa")?.priceINR == 28_000 && chosen.totals.chosenINR == 28_000)
        #expect(typed.removingOption(itemID: "sofa", optionID: "c").item("sofa")?.priceINR == 28_000)
    }

    @Test("an edited payment is refused at zero or an absurd amount, the same as a new one", arguments: [0, 1e30])
    func paymentEditRefusals(amount: Double) throws {
        let plan = try built().savingConstructionPayment(payment("first"), today: today)
        #expect(throws: HomeSetupError.badAmount("amount")) {
            _ = try plan.savingPayment(payment("first", amount), today: today)
        }
        #expect(throws: HomeSetupError.badAmount("amount")) {
            _ = try plan.savingConstructionPayment(payment("first", amount), today: today)
        }
    }
}
