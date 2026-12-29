import Foundation

// Everything a person types to set a home up inside the app. Each edit returns a new plan or says in
// one sentence why it cannot, so a form can show the reason and the saved plan is never half changed.
//
// "Not set" for a loan's rate or EMI and for a contract's or stage's amount is stored as 0: LoanPlan
// already reads it that way, and no real loan or contract has one of those at nought.

public enum HomeSetupError: LocalizedError, Equatable, Sendable {
    case missing(String)
    case badDate(String)
    case badAmount(String)
    case rateOutOfRange
    case needTermOrEMI
    case termOutOfRange
    case emiTooLow
    case firstEMIBeforeSanction
    case rateChangeBeforeSanction
    case badFile
    case alreadySetUp
    case notFound
    case noHome
    case noLoan
    case noConstruction

    public var errorDescription: String? {
        switch self {
        case .missing(let field): "Enter the \(field)."
        case .badDate(let field): "Pick the \(field)."
        case .badAmount(let field): "The \(field) has to be more than zero."
        case .rateOutOfRange: "The rate has to be above 0% and at most 100% a year, or left empty."
        case .needTermOrEMI: "Enter the term. An EMI with the rate is enough to work it out."
        case .termOutOfRange: "The term has to be 1 to 600 months, and longer than the months before EMIs start."
        case .emiTooLow: "That EMI does not cover a month's interest, so the loan would never end."
        case .firstEMIBeforeSanction: "The first EMI cannot be before the sanction date."
        case .rateChangeBeforeSanction: "A rate change is recorded before that sanction date."
        case .badFile: "That file cannot be stored under this name."
        case .alreadySetUp: "This is already set up."
        case .notFound: "That is no longer in the plan."
        case .noHome: "Set up your home first."
        case .noLoan: "Add the loan first."
        case .noConstruction: "Add the construction agreement first."
        }
    }
}

/// Where a purchase can stand, as a short list of the steps each kind goes through. The ids are the
/// ones the pages already read: "purchase" gives the registration day, "handover" the Handover page.
public enum HomeTemplate: String, CaseIterable, Identifiable, Sendable {
    case plotAndBuild, underConstruction, readyToMove, owned

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .plotAndBuild: "Buying a plot and building"
        case .underConstruction: "Buying a flat under construction"
        case .readyToMove: "Buying, ready to move in"
        case .owned: "Already own it"
        }
    }

    public var phases: [(id: String, title: String)] {
        switch self {
        case .plotAndBuild:
            [("purchase", "Buy the plot"), ("loan", "Loan"), ("construction", "Build"), ("handover", "Move in"), ("repayment", "Repay")]
        case .underConstruction:
            [("purchase", "Book the flat"), ("loan", "Loan"), ("construction", "Construction"), ("handover", "Possession"),
             ("repayment", "Repay")]
        case .readyToMove:
            [("purchase", "Buy the flat"), ("loan", "Loan"), ("handover", "Move in"), ("repayment", "Repay")]
        case .owned:
            [("purchase", "Bought"), ("handover", "Move in"), ("repayment", "Repay")]
        }
    }

    /// The step the form starts on; the person changes it.
    public var usualPhaseID: String { self == .owned ? "repayment" : "purchase" }
}

/// The sanction as it is typed. An empty rate, EMI or moratorium stays nil.
public struct HomeLoanEntry: Equatable, Sendable {
    public var lender = ""
    public var amount: Double?
    public var sanctionedOn = ""
    public var annualRate: Double?
    public var tenureMonths: Int?
    public var emi: Double?
    public var moratoriumMonths: Int?
    public var firstEMIDate = ""

    public static let termLimit = 600

    public init() {}

