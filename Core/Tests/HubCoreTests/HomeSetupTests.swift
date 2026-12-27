import Foundation
import Testing
@testable import HubCore

/// Setting a home up from nothing in the app. Every name, amount and day here is invented.
@Suite("Home set-up edits")
struct HomeSetupTests {
    private let today = "2026-03-10"

    /// Nothing set up yet: no house, no to-dos, no shopping list.
    private func blank() -> PlanData {
        var plan = PlanData()
        plan.homeStatus = nil
        plan.moveIn = nil
        plan.tasks = []
        plan.payments = []
        plan.financeWorkspace = nil
        return plan
    }

    private func home(_ template: HomeTemplate = .plotAndBuild, current: String = "loan") throws -> PlanData {
        try blank().settingUpHome(name: "Sample House", template: template, currentPhaseID: current, today: today)
    }

    private func entry() -> HomeLoanEntry {
        var entry = HomeLoanEntry()
        entry.lender = "Sample Bank"
        entry.amount = 8_000_000
        entry.sanctionedOn = "2026-01-20"
        entry.annualRate = 8
        entry.tenureMonths = 240
        entry.firstEMIDate = "2026-02-10"
        return entry
    }

    private func withLoan() throws -> PlanData {
        try home().savingLoan(entry(), today: today)
    }

    private func refused(_ expected: HomeSetupError, sourceLocation: SourceLocation = #_sourceLocation,
                         _ edit: () throws -> PlanData) {
        #expect(throws: expected, sourceLocation: sourceLocation) { _ = try edit() }
    }

    // MARK: The home

    @Test("setting up a home records the name, the phases and where the person is, with no invented date")
    func settingUp() throws {
        let plan = try home()
        let status = try #require(plan.homeStatus)
        #expect(plan.propertyName == "Sample House")
        #expect(status.asOf == today)
        #expect(status.phases.map(\.id) == ["purchase", "loan", "construction", "handover", "repayment"])
        #expect(status.phases.map(\.status) == [.done, .current, .upcoming, .upcoming, .upcoming])
        #expect(status.phases.allSatisfy { $0.date == nil && $0.summary.isEmpty })
        #expect(status.loan == nil && status.construction == nil && status.documents.isEmpty)
        try PlanValidation.validate(plan)
    }

    @Test("each template has a purchase phase first and its own steps", arguments: HomeTemplate.allCases)
    func templates(_ template: HomeTemplate) throws {
        #expect(template.phases.first?.id == "purchase")
        #expect(Set(template.phases.map(\.id)).count == template.phases.count)
        #expect(template.phases.contains { $0.id == template.usualPhaseID })
        let plan = try home(template, current: template.usualPhaseID)
        #expect(plan.homeStatus?.phases.filter { $0.status == .current }.count == 1)
        #expect(!template.phases.contains { $0.id == "construction" } || template == .plotAndBuild || template == .underConstruction)
    }

    @Test("a blank name, an unknown step or a home already set up is refused")
    func settingUpRefusals() throws {
        refused(.missing("name")) { try blank().settingUpHome(name: "  ", template: .owned, currentPhaseID: "purchase", today: today) }
        refused(.notFound) { try blank().settingUpHome(name: "A", template: .owned, currentPhaseID: "loan", today: today) }
        refused(.badDate("today")) { try blank().settingUpHome(name: "A", template: .owned, currentPhaseID: "purchase", today: "soon") }
        refused(.alreadySetUp) { try home().settingUpHome(name: "B", template: .owned, currentPhaseID: "purchase", today: today) }
    }

    @Test("a record started by another form gets its steps later without losing anything")
    func stepsAddedLater() throws {
        let started = try blank().savingLoan(entry(), today: today)
        #expect(started.homeStatus?.phases == [])
        let named = try started.settingUpHome(name: "Sample Flat", template: .readyToMove, currentPhaseID: "loan", today: today)
        #expect(named.homeStatus?.loan == started.homeStatus?.loan)
        #expect(named.homeStatus?.phases.map(\.id) == ["purchase", "loan", "handover", "repayment"])
    }

