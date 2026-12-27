import Foundation

/// One line of the lender's illustrative repayment table. Month 0 is the sanction; amounts are
/// rupees to the paisa.
public struct HomeLoanScheduleRow: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// Month 0: the whole sanctioned amount, nothing paid.
        case sanction
        /// No instalment; the month's interest is added to the amount due.
        case moratorium
        case emi
        /// The final row pays the whole amount due plus its interest, so it differs from the EMI.
        case last
    }

    public var month: Int
    public var date: String
    public var kind: Kind
    public var instalment: Decimal
    public var principal: Decimal
    public var interest: Decimal
    /// Outstanding after this row.
    public var amountDue: Decimal
    public var id: Int { month }
}

public enum HomeLoanScheduleError: Error, Equatable, Sendable {
    case invalidAmount(String)
    case invalidDate(String)
    /// The tenure counts the moratorium, so it must be longer than it.
    case tenureNotAboveMoratorium
    /// The EMI would not cover an EMI month's interest (the first one at the sanction's rate; any
    /// one once the rate has changed): the loan never amortises. Also what a floating loan that
    /// runs past `HomeLoanSchedule.monthCap` gives.
    case emiNotAboveInterest
    /// The dates the rules derive are not in order (an EMI before the sanction, a last row before the
    /// EMI before it).
    case datesOutOfOrder
    /// The EMI clears the loan before the last month of the tenure, so the table the lender prints
    /// cannot come from these inputs. Only at the sanction's rate: after a rate cut the loan ends early.
    case paidOffEarly(month: Int)
}

/// The illustrative schedule in a key facts statement, rebuilt from the sanction's terms. Its rules,
/// checked to the paisa against a lender's printed table:
/// - the whole sanctioned amount is outstanding from the sanction date (month 0, no payment);
/// - each moratorium month charges sanctioned x rate / 1200, rounded half-up to paise, and adds it
///   to the amount due without compounding, so every moratorium month shows the same interest;
/// - from the first EMI, interest is the previous amount due x rate / 1200, rounded half-up to
///   paise every month (carrying full precision drifts by paise by the end), and principal is the
///   EMI less that interest;
/// - the last row (month = tenureMonths, which counts the moratorium) pays the amount due plus its
///   interest;
/// - month 0 is the sanction date; moratorium rows fall on the EMI's day of the month, ending the
///   month before the first EMI; EMI rows run monthly from the first EMI; the last row is dated the
///   day before the sanction's anniversary that ends the tenure.
///
/// A floating loan's recorded rate changes (HomeLoanStatus.rateChanges) apply only when one of them
/// is in force, at a rate other than the sanction's, on a row date of the flexed table below;
/// otherwise the table is exactly the one above, so a plan without changes prints what the lender
/// printed. (A change between the last EMI day and the anniversary reaches no row of either.) When
/// they apply, the EMI stays the sanction's and the tenor flexes, as the lender does on this loan
/// after a repo change, so:
/// - every row's interest, moratorium and EMI alike, uses the rate in force on that row's date
///   (the last change on or before it), rounded the same way;
/// - EMI rows run monthly from the first EMI until the amount due plus that month's interest is not
///   more than the EMI; that month is the last row, dated on the EMI day like the others (the
///   anniversary rule only fits a table that ends on its tenure), and pays the amount due plus
///   its interest;
/// - an EMI month whose interest is not below the EMI is `.emiNotAboveInterest`, as is a table that
///   would run past `monthCap`; `.paidOffEarly` never applies, since a cut ends the loan early.
/// No lender table with a change was at hand to check these rules against; they were checked to
/// the paisa against an independent decimal reference on fictional loans (HomeLoanScheduleRateTests).
/// A bank that pro-rates a change by day within a month will differ from it by that month's split.
/// The bank charges interest only on what it has released, so while a loan is partly drawn its real
/// interest is lower than this table's. Decimal arithmetic throughout: Double would drift by paise.
public struct HomeLoanSchedule: Equatable, Sendable {
    /// A floating table longer than this many months (100 years) is treated as never amortising.
    public static let monthCap = 1_200