    public init(loan: HomeLoanStatus) {
        lender = loan.lender
        amount = loan.sanctionedAmount > 0 ? loan.sanctionedAmount : nil
        sanctionedOn = loan.sanctionedOn
        annualRate = loan.statedRate
        // A term the app worked out is worked out again, not offered back as if it had been typed.
        tenureMonths = loan.tenureWorkedOut == true ? nil : loan.tenureMonths
        emi = loan.statedEMI
        moratoriumMonths = loan.moratoriumMonths == 0 ? nil : loan.moratoriumMonths
        firstEMIDate = loan.firstEMIDate
    }

    /// The loan these entries make. What this form does not ask (draws, the statement account,
    /// recorded rate changes, the lender's notes) is carried over from `existing`.
    public func loan(keeping existing: HomeLoanStatus?) throws(HomeSetupError) -> HomeLoanStatus {
        let lender = lender.trimmed
        guard !lender.isEmpty else { throw .missing("lender") }
        guard let amount else { throw .missing("amount") }
        guard amount.isFinite, amount > 0 else { throw .badAmount("amount") }
        guard HealthEngine.date(sanctionedOn) != nil else { throw .badDate("sanction date") }
        guard HealthEngine.date(firstEMIDate) != nil else { throw .badDate("first EMI date") }
        guard firstEMIDate >= sanctionedOn else { throw .firstEMIBeforeSanction }
        if let annualRate, !(annualRate.isFinite && annualRate > 0 && annualRate <= 100) { throw .rateOutOfRange }
        if let emi, !(emi.isFinite && emi > 0) { throw .badAmount("EMI") }
        let moratorium = moratoriumMonths ?? 0
        guard moratorium >= 0, moratorium < Self.termLimit else { throw .termOutOfRange }
        if let changes = existing?.rateChanges, changes.contains(where: { $0.effectiveFrom < sanctionedOn }) {
            throw .rateChangeBeforeSanction
        }

        // What the EMIs have to repay: the amount, and each month before them adds its interest.
        var due: Decimal?
        if let annualRate, let principal = HomeLoanSchedule.decimal(amount), let rate = HomeLoanSchedule.decimal(annualRate) {
            due = principal + Decimal(moratorium) * HomeLoanSchedule.paise(principal * rate / 1200)
            if let emi, let instalment = HomeLoanSchedule.decimal(emi), let owed = due,
               instalment <= HomeLoanSchedule.paise(owed * rate / 1200) {
                throw .emiTooLow
            }
        }

        let tenure: Int
        var workedOut: Bool?
        if let tenureMonths {
            guard tenureMonths > moratorium, tenureMonths <= Self.termLimit else { throw .termOutOfRange }
            tenure = tenureMonths
        } else {
            guard let emi, let annualRate, let due, let instalment = HomeLoanSchedule.decimal(emi),
                  let rate = HomeLoanSchedule.decimal(annualRate) else { throw .needTermOrEMI }
            tenure = try Self.months(repaying: due, emi: instalment, rate: rate, after: moratorium)
            workedOut = true
        }

        var loan = existing ?? HomeLoanStatus(lender: "", scheme: "", sanctionedOn: "", sanctionedAmount: 0, annualRate: 0,
                                              rateBasis: "", tenureMonths: 1, moratoriumMonths: 0, emi: 0, firstEMIDate: "")
        loan.lender = lender
        loan.sanctionedAmount = amount
        loan.sanctionedOn = sanctionedOn
        loan.annualRate = annualRate ?? 0
        loan.tenureMonths = tenure
        loan.tenureWorkedOut = workedOut
        loan.moratoriumMonths = moratorium
        loan.emi = emi ?? 0
        loan.firstEMIDate = firstEMIDate
        return loan
    }

    /// The month, counted from the sanction, in which the EMI clears `due`: worked month by month as
    /// HomeLoanSchedule does. A last payment within 1% over the EMI ends the term there, because a
    /// lender's EMI is rounded to the rupee and would otherwise spill a few rupees into one more month.
    private static func months(repaying due: Decimal, emi: Decimal, rate: Decimal, after moratorium: Int)
        throws(HomeSetupError) -> Int {
        var due = due
        var month = moratorium + 1
        while month <= termLimit {
            let interest = HomeLoanSchedule.paise(due * rate / 1200)
            if due + interest <= emi + emi / 100 { return month }
            due -= emi - interest
            month += 1
        }
        throw .termOutOfRange
    }
}

