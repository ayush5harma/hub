import Foundation

// What the "Tax this year" screen works out from the record, apart from its views so it is tested with
// `swift test`: the rows of figures, the split, the changes made by hand and the advance tax reminder it
// offers to update. The estimate itself is TaxEngine's.

/// One stored figure the owner can open.
public enum TaxPageItem: Hashable, Sendable {
    case line(String), payment(String), payslip(String), salary
}

public struct TaxPageRow: Identifiable, Equatable, Sendable {
    public let item: TaxPageItem
    public let title: String
    /// What it is, where it came from and its date.
    public let detail: String
    public let amount: Double
    /// Typed in by the owner, so it can be taken away.
    public let canDelete: Bool
    /// Came from a file and was then corrected by hand.
    public let canUseFileFigure: Bool

    public var id: String {
        switch item {
        case .line(let id): "line.\(id)"
        case .payment(let id): "payment.\(id)"
        case .payslip(let month): "payslip.\(month)"
        case .salary: "salary"
        }
    }

    public var spoken: String { "\(title), \(detail), \(TaxText.spoken(amount))" }
}

public struct TaxSplitRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public var detail: String?
    public let amount: Double
    /// Taken off the figure above it.
    public var less = false
}

/// The page's first figures. Nil is "not known", never zero.
public struct TaxHeadline: Equatable, Sendable {
    public let totalTax: Double?
    /// What the employer will take from salary across the whole year.
    public let fromSalary: Double?
    public let salaryCutSoFar: Double?
    public let salaryAsOfMonth: String?
    /// Nil when no payment is on record.
    public let paidBesides: Double?
    /// True when part of `paidBesides` was cut by someone else or paid abroad.
    public let paidByOthersToo: Bool
    public let leftToPay: Double?
    public let refundDue: Double
}

/// The sorts of paper the estimate reads.
public enum TaxPaperType: String, CaseIterable, Sendable {
    case payslip, employerStatement, annualStatement, capitalGains, bankInterest

    public var title: String {
        switch self {
        case .payslip: "Payslip"
        case .employerStatement: "Employer's tax statement"
        case .annualStatement: "Tax department's annual statement (AIS)"
        case .capitalGains: "Capital-gains reports"
        case .bankInterest: "Bank interest statements"
        }
    }

    var kinds: Set<TaxDocumentKind> {
        switch self {
        case .payslip: [.payslip]
        case .employerStatement: [.payrollStatement]
        case .annualStatement: [.annualInformationStatement]
        case .capitalGains: [.brokerGains, .consolidatedTaxReport]
        case .bankInterest: [.bankStatement]
        }
    }
}

public struct TaxPaper: Identifiable, Equatable, Sendable {
    public let id: String
    public let type: TaxPaperType
    /// Nil when no paper of this sort is on file.
    public var title: String? = nil
    public var addedOn: String? = nil
    /// The last day the paper covers, when it says.
    public var coversTo: String? = nil
    public var isOld = false
}

/// A roadmap reminder that no longer says what the estimate does.
public struct TaxAdvanceOffer: Identifiable, Equatable, Sendable {
    public let eventID: String
    public let title: String
    public let date: String
    public let current: Double?
    /// Whole rupees.
    public let amount: Double
    public var id: String { eventID }
}

public enum TaxPage {
    /// An id beginning like this was typed in by the owner; any other came from a file.
    static let typedPrefixes = ["hand:", "manual:"]
    static let advancePrefix = "adv-tax-"

    static func isTyped(_ id: String) -> Bool { typedPrefixes.contains { id.hasPrefix($0) } }

    /// Every kind a figure can be added as, in the order the picker lists them.
    public static let lineKinds: [TaxLineKind] = [.savingsInterest, .depositInterest, .otherInterest, .dividend, .foreignDividend,
                                                  .equityShortTerm, .equityLongTerm, .otherGains, .otherLongTerm, .other]
    public static let paymentKinds: [TaxPaymentKind] = [.advanceTax, .selfAssessment, .taxDeductedElsewhere, .foreignTax]

    /// "2026-27" for any day from 1 April 2026 to 31 March 2027.
    public static func taxYear(containing day: String) -> String? {
        guard HeldDay.number(day) != nil, let year = Int(day.prefix(4)), let month = Int(day.dropFirst(5).prefix(2)) else { return nil }
        let first = month >= 4 ? year : year - 1
        return String(format: "%04d-%02d", first, (first + 1) % 100)
    }