    public let rows: [HomeLoanScheduleRow]
    public let sanctionedAmount: Decimal
    /// The rate in force on the first EMI date: the sanction's unless a change applies by then.
    public let annualRate: Decimal
    public let emi: Decimal
    public let moratoriumMonths: Int
    /// The same every moratorium month at one rate; with rate changes, the last moratorium month's
    /// (the rate the EMIs start from). nil when there is no moratorium.
    public let moratoriumMonthlyInterest: Decimal?
    public let moratoriumInterestTotal: Decimal
    /// What the EMIs repay: the sanctioned amount plus the moratorium interest added to it.
    public let dueAtEMIStart: Decimal
    /// Rows that pay exactly the EMI; the last instalment comes after them.
    public let emiCount: Int
    public let firstEMIDate: String
    public let lastInstalment: Decimal
    public let lastDate: String
    public let totalInterest: Decimal
    /// Everything paid over the tenure: the sanctioned amount plus the total interest.
    public let totalPayable: Decimal
    /// True when a recorded rate change moved at least one row's rate.
    public let rateChangesApplied: Bool
    /// The last row's month number: tenureMonths at the sanction's rate.
    public let months: Int
    /// How many months the table runs past the sanction's tenure; negative when it ends sooner, 0
    /// without rate changes.
    public let monthsBeyondTenure: Int
    /// The level EMI, rounded up to the whole rupee, that would still end the loan in the sanction's
    /// last month: paid from `emiToKeepTenureFrom` on, at the rate of the latest change in force on a
    /// row, on what is due just before that row, over the months left to tenureMonths counting it.
    /// nil without rate changes, and when that row falls after the sanction's last month. Earlier
    /// changes are already in what is due, so this is the EMI to ask the lender about from that day.
    public let emiToKeepTenure: Decimal?
    /// The first EMI on or after that change (the first EMI itself for a change before it); nil
    /// whenever `emiToKeepTenure` is.
    public let emiToKeepTenureFrom: String?

