import Foundation

/// What a statement would change in a loan Hub already has: each change in words for the owner to read,
/// what was already recorded, and the loan as it would be saved. Nothing is removed, and a row the
/// statement does not mention is left as it is, so a statement of a few months cannot undo older ones.
public struct LoanStatementReview: Equatable, Sendable {
    public struct Change: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case balance, release, interest, payment }
        public let kind: Kind
        public let text: String
    }

    public let changes: [Change]
    /// Releases, months and payments on the statement that Hub already holds.
    public let alreadyRecorded: Int
    public let notices: [String]
    public let olderThanHub: Bool
    public let current: HomeLoanStatus
    public let loan: HomeLoanStatus

    /// True also when no figure changes but the statement's day moves on.
    public var hasSomethingToSave: Bool { !olderThanHub && loan != current }
    public var isNewerDateOnly: Bool {
        hasSomethingToSave && changes.isEmpty && (current.account.map { (loan.account?.asOf ?? "") > $0.asOf } ?? false)
    }

    private static let amountSlack = 1.0
    private static let daySlack = 3

    public static func make(loan current: HomeLoanStatus, statement: LoanStatement) throws -> LoanStatementReview {
        let before = current.account
        if let expected = before?.accountLast4, let found = statement.accountLast4, expected != found {
            throw LoanStatementError.otherAccount(expected: expected, found: found)
        }
        // The balance is as of the last day covered, which a statement of an old period downloaded today
        // does not share with its download day.
        let asOf = min(statement.statementDate, statement.periodTo)
        if let before, asOf < before.asOf || statement.periodTo < (before.statementTo ?? "") {
            let held = max(before.asOf, before.statementTo ?? "")
            return LoanStatementReview(
                changes: [], alreadyRecorded: 0,
                notices: ["This statement is of \(LoanStatementText.day(asOf)), older than what Hub has "
                          + "(\(LoanStatementText.day(held))), so it cannot be saved."],
                olderThanHub: true, current: current, loan: current)
        }

        var loan = current
        var account = before ?? HomeLoanAccount(asOf: asOf, outstanding: 0)
        var changes: [Change] = []
        var recorded = 0
        let rupees = Rupees.text

        let outstanding = max(statement.outstanding, 0)
        let charges = statement.unpaidCharges > 0 ? statement.unpaidCharges : nil
        if before?.outstanding != outstanding || before?.charges != charges {
            var text = "Balance: \(rupees(outstanding)) on \(LoanStatementText.day(asOf))"
            if let before { text += " (Hub has \(rupees(before.outstanding)) on \(LoanStatementText.day(before.asOf)))" }
            if let charges { text += ", including \(rupees(charges)) of charges not yet paid" }
            changes.append(Change(kind: .balance, text: text))
        }
        account.asOf = asOf
        account.outstanding = outstanding
        account.charges = charges
        account.source = "Loan account statement downloaded on \(LoanStatementText.day(statement.statementDate))"
        account.statementTo = statement.periodTo
        account.accountLast4 = statement.accountLast4 ?? before?.accountLast4

        recorded += addReleases(statement, to: &loan.draws, changes: &changes)
        let interest = addInterest(statement, to: &account.interest, changes: &changes)
        recorded += interest.recorded
        recorded += addPayments(statement, to: &account, newInterest: interest.added, changes: &changes)
        loan.account = account

        var notices = statement.monthsWithoutInterest.map { "The statement shows no interest for \(LoanStatementText.month($0))." }
        if statement.reversedBeforeStatement > 0 {
            notices.append("\(rupees(statement.reversedBeforeStatement)) of interest was taken back for a month before this statement. Check that month.")
        }
        if statement.outstanding < 0 {
            notices.append("The statement ends \(rupees(-statement.outstanding)) in credit; Hub records the balance as zero.")
        }
        if statement.accountLast4 == nil, before?.accountLast4 != nil {
            notices.append("The statement shows no account number, so Hub could not check that it is the same account.")
        }
        return LoanStatementReview(changes: changes, alreadyRecorded: recorded, notices: notices, olderThanHub: false,
                                   current: current, loan: loan)
    }

    private static func days(_ a: String, _ b: String) -> Int {
        guard let x = HeldDay.number(a), let y = HeldDay.number(b) else { return .max }
        return abs(x - y)
    }

    private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= amountSlack + 1e-6 }

    /// "draw-2026-10-15", or with "-2" and on when that is taken.
    private static func unique(_ base: String, in ids: [String]) -> String {
        var id = base, n = 1
        while ids.contains(id) { n += 1; id = "\(base)-\(n)" }
        return id
    }

    private static func addReleases(_ statement: LoanStatement, to draws: inout [HomeDraw], changes: inout [Change]) -> Int {
        var taken = Set<String>()
        var open: [LoanStatementEntry] = []
        let releases = statement.entries.filter { $0.kind == .release }
        // Every release Hub already has is matched before an open draw is claimed by another of the same size.
        for release in releases {
            let match = draws.filter { draw in
                draw.status == .drawn && !taken.contains(draw.id) && near(draw.amount, release.amount)
                    && days(draw.drawnOn ?? draw.plannedDate, release.date) <= daySlack
            }.min { days($0.drawnOn ?? $0.plannedDate, release.date) < days($1.drawnOn ?? $1.plannedDate, release.date) }
            if let match { taken.insert(match.id) } else { open.append(release) }
        }
        for release in open {
            let day = LoanStatementText.day(release.date)
            let waiting = draws.indices.filter { draws[$0].status != .drawn && near(draws[$0].amount, release.amount) }
                .min { days(draws[$0].plannedDate, release.date) < days(draws[$1].plannedDate, release.date) }
            if let waiting {
                draws[waiting].status = .drawn
                draws[waiting].drawnOn = release.date
                changes.append(Change(kind: .release, text: "Mark the draw of \(Rupees.text(draws[waiting].amount)) as drawn on \(day)"))
            } else {
                let draw = HomeDraw(id: unique("draw-\(release.date)", in: draws.map(\.id)), plannedDate: release.date,
                                    amount: release.amount, status: .drawn, drawnOn: release.date, note: "From the loan statement")
                // In date order, so the page's "Draw 1, 2, 3" stays the order the money came.
                let at = draws.firstIndex { ($0.drawnOn ?? $0.plannedDate) > release.date } ?? draws.endIndex
                draws.insert(draw, at: at)
                changes.append(Change(kind: .release, text: "Add a draw of \(Rupees.text(release.amount)) released on \(day)"))
            }
        }
        return releases.count - open.count
    }

    private static func addInterest(_ statement: LoanStatement, to rows: inout [HomeLoanInterestEntry], changes: inout [Change])
        -> (recorded: Int, added: Set<String>) {
        var taken = Set<String>()
        var unmatched: [LoanStatementEntry] = []
        let entries = statement.entries.filter { $0.kind == .interest }
        func sameMonth(_ row: HomeLoanInterestEntry, _ entry: LoanStatementEntry) -> Bool {
            row.appliedOn.prefix(7) == entry.date.prefix(7) || row.id == "interest-\(entry.date.prefix(7))"
        }
        for entry in entries {
            if let row = rows.first(where: { !taken.contains($0.id) && sameMonth($0, entry) && near($0.amount, entry.amount) }) {
                taken.insert(row.id)
            } else {
                unmatched.append(entry)
            }
        }
        var added = Set<String>()
        for entry in unmatched {
            let month = LoanStatementText.month(entry.date)
            // A row from before the statement's first day is another entry of that month, not this one.
            if let index = rows.firstIndex(where: { !taken.contains($0.id) && sameMonth($0, entry) && $0.appliedOn >= statement.periodFrom }) {
                changes.append(Change(kind: .interest, text: "\(month) interest: \(Rupees.text(rows[index].amount)) becomes \(Rupees.text(entry.amount))"))
                rows[index].amount = entry.amount
                taken.insert(rows[index].id)
            } else {
                let id = unique("interest-\(entry.date.prefix(7))", in: rows.map(\.id))
                rows.append(HomeLoanInterestEntry(id: id, appliedOn: entry.date, amount: entry.amount))
                taken.insert(id)
                added.insert(id)
                changes.append(Change(kind: .interest, text: "Add \(month) interest of \(Rupees.text(entry.amount))"))
            }
        }
        rows.sort { $0.appliedOn < $1.appliedOn }
        return (entries.count - unmatched.count, added)
    }

    /// Records the credits Hub lacks and ticks the months they settle. A month is ticked only when a new
    /// payment completes it, or the month itself is new, so a second upload settles nothing again.
    private static func addPayments(_ statement: LoanStatement, to account: inout HomeLoanAccount, newInterest: Set<String>,
                                    changes: inout [Change]) -> Int {
        var payments = account.payments ?? []
        var taken = Set<String>()
        var fresh: [HomeLoanPayment] = []
        var recorded = 0
        for entry in statement.entries where entry.kind == .payment {
            if let match = payments.first(where: { !taken.contains($0.id) && $0.paidOn == entry.date && near($0.amount, entry.amount) }) {
                taken.insert(match.id)
                recorded += 1
                continue
            }
            let payment = HomeLoanPayment(id: unique("payment-\(entry.date)", in: payments.map(\.id)), paidOn: entry.date,
                                          amount: entry.amount, charges: entry.toCharges > 0 ? entry.toCharges : nil)
            payments.append(payment)
            taken.insert(payment.id)
            fresh.append(payment)
        }
        guard !fresh.isEmpty || !newInterest.isEmpty else { return recorded }
        payments = payments.enumerated().sorted { ($0.element.paidOn, $0.offset) < ($1.element.paidOn, $1.offset) }.map(\.element)
        account.payments = payments.isEmpty ? nil : payments
        let allocation = HomeLoanPaymentAllocation(payments: payments, interest: account.interest)
        let new = Set(fresh.map(\.id))

        // What each new payment did, from the allocation with and without it, so a part of a month shows.
        for payment in fresh.sorted(by: { $0.paidOn < $1.paidOn }) {
            let index = payments.firstIndex { $0.id == payment.id }!
            let without = HomeLoanPaymentAllocation(payments: Array(payments[..<index]), interest: account.interest)
            let with = HomeLoanPaymentAllocation(payments: Array(payments[...index]), interest: account.interest)
            var parts: [String] = []
            for row in account.interest {
                let gained = (with.covered[row.id] ?? 0) - (without.covered[row.id] ?? 0)
                guard gained > 0.004 else { continue }
                let month = "\(LoanStatementText.month(row.appliedOn)) interest"
                parts.append(with.settledBy[row.id] == payment.id ? "pays \(month)" : "\(Rupees.text(gained)) towards \(month)")
            }
            if let toCharges = payment.charges { parts.insert("\(Rupees.text(toCharges)) to charges", at: 0) }
            if let left = with.prepaid[payment.id], left > 0 { parts.append("\(Rupees.text(left)) prepaid") }
            var text = "Record the payment of \(Rupees.text(payment.amount)) on \(LoanStatementText.day(payment.paidOn))"
            if !parts.isEmpty { text += ": " + parts.joined(separator: ", ") }
            changes.append(Change(kind: .payment, text: text))
        }

        for index in account.interest.indices where account.interest[index].paidOn == nil {
            let row = account.interest[index]
            guard let id = allocation.settledBy[row.id], new.contains(id) || newInterest.contains(row.id),
                  let payment = payments.first(where: { $0.id == id }) else { continue }
            account.interest[index].paidOn = payment.paidOn
        }
        return recorded
    }
}