    /// The day held inside the tax year.
    static func held(_ day: String, in year: String) -> String {
        guard let start = TaxYearSpan.start(year), let end = TaxYearSpan.end(year) else { return day }
        return min(max(day, start), end)
    }

    /// The twelve months of the year, "2026-04" to "2027-03".
    public static func months(of year: String) -> [String] {
        guard let start = TaxYearSpan.start(year), let first = Int(start.prefix(4)) else { return [] }
        return (4...15).map { String(format: "%04d-%02d", $0 > 12 ? first + 1 : first, $0 > 12 ? $0 - 12 : $0) }
    }

    /// Nothing to work an estimate from.
    public static func isEmpty(_ record: TaxYearRecord) -> Bool {
        record.salary == nil && record.lines.isEmpty && record.payments.isEmpty && record.payslips.isEmpty
    }

    /// The day the stalest file runs to. Payslips pile up a month at a time, so only the newest counts.
    public static func oldestAsOf(_ record: TaxYearRecord) -> String? {
        func asOf(_ document: TaxDocumentRecord) -> String { document.periodTo ?? document.importedOn }
        let others = record.documents.filter { $0.kind != .payslip }.map(asOf)
        let payslip = record.documents.filter { $0.kind == .payslip }.map(asOf).max()
        return (others + [payslip].compactMap { $0 }).min()
    }

    // MARK: Rows

    public static func rows(_ record: TaxYearRecord) -> [TaxPageRow] {
        record.lines.map { lineRow($0, year: record.year) }
            + record.payments.map(paymentRow)
            + record.payslips.map(payslipRow)
    }

    private static func origin(_ source: TaxSource, typed: Bool) -> String {
        switch source.kind {
        case .manual: typed ? "Typed by hand" : "Edited by hand"
        case .document(let kind): TaxText.documentName(kind)
        }
    }

    private static func lineRow(_ line: TaxIncomeLine, year: String) -> TaxPageRow {
        let manual = line.source.kind == .manual, typed = isTyped(line.id)
        let last = line.entries.map(\.date).max()
        var parts = [TaxText.kind(line.kind), origin(line.source, typed: typed)]
        if !manual, let through = line.through {
            parts.append("up to \(HeldMoneyText.date(through))")
        } else if let last {
            parts.append(HeldMoneyText.date(last))
        }
        if let more = line.expectedMore, more != 0 { parts.append("\(HeldMoneyText.rupees(more)) more expected by March") }
        if let note = line.note, !note.isEmpty { parts.append(note) }
        return TaxPageRow(item: .line(line.id), title: line.label, detail: parts.joined(separator: " · "),
                          amount: line.amount(in: year), canDelete: typed, canUseFileFigure: manual && !typed)
    }

    private static func paymentRow(_ payment: TaxPayment) -> TaxPageRow {
        let manual = payment.source.kind == .manual, typed = isTyped(payment.id)
        let parts = [origin(payment.source, typed: typed), HeldMoneyText.date(payment.date), payment.note].compactMap { $0 }
        return TaxPageRow(item: .payment(payment.id), title: TaxText.paymentKind(payment.kind), detail: parts.joined(separator: " · "),
                          amount: payment.amount, canDelete: typed, canUseFileFigure: manual && !typed)
    }

    private static func payslipRow(_ payslip: TaxPayslip) -> TaxPageRow {
        let detail = ["Tax cut from pay", origin(payslip.source, typed: false), HeldMoneyText.month(payslip.month),
                      "net pay \(HeldMoneyText.rupees(payslip.netPay))"].joined(separator: " · ")
        return TaxPageRow(item: .payslip(payslip.month), title: "Payslip, \(HeldMoneyText.month(payslip.month))", detail: detail,
                          amount: payslip.incomeTax, canDelete: false, canUseFileFigure: payslip.source.kind == .manual)
    }

    /// Where the salary figures came from. A hand figure over a statement's reads as a correction.
    public static func salaryOrigin(_ record: TaxYearRecord) -> String? {
        record.salary.map { origin($0.source, typed: !hasPayrollStatement(record)) }
    }

    public static func salaryCanUseFileFigure(_ record: TaxYearRecord) -> Bool {
        record.salary?.source.kind == .manual && hasPayrollStatement(record)
    }

    private static func hasPayrollStatement(_ record: TaxYearRecord) -> Bool {
        record.documents.contains { $0.kind == .payrollStatement }
    }

    // MARK: The split

