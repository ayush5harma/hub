import Foundation

/// What each payment on the loan account paid: unpaid interest first, oldest month first, and whatever
/// is left came off the loan (prepaid). The bank applies a credit this way, so the balance equals what it
/// released, plus charges and interest still unpaid, less what was prepaid. The one rule for that split,
/// used when a statement is saved and wherever the split is shown.
///
/// A month the owner had already ticked as paid still takes its money from these payments, when it was
/// ticked for a day the payments cover: otherwise the credit that paid it would pay the next month too.
/// One ticked for an earlier day was paid before these records begin.
public struct HomeLoanPaymentAllocation: Equatable, Sendable {
    /// Rupees of each interest entry, by id, that the payments cover.
    public private(set) var covered: [String: Double] = [:]
    /// For each entry covered in full, the payment that completed it.
    public private(set) var settledBy: [String: String] = [:]
    /// Rupees of each payment, by id, that no interest took.
    public private(set) var prepaid: [String: Double] = [:]
    public private(set) var prepaidTotal = 0.0

    /// A tick may be a few days off the credit's day: the day the transfer was sent, say.
    static let slackDays = 3

    public init(payments: [HomeLoanPayment], interest: [HomeLoanInterestEntry]) {
        func paise(_ value: Double) -> Int { Int(saturating: (value * 100).rounded()) }
        let ordered = payments.enumerated().sorted { ($0.element.paidOn, $0.offset) < ($1.element.paidOn, $1.offset) }.map(\.element)
        guard let first = ordered.first, let start = HeldDay.number(first.paidOn) else { return }
        let floor = HeldDay.text(start - Self.slackDays)
        let rows = interest.enumerated().sorted { ($0.element.appliedOn, $0.offset) < ($1.element.appliedOn, $1.offset) }
            .map(\.element).filter { $0.paidOn.map { $0 >= floor } ?? true }
        var taken: [String: Int] = [:]
        var total = 0
        for payment in ordered {
            var left = max(paise(payment.amount) - paise(payment.charges ?? 0), 0)
            for row in rows where left > 0 && row.appliedOn <= payment.paidOn {
                let owed = paise(row.amount) - taken[row.id, default: 0]
                guard owed > 0 else { continue }
                let part = min(left, owed)
                left -= part
                taken[row.id, default: 0] += part
                if part == owed { settledBy[row.id] = payment.id }
            }
            prepaid[payment.id] = Double(left) / 100
            total += left
        }
        covered = taken.mapValues { Double($0) / 100 }
        prepaidTotal = Double(total) / 100
    }
}