/// The construction agreement as it is typed.
public struct HomeConstructionEntry: Equatable, Sendable {
    public var builder = ""
    public var agreementDate = ""
    public var contractAmount: Double?
    /// "" when no target date was agreed or it is not known.
    public var targetDate = ""
    public var durationNote = ""
    public var signedByAllParties = false
    /// The latest word from the site and the day it was given; "" for either when there is none.
    public var lastProgress = ""
    public var lastProgressDate = ""

    public init() {}

    public init(construction: HomeConstruction) {
        builder = construction.builder
        agreementDate = construction.agreementDate
        contractAmount = construction.statedContract
        targetDate = construction.targetDate ?? ""
        durationNote = construction.durationNote
        signedByAllParties = construction.signedByAllParties
        lastProgress = construction.lastProgress ?? ""
        lastProgressDate = construction.lastProgressDate ?? ""
    }
}

public extension HomeLoanStatus {
    /// The sanction's rate, or nil when it was not entered.
    var statedRate: Double? { annualRate > 0 ? annualRate : nil }
    var statedEMI: Double? { emi > 0 ? emi : nil }
}

public extension HomeConstruction {
    var statedContract: Double? { contractAmount > 0 ? contractAmount : nil }
}

public extension ConstructionStage {
    var statedAmount: Double? { amount > 0 ? amount : nil }
}

public extension HomeDocument {
    /// The name a picked PDF is stored under: its own name made safe for one folder, with a number
    /// added when another document already has it (file names on the phone ignore case).
    static func storedFileName(for suggested: String, taken: Set<String>) -> String {
        var base = suggested.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        if base.lowercased().hasSuffix(".pdf") { base = String(base.dropLast(4)) }
        base = base.replacingOccurrences(of: ":", with: " ")
        base.unicodeScalars.removeAll { CharacterSet.controlCharacters.contains($0) }
        base = String(base.drop { $0 == "." || $0 == " " }).trimmed
        // 100 characters leaves room for the number and ".pdf" within isValidBundledFile's 120, and
        // 200 bytes within the file system's 255.
        while base.count > 100 || base.utf8.count > 200 { base.removeLast() }
        if base.isEmpty { base = "Document" }
        let used = Set(taken.map { $0.lowercased() })
        var name = "\(base).pdf"
        var number = 2
        while used.contains(name.lowercased()) {
            name = "\(base) \(number).pdf"
            number += 1
        }
        return name
    }
}

public extension PlanData {
    // MARK: The home

    /// Names the home and lays out its steps. Steps before the current one are done, without dates:
    /// the person adds the ones they know. A record another form already started keeps everything.
    func settingUpHome(name: String, template: HomeTemplate, currentPhaseID: String, today: String)
        throws(HomeSetupError) -> PlanData {
        let name = name.trimmed
        guard !name.isEmpty else { throw .missing("name") }
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        guard homeStatus?.phases.isEmpty ?? true else { throw .alreadySetUp }
        guard let current = template.phases.firstIndex(where: { $0.id == currentPhaseID }) else { throw .notFound }
        var status = homeStatus ?? HomeStatus(asOf: today)
        status.asOf = today
        status.phases = template.phases.enumerated().map { index, phase in
            HomePhase(id: phase.id, title: phase.title,
                      status: index < current ? .done : index == current ? .current : .upcoming)
        }
        var plan = self
        plan.propertyName = name
        plan.homeStatus = status
        return plan
    }