    /// The engine's figures in the order they build up. Foreign tax credit is what is left of the engine's
    /// other credits after the payments themselves.
    public static func splitRows(_ record: TaxYearRecord, _ estimate: TaxEstimate) -> [TaxSplitRow] {
        var rows: [TaxSplitRow] = []
        func add(_ id: String, _ title: String, _ amount: Double, detail: String? = nil, less: Bool = false, always: Bool = false) {
            guard always || amount != 0 else { return }
            rows.append(TaxSplitRow(id: id, title: title, detail: detail, amount: amount, less: less))
        }
        add("salary", "Salary", estimate.salaryIncome, detail: "Taxable salary", always: true)
        add("other", "Other income so far", estimate.otherToDate, detail: "Interest, dividends and the rest", always: true)
        add("expected", "Still expected by March", estimate.otherExpected)
        add("shortGains", "Short-term share gains", estimate.equityShortTerm)
        add("longGains", "Long-term share gains", estimate.equityLongTerm,
            detail: estimate.longTermExempt > 0 ? "The first \(HeldMoneyText.rupees(estimate.longTermExempt)) of these is not taxed" : nil)
        add("otherLongGains", "Other long-term gains", estimate.otherLongTerm)
        add("totalIncome", "Total income", estimate.totalIncome, always: true)
        add("slabTax", "Tax on salary and other income", estimate.slabTax, always: true)
        add("gainsTax", "Tax on gains", estimate.gainsTax)
        add("surcharge", "Surcharge", estimate.surcharge, detail: "An extra charge on high incomes")
        add("relief", "Relief at the limit", estimate.marginalRelief, less: true)
        add("cess", "Health and education cess", estimate.cess, always: true)
        add("totalTax", "Total tax", estimate.totalTax, always: true)

        let payments = record.payments.filter(record.counts)
        func paid(_ kinds: Set<TaxPaymentKind>) -> Double {
            payments.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.amount }
        }
        let challans = paid([.advanceTax, .selfAssessment]), elsewhere = paid([.taxDeductedElsewhere])
        let foreign = estimate.otherCredits - challans - elsewhere
        add("payroll", "Cut by your employer by March", estimate.payrollTax, less: true, always: true)
        add("advance", "Advance tax and other tax you paid", challans, less: true, always: true)
        add("elsewhere", "Tax cut by others", elsewhere, less: true)
        add("foreign", "Credit for tax paid abroad", foreign >= 0.5 ? foreign : 0, less: true)
        if estimate.refundDue >= 0.5 {
            add("refund", "Refund due", estimate.refundDue, always: true)
        } else {
            add("left", "Left to pay", estimate.leftToPay, always: true)
        }
        return rows
    }

    // MARK: The headline

    /// Total tax, what salary covers and what was paid besides, so that total less both is what is left.
    public static func headline(_ record: TaxYearRecord, _ estimate: TaxEstimate) -> TaxHeadline {
        // Without salary figures the engine counts salary as nothing, so its total is not the year's.
        let known = record.salary != nil
        let recorded = record.payments.contains(where: record.counts)
        return TaxHeadline(totalTax: known ? estimate.totalTax : nil,
                           fromSalary: known ? estimate.payrollTax : nil,
                           salaryCutSoFar: record.salary?.taxCutToDate,
                           salaryAsOfMonth: record.salary?.asOfMonth,
                           paidBesides: recorded ? estimate.otherCredits : nil,
                           paidByOthersToo: record.payments.contains { record.counts($0) && ($0.kind == .taxDeductedElsewhere || $0.kind == .foreignTax) },
                           leftToPay: known ? estimate.leftToPay : nil,
                           refundDue: known ? estimate.refundDue : 0)
    }

    // MARK: To do

    /// The money roadmap's tax items still ahead, soonest first. `alsoShowing` keeps one just ticked on
    /// screen so the tick can be taken back.
    public static func todos(_ roadmap: FinanceRoadmap?, alsoShowing: Set<String> = []) -> [RoadmapEvent] {
        (roadmap?.events ?? [])
            .filter { $0.kind == .tax && ($0.status.isOpen || alsoShowing.contains($0.id)) }
            .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    // MARK: Papers

    static let paperStaleDays = 45

    /// Every sort of paper the estimate reads: one row per paper on file, or one saying it is missing.
    public static func papers(_ record: TaxYearRecord, today: String) -> [TaxPaper] {
        TaxPaperType.allCases.flatMap { type -> [TaxPaper] in
            func covers(_ document: TaxDocumentRecord) -> String { document.periodTo ?? document.importedOn }
            var found = record.documents.filter { type.kinds.contains($0.kind) }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            // Payslips pile up a month at a time, so only the newest says how current they are.
            if type == .payslip { found = found.max { covers($0) < covers($1) }.map { [$0] } ?? [] }
            if found.isEmpty { return [TaxPaper(id: type.rawValue, type: type)] }
            return found.map { document in
                let age = HeldDay.number(today).flatMap { now in HeldDay.number(covers(document)).map { now - $0 } }
                return TaxPaper(id: document.id, type: type, title: document.title, addedOn: document.importedOn,
                                coversTo: document.periodTo, isOld: (age ?? 0) > paperStaleDays)
            }
        }
    }

    // MARK: The advance tax reminder

    /// The next unpaid advance tax reminder of the record's year and the figure it should carry: what must
    /// have been paid by its instalment, less what has been. Reminders for instalments already covered are
    /// passed over. Nil when no advance tax is left to pay.
    static func advanceTarget(_ record: TaxYearRecord, roadmap: FinanceRoadmap?, today: String) -> TaxAdvanceOffer? {
        guard let roadmap else { return nil }
        guard let estimate = TaxEngine.estimate(record, today: today), let action = estimate.nextAction else { return nil }
        let day: String
        switch action.timing {
        case .overdue(let since): day = since
        case .dueBy(let due): day = due
        case .withReturn: return nil
        }
        guard let instalment = estimate.instalments.first(where: { $0.dueDate == day }) else { return nil }
        let paid = instalment.amountDue - action.amount
        let open = roadmap.events.filter {
            $0.kind == .tax && $0.id.hasPrefix(advancePrefix) && $0.status.isOpen && TaxYearSpan.contains($0.date, year: record.year)
        }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        // By month, so a reminder set a few days before or after the date still stands for its instalment.
        guard let event = open.first(where: { $0.date.prefix(7) >= day.prefix(7) }),
              let covering = estimate.instalments.first(where: { $0.dueDate.prefix(7) >= event.date.prefix(7) })
                ?? estimate.instalments.last else { return nil }
        let amount = (covering.amountDue - paid).rounded(.toNearestOrAwayFromZero)
        guard amount >= 1 else { return nil }
        return TaxAdvanceOffer(eventID: event.id, title: event.title, date: event.date, current: event.amount, amount: amount)
    }

    /// The target, when the reminder's amount differs from it.
    public static func advanceOffer(_ record: TaxYearRecord, roadmap: FinanceRoadmap?, today: String) -> TaxAdvanceOffer? {
        guard let target = advanceTarget(record, roadmap: roadmap, today: today),
              target.current?.rounded(.toNearestOrAwayFromZero) != target.amount else { return nil }
        return target
    }

    public static func advanceFigureChanged(from old: TaxYearRecord, to new: TaxYearRecord, roadmap: FinanceRoadmap?,
                                            today: String) -> Bool {
        advanceTarget(old, roadmap: roadmap, today: today)?.amount != advanceTarget(new, roadmap: roadmap, today: today)?.amount
    }

    /// The roadmap with the offered amount; its date and status stay as they were.
    public static func applying(_ offer: TaxAdvanceOffer, to roadmap: FinanceRoadmap) -> FinanceRoadmap {
        var next = roadmap
        if let index = next.events.firstIndex(where: { $0.id == offer.eventID }) { next.events[index].amount = offer.amount }
        return next
    }
}

