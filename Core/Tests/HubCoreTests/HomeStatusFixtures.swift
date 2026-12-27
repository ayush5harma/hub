import Foundation
@testable import HubCore

/// Invented house, lender and amounts; the owner's records never appear in tests.
enum HomeStatusFixtures {
    static func draw(_ id: String, _ date: String, _ amount: Double, _ status: HomeDrawStatus = .planned,
                     drawnOn: String? = nil) -> HomeDraw {
        HomeDraw(id: id, plannedDate: date, amount: amount, status: status, drawnOn: drawnOn)
    }

    static func loan(draws: [HomeDraw]? = nil) -> HomeLoanStatus {
        HomeLoanStatus(
            lender: "Sample Bank", scheme: "Sample home loan", sanctionedOn: "2026-01-20", sanctionedAmount: 8_000_000,
            annualRate: 8, rateBasis: "Floating, sample basis", tenureMonths: 240, moratoriumMonths: 12, emi: 70_000,
            firstEMIDate: "2027-02-10", sanctionValidUntil: "2026-07-20",
            draws: draws ?? [
                draw("d1", "2026-02-01", 3_000_000, .drawn, drawnOn: "2026-02-02"),
                draw("d2", "2026-03-01", 1_500_000, .unconfirmed),
                draw("d3", "2026-05-01", 2_000_000),
                draw("d4", "2026-08-01", 1_500_000)
            ],
            drawRequirements: ["Stage certificate", "Bills"])
    }

    static func construction() -> HomeConstruction {
        HomeConstruction(
            builder: "Sample Builders", agreementDate: "2026-01-25", contractAmount: 3_000_000,
            durationNote: "Eight months", targetDate: "2026-09-30", signedByAllParties: true,
            stages: [
                ConstructionStage(id: "s1", title: "Foundation", amount: 1_000_000, condition: "Plinth done", status: .complete),
                ConstructionStage(id: "s2", title: "Slab", amount: 800_000, condition: "Slab cast", status: .inProgress),
                ConstructionStage(id: "s3", title: "Walls", amount: 700_000, condition: "Walls up"),
                ConstructionStage(id: "s4", title: "Handover", amount: 500_000, condition: "Keys")
            ],
            paymentIDs: ["pay-a", "pay-b", "pay-c"])
    }

    static func status() -> HomeStatus {
        HomeStatus(
            asOf: "2026-03-10", headline: "Sample headline",
            phases: [
                HomePhase(id: "purchase", title: "Purchase", status: .done, date: "2026-01-28", summary: "Deed registered"),
                HomePhase(id: "build", title: "Construction", status: .current, date: "2026-09-30", summary: "Under way"),
                HomePhase(id: "repay", title: "Repayment", status: .upcoming, date: "2027-02-10", summary: "First EMI")
            ],
            ownership: [HomeFact(id: "plot", label: "Plot", value: "Plot 7", source: "Sample deed", status: .documentVerified)],
            documents: [HomeDocument(id: "deed", title: "Sale deed", kind: .deed, reference: "R-1", date: "2026-01-28",
                                     location: "Sample file", status: .documentVerified)],
            loan: loan(), construction: construction(),
            questions: [
                HomeQuestion(id: "q-receipts", title: "Receipts", dueDate: "2026-03-20"),
                HomeQuestion(id: "q-signed", title: "Signatures", dueDate: "2026-03-12"),
                HomeQuestion(id: "q-open", title: "No date"),
                HomeQuestion(id: "q-done", title: "Settled", dueDate: "2026-03-11", resolved: true)
            ])
    }

    static func payment(_ id: String, _ amount: Double, paid: Bool) -> PaymentMilestone {
        var payment = PaymentMilestone()
        payment.id = id; payment.grossAmount = amount; payment.paid = paid
        return payment
    }

    static func payments() -> [PaymentMilestone] {
        [payment("pay-a", 1_000_000, paid: true), payment("pay-b", 200_000, paid: true),
         payment("pay-c", 500_000, paid: false), payment("other", 9_999_999, paid: true)]
    }
}