    public init(loan: HomeLoanStatus) throws(HomeLoanScheduleError) {
        guard loan.sanctionedAmount > 0, let principal = Self.decimal(loan.sanctionedAmount) else {
            throw .invalidAmount("sanctionedAmount")
        }
        guard loan.annualRate >= 0, let rate = Self.decimal(loan.annualRate) else { throw .invalidAmount("annualRate") }
        guard loan.emi > 0, let emi = Self.decimal(loan.emi) else { throw .invalidAmount("emi") }
        guard loan.moratoriumMonths >= 0 else { throw .invalidAmount("moratoriumMonths") }
        guard loan.tenureMonths > loan.moratoriumMonths else { throw .tenureNotAboveMoratorium }
        guard let sanction = Day(loan.sanctionedOn) else { throw .invalidDate("sanctionedOn") }
        guard let firstEMI = Day(loan.firstEMIDate) else { throw .invalidDate("firstEMIDate") }
        var changes: [(day: String, rate: Decimal)] = []
        for change in loan.sortedRateChanges {
            guard Day(change.effectiveFrom) != nil else { throw .invalidDate("rateChanges") }
            guard change.annualRate >= 0, let changed = Self.decimal(change.annualRate) else { throw .invalidAmount("rateChanges") }
            changes.append((change.effectiveFrom, changed))
        }

        let months = loan.tenureMonths, moratorium = loan.moratoriumMonths
        let lastDay = sanction.adding(months: months).previousDay
        func rowDate(_ month: Int) -> String { firstEMI.adding(months: month - moratorium - 1).text }
        // ISO days compare as text. A change in force on no row date leaves every rate below at the
        // sanction's, so the moratorium rows and the fixed table come out as they did before changes.
        func rateOn(_ day: String) -> Decimal { changes.last { $0.day <= day }?.rate ?? rate }

        var rows = [HomeLoanScheduleRow(month: 0, date: sanction.text, kind: .sanction, instalment: 0, principal: 0,
                                        interest: 0, amountDue: principal)]
        var due = principal

        var moratoriumInterests: [Decimal] = []
        for month in stride(from: 1, through: moratorium, by: 1) {
            let date = rowDate(month)
            let interest = Self.paise(principal * rateOn(date) / 1200)
            due += interest
            moratoriumInterests.append(interest)
            rows.append(HomeLoanScheduleRow(month: month, date: date, kind: .moratorium, instalment: 0, principal: 0,
                                            interest: interest, amountDue: due))
        }
        let dueAtStart = due

        // The flexed table decides for itself: built on the dates it really uses, it applies only once
        // one of its rows is at a rate other than the sanction's. Until then it is the fixed table at
        // one rate, so a stop before that point (an EMI below the interest, the cap) is left to the
        // fixed table, which reports exactly what it did before rate changes existed.
        let flexed = changes.isEmpty ? nil
            : try Self.flexedRows(from: due, month: moratorium + 1, emi: emi, sanctionRate: rate,
                                  moved: rows.contains { $0.kind == .moratorium && rateOn($0.date) != rate },
                                  date: rowDate, rate: rateOn)
        let floating = flexed != nil
        if let flexed {
            rows += flexed
        } else {
            for month in stride(from: moratorium + 1, to: months, by: 1) {
                let interest = Self.paise(due * rate / 1200)
                if month == moratorium + 1, emi <= interest { throw .emiNotAboveInterest }
                let repaid = emi - interest
                guard repaid < due else { throw .paidOffEarly(month: month) }
                due -= repaid
                rows.append(HomeLoanScheduleRow(month: month, date: rowDate(month), kind: .emi, instalment: emi,
                                                principal: repaid, interest: interest, amountDue: due))
            }
            let lastInterest = Self.paise(due * rate / 1200)
            rows.append(HomeLoanScheduleRow(month: months, date: lastDay.text, kind: .last, instalment: due + lastInterest,
                                            principal: due, interest: lastInterest, amountDue: 0))
        }

        // Each row strictly after the one before, so a table never runs backwards in time.
        for (earlier, later) in zip(rows, rows.dropFirst()) where !(earlier.date < later.date) {
            throw .datesOutOfOrder
        }

        let last = rows[rows.count - 1]
        self.rows = rows
        sanctionedAmount = principal
        self.emi = emi
        moratoriumMonths = moratorium
        moratoriumMonthlyInterest = moratoriumInterests.last
        moratoriumInterestTotal = moratoriumInterests.reduce(0, +)
        dueAtEMIStart = dueAtStart
        emiCount = rows.count - moratorium - 2
        firstEMIDate = rows[moratorium + 1].date
        annualRate = rateOn(firstEMIDate)
        lastInstalment = last.instalment
        lastDate = last.date
        totalInterest = rows.reduce(0) { $0 + $1.interest }
        totalPayable = rows.reduce(0) { $0 + $1.instalment }
        rateChangesApplied = floating
        self.months = last.month
        monthsBeyondTenure = last.month - months
        // The latest change in force on a row governs the last row; its first EMI-phase row on or after
        // it (the first EMI for a change before it) is where a new EMI would start.
        if floating, let latest = changes.last(where: { $0.day <= last.date }),
           let start = rows.firstIndex(where: { ($0.kind == .emi || $0.kind == .last) && $0.date >= latest.day }),
           months - rows[start].month + 1 > 0 {
            emiToKeepTenure = Self.levelEMI(rows[start - 1].amountDue, annualRate: latest.rate,
                                            payments: months - rows[start].month + 1)
            emiToKeepTenureFrom = rows[start].date
        } else {
            emiToKeepTenure = nil
            emiToKeepTenureFrom = nil
        }
    }

    /// The EMI-phase rows at the rate in force on each row's date, the EMI kept, until the amount due
    /// plus a month's interest fits in one EMI; nil while no row (nor a moratorium row, `moved`) is at a
    /// rate other than the sanction's. Once one is, an EMI not above the interest or a run past
    /// `monthCap` is `.emiNotAboveInterest`.
    private static func flexedRows(from start: Decimal, month first: Int, emi: Decimal, sanctionRate: Decimal, moved: Bool,
                                   date: (Int) -> String, rate: (String) -> Decimal) throws(HomeLoanScheduleError) -> [HomeLoanScheduleRow]? {
        var rows: [HomeLoanScheduleRow] = [], due = start, moved = moved, month = first
        while true {
            guard month <= monthCap else { if moved { throw .emiNotAboveInterest } else { return nil } }
            let day = date(month), monthRate = rate(day)
            moved = moved || monthRate != sanctionRate
            let interest = paise(due * monthRate / 1200)
            guard emi > interest else { if moved { throw .emiNotAboveInterest } else { return nil } }
            if due + interest <= emi {
                rows.append(HomeLoanScheduleRow(month: month, date: day, kind: .last, instalment: due + interest,
                                                principal: due, interest: interest, amountDue: 0))
                return moved ? rows : nil
            }
            due -= emi - interest
            rows.append(HomeLoanScheduleRow(month: month, date: day, kind: .emi, instalment: emi, principal: emi - interest,
                                            interest: interest, amountDue: due))
            month += 1
        }
    }