// MARK: Changes by hand

// A change made by hand is marked the model's one way, a manual source, which is what keeps it through the
// next import. Saving a sheet that changed nothing leaves the record as it was.

extension TaxYearRecord {
    /// Takes a figure out: a typed one for good, a corrected one until its file is imported again (the record
    /// keeps no copy of the file's figure under a correction).
    public func removingFigure(_ item: TaxPageItem) -> TaxYearRecord {
        var next = self
        switch item {
        case .line(let id): next.lines.removeAll { $0.id == id }
        case .payment(let id): next.payments.removeAll { $0.id == id }
        case .payslip(let month): next.payslips.removeAll { $0.month == month }
        case .salary: next.salary = nil
        }
        return next
    }

    fileprivate func newTypedID(_ stem: String, taken: [String]) -> String {
        var number = 1
        while taken.contains("hand:\(stem)-\(number)") { number += 1 }
        return "hand:\(stem)-\(number)"
    }
}

private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

private func yearProblem(_ year: String) -> String {
    "Pick a date from \(HeldMoneyText.date(TaxYearSpan.start(year) ?? year)) to \(HeldMoneyText.date(TaxYearSpan.end(year) ?? year))."
}

private func known(_ value: Double?) -> Bool { value.map { $0.isFinite && $0 >= 0 && $0 <= 1e12 } ?? false }

