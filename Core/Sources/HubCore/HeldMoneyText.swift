import Foundation

// MARK: Edits

extension FinanceWorkspace {
    /// Adds the entry, or replaces the one with its id.
    public func savingHeldMoney(_ entry: HeldMoney) -> FinanceWorkspace {
        var next = self
        var list = heldMoney ?? []
        if let index = list.firstIndex(where: { $0.id == entry.id }) { list[index] = entry } else { list.append(entry) }
        next.heldMoney = list
        return next
    }

    /// The last entry removed leaves the key absent, as in a plan that never had one.
    public func removingHeldMoney(id: String) -> FinanceWorkspace {
        var next = self
        let list = (heldMoney ?? []).filter { $0.id != id }
        next.heldMoney = list.isEmpty ? nil : list
        return next
    }
}

extension HeldMoney {
    /// Adds a payment, or replaces the one with its id, keeping them in date order.
    public func recordingPayment(_ payment: HeldMoneyPayment) -> HeldMoney {
        var next = self
        next.payments = (payments.filter { $0.id != payment.id } + [payment]).sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        return next
    }

    public func removingPayment(id: String) -> HeldMoney {
        var next = self
        next.payments = payments.filter { $0.id != id }
        return next
    }

    /// The statement joined to what is kept (HeldMoneyStatement.merged); an entry entered without its
    /// account's last four takes the statement's.
    public func importing(_ kept: HeldMoneyStatement) throws -> HeldMoney {
        var next = self
        next.statement = try statement.map { try $0.merged(with: kept) } ?? kept
        if next.accountLast4 == nil { next.accountLast4 = kept.accountLast4 }
        return next
    }

    /// "held-<n>", the first number no other entry uses: ids carry no name, since they reach logs and patches.
    public static func newID(existing: [String]) -> String {
        let taken = Set(existing)
        var number = 1
        while taken.contains("held-\(number)") { number += 1 }
        return "held-\(number)"
    }

    /// "payment-<date>-<n>", unique within the entry.
    public func newPaymentID(on date: String) -> String {
        let taken = Set(payments.map(\.id))
        var number = 1
        while taken.contains("payment-\(date)-\(number)") { number += 1 }
        return "payment-\(date)-\(number)"
    }
}

// MARK: Words

/// The words the held-money screen, its shared working and Ask Hub use, in Core so they are tested once.
public enum HeldMoneyText {
    /// 30% with 4% cess, and the same with the 10% surcharge on top.
    public static let taxPresets: [Double] = [31.2, 34.32]

    /// The presets other than the entry's own rate, for "the figure at the other preset".
    public static func otherPresets(than rate: Double) -> [Double] {
        taxPresets.filter { abs($0 - rate) > 1e-9 }
    }

    public static func percent(_ rate: Double) -> String { "\(rate.formatted(.number.precision(.fractionLength(0...2))))%" }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "6 Dec 2026", the app's date format; the text as given when it is not a date.
    public static func date(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard HeldDay.number(ymd) != nil, parts.count == 3 else { return ymd }
        return "\(parts[2]) \(months[parts[1] - 1]) \(parts[0])"
    }