    @Test("moving on marks the steps before as done and after as ahead; dates are the owner's")
    func changingPhases() throws {
        let moved = try home().updatingHomePhases(current: "handover", dates: ["purchase": "2026-01-05", "handover": "2026-12-01"], today: "2026-04-01")
        let phases = try #require(moved.homeStatus?.phases)
        #expect(phases.map(\.status) == [.done, .done, .done, .current, .upcoming])
        #expect(phases.map(\.date) == ["2026-01-05", nil, nil, "2026-12-01", nil])
        #expect(moved.homeStatus?.asOf == "2026-04-01")

        // "" is every step done; nil leaves the marks as they were.
        let finished = try moved.updatingHomePhases(current: "", dates: [:], today: today)
        #expect(finished.homeStatus?.phases.allSatisfy { $0.status == .done } == true)
        let dated = try moved.updatingHomePhases(current: nil, dates: ["purchase": ""], today: today)
        #expect(dated.homeStatus?.phases.map(\.status) == phases.map(\.status))
        #expect(dated.homeStatus?.phases.first?.date == nil, "an emptied date is removed")

        refused(.notFound) { try moved.updatingHomePhases(current: "nowhere", dates: [:], today: today) }
        refused(.notFound) { try moved.updatingHomePhases(current: nil, dates: ["nowhere": "2026-01-01"], today: today) }
        refused(.badDate("date")) { try moved.updatingHomePhases(current: nil, dates: ["loan": "2026-02-30"], today: today) }
        refused(.noHome) { try blank().updatingHomePhases(current: nil, dates: [:], today: today) }
    }

    // MARK: The loan

    @Test("a loan records what was typed and leaves the EMI not set rather than working one out")
    func loanWithoutEMI() throws {
        let plan = try withLoan()
        let loan = try #require(plan.homeStatus?.loan)
        #expect(loan.lender == "Sample Bank")
        #expect(loan.sanctionedAmount == 8_000_000)
        #expect(loan.annualRate == 8)
        #expect(loan.tenureMonths == 240)
        #expect(loan.moratoriumMonths == 0)
        #expect(loan.emi == 0 && loan.statedEMI == nil)
        #expect(loan.statedRate == 8)
        #expect(loan.tenureWorkedOut == nil)
        #expect(loan.draws.isEmpty && loan.drawRequirements.isEmpty && loan.account == nil && loan.rateChanges == nil)
        try PlanValidation.validate(plan)
    }

    @Test("an unknown rate stays not set, and no interest is estimated from it")
    func loanWithoutRate() throws {
        var typed = entry()
        typed.annualRate = nil
        let plan = try home().savingLoan(typed, today: today)
            .savingDraw(HomeDraw(id: "d1", plannedDate: "2026-02-01", amount: 1_000_000, status: .drawn, drawnOn: "2026-02-01"), today: today)
        let status = try #require(plan.homeStatus)
        #expect(status.loan?.statedRate == nil)
        let summary = HomeStatusSummary(status: status, payments: [], today: today)
        #expect(summary.drawnTotal == 1_000_000)
        #expect(summary.monthlyInterestEstimate == nil, "not nought: the rate is not known")
        let lines = HubAssistantDigest.loanLines(plan, today: today).joined(separator: "\n")
        #expect(lines.contains("rate not set") && lines.contains("EMI not set"), "\(lines)")
        #expect(!lines.contains("0.0%") && !lines.contains("₹0"), "\(lines)")
    }

    @Test("with an EMI and no term, the term is worked out, marked as such, and fits the bank's table")
    func termFromEMI() throws {
        var typed = entry()
        typed.tenureMonths = nil
        // 80 L at 8% over 240 months is 66,915.21 a month.
        typed.emi = 66_915
        var loan = try #require(try home().savingLoan(typed, today: today).homeStatus?.loan)
        #expect(loan.tenureMonths == 240)
        #expect(loan.tenureWorkedOut == true)
        #expect(try HomeLoanSchedule(loan: loan).emiCount == 239)

        // Twelve months before the EMIs start add their interest to what the EMIs repay, and count in the term.
        typed.moratoriumMonths = 12
        typed.firstEMIDate = "2027-02-10"
        typed.emi = 72_269
        loan = try #require(try home().savingLoan(typed, today: today).homeStatus?.loan)
        #expect(loan.tenureMonths == 252)
        #expect(try HomeLoanSchedule(loan: loan).rows.last?.month == 252)

        // Editing with the term left empty works it out again; typing one drops the mark.
        let plan = try home().savingLoan(typed, today: today)
        var again = HomeLoanEntry(loan: loan)
        #expect(again.tenureMonths == nil, "a worked-out term is not offered back as if it had been typed")
        #expect(again.emi == 72_269 && again.moratoriumMonths == 12)
        again.tenureMonths = 180
        let typedTerm = try #require(try plan.savingLoan(again, today: today).homeStatus?.loan)
        #expect(typedTerm.tenureMonths == 180 && typedTerm.tenureWorkedOut == nil)
    }