/// An income figure in its sheet. The amount is typed without a sign; a gain can be marked as a loss.
public struct TaxLineDraft: Equatable, Sendable {
    /// Nil for a new figure.
    public let id: String?
    public var kind: TaxLineKind
    public var label: String
    public var amount: Double?
    public var isLoss: Bool
    public var date: String
    public var expectedMore: Double?
    public var note: String
    private let original: Values?

    private struct Values: Equatable, Sendable {
        let kind: TaxLineKind, label: String, amount: Double?, isLoss: Bool, date: String, expectedMore: Double?, note: String
    }

    private var values: Values {
        Values(kind: kind, label: trimmed(label), amount: amount, isLoss: isLoss && Self.canBeLoss(kind), date: date,
               expectedMore: expectedMore, note: trimmed(note))
    }

    /// Only gains can be negative.
    public static func canBeLoss(_ kind: TaxLineKind) -> Bool {
        switch kind {
        case .equityShortTerm, .equityLongTerm, .otherGains, .otherLongTerm: true
        case .savingsInterest, .depositInterest, .otherInterest, .dividend, .foreignDividend, .other: false
        }
    }

    public var isTyped: Bool { id.map(TaxPage.isTyped) ?? true }

    public init(year: String, today: String) {
        id = nil; kind = .otherInterest; label = ""; amount = nil; isLoss = false
        date = TaxPage.held(today, in: year); expectedMore = nil; note = ""; original = nil
    }

    public init(_ line: TaxIncomeLine, year: String, today: String) {
        let total = line.amount(in: year)
        id = line.id; kind = line.kind; label = line.label; amount = abs(total); isLoss = total < 0
        date = line.entries.map(\.date).filter { TaxYearSpan.contains($0, year: year) }.max() ?? TaxPage.held(today, in: year)
        expectedMore = line.expectedMore; note = line.note ?? ""
        original = Values(kind: line.kind, label: trimmed(line.label), amount: abs(total), isLoss: total < 0, date: date,
                          expectedMore: line.expectedMore, note: trimmed(line.note ?? ""))
    }

    /// Why Save is off; nil once it can be saved.
    public func problem(year: String) -> String? {
        if trimmed(label).isEmpty { return "Say who paid it." }
        // A new figure of nothing is a slip; correcting one to nothing is not.
        guard known(amount), id != nil || amount != 0 else { return "Enter the amount." }
        return TaxYearSpan.contains(date, year: year) ? nil : yearProblem(year)
    }

    public func applied(to record: TaxYearRecord, today: String) -> TaxYearRecord {
        guard problem(year: record.year) == nil, let amount, values != original else { return record }
        let signed = isLoss && Self.canBeLoss(kind) ? -amount : amount
        let source = TaxSource(kind: .manual, importedOn: today)
        let kept = trimmed(note).isEmpty ? nil : trimmed(note)
        var next = record
        guard let id, let index = next.lines.firstIndex(where: { $0.id == id }) else {
            next.lines.append(TaxIncomeLine(id: record.newTypedID("line", taken: record.lines.map(\.id)), kind: kind,
                                            label: trimmed(label), entries: [TaxDatedAmount(date: date, amount: signed)],
                                            source: source, note: kept))
            return next
        }
        var line = next.lines[index]
        if isTyped { line.kind = kind; line.label = trimmed(label) }
        // A new figure or date replaces the file's dated entries and how far they ran; a note alone leaves them.
        if amount != original?.amount || values.isLoss != original?.isLoss || date != original?.date {
            line.entries = [TaxDatedAmount(date: date, amount: signed)]
            line.through = nil
        }
        line.expectedMore = expectedMore
        line.note = kept
        line.source = source
        next.lines[index] = line
        return next
    }
}

/// A tax payment in its sheet.
public struct TaxPaymentDraft: Equatable, Sendable {
    public let id: String?
    public var kind: TaxPaymentKind
    public var amount: Double?
    public var date: String
    public var note: String
    private let original: Values?

    private struct Values: Equatable, Sendable {
        let kind: TaxPaymentKind, amount: Double?, date: String, note: String
    }

    private var values: Values { Values(kind: kind, amount: amount, date: date, note: trimmed(note)) }

