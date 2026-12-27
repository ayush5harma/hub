import Foundation

/// Where a month's figures come from.
public enum HeldMoneySource: String, Codable, Equatable, Sendable {
    /// The statement covers the whole month and the bank has credited it: her share is scaled to the credit.
    case credited
    /// Worked out from the statement's balances, not credited (or not covered in full) yet.
    case accrued
    /// Some of her days fall outside the statement, on a balance carried forward or assumed, or the month's
    /// credit failed the bank's match: an estimate.
    case estimated
}

public struct HeldMoneyMonth: Equatable, Identifiable, Sendable {
    /// "yyyy-MM".
    public let month: String
    public let daysHeld: Int
    /// The bank's credit for a credited month; otherwise the account's modelled interest over her days.
    public let accountInterest: Double
    /// The account's modelled interest for the whole month, when the statement covers every day of it: what a
    /// credit is compared with.
    public let modelled: Double?
    public let source: HeldMoneySource
    public let herGross: Double
    public let tax: Double
    public let herNet: Double
    /// Credited / modelled, for a credited month.
    public let scale: Double?
    public let shortfallDays: Int
    public var id: String { month }
}

public enum HeldMoneyWarning: Equatable, Sendable {
    case statementMissing
    /// The statement's balances start on this date, after the money came in.
    case statementStartsAfterHeldFrom(String)
    /// Days after the statement's last date, on its last balance.
    case estimatedDays(count: Int, after: String)
    /// Days her money was dipped into (the balance below her stake).
    case shortfall(days: [String])
    case modelMismatch(month: String, credited: Double, modelled: Double)
    /// An interest credit on this date (yyyy-MM-dd) that pays no single month: away from any month's end, or a
    /// second credit for a month already credited nearer its end. It is left out of the scaling and her stake.
    case creditIgnored(String)
    case payDateBeforeHeldFrom
    case rateTableMissing
    /// The first rate table starts on this date, after the money came in; it is used for the days before it.
    case rateTableStartsAfterHeldFrom(String)
    /// Paid more than was owed, by this much.
    case overpaid(Double)
}

/// What to pay on `payOn`, and how it is made up. Amounts are rupees, unrounded except `amountToPay`.
public struct HeldMoneySettlement: Equatable, Sendable {
    public let entry: HeldMoney
    public let payOn: String
    public let amountToPay: Double
    public let principalOutstanding: Double
    public let interestGross: Double
    public let tax: Double
    public let interestNet: Double
    /// The part of `alreadyPaid` that settled interest; the rest came off the amount held.
    public let interestPaid: Double
    public let alreadyPaid: Double
    public let months: [HeldMoneyMonth]
    /// Her interest for one more day at the latest balance, before and after tax.
    public let perDayGross: Double
    public let perDayNet: Double
    public let warnings: [HeldMoneyWarning]

    /// Whether any of her days rests on a guess: a balance the statement does not give (after its end, before
    /// its start, no statement) or a month whose credit failed the bank's match. A month the statement covers
    /// but the bank has not credited yet is accrued, not an estimate: the open month always is, and calling
    /// that an estimate put the badge on every entry (review, Dec 2026).
    public var isEstimate: Bool { months.contains { $0.source == .estimated } }

    /// The same working at another tax rate (the other preset on the screen). Worked out again rather than
    /// scaled, because her credited interest compounds after tax.
    public func taxAt(_ percent: Double) -> HeldMoneySettlement {
        var other = entry
        other.taxRatePercent = percent
        return HeldMoneyEngine.settlement(other, payOn: payOn)
    }
}

/// The fairness rules (HeldMoneyText.howItWorks says them in words), day by day.
public enum HeldMoneyEngine {
    /// A month's model is flagged when it misses the bank's credit by more than the larger of these.
    static let mismatchRupees = 2.0
    static let mismatchShare = 0.001

    /// A year's interest on `balance` with each slab's rate on the part of the balance inside it (rule 2).
    public static func annualInterest(_ balance: Double, slabs: [HeldMoneySlab]) -> Double {
        guard balance > 0 else { return 0 }
        var lower = 0.0, total = 0.0
        for slab in slabs where balance > lower {
            let upper = slab.upTo ?? .infinity
            total += (min(balance, upper) - lower) * slab.ratePercent / 100
            lower = upper
        }
        return total
    }

    /// The month an interest credit pays: a credit in a month's last 7 days pays that month, one in the next
    /// month's first 7 days pays the month before, and any other day pays none (nil). Banks post monthly
    /// interest on the month's last business day or early in the next month: a rule of "the last day, else
    /// the month before" gave a credit on Friday 29 May 2026 (the 31st was a Sunday) to April, which then
    /// held two months' credit and was scaled to about twice its share (review, Dec 2026).
    public static func creditMonth(_ date: String) -> String? {
        HeldDay.number(date).flatMap(creditMonth(day:))?.month
    }