    @Test("a loan with a missing or impossible figure is refused with the reason")
    func loanRefusals() throws {
        let start = try home()
        func with(_ change: (inout HomeLoanEntry) -> Void) -> () throws -> PlanData {
            var typed = entry()
            change(&typed)
            let value = typed
            return { try start.savingLoan(value, today: today) }
        }
        refused(.missing("lender"), with { $0.lender = " " })
        refused(.missing("amount"), with { $0.amount = nil })
        refused(.badAmount("amount"), with { $0.amount = 0 })
        refused(.badAmount("amount"), with { $0.amount = .infinity })
        refused(.badDate("sanction date"), with { $0.sanctionedOn = "" })
        refused(.badDate("first EMI date"), with { $0.firstEMIDate = "2026-13-01" })
        refused(.firstEMIBeforeSanction, with { $0.firstEMIDate = "2026-01-19" })
        refused(.rateOutOfRange, with { $0.annualRate = 0 })
        refused(.rateOutOfRange, with { $0.annualRate = 101 })
        refused(.badAmount("EMI"), with { $0.emi = -1 })
        refused(.needTermOrEMI, with { $0.tenureMonths = nil })
        refused(.needTermOrEMI, with { $0.tenureMonths = nil; $0.emi = 66_915; $0.annualRate = nil })
        refused(.termOutOfRange, with { $0.tenureMonths = 0 })
        refused(.termOutOfRange, with { $0.tenureMonths = 601 })
        refused(.termOutOfRange, with { $0.moratoriumMonths = 240 })
        refused(.termOutOfRange, with { $0.moratoriumMonths = -1 })
        // 80 L at 8% is 53,333 of interest a month.
        refused(.emiTooLow, with { $0.emi = 50_000 })
        refused(.emiTooLow, with { $0.emi = 50_000; $0.tenureMonths = nil })
    }

    @Test("editing the sanction keeps the draws, the statement account and the recorded rates")
    func editingKeeps() throws {
        var plan = try withLoan()
        plan.homeStatus?.loan?.draws = [HomeDraw(id: "d1", plannedDate: "2026-02-01", amount: 1_000_000)]
        plan.homeStatus?.loan?.rateChanges = [HomeLoanRateChange(id: "2026-05-01-rate", effectiveFrom: "2026-05-01", annualRate: 8.5)]
        plan.homeStatus?.loan?.account = HomeLoanAccount(asOf: "2026-03-01", outstanding: 1_000_000)
        plan.homeStatus?.loan?.scheme = "Sample scheme"
        plan.homeStatus?.loan?.drawRequirements = ["Stage certificate"]
        let before = try #require(plan.homeStatus?.loan)

        var typed = HomeLoanEntry(loan: before)
        typed.amount = 7_500_000
        let after = try #require(try plan.savingLoan(typed, today: today).homeStatus?.loan)
        #expect(after.sanctionedAmount == 7_500_000)
        #expect(after.draws == before.draws && after.rateChanges == before.rateChanges && after.account == before.account)
        #expect(after.scheme == "Sample scheme" && after.drawRequirements == ["Stage certificate"])

        typed.sanctionedOn = "2026-06-01"
        typed.firstEMIDate = "2026-07-10"
        refused(.rateChangeBeforeSanction) { try plan.savingLoan(typed, today: today) }
    }

    @Test("removing the loan takes it and its draws away and leaves the home")
    func removingLoan() throws {
        let plan = try withLoan().removingLoan(today: today)
        #expect(plan.homeStatus?.loan == nil)
        #expect(plan.homeStatus?.phases.count == 5)
        refused(.noLoan) { try plan.removingLoan(today: today) }
    }