    public var isTyped: Bool { id.map(TaxPage.isTyped) ?? true }

    public init(year: String, today: String) {
        id = nil; kind = .advanceTax; amount = nil; date = TaxPage.held(today, in: year); note = ""; original = nil
    }

    public init(_ payment: TaxPayment) {
        id = payment.id; kind = payment.kind; amount = payment.amount; date = payment.date; note = payment.note ?? ""
        original = Values(kind: payment.kind, amount: payment.amount, date: payment.date, note: trimmed(payment.note ?? ""))
    }

    public func problem(year: String) -> String? {
        guard known(amount), amount != 0 else { return "Enter the amount." }
        let payment = TaxPayment(id: "", kind: kind, date: date, amount: amount ?? 0, source: TaxSource(kind: .manual, importedOn: date))
        if TaxYearRecord(year: year).counts(payment) { return nil }
        guard kind == .selfAssessment, let start = TaxYearSpan.start(year) else { return yearProblem(year) }
        return "Pick a date from \(HeldMoneyText.date(start)) onwards."
    }

    public func applied(to record: TaxYearRecord, today: String) -> TaxYearRecord {
        guard problem(year: record.year) == nil, let amount, values != original else { return record }
        let kept = trimmed(note).isEmpty ? nil : trimmed(note)
        let payment = TaxPayment(id: id ?? record.newTypedID("payment", taken: record.payments.map(\.id)), kind: kind, date: date,
                                 amount: amount, source: TaxSource(kind: .manual, importedOn: today), note: kept)
        var next = record
        if let index = next.payments.firstIndex(where: { $0.id == payment.id }) {
            next.payments[index] = payment
        } else {
            next.payments.append(payment)
        }
        next.payments.sort { ($0.date, $0.id) < ($1.date, $1.id) }
        return next
    }
}

/// The salary figures in their sheet.
public struct TaxSalaryDraft: Equatable, Sendable {
    public var taxableIncome: Double?
    public var taxForYear: Double?
    public var taxCutToDate: Double?
    public var asOfMonth: String
    private let original: TaxSalary?

    public init(_ salary: TaxSalary?, year: String, today: String) {
        taxableIncome = salary?.taxableIncome; taxForYear = salary?.taxForYear; taxCutToDate = salary?.taxCutToDate
        asOfMonth = salary?.asOfMonth ?? String(TaxPage.held(today, in: year).prefix(7))
        original = salary
    }

    public func problem(year: String) -> String? {
        if !known(taxableIncome) { return "Enter the taxable income." }
        if !known(taxForYear) { return "Enter the tax for the year." }
        if !known(taxCutToDate) { return "Enter the tax cut so far." }
        return TaxPage.months(of: year).contains(asOfMonth) ? nil : "Pick a month in the tax year."
    }

    public func applied(to record: TaxYearRecord, today: String) -> TaxYearRecord {
        guard problem(year: record.year) == nil, let taxableIncome, let taxForYear, let taxCutToDate else { return record }
        if let original, original.taxableIncome == taxableIncome, original.taxForYear == taxForYear,
           original.taxCutToDate == taxCutToDate, original.asOfMonth == asOfMonth { return record }
        var next = record
        next.salary = TaxSalary(taxableIncome: taxableIncome, taxForYear: taxForYear, taxCutToDate: taxCutToDate,
                                asOfMonth: asOfMonth, source: TaxSource(kind: .manual, importedOn: today))
        return next
    }
}

/// A payslip in its sheet. Its month is what it is, so only the figures change.
public struct TaxPayslipDraft: Equatable, Sendable {
    public let month: String
    public var netPay: Double?
    public var incomeTax: Double?
    private let original: TaxPayslip

    public init(_ payslip: TaxPayslip) {
        month = payslip.month; netPay = payslip.netPay; incomeTax = payslip.incomeTax; original = payslip
    }

    public var problem: String? {
        if !known(netPay) { return "Enter the net pay." }
        return known(incomeTax) ? nil : "Enter the tax cut."
    }

    public func applied(to record: TaxYearRecord, today: String) -> TaxYearRecord {
        guard problem == nil, let netPay, let incomeTax, netPay != original.netPay || incomeTax != original.incomeTax,
              let index = record.payslips.firstIndex(where: { $0.month == month }) else { return record }
        var next = record
        next.payslips[index] = TaxPayslip(month: month, netPay: netPay, incomeTax: incomeTax,
                                          source: TaxSource(kind: .manual, importedOn: today))
        return next
    }
}