    /// Moves the person to another step and records the days they know. `current` nil leaves the
    /// steps' marks alone and "" marks them all done; an empty date removes that step's date.
    /// `headline` nil leaves the line at the top of Home as it is.
    func updatingHomePhases(current: String?, dates: [String: String], headline: String? = nil, today: String)
        throws(HomeSetupError) -> PlanData {
        guard var status = homeStatus, !status.phases.isEmpty else { throw .noHome }
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        let ids = status.phases.map(\.id)
        guard dates.keys.allSatisfy(ids.contains) else { throw .notFound }
        guard dates.values.allSatisfy({ $0.isEmpty || HealthEngine.date($0) != nil }) else { throw .badDate("date") }
        if let current {
            let index = current.isEmpty ? status.phases.count : ids.firstIndex(of: current)
            guard let index else { throw .notFound }
            for position in status.phases.indices {
                status.phases[position].status = position < index ? .done : position == index ? .current : .upcoming
            }
        }
        for position in status.phases.indices {
            guard let date = dates[status.phases[position].id] else { continue }
            status.phases[position].date = date.isEmpty ? nil : date
        }
        if let headline { status.headline = headline.trimmed }
        status.asOf = today
        var plan = self
        plan.homeStatus = status
        return plan
    }

    // MARK: The loan and its draws

    func savingLoan(_ entry: HomeLoanEntry, today: String) throws(HomeSetupError) -> PlanData {
        let loan = try entry.loan(keeping: homeStatus?.loan)
        return try editingHome(today: today) { status throws(HomeSetupError) in status.loan = loan }
    }

