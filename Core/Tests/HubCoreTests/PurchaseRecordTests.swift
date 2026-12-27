import Foundation
import Testing
@testable import HubCore

/// Fictional figures only.
struct PurchaseRecordTests {
    private func payment(_ id: String, _ date: String, _ gross: Double, tds: Double = 0, paid: Bool = true) -> PaymentMilestone {
        var payment = PaymentMilestone()
        payment.id = id; payment.title = id; payment.date = date
        payment.grossAmount = gross; payment.tdsWithheld = tds; payment.paid = paid
        return payment
    }

    private func plan() -> PlanData {
        var plan = PlanData()
        plan.inputs.price = 11_500_000
        plan.payments = [payment("stage", "2026-12-06", 560_000, paid: false),
                         payment("registry", "2026-10-29", 4_500_000, tds: 45_000),
                         payment("token", "2026-10-19", 200_000),
                         payment("footing", "2026-10-30", 700_000)]
        plan.homeStatus = HomeStatus(
            asOf: "2026-11-16",
            phases: [HomePhase(id: "purchase", title: "Purchase", status: .done, date: "2026-10-29")],
            loan: HomeLoanStatus(lender: "Example Bank", scheme: "", sanctionedOn: "2026-10-20", sanctionedAmount: 8_000_000,
                                 annualRate: 8, rateBasis: "", tenureMonths: 240, moratoriumMonths: 0, emi: 0, firstEMIDate: ""),
            construction: HomeConstruction(builder: "Example Builder", agreementDate: "2026-10-29", contractAmount: 2_000_000,
                                           paymentIDs: ["footing", "stage"]))
        return plan
    }

    @Test func splitsHousePaymentsFromConstructionAndTotalsOnlyWhatWasPaid() {
        let record = PurchaseRecord(plan: plan())
        #expect(record.price == 11_500_000)
        #expect(record.payments.map(\.id) == ["token", "registry"])
        #expect(record.constructionPayments.map(\.id) == ["footing", "stage"])
        #expect(record.paid == 4_700_000)
        #expect(record.constructionPaid == 700_000)
        #expect(record.taxWithheld == 45_000)
    }

    @Test func datesComeFromTheRecordsAndAreNeverGuessed() {
        var saved = plan()
        saved.meetingDate = "2026-10-18"
        saved.decisionWorkspace = DecisionWorkspace(meetingOutcome: "Agreed the price", nextAction: "")
        var preparation = MeetingPreparation()
        preparation.outcome = "Agreed the price"
        preparation.nextAction = "Send the draft"
        saved.meetingPreparation = preparation
        let record = PurchaseRecord(plan: saved)
        #expect(record.registeredOn == "2026-10-29")
        #expect(record.decisions.map(\.title) == ["Discussion outcome", "Next step agreed", "Loan sanctioned",
                                                  "Registered", "Construction agreement signed"])
        #expect(record.decisions.map(\.date) == ["2026-10-18", "2026-10-18", "2026-10-20", "2026-10-29", "2026-10-29"])
        #expect(record.decisions.first?.detail == "Agreed the price", "the same words saved twice show once")
    }

    @Test func aPlanWithNothingOfItsOwnHasNoRecordToShow() {
        // What a new plan carries (the placeholder price, loan and address) is not a record of anything.
        #expect(!PurchaseRecord.hasContent(PlanData()))
        // A home set up in the app is on its own pages; it does not by itself make a purchase record.
        var set = PlanData()
        set.homeStatus = plan().homeStatus
        set.payments = [payment("footing", "2026-10-30", 700_000)]
        set.homeStatus?.construction?.paymentIDs = ["footing"]
        #expect(!PurchaseRecord.hasContent(set))

        let entries: [(String, (inout PlanData) -> Void)] = [
            ("price", { $0.inputs.price = 11_500_000 }),
            ("a payment to the seller", { $0.payments = [payment("token", "2026-10-19", 200_000)] }),
            ("stamp duty", { $0.inputs.stampDuty = 90_000 }),
            ("an address", { $0.propertyAddress = "1 Sample Road" }),
            ("notes", { $0.generalNotes = "Ask for the original" }),
            ("a meeting outcome", { $0.decisionWorkspace = DecisionWorkspace(meetingOutcome: "Agreed", nextAction: "") }),
            ("a bank offer", { $0.banks = [BankOffer(id: "a", name: "Sample Bank", product: "Home loan")] }),
            ("meeting papers", { $0.meetingPreparation = MeetingPreparation() }),
        ]
        for (name, enter) in entries {
            var one = PlanData()
            enter(&one)
            #expect(PurchaseRecord.hasContent(one), "\(name)")
        }
    }

    @Test func anEmptyPlanSaysNothingRatherThanZero() {
        var empty = PlanData()
        empty.inputs.price = 0
        empty.inputs.inputNotes = PurchaseInputs().inputNotes
        let record = PurchaseRecord(plan: empty)
        #expect(record.price == nil)
        #expect(record.registeredOn == nil)
        #expect(record.paid == nil)
        #expect(record.constructionPaid == nil)
        #expect(record.taxWithheld == nil)
        #expect(record.decisions.isEmpty)
        #expect(record.notes.isEmpty, "the app's own placeholder note is not the owner's")
    }

    @Test func notesKeepTheOwnersWords() {
        var saved = PlanData()
        saved.meetingNotes = "Gate colour is fixed by the society."
        saved.generalNotes = "  "
        saved.inputs.inputNotes = "Stamp duty from the receipt."
        #expect(PurchaseRecord(plan: saved).notes.map(\.title) == ["Meeting notes", "Notes on the figures"])
    }
}