    @Test("a plan saved before the term could be worked out still loads and writes no new key")
    func oldLoanStillLoads() throws {
        let json = Data("""
        {"lender":"Sample Bank","scheme":"","sanctionedOn":"2026-01-20","sanctionedAmount":8000000,"annualRate":8,
         "rateBasis":"","tenureMonths":240,"moratoriumMonths":0,"emi":70000,"firstEMIDate":"2026-02-10",
         "draws":[],"drawRequirements":[]}
        """.utf8)
        let loan = try JSONDecoder().decode(HomeLoanStatus.self, from: json)
        #expect(loan.tenureWorkedOut == nil && loan.statedEMI == 70_000)
        #expect(!String(decoding: try JSONEncoder().encode(loan), as: UTF8.self).contains("tenureWorkedOut"))
    }

    // MARK: Draws

    @Test("draws are added in date order, edited in place and deleted")
    func draws() throws {
        let later = HomeDraw(id: "d2", plannedDate: "2026-05-01", amount: 2_000_000, note: "  ")
        let sooner = HomeDraw(id: "d1", plannedDate: "2026-02-01", amount: 1_000_000, status: .drawn, drawnOn: "2026-02-03", note: " First ")
        var plan = try withLoan().savingDraw(later, today: today).savingDraw(sooner, today: today)
        #expect(plan.homeStatus?.loan?.draws.map(\.id) == ["d1", "d2"])
        #expect(plan.homeStatus?.loan?.draws.map(\.note) == ["First", nil])

        var edit = sooner
        edit.status = .planned
        edit.amount = 1_200_000
        plan = try plan.savingDraw(edit, today: today)
        #expect(plan.homeStatus?.loan?.draws.map(\.id) == ["d1", "d2"])
        #expect(plan.homeStatus?.loan?.draws.first?.amount == 1_200_000)
        #expect(plan.homeStatus?.loan?.draws.first?.drawnOn == nil, "only a drawn draw keeps a day")

        plan = try plan.removingDraw(id: "d1", today: today)
        #expect(plan.homeStatus?.loan?.draws.map(\.id) == ["d2"])
        try PlanValidation.validate(plan)
    }

    @Test("a draw without a loan, an amount, a day or a released day is refused")
    func drawRefusals() throws {
        let plan = try withLoan()
        func draw(_ amount: Double = 1, _ day: String = "2026-04-01", _ status: HomeDrawStatus = .planned, _ drawnOn: String? = nil) -> HomeDraw {
            HomeDraw(id: "d1", plannedDate: day, amount: amount, status: status, drawnOn: drawnOn)
        }
        refused(.noLoan) { try home().savingDraw(draw(), today: today) }
        refused(.badAmount("amount")) { try plan.savingDraw(draw(0), today: today) }
        refused(.badAmount("amount")) { try plan.savingDraw(draw(.nan), today: today) }
        refused(.badDate("planned date")) { try plan.savingDraw(draw(1, ""), today: today) }
        refused(.badDate("drawn date")) { try plan.savingDraw(draw(1, "2026-04-01", .drawn), today: today) }
        refused(.badDate("drawn date")) { try plan.savingDraw(draw(1, "2026-04-01", .drawn, "2026-04-31"), today: today) }
        refused(.notFound) { try plan.removingDraw(id: "none", today: today) }
    }

    // MARK: Construction