    /// "Apr 2026" for "2026-04".
    public static func month(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return key }
        return "\(months[parts[1] - 1]) \(parts[0])"
    }

    /// Whole rupees, as rows show them (rule 10).
    public static func rupees(_ value: Double) -> String { Rupees.text(value.rounded(.toNearestOrAwayFromZero)) }

    public static func source(_ source: HeldMoneySource) -> String {
        switch source {
        case .credited: "Credited by the bank"
        case .accrued: "Not credited yet"
        case .estimated: "Estimated"
        }
    }

    public static func warning(_ warning: HeldMoneyWarning) -> String {
        switch warning {
        case .statementMissing:
            "No statement is imported, so the working assumes the account held only their money. Import the bank's statement."
        case .statementStartsAfterHeldFrom(let day):
            "The statement starts on \(date(day)), after the money came in. The days before it are worked out on their money alone. Import the earlier statement."
        case .estimatedDays(let count, let after):
            "\(count == 1 ? "1 day" : "\(count) days") after the statement ends on \(date(after)) carry its last balance and are estimated. Import a newer statement."
        case .shortfall(let days):
            "On \(days.count == 1 ? "1 day" : "\(days.count) days") the balance was below their money (\(date(days[0]))\(days.count > 1 ? " to \(date(days[days.count - 1]))" : "")), so those days are worked out as if their money had stayed."
        case .modelMismatch(let key, let credited, let modelled):
            "For \(month(key)) the bank credited \(Rupees.text(credited)) but the slab rates give \(Rupees.text(modelled)). The bank's rates may have changed: check the rate table."
        case .creditIgnored(let day):
            "The interest credit on \(date(day)) is not within a week of a month's end, or its month already has a credit nearer the end, so it is left out of the working."
        case .payDateBeforeHeldFrom:
            // Intended (review, Dec 2026): the money is theirs from the day it came in, so all of it is owed back.
            "The pay date is before the money came in, so there is no interest yet: the whole amount held is still theirs and is paid back in full."
        case .rateTableMissing:
            "No interest rates are entered, so no interest is worked out. Add the bank's slab rates."
        case .rateTableStartsAfterHeldFrom(let day):
            "The first rate table starts on \(date(day)), after the money came in; its rates are used for the days before it too."
        case .overpaid(let amount):
            "They have been paid \(rupees(amount)) more than they are owed."
        }
    }

    /// A warning as the shared working says it: about their money only, with no rupee figure. The screen's
    /// sentences name the bank's credit and the account's balance, from which a reader could work out the
    /// holder's balance (review, Dec 2026); the person it is shown to needs only what is an estimate and why.
    public static func shareNote(_ warning: HeldMoneyWarning) -> String {
        switch warning {
        case .statementMissing:
            "No bank statement is in the working yet, so all of it is an estimate."
        case .statementStartsAfterHeldFrom(let day):
            "The days before \(date(day)) are estimated."
        case .estimatedDays(let count, _):
            "\(count == 1 ? "1 day" : "\(count) days") after the statement \(count == 1 ? "is" : "are") estimated."
        case .shortfall(let days):
            "On \(days.count == 1 ? "1 day" : "\(days.count) days") their interest is worked out as if all of their money had stayed in the account."
        case .modelMismatch(let key, _, _):
            "\(month(key)) is an estimate until the bank's rates are confirmed."
        case .creditIgnored:
            "One of the bank's interest credits pays no single month, so it is left out of the working."
        case .payDateBeforeHeldFrom:
            "The pay date is before the money came in, so the whole amount held is paid back in full, with no interest."
        case .rateTableMissing:
            "No interest rates are entered yet, so no interest is worked out."
        case .rateTableStartsAfterHeldFrom:
            "The first interest rates entered are used for the days before them too."
        case .overpaid:
            "They have been paid more than they are owed."
        }
    }

    /// The fairness rules in plain words, for "How this is worked out".
    public static let howItWorks = [
        "Their money on a day is the amount held, plus their interest from months the bank has already credited (it stays in the account and earns too), minus anything already paid to them.",
        "The account's interest for a day uses the bank's slab rates on that day's closing balance: each slab's rate applies only to the part of the balance inside it, a year's rate over 365 days. Interest credited on a day earns from the next day.",
        "Their share of a day is that day's interest times their money over the balance, so every rupee in the account is treated alike.",
        "If the balance fell below their money, they are paid as if their money had stayed: the day is worked out on a balance equal to their money, all of it theirs. Those days are listed.",
        "Days run from the day the money came in to the day before the pay date.",
        "A month's credit is the bank's interest credit within a week of the month's end. For a month the bank has credited and the statement covers in full, their share is scaled to what the bank actually paid. If the credit is more than ₹2 or 0.1% away from the working, the month is flagged and stays an estimate, as are months not yet credited.",
        "Tax: the account holder pays tax on all of the interest, so the share owed to them is reduced by that tax rate. Tax applies to interest only, never to the amount held.",
        "Days after the statement ends carry its last balance and are estimated until a newer statement is imported.",
        "A payment to them reduces their money from its date; what was paid settles interest first, then the amount held.",
        "Amounts stay exact inside the working; rows show rupees, and the amount to pay is rounded to the rupee once.",
    ]

    /// The same in five lines, for the shared working.
    public static let rulesInBrief = [
        "Each day's interest uses the bank's slab rates on that day's closing balance.",
        "Their share of a day is that interest times their money over the balance; on a day the balance was below their money, they earn as if it had stayed.",
        "Months the bank has credited are scaled to what it paid, and their credited interest stays in and earns too.",
        "Tax at the holder's rate comes off their interest only, never the amount held.",
        "Days run from the day the money came in to the day before the pay date; payments settle interest first.",
    ]

    /// The working as plain text for the share sheet: the person, dates, the split, the month rows, the
    /// warnings and the rules. The account appears only as its label and last four digits, and nothing about
    /// the whole account (its balance, credits or totals) is said: the notes are `shareNote`.
    public static func shareText(_ settlement: HeldMoneySettlement) -> String {
        let entry = settlement.entry
        let account = entry.accountLabel + (entry.accountLast4.map { " ending \($0)" } ?? "")
        var lines = [
            "What to pay \(entry.person) on \(date(settlement.payOn))",
            "Held in \(account) since \(date(entry.heldFrom))",
            "",
            "Amount held: \(rupees(entry.principal))",
            "Their interest: \(rupees(settlement.interestGross))",
            "Tax at \(percent(entry.taxRatePercent)): \u{2212}\(rupees(settlement.tax))",
        ]
        if settlement.alreadyPaid > 0 { lines.append("Already paid: \u{2212}\(rupees(settlement.alreadyPaid))") }
        lines.append("To pay: \(rupees(settlement.amountToPay))")
        if !settlement.months.isEmpty {
            lines += ["", "Month by month, their interest after tax:"]
            lines += settlement.months.map { month in
                "\(self.month(month.month)): \(month.daysHeld) day\(month.daysHeld == 1 ? "" : "s"), \(rupees(month.herNet)) (\(source(month.source).lowercased()))"
            }
        }
        if !settlement.warnings.isEmpty {
            lines += ["", "Notes:"] + settlement.warnings.map { "- " + shareNote($0) }
        }
        lines += ["", "How it is worked out:"] + rulesInBrief.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return lines.joined(separator: "\n")
    }
}
