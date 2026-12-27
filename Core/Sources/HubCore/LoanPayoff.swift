import Foundation

/// One payoff engine for the home loan, fed by the loan record (sanction, draws, rate changes, bank
/// statement) and dated part payments. The rules:
/// - before the first EMI, interest accrues by the day on what is released, at rate / 365, and is posted
///   at each month end. That matches the lender's statement to the paisa on the demo's two month ends
///   (25 Dec 2026). A release counts from its own day, a part payment saves from the next day;
/// - the owner pays that interest each month, so it does not join the loan unless the plan says so;
/// - the first EMI pays one month's interest, so daily accrual stops one month before it;
/// - from then on interest is monthly (rate / 1200), a release or part payment inside a cycle counting
///   for the days left in it; the EMI stays and the term flexes.
public struct LoanTerms: Equatable, Sendable {
    public struct Draw: Equatable, Sendable {
        public var date: String
        public var amount: Double
        public init(date: String, amount: Double) { self.date = date; self.amount = amount }
    }

    /// The first day interest is worked from.
    public var start: String
    /// Owed on `start`, before any of `draws`.
    public var openingBalance: Double
    /// Money still to be added to the loan, or (with no statement) every release.
    public var draws: [Draw]
    /// The rate before any change.
    public var annualRate: Double
    public var rateChanges: [HomeLoanRateChange]
    public var emi: Double
    public var firstEMIDate: String
    public var addsEarlyInterest: Bool

    public init(start: String, openingBalance: Double = 0, draws: [Draw], annualRate: Double,
                rateChanges: [HomeLoanRateChange] = [], emi: Double, firstEMIDate: String, addsEarlyInterest: Bool = false) {
        self.start = start; self.openingBalance = openingBalance; self.draws = draws; self.annualRate = annualRate
        self.rateChanges = rateChanges; self.emi = emi; self.firstEMIDate = firstEMIDate
        self.addsEarlyInterest = addsEarlyInterest
    }
}

/// What the loan record lacks for a payoff to be worked out. Nothing is guessed in its place.
public enum LoanGap: String, CaseIterable, Sendable {
    case record, draws, rate, emi, firstEMIDate

    public var words: String {
        switch self {
        case .record: "the loan sanction"
        case .draws: "the draw schedule"
        case .rate: "the interest rate"
        case .emi: "the EMI"
        case .firstEMIDate: "the first EMI date"
        }
    }
}

public struct LoanPrepayment: Equatable, Sendable {
    public var date: String
    public var amount: Double
    public init(date: String, amount: Double) { self.date = date; self.amount = amount }
}

public struct LoanMonth: Equatable, Identifiable, Sendable {
    public let date: String
    public let interest: Double
    /// Paid as EMI; 0 before the first EMI.
    public let emi: Double
    public let prepaid: Double
    public let drawn: Double
    public let balance: Double
    public var id: String { date }
    public var month: String { String(date.prefix(7)) }
}

public struct LoanPayoff: Equatable, Sendable {
    public let rows: [LoanMonth]
    /// The day the balance reaches zero with nothing left to be released; nil if it never does.
    public let closedOn: String?
    /// Interest from `interestFrom` on.
    public let totalInterest: Double
    public var closeMonth: String? { closedOn.map { String($0.prefix(7)) } }
}

public enum LoanPayoffError: Error, Equatable, Sendable {
    /// The EMI does not cover a month's interest, so the loan would never end.
    case emiBelowInterest
    case invalidDate
}

public enum LoanPayoffEngine {
    static let maximumEMIs = 1_200
    private static let cleared = 0.005