    /// The month a credit on `day` pays, and that month's last day.
    static func creditMonth(day: Int) -> (month: String, end: Int)? {
        let start = HeldDay.monthStart(day), end = HeldDay.monthEnd(day)
        if day > end - 7 { return (HeldDay.monthKey(day), end) }
        if day < start + 7 { return (HeldDay.monthKey(start - 1), start - 1) }
        return nil
    }

    public static func settlement(_ entry: HeldMoney, payOn: String) -> HeldMoneySettlement {
        var warnings: [HeldMoneyWarning] = []
        let taxShare = entry.taxRatePercent / 100
        let payments = entry.payments.compactMap { payment in HeldDay.number(payment.date).map { (day: $0, amount: payment.amount) } }
        let tables = entry.rateTables.compactMap { table in HeldDay.number(table.effectiveFrom).map { (day: $0, slabs: table.slabs) } }
            .sorted { $0.day < $1.day }
        let book = Book(entry.statement)
        let start = HeldDay.number(entry.heldFrom), pay = HeldDay.number(payOn)

        func slabs(on day: Int) -> [HeldMoneySlab] { tables.last { $0.day <= day }?.slabs ?? tables.first?.slabs ?? [] }
        func daily(_ balance: Double, on day: Int) -> Double { annualInterest(balance, slabs: slabs(on: day)) / 365 }
        /// Rule 3, and rule 4 when the balance is below her stake.
        func herShare(stake: Double, balance: Double, on day: Int) -> Double {
            guard stake > 0 else { return 0 }
            return balance < stake ? daily(stake, on: day) : daily(balance, on: day) * stake / balance
        }

        // Rule 1 and 9: her stake moves by her payments from their date and by each credited month's net share
        // from the day after the credit, which is added as months are credited.
        var changes: [Int: Double] = [:]
        for payment in payments { changes[payment.day, default: 0] -= payment.amount }
        var months: [HeldMoneyMonth] = []
        /// Her net share of each day she was owed interest, for what each payment settled (rule 9).
        var netByDay: [(day: Int, net: Double)] = []
        var shortfallDays: [String] = []
        var estimatedAfter = 0

        if let start, let pay {
            // Rule 5: from held-from to the day before the pay date.
            let last = pay - 1
            if pay < start { warnings.append(.payDateBeforeHeldFrom) }
            if last >= start {
                if entry.statement == nil || book.firstKnown == nil {
                    warnings.append(.statementMissing)
                } else if let first = book.firstKnown, first > start {
                    warnings.append(.statementStartsAfterHeldFrom(HeldDay.text(first)))
                }
                if tables.isEmpty {
                    warnings.append(.rateTableMissing)
                } else if tables[0].day > start {
                    warnings.append(.rateTableStartsAfterHeldFrom(HeldDay.text(tables[0].day)))
                }
                warnings += book.ignoredCredits.map { .creditIgnored(HeldDay.text($0)) }
            }
            var first = HeldDay.monthStart(start)
            var stake = entry.principal + changes.filter { $0.key < first }.values.reduce(0, +)
            while first <= last {
                let monthEnd = HeldDay.monthEnd(first)
                var model = 0.0, modelComplete = true
                var her = 0.0, herDays = 0, shortfall = 0, estimated = false, accountOnHerDays = 0.0
                var herByDay: [(day: Int, share: Double)] = []
                for day in first...monthEnd {
                    stake += changes[day] ?? 0
                    // Rule 2: the day's credit earns from the next day.
                    let interestBearing = book.closing(on: day).map { $0 - book.credit(on: day) }
                    let account = interestBearing.map { daily($0, on: day) }
                    if let account { model += account } else { modelComplete = false }
                    guard day >= start, day <= last else { continue }
                    herDays += 1
                    let balance: Double
                    if let interestBearing {
                        balance = interestBearing
                    } else if let carried = book.carried(after: day) {
                        // Rule 8.
                        balance = carried
                        estimated = true
                        estimatedAfter += 1
                    } else {
                        // No balance known for the day: worked out on her money alone, as rule 4 does.
                        balance = max(stake, 0)
                        estimated = true
                    }
                    guard stake > 0, !tables.isEmpty else { continue }
                    accountOnHerDays += account ?? daily(balance, on: day)
                    if balance < stake {
                        shortfall += 1
                        shortfallDays.append(HeldDay.text(day))
                    }
                    let share = herShare(stake: stake, balance: balance, on: day)
                    her += share
                    herByDay.append((day, share))
                }
                let key = HeldDay.monthKey(first)
                let credit = book.creditsByMonth[key]
                var scale: Double?, mismatched = false
                if let credit, modelComplete, model > 0 {
                    if abs(credit.amount - model) > max(mismatchRupees, mismatchShare * credit.amount) {
                        // Outside the tolerance the credit is not this month's interest on these rates (changed
                        // rates, or a quarter's credit): scaling to it would hand her a share of the wrong sum,
                        // so the month stays on the model, as an estimate, and the gap is said.
                        mismatched = true
                        warnings.append(.modelMismatch(month: key, credited: credit.amount, modelled: model))
                    } else {
                        // Rule 6: her proportion of what the bank actually paid.
                        scale = credit.amount / model
                    }
                }
                let gross = her * (scale ?? 1), tax = gross * taxShare
                netByDay += herByDay.map { ($0.day, $0.share * (scale ?? 1) * (1 - taxShare)) }
                // Rule 1: her net share is in the account from the day after the month's own credit. A credit
                // inside the month it pays (the last business day) starts the growth on the next month's first
                // day instead: growing the stake that this month's share was just worked from would make the
                // share depend on itself, for two days' interest on one month's interest.
                if let credit { changes[max(credit.day, monthEnd) + 1, default: 0] += gross - tax }
                months.append(HeldMoneyMonth(month: key, daysHeld: herDays, accountInterest: scale == nil ? accountOnHerDays : credit?.amount ?? 0,
                                             modelled: modelComplete ? model : nil,
                                             source: scale != nil ? .credited : (estimated || mismatched) ? .estimated : .accrued,
                                             herGross: gross, tax: tax, herNet: gross - tax, scale: scale, shortfallDays: shortfall))
                first = monthEnd + 1
            }
            if estimatedAfter > 0, let end = book.periodTo { warnings.append(.estimatedDays(count: estimatedAfter, after: HeldDay.text(end))) }
            if !shortfallDays.isEmpty { warnings.append(.shortfall(days: shortfallDays)) }
        }

        let gross = months.reduce(0) { $0 + $1.herGross }
        let tax = months.reduce(0) { $0 + $1.tax }
        let net = gross - tax
        let payDay = pay ?? Int.max
        let counted = payments.filter { $0.day <= payDay }.sorted { $0.day < $1.day }
        let alreadyPaid = counted.reduce(0) { $0 + $1.amount }
        // Rule 9: each payment settles her net interest of the days before its date that is still open, then the
        // amount held. Interest of later days stays owed: counting it as settled by an earlier payment made the
        // split say she was paid interest she had not yet earned (review, Dec 2026). The split only; the amount
        // to pay is principal + net - paid either way.
        var interestPaid = 0.0, accrued = 0.0, next = 0
        for payment in counted {
            while next < netByDay.count, netByDay[next].day < payment.day { accrued += netByDay[next].net; next += 1 }
            interestPaid += min(payment.amount, max(accrued - interestPaid, 0))
        }
        let owed = entry.principal + net - alreadyPaid
        if owed < -0.005 { warnings.append(.overpaid(-owed)) }

        var perDay = 0.0
        if let pay, !tables.isEmpty {
            let stake = entry.principal + changes.filter { $0.key <= pay }.values.reduce(0, +)
            let balance = book.closing(on: pay).map { $0 - book.credit(on: pay) } ?? book.carried(after: pay) ?? max(stake, 0)
            perDay = herShare(stake: stake, balance: balance, on: pay)
        }
        return HeldMoneySettlement(
            entry: entry, payOn: payOn,
            // Rule 10: rounded once, here.
            amountToPay: max(owed, 0).rounded(.toNearestOrAwayFromZero),
            principalOutstanding: max(entry.principal - (alreadyPaid - interestPaid), 0),
            interestGross: gross, tax: tax, interestNet: net, interestPaid: interestPaid, alreadyPaid: alreadyPaid,
            months: months, perDayGross: perDay, perDayNet: perDay * (1 - taxShare), warnings: warnings)
    }

