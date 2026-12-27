import Foundation

/// The facts worth keeping once the house is bought, read from a plan and never written back.
/// An unrecorded figure is nil, never zero, and no date is inferred.
public struct PurchaseRecord: Sendable {
    public struct Decision: Equatable, Sendable {
        public let title: String
        public let date: String
        public let detail: String
    }

    public struct Note: Equatable, Sendable {
        public let title: String
        public let text: String
    }

    public let price: Double?
    /// The day the purchase phase closed, when the house status says it has.
    public let registeredOn: String?
    /// Payments towards the house, earliest first. Construction payments are apart: their page is
    /// Construction & payments, and one payment is listed in one place.
    public let payments: [PaymentMilestone]
    public let constructionPayments: [PaymentMilestone]
    public let decisions: [Decision]
    public let notes: [Note]

    public var paid: Double? { Self.total(payments) }
    public var constructionPaid: Double? { Self.total(constructionPayments) }
    /// Tax withheld for the seller on every payment marked paid; nil while none is recorded.
    public var taxWithheld: Double? {
        let withheld = (payments + constructionPayments).filter(\.paid).reduce(0) { $0 + $1.tdsWithheld }
        return withheld > 0 ? withheld : nil
    }

    /// Whether the plan holds anything that only the purchase record shows. The record is read only:
    /// with nothing in it, its row is left out. What a new plan carries does not count (the placeholder
    /// price, loan and address), nor does what the home's own pages show (the loan, the construction
    /// agreement and its payments, the furniture).
    public static func hasContent(_ plan: PlanData) -> Bool {
        let record = PurchaseRecord(plan: plan)
        let blank = PlanData()
        let inputs = plan.inputs
        let charges = [inputs.stampDuty, inputs.registrationFee, inputs.stampValue, inputs.gst, inputs.mortgageCharges,
                       inputs.otherFees, inputs.bankValuation, inputs.bankAcceptedCost]
        return (record.price != nil && record.price != blank.inputs.price)
            || !record.payments.isEmpty || charges.contains { $0 != nil } || !record.notes.isEmpty
            || (plan.propertyAddress != blank.propertyAddress && !plan.propertyAddress.isEmpty)
            || !plan.banks.isEmpty || !plan.evidence.isEmpty || plan.propertyReview != nil
            || plan.decisionWorkspace != nil || plan.meetingPreparation != nil
    }

    private static func total(_ payments: [PaymentMilestone]) -> Double? {
        let paid = payments.filter(\.paid)
        return paid.isEmpty ? nil : paid.reduce(0) { $0 + $1.grossAmount }
    }

    public init(plan: PlanData) {
        price = plan.inputs.price > 0 ? plan.inputs.price : nil
        let status = plan.homeStatus
        let purchase = status?.phases.first { $0.id == "purchase" } ?? status?.phases.first
        registeredOn = purchase?.status == .done ? purchase?.date : nil

        let construction = Set(status?.construction?.paymentIDs ?? [])
        let dated = plan.payments.sorted { ($0.date.isEmpty ? "9999" : $0.date) < ($1.date.isEmpty ? "9999" : $1.date) }
        payments = dated.filter { !construction.contains($0.id) }
        constructionPayments = dated.filter { construction.contains($0.id) }

        var decisions: [Decision] = []
        func add(_ title: String, _ date: String?, _ detail: String) {
            guard let date, HealthEngine.date(date) != nil else { return }
            decisions.append(Decision(title: title, date: date, detail: detail))
        }
        // The same words were often saved by both the decision tools and the meeting brief.
        func joined(_ parts: [String?]) -> String {
            var seen: [String] = []
            for part in parts {
                let text = (part ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, !seen.contains(text) { seen.append(text) }
            }
            return seen.joined(separator: "\n")
        }
        let outcome = joined([plan.decisionWorkspace?.meetingOutcome, plan.meetingPreparation?.outcome])
        if !outcome.isEmpty { add("Discussion outcome", plan.meetingDate, outcome) }
        let next = joined([plan.decisionWorkspace?.nextAction, plan.meetingPreparation?.nextAction])
        if !next.isEmpty { add("Next step agreed", plan.meetingDate, next) }
        if let loan = status?.loan { add("Loan sanctioned", loan.sanctionedOn, loan.lender) }
        add("Registered", registeredOn, "")
        if let build = status?.construction { add("Construction agreement signed", build.agreementDate, build.builder) }
        self.decisions = decisions.enumerated()
            .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
            .map(\.element)

        let inputNotes = plan.inputs.inputNotes == PurchaseInputs().inputNotes ? "" : plan.inputs.inputNotes
        notes = [("Meeting notes", plan.meetingNotes), ("General notes", plan.generalNotes), ("Notes on the figures", inputNotes)]
            .compactMap { title, text in
                let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : Note(title: title, text: text)
            }
    }
}