    @Test("a contract whose amount is not known shows nothing remaining, not nought")
    func constructionWithoutAmount() throws {
        var typed = HomeConstructionEntry()
        typed.builder = "Sample Builders"
        typed.agreementDate = "2026-01-25"
        let plan = try home().savingConstruction(typed, today: today)
        let construction = try #require(plan.homeStatus?.construction)
        #expect(construction.contractAmount == 0 && construction.statedContract == nil)
        #expect(!construction.signedByAllParties && construction.targetDate == nil && construction.stages.isEmpty)
        var payment = PaymentMilestone()
        payment.id = "pay-1"; payment.grossAmount = 100_000; payment.paid = true; payment.date = "2026-02-01"
        let paid = try plan.savingConstructionPayment(payment, today: today)
        let summary = HomeStatusSummary(status: try #require(paid.homeStatus), payments: paid.payments, today: today)
        #expect(summary.constructionPaid == 100_000)
        #expect(summary.constructionRemaining == nil)
        try PlanValidation.validate(paid)
    }

    @Test("stages are added, edited and deleted; editing the contract keeps them and the payments")
    func stagesAndPayments() throws {
        var typed = HomeConstructionEntry()
        typed.builder = "Sample Builders"
        typed.agreementDate = "2026-01-25"
        typed.contractAmount = 3_000_000
        typed.targetDate = "2026-09-30"
        typed.signedByAllParties = true
        var plan = try home().savingConstruction(typed, today: today)
            .savingStage(ConstructionStage(id: "s1", title: " Foundation ", amount: 1_000_000, condition: "Plinth done"), today: today)
            .savingStage(ConstructionStage(id: "s2", title: "Slab", amount: 0, condition: ""), today: today)
        #expect(plan.homeStatus?.construction?.stages.map(\.title) == ["Foundation", "Slab"])
        #expect(plan.homeStatus?.construction?.stages.last?.statedAmount == nil)

        var edited = try #require(plan.homeStatus?.construction?.stages.first)
        edited.status = .complete
        plan = try plan.savingStage(edited, today: today)
        #expect(plan.homeStatus?.construction?.stages.map(\.status) == [.complete, .notStarted])

        var payment = PaymentMilestone()
        payment.id = "pay-1"; payment.grossAmount = 500_000
        plan = try plan.savingConstructionPayment(payment, today: today).savingConstructionPayment(payment, today: today)
        #expect(plan.payments.count == 1 && plan.homeStatus?.construction?.paymentIDs == ["pay-1"])

        var contract = HomeConstructionEntry(construction: try #require(plan.homeStatus?.construction))
        contract.contractAmount = 3_200_000
        plan = try plan.savingConstruction(contract, today: today)
        #expect(plan.homeStatus?.construction?.stages.count == 2)
        #expect(plan.homeStatus?.construction?.paymentIDs == ["pay-1"])
        #expect(plan.homeStatus?.construction?.contractAmount == 3_200_000)

        plan = try plan.removingStage(id: "s2", today: today)
        #expect(plan.homeStatus?.construction?.stages.map(\.id) == ["s1"])
        plan = try plan.removingConstruction(today: today)
        #expect(plan.homeStatus?.construction == nil)
        #expect(plan.payments.map(\.id) == ["pay-1"], "money paid stays on record")
    }

    @Test("a contract or stage that cannot be read is refused")
    func constructionRefusals() throws {
        let start = try home()
        var typed = HomeConstructionEntry()
        typed.builder = "Sample Builders"
        typed.agreementDate = "2026-01-25"
        let plan = try start.savingConstruction(typed, today: today)
        func with(_ change: (inout HomeConstructionEntry) -> Void) -> () throws -> PlanData {
            var copy = typed
            change(&copy)
            let value = copy
            return { try start.savingConstruction(value, today: today) }
        }
        refused(.missing("builder"), with { $0.builder = "" })
        refused(.badDate("agreement date"), with { $0.agreementDate = "" })
        refused(.badDate("target date"), with { $0.targetDate = "next year" })
        refused(.badAmount("contract amount"), with { $0.contractAmount = -1 })
        refused(.noConstruction) { try start.savingStage(ConstructionStage(id: "s", title: "A", amount: 0, condition: ""), today: today) }
        refused(.noConstruction) { try start.savingConstructionPayment(PaymentMilestone(), today: today) }
        refused(.badAmount("amount")) { try plan.savingConstructionPayment(PaymentMilestone(), today: today) }
        refused(.missing("title")) { try plan.savingStage(ConstructionStage(id: "s", title: " ", amount: 0, condition: ""), today: today) }
        refused(.badAmount("amount")) { try plan.savingStage(ConstructionStage(id: "s", title: "A", amount: -2, condition: ""), today: today) }
        refused(.notFound) { try plan.removingStage(id: "none", today: today) }
    }

    // MARK: Documents

    @Test("a document is added, edited and removed, with its file name checked")
    func documents() throws {
        let paper = HomeDocument(id: "doc-1", title: " Sale deed ", reference: " ", date: "2026-01-05", location: " Blue folder ",
                                 status: .pending, note: "", bundledFile: "Sale deed.pdf")
        var plan = try blank().savingDocument(paper, today: today)
        let saved = try #require(plan.homeStatus?.documents.first)
        #expect(saved.title == "Sale deed" && saved.location == "Blue folder")
        #expect(saved.reference == nil && saved.note == nil)
        try PlanValidation.validate(plan)

        var edited = saved
        edited.status = .documentVerified
        plan = try plan.savingDocument(edited, today: today)
        #expect(plan.homeStatus?.documents.map(\.status) == [.documentVerified])

        refused(.missing("title")) { var d = paper; d.title = ""; return try plan.savingDocument(d, today: today) }
        refused(.badDate("date")) { var d = paper; d.date = "2026-02-30"; return try plan.savingDocument(d, today: today) }
        refused(.badFile) { var d = paper; d.bundledFile = "../plan.json"; return try plan.savingDocument(d, today: today) }
        refused(.notFound) { try plan.removingDocument(id: "none", today: today) }
        #expect(try plan.removingDocument(id: "doc-1", today: today).homeStatus?.documents == [])
    }

    @Test("a picked file is stored under one plain PDF name that no other document holds")
    func storedNames() {
        func name(_ suggested: String, _ taken: Set<String> = []) -> String { HomeDocument.storedFileName(for: suggested, taken: taken) }
        #expect(name("Sale deed.pdf") == "Sale deed.pdf")
        #expect(name("../../secret/Sale deed.PDF") == "Sale deed.pdf")
        #expect(name("a\\b:c\n.pdf") == "b c.pdf")
        #expect(name("...hidden") == "hidden.pdf")
        #expect(name("   ") == "Document.pdf")
        #expect(name("Deed.pdf", ["deed.PDF"]) == "Deed 2.pdf")
        #expect(name("Deed.pdf", ["Deed.pdf", "Deed 2.pdf"]) == "Deed 3.pdf")
        let long = name(String(repeating: "x", count: 300) + ".pdf", [])
        #expect(long.count <= 120 && HomeDocument.isValidBundledFile(long))
        for suggested in ["Sale deed.pdf", "../x", "", "a/b/c", ".pdf", "photo.jpg"] {
            #expect(HomeDocument.isValidBundledFile(name(suggested)), "\(suggested)")
        }
    }

    // MARK: To-dos and shopping

    @Test("a to-do is added with its title, step and optional day")
    func todos() throws {
        let plan = try blank().addingTask(id: "todo-1", title: " Call the bank ", detail: "", stage: .sanction, dueDate: "")
        #expect(plan.tasks.map(\.title) == ["Call the bank"])
        #expect(plan.tasks.first?.isOpen == true && plan.tasks.first?.dueDate == "")
        #expect(plan.homeStatus == nil, "a to-do needs no house")
        try PlanValidation.validate(plan)
        refused(.missing("title")) { try plan.addingTask(id: "todo-2", title: "", detail: "", stage: .sanction, dueDate: "") }
        refused(.badDate("due date")) { try plan.addingTask(id: "todo-2", title: "A", detail: "", stage: .sanction, dueDate: "Friday") }
        refused(.alreadySetUp) { try plan.addingTask(id: "todo-1", title: "A", detail: "", stage: .sanction, dueDate: "") }
    }

    @Test("a shopping list starts empty for the month given, and only once")
    func shopping() throws {
        let plan = try blank().startingShoppingList(month: "2026-11", city: " Sample City ")
        #expect(plan.moveIn?.month == "2026-11" && plan.moveIn?.city == "Sample City")
        #expect(plan.moveIn?.items.isEmpty == true && plan.moveIn?.walkthrough == nil)
        try PlanValidation.validate(plan)
        refused(.alreadySetUp) { try plan.startingShoppingList(month: "2026-12", city: "") }
        for month in ["", "2026", "2026-13", "2026-1", "soon"] {
            refused(.badDate("month")) { try blank().startingShoppingList(month: month, city: "") }
        }
    }

    @Test("a plan built from nothing with every part validates and survives a round trip")
    func everythingFromBlank() throws {
        var typed = HomeConstructionEntry()
        typed.builder = "Sample Builders"
        typed.agreementDate = "2026-01-25"
        let plan = try withLoan()
            .savingDraw(HomeDraw(id: "draw-1", plannedDate: "2026-04-01", amount: 1_000_000), today: today)
            .savingConstruction(typed, today: today)
            .savingStage(ConstructionStage(id: "stage-1", title: "Foundation", amount: 100_000, condition: ""), today: today)
            .savingDocument(HomeDocument(id: "doc-1", title: "Deed", location: "", status: .pending, bundledFile: "Deed.pdf"), today: today)
            .addingTask(id: "todo-1", title: "Collect the deed", detail: "", stage: .registration, dueDate: "2026-04-02")
            .startingShoppingList(month: "2026-11", city: "")
        try PlanValidation.validate(plan)
        let again = try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(plan))
        #expect(again.homeStatus == plan.homeStatus && again.moveIn == plan.moveIn)
    }
}