    /// The statement as the engine reads it: the closing balance in force on each day it covers.
    struct Book {
        let balances: [(day: Int, balance: Double)]
        /// Every credit by day, the ignored ones too: rule 2 is about the balance, and the credit is in it.
        let credits: [Int: Double]
        /// Per month, its one credit (creditMonth): the amount and its day.
        let creditsByMonth: [String: (amount: Double, day: Int)]
        /// Credits that pay no single month, by day.
        let ignoredCredits: [Int]
        /// The first day the statement gives a balance for, and its last day.
        let firstKnown: Int?
        let periodTo: Int?

        init(_ statement: HeldMoneyStatement?) {
            let balances = (statement?.balances ?? []).compactMap { row in HeldDay.number(row.date).map { (day: $0, balance: row.balance) } }
                .sorted { $0.day < $1.day }
            self.balances = balances
            var credits: [Int: Double] = [:]
            for credit in statement?.interestCredits ?? [] {
                guard let day = HeldDay.number(credit.date) else { continue }
                credits[day, default: 0] += credit.amount
            }
            // At most one credit a month, the one nearest its end (an earlier one on a tie): two would make the
            // month's credit the sum of two months'.
            var byMonth: [String: (amount: Double, day: Int, distance: Int)] = [:], ignored: [Int] = []
            for day in credits.keys.sorted() {
                guard let (month, end) = HeldMoneyEngine.creditMonth(day: day) else { ignored.append(day); continue }
                let distance = abs(day - end)
                if let kept = byMonth[month] {
                    guard distance < kept.distance else { ignored.append(day); continue }
                    ignored.append(kept.day)
                }
                byMonth[month] = (credits[day] ?? 0, day, distance)
            }
            self.credits = credits
            creditsByMonth = byMonth.mapValues { (amount: $0.amount, day: $0.day) }
            ignoredCredits = ignored.sorted()
            if let statement, let from = HeldDay.number(statement.periodFrom), let to = HeldDay.number(statement.periodTo),
               let firstBalance = balances.first?.day, firstBalance <= to {
                firstKnown = max(from, firstBalance)
                periodTo = to
            } else {
                firstKnown = nil
                periodTo = nil
            }
        }