    public static func run(_ terms: LoanTerms, prepayments: [LoanPrepayment] = [], interestFrom: String? = nil) throws -> LoanPayoff {
        guard let start = HeldDay.number(terms.start), let first = HeldDay.number(terms.firstEMIDate) else {
            throw LoanPayoffError.invalidDate
        }
        let from = interestFrom ?? terms.start
        var draws = try terms.draws.map { draw -> (day: Int, amount: Double) in
            guard let day = HeldDay.number(draw.date) else { throw LoanPayoffError.invalidDate }
            return (max(day, start), draw.amount)
        }.sorted { $0.day < $1.day }
        var payments = try prepayments.map { payment -> (day: Int, amount: Double) in
            guard let day = HeldDay.number(payment.date) else { throw LoanPayoffError.invalidDate }
            return (day, payment.amount)
        }.filter { $0.day >= start }.sorted { $0.day < $1.day }

        var balance = terms.openingBalance
        var rows: [LoanMonth] = []
        var total = 0.0
        var closed: Int?
        var accrued = 0.0, accruedCounted = 0.0, drawn = 0.0, prepaid = 0.0

        // By the day until one month before the first EMI.
        let dailyEnd = emiDay(first, -1)
        let changes = terms.rateChanges.compactMap { change in
            HeldDay.number(change.effectiveFrom).map { (day: $0, rate: change.annualRate) }
        }.sorted { $0.day < $1.day }
        let countFrom = HeldDay.number(from) ?? start
        func rate(_ day: Int) -> Double { changes.last { $0.day <= day }?.rate ?? terms.annualRate }
        var day = start
        while day <= dailyEnd, closed == nil {
            while let next = draws.first, next.day <= day {
                balance += next.amount; drawn += next.amount; draws.removeFirst()
            }
            let interest = balance * rate(day) / 36_500
            accrued += interest
            if day >= countFrom { accruedCounted += interest }
            while let next = payments.first, next.day <= day {
                let paid = min(next.amount, balance)
                balance -= paid; prepaid += paid; payments.removeFirst()
            }
            let done = balance <= cleared && draws.isEmpty && prepaid > 0
            if done || day == HeldDay.monthEnd(day) || day == dailyEnd {
                let posted = paise(accrued)
                if terms.addsEarlyInterest { balance += posted }
                total += paise(accruedCounted)
                if posted > 0 || drawn > 0 || prepaid > 0 {
                    rows.append(LoanMonth(date: HeldDay.text(day), interest: posted, emi: 0, prepaid: prepaid, drawn: drawn, balance: balance))
                }
                if done && balance <= cleared { closed = day }
                accrued = 0; accruedCounted = 0; drawn = 0; prepaid = 0
            }
            day += 1
        }

        var k = -1
        // The first cycle that ends on or after the start.
        while emiDay(first, k) < start { k += 1 }
        k = max(k, 0)
        var count = 0
        while closed == nil, count < maximumEMIs {
            let due = emiDay(first, k), previous = emiDay(first, k - 1)
            let cycle = Double(due - previous)
            let periodStart = max(start, previous + 1)
            let date = HeldDay.text(due)
            var weighted = balance * Double(due - periodStart + 1) / cycle
            var released = 0.0, extra = 0.0
            while let next = draws.first, next.day <= due {
                weighted += next.amount * Double(due - max(next.day, periodStart) + 1) / cycle
                balance += next.amount; released += next.amount; draws.removeFirst()
            }
            while let next = payments.first, next.day <= due {
                let paid = min(next.amount, balance)
                weighted -= paid * Double(due - max(next.day, periodStart - 1)) / cycle
                balance -= paid; extra += paid; payments.removeFirst()
            }
            let interest = paise(max(weighted, 0) * rate(due) / 1_200)
            if balance > cleared, terms.emi <= interest { throw LoanPayoffError.emiBelowInterest }
            let payment = paise(min(terms.emi, balance + interest))
            balance = paise(balance + interest - payment)
            if due >= countFrom { total += interest }
            rows.append(LoanMonth(date: date, interest: interest, emi: payment, prepaid: extra, drawn: released, balance: balance))
            if balance <= cleared, draws.isEmpty { balance = 0; closed = due }
            k += 1
            count += 1
        }
        return LoanPayoff(rows: rows, closedOn: closed.map(HeldDay.text), totalInterest: paise(total))
    }

    /// The EMI day `months` after the first (before it when negative), the day of month clamped to the
    /// month's end so a 31st does not roll over.
    private static func emiDay(_ first: Int, _ months: Int) -> Int {
        HeldDay.number(addingMonths(HeldDay.text(first), months))!
    }

    public static func addingMonths(_ date: String, _ months: Int) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return date }
        let index = parts[0] * 12 + parts[1] - 1 + months
        let year = index / 12, month = index % 12 + 1
        var day = parts[2]
        while day > 28, HeldDay.number(String(format: "%04d-%02d-%02d", year, month, day)) == nil { day -= 1 }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func paise(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}