    func removingLoan(today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.loan != nil else { throw .noLoan }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.loan = nil }
    }

    /// Adds the draw, or replaces the one with its id. Draws stay in the order of their dates.
    func savingDraw(_ draw: HomeDraw, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.loan != nil else { throw .noLoan }
        var draw = draw
        guard draw.amount.isFinite, draw.amount > 0 else { throw .badAmount("amount") }
        guard HealthEngine.date(draw.plannedDate) != nil else { throw .badDate("planned date") }
        if draw.status == .drawn {
            guard let day = draw.drawnOn, HealthEngine.date(day) != nil else { throw .badDate("drawn date") }
        } else {
            draw.drawnOn = nil
        }
        draw.note = draw.note?.trimmedOrNil
        return try editingHome(today: today) { status throws(HomeSetupError) in
            var draws = status.loan?.draws ?? []
            draws.replaceOrAppend(draw)
            status.loan?.draws = draws.enumerated()
                .sorted { ($0.element.plannedDate, $0.offset) < ($1.element.plannedDate, $1.offset) }
                .map(\.element)
        }
    }

    func removingDraw(id: String, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.loan?.draws.contains(where: { $0.id == id }) == true else { throw .notFound }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.loan?.draws.removeAll { $0.id == id } }
    }

    // MARK: Construction

    /// Adds or edits the agreement; its stages, payments and recorded progress stay.
    func savingConstruction(_ entry: HomeConstructionEntry, today: String) throws(HomeSetupError) -> PlanData {
        let builder = entry.builder.trimmed
        guard !builder.isEmpty else { throw .missing("builder") }
        guard HealthEngine.date(entry.agreementDate) != nil else { throw .badDate("agreement date") }
        guard entry.targetDate.isEmpty || HealthEngine.date(entry.targetDate) != nil else { throw .badDate("target date") }
        if let amount = entry.contractAmount, !(amount.isFinite && amount >= 0) { throw .badAmount("contract amount") }
        let progress = entry.lastProgress.trimmedOrNil
        // A day with no words says nothing, so it goes with them.
        let progressDate = progress == nil || entry.lastProgressDate.isEmpty ? nil : entry.lastProgressDate
        if let progressDate, HealthEngine.date(progressDate) == nil { throw .badDate("progress date") }
        var construction = homeStatus?.construction
            ?? HomeConstruction(builder: builder, agreementDate: entry.agreementDate, contractAmount: 0)
        construction.builder = builder
        construction.agreementDate = entry.agreementDate
        construction.contractAmount = entry.contractAmount ?? 0
        construction.targetDate = entry.targetDate.isEmpty ? nil : entry.targetDate
        construction.durationNote = entry.durationNote.trimmed
        construction.signedByAllParties = entry.signedByAllParties
        construction.lastProgress = progress
        construction.lastProgressDate = progressDate
        return try editingHome(today: today) { status throws(HomeSetupError) in status.construction = construction }
    }

    /// The payments stay: money paid is on record whether or not the agreement is.
    func removingConstruction(today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.construction != nil else { throw .noConstruction }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.construction = nil }
    }

    func savingStage(_ stage: ConstructionStage, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.construction != nil else { throw .noConstruction }
        var stage = stage
        stage.title = stage.title.trimmed
        guard !stage.title.isEmpty else { throw .missing("title") }
        guard stage.amount.isFinite, stage.amount >= 0 else { throw .badAmount("amount") }
        stage.condition = stage.condition.trimmed
        stage.note = stage.note?.trimmedOrNil
        return try editingHome(today: today) { status throws(HomeSetupError) in status.construction?.stages.replaceOrAppend(stage) }
    }

    func removingStage(id: String, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.construction?.stages.contains(where: { $0.id == id }) == true else { throw .notFound }
        return try editingHome(today: today) { status throws(HomeSetupError) in
            status.construction?.stages.removeAll { $0.id == id }
        }
    }

    /// Adds or replaces a payment and counts it against the agreement.
    func savingConstructionPayment(_ payment: PaymentMilestone, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.construction != nil else { throw .noConstruction }
        guard AmountLimit.holds(payment.grossAmount), payment.grossAmount > 0 else { throw .badAmount("amount") }
        var plan = try editingHome(today: today) { status throws(HomeSetupError) in
            if status.construction?.paymentIDs.contains(payment.id) == false {
                status.construction?.paymentIDs.append(payment.id)
            }
        }
        plan.payments.replaceOrAppend(payment)
        return plan
    }

    // MARK: Payments

    /// Adds or replaces a payment without counting it against a construction agreement: one made before
    /// there is an agreement (a token, the plot) is still a payment.
    func savingPayment(_ payment: PaymentMilestone, today: String) throws(HomeSetupError) -> PlanData {
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        guard AmountLimit.holds(payment.grossAmount), payment.grossAmount > 0 else { throw .badAmount("amount") }
        var plan = self
        plan.payments.replaceOrAppend(payment)
        return plan
    }

    /// Counts a payment against the construction agreement, or stops counting it: a token paid to the
    /// builder before the agreement was entered is part of what was paid. Nothing without an agreement.
    func countingPayment(id: String, againstAgreement counted: Bool, today: String) throws(HomeSetupError) -> PlanData {
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        guard payments.contains(where: { $0.id == id }) else { throw .notFound }
        var plan = self
        guard var ids = plan.homeStatus?.construction?.paymentIDs, ids.contains(id) != counted else { return plan }
        if counted { ids.append(id) } else { ids.removeAll { $0 == id } }
        plan.homeStatus?.construction?.paymentIDs = ids
        return plan
    }

    /// Takes a payment off the plan and off the agreement's count, so no total still adds it.
    func removingPayment(id: String, today: String) throws(HomeSetupError) -> PlanData {
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        guard payments.contains(where: { $0.id == id }) else { throw .notFound }
        var plan = self
        plan.payments.removeAll { $0.id == id }
        plan.homeStatus?.construction?.paymentIDs.removeAll { $0 == id }
        return plan
    }

    // MARK: Open questions

    /// Adds a question or replaces the one with its id. Whether it is answered and the draw it asks
    /// about come with `question`, so changing its words keeps them.
    func savingQuestion(_ question: HomeQuestion, today: String) throws(HomeSetupError) -> PlanData {
        var question = question
        question.title = question.title.trimmed
        question.detail = question.detail.trimmed
        question.dueDate = question.dueDate?.trimmedOrNil
        guard !question.title.isEmpty else { throw .missing("question") }
        if let due = question.dueDate, HealthEngine.date(due) == nil { throw .badDate("due date") }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.questions.replaceOrAppend(question) }
    }

    func removingQuestion(id: String, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.questions.contains(where: { $0.id == id }) == true else { throw .notFound }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.questions.removeAll { $0.id == id } }
    }

    // MARK: Documents

    func savingDocument(_ document: HomeDocument, today: String) throws(HomeSetupError) -> PlanData {
        var document = document
        document.title = document.title.trimmed
        guard !document.title.isEmpty else { throw .missing("title") }
        if let date = document.date, HealthEngine.date(date) == nil { throw .badDate("date") }
        if let file = document.bundledFile, !HomeDocument.isValidBundledFile(file) { throw .badFile }
        document.reference = document.reference?.trimmedOrNil
        document.location = document.location.trimmed
        document.note = document.note?.trimmedOrNil
        return try editingHome(today: today) { status throws(HomeSetupError) in status.documents.replaceOrAppend(document) }
    }

    func removingDocument(id: String, today: String) throws(HomeSetupError) -> PlanData {
        guard homeStatus?.documents.contains(where: { $0.id == id }) == true else { throw .notFound }
        return try editingHome(today: today) { status throws(HomeSetupError) in status.documents.removeAll { $0.id == id } }
    }

    // MARK: To-dos and shopping

    /// Takes a to-do off the plan for good, one the person typed or one the plan came with. "No longer
    /// applies" is the other way out and keeps the record. A linked reminder is left in Reminders.
    func removingTask(id: String) throws(HomeSetupError) -> PlanData {
        guard tasks.contains(where: { $0.id == id }) else { throw .notFound }
        var plan = self
        plan.tasks.removeAll { $0.id == id }
        return plan
    }

    func addingTask(id: String, title: String, detail: String, stage: PurchaseStage, dueDate: String)
        throws(HomeSetupError) -> PlanData {
        let title = title.trimmed
        guard !title.isEmpty else { throw .missing("title") }
        guard dueDate.isEmpty || HealthEngine.date(dueDate) != nil else { throw .badDate("due date") }
        guard !tasks.contains(where: { $0.id == id }) else { throw .alreadySetUp }
        var plan = self
        plan.tasks.append(JourneyTask(id: id, stage: stage, title: title, detail: detail.trimmed, dueDate: dueDate))
        return plan
    }

    /// An empty list for the month the person moves in.
    func startingShoppingList(month: String, city: String) throws(HomeSetupError) -> PlanData {
        guard moveIn == nil else { throw .alreadySetUp }
        // A month is right when its first day is a real day.
        guard month.count == 7, HealthEngine.date(month + "-01") != nil else { throw .badDate("month") }
        var plan = self
        plan.moveIn = MoveInPlan(month: month, city: city.trimmed)
        return plan
    }

    /// The month and city prices are asked for; the items stay.
    func changingShoppingList(month: String, city: String) throws(HomeSetupError) -> PlanData {
        guard var list = moveIn else { throw .notFound }
        guard month.count == 7, HealthEngine.date(month + "-01") != nil else { throw .badDate("month") }
        list.month = month
        list.city = city.trimmed
        var plan = self
        plan.moveIn = list
        return plan
    }

    /// An edit of the house record, which the first fact typed about it creates.
    private func editingHome(today: String, _ edit: (inout HomeStatus) throws(HomeSetupError) -> Void)
        throws(HomeSetupError) -> PlanData {
        guard HealthEngine.date(today) != nil else { throw .badDate("today") }
        var status = homeStatus ?? HomeStatus(asOf: today)
        try edit(&status)
        var plan = self
        plan.homeStatus = status
        return plan
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedOrNil: String? { trimmed.isEmpty ? nil : trimmed }
}

private extension Array where Element: Identifiable {
    mutating func replaceOrAppend(_ element: Element) {
        if let index = firstIndex(where: { $0.id == element.id }) { self[index] = element } else { append(element) }
    }
}
