import Foundation
import HubCore

/// The saves the tax page makes. Each is checked as the plan is on load (HubValidation), so a save can
/// never leave a plan the next launch sets aside. They return whether the plan changed.
extension PlanStore {
    @discardableResult func saveTaxYear(_ record: TaxYearRecord) -> Bool {
        var next = financeWorkspace
        next.taxYear = record
        return saveTaxChange(next)
    }

    /// Changes the record as it is saved now, not as a sheet last saw it.
    @discardableResult func changeTaxYear(_ change: (TaxYearRecord) -> TaxYearRecord) -> Bool {
        guard let record = financeWorkspace.taxYear else { return false }
        return saveTaxYear(change(record))
    }

    /// Applies a file import in one save: worked out against the plan as it is now and checked whole, so a
    /// failure saves nothing.
    func applyTaxImport(_ review: TaxImportReview) throws {
        let next = try review.applied(to: financeWorkspace)
        guard next != financeWorkspace else { return }
        try HubValidation.validate(next)
        financeWorkspace = next
    }

    /// Writes the offered amount to the roadmap reminder: only ever on the owner's Apply.
    @discardableResult func applyAdvanceOffer(_ offer: TaxAdvanceOffer) -> Bool {
        var next = financeWorkspace
        guard let roadmap = next.roadmap else { return false }
        next.roadmap = TaxPage.applying(offer, to: roadmap)
        return saveTaxChange(next)
    }

    private func saveTaxChange(_ next: FinanceWorkspace) -> Bool {
        guard next != financeWorkspace, (try? HubValidation.validate(next)) != nil else { return false }
        financeWorkspace = next
        return true
    }
}