        func closing(on day: Int) -> Double? {
            guard let firstKnown, let periodTo, day >= firstKnown, day <= periodTo else { return nil }
            var low = 0, high = balances.count - 1, found: Double?
            while low <= high {
                let mid = (low + high) / 2
                if balances[mid].day <= day { found = balances[mid].balance; low = mid + 1 } else { high = mid - 1 }
            }
            return found
        }

        /// Rule 8: the last closing balance, for a day after the statement.
        func carried(after day: Int) -> Double? {
            guard let periodTo, day > periodTo else { return nil }
            return balances.last { $0.day <= periodTo }?.balance
        }

        func credit(on day: Int) -> Double { credits[day] ?? 0 }
    }

    // MARK: Validation

    /// Refuses what the engine cannot work fairly from; reached from PlanValidation through HubValidation, as
    /// the roadmap's check is.
    public static func validate(_ entries: [HeldMoney]) throws {
        var ids = Set<String>()
        for entry in entries {
            func fail(_ what: String) -> FinanceError { .invalidInput("Held money \(what)") }
            guard !entry.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.insert(entry.id).inserted else { throw fail("id") }
            guard !entry.person.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw fail("person") }
            guard entry.principal.isFinite, entry.principal > 0, entry.principal <= 1e12 else { throw fail("amount") }
            guard entry.taxRatePercent.isFinite, (0...100).contains(entry.taxRatePercent) else { throw fail("tax rate") }
            guard HeldDay.number(entry.heldFrom) != nil else { throw fail("held-from date") }
            guard entry.returnBy.map({ HeldDay.number($0) != nil }) ?? true else { throw fail("return-by date") }
            try lastFour(entry.accountLast4, fail)
            var previous: Int?
            for table in entry.rateTables {
                guard let from = HeldDay.number(table.effectiveFrom), previous.map({ from > $0 }) ?? true else { throw fail("rate table dates") }
                previous = from
                guard let open = table.slabs.last, open.upTo == nil else { throw fail("rate slabs: the last must be open") }
                var lower = 0.0
                for slab in table.slabs.dropLast() {
                    guard let upTo = slab.upTo, AmountLimit.holds(upTo), upTo > lower else { throw fail("rate slabs order") }
                    lower = upTo
                }
                guard table.slabs.allSatisfy({ $0.ratePercent.isFinite && (0...100).contains($0.ratePercent) }) else { throw fail("rate") }
            }
            var paymentIDs = Set<String>()
            for payment in entry.payments {
                guard !payment.id.isEmpty, paymentIDs.insert(payment.id).inserted, HeldDay.number(payment.date) != nil,
                      AmountLimit.holds(payment.amount), payment.amount > 0 else { throw fail("payment") }
            }
            if let statement = entry.statement {
                guard let from = HeldDay.number(statement.periodFrom), let to = HeldDay.number(statement.periodTo), from <= to,
                      HeldDay.number(statement.importedOn) != nil else { throw fail("statement period") }
                try lastFour(statement.accountLast4, fail)
                var day = Int.min
                for row in statement.balances {
                    guard let next = HeldDay.number(row.date), next > day, AmountLimit.holds(row.balance) else { throw fail("statement balances") }
                    day = next
                }
                guard statement.interestCredits.allSatisfy({ HeldDay.number($0.date) != nil && AmountLimit.holds($0.amount) && $0.amount >= 0 }) else {
                    throw fail("statement interest credits")
                }
            }
        }
    }

    private static func lastFour(_ digits: String?, _ fail: (String) -> FinanceError) throws {
        guard let digits else { return }
        guard digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw fail("account last four digits") }
    }
}