    /// The annuity EMI that repays `principal` in `payments` level monthly payments at `annualRate`
    /// percent, rounded up to the whole rupee: principal x r(1+r)^n / ((1+r)^n - 1), r = rate / 1200.
    /// The power is a multiplication loop because Decimal has no fractional pow; 38 digits are
    /// carried, far past the paisa. Rounding up keeps it on the safe side of the target month.
    static func levelEMI(_ principal: Decimal, annualRate: Decimal, payments: Int) -> Decimal {
        let monthly = annualRate / 1200
        let exact: Decimal
        if monthly == 0 {
            exact = principal / Decimal(payments)
        } else {
            var growth = Decimal(1)
            for _ in 0..<payments { growth *= 1 + monthly }
            exact = principal * monthly * growth / (growth - 1)
        }
        var input = exact, output = Decimal()
        NSDecimalRound(&output, &input, 0, .up)
        return output
    }

    /// A moratorium month's interest at the rate in force on `day`, worked as the table's moratorium
    /// rows are (the full sanctioned amount x rate / 1200, to the paisa), so the loan page can show this
    /// month's figure rather than the table's last moratorium row, which is at that row's own rate.
    /// nil without a moratorium or a rate, or with terms the table would refuse.
    public static func moratoriumInterest(_ loan: HomeLoanStatus, on day: String) -> Decimal? {
        guard loan.moratoriumMonths > 0, loan.sanctionedAmount > 0, let principal = decimal(loan.sanctionedAmount),
              let rate = decimal(loan.rate(on: day)), rate > 0 else { return nil }
        return paise(principal * rate / 1200)
    }

    /// The schedule, or nil when the terms cannot produce one; the error says why.
    public static func make(_ loan: HomeLoanStatus) -> Result<HomeLoanSchedule, HomeLoanScheduleError> {
        do { return .success(try HomeLoanSchedule(loan: loan)) } catch { return .failure(error) }
    }

    /// Rows grouped by calendar year of their date, in order.
    public var rowsByYear: [(year: String, rows: [HomeLoanScheduleRow])] {
        var groups: [(year: String, rows: [HomeLoanScheduleRow])] = []
        for row in rows {
            let year = String(row.date.prefix(4))
            if groups.last?.year == year { groups[groups.count - 1].rows.append(row) } else { groups.append((year, [row])) }
        }
        return groups
    }

    /// Half-up to paise (half away from zero; every amount here is positive).
    public static func paise(_ value: Decimal) -> Decimal {
        var input = value, output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    /// A plan's Double as the decimal it was written as ("8.4", not 8.4000000000000003552).
    static func decimal(_ value: Double) -> Decimal? {
        guard value.isFinite else { return nil }
        return Decimal(string: "\(value)", locale: Locale(identifier: "en_US_POSIX"))
    }

    /// A calendar day without time zones, so month arithmetic never shifts a date across midnight.
    private struct Day {
        let year: Int, month: Int, day: Int

        init?(_ text: String) {
            let parts = text.split(separator: "-")
            guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
                  let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
                  (1...12).contains(month), (1...Day.days(year, month)).contains(day) else { return nil }
            self.init(year: year, month: month, day: day)
        }

        init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

        var text: String { String(format: "%04d-%02d-%02d", year, month, day) }

        /// Same day of the month `months` later (or earlier), clamped to the month's last day.
        func adding(months: Int) -> Day {
            let index = year * 12 + (month - 1) + months
            let (y, m) = (index / 12, index % 12 + 1)
            return Day(year: y, month: m, day: min(day, Day.days(y, m)))
        }

        var previousDay: Day {
            if day > 1 { return Day(year: year, month: month, day: day - 1) }
            let before = Day(year: year, month: month, day: 1).adding(months: -1)
            return Day(year: before.year, month: before.month, day: Day.days(before.year, before.month))
        }

        static func days(_ year: Int, _ month: Int) -> Int {
            switch month {
            case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
            case 4, 6, 9, 11: 30
            default: 31
            }
        }
    }
}
