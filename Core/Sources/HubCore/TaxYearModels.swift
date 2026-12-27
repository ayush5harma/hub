import Foundation

// What "Tax this year" keeps: the figures the estimate is made from,
// filled from files or by hand. File names, account numbers beyond the last four digits, PAN, addresses
// and payee names are never stored.

public struct TaxYearRecord: Codable, Equatable, Sendable {
    /// "2026-27": 1 April 2026 to 31 March 2027.
    public var year: String
    /// The engine estimates `.new` only.
    public var regime: TaxRegime
    public var salary: TaxSalary?
    /// Newest last; one per month.
    public var payslips: [TaxPayslip]
    /// Every income figure other than salary.
    public var lines: [TaxIncomeLine]
    /// Tax paid outside payroll.
    public var payments: [TaxPayment]
    public var documents: [TaxDocumentRecord]
    /// What money sent to the tax department was for, so a later statement does not ask again.
    public var debitNotes: [TaxDebitNote]

    public init(year: String, regime: TaxRegime = .new, salary: TaxSalary? = nil, payslips: [TaxPayslip] = [],
                lines: [TaxIncomeLine] = [], payments: [TaxPayment] = [], documents: [TaxDocumentRecord] = [],
                debitNotes: [TaxDebitNote] = []) {
        self.year = year; self.regime = regime; self.salary = salary; self.payslips = payslips
        self.lines = lines; self.payments = payments; self.documents = documents; self.debitNotes = debitNotes
    }

    private enum CodingKeys: String, CodingKey {
        case year, regime, salary, payslips, lines, payments, documents, debitNotes
    }

    /// The lists may be left out of a record written by hand or by a data group; they read as empty. The year
    /// and regime may not: neither is ever assumed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        year = try c.decode(String.self, forKey: .year)
        regime = try c.decode(TaxRegime.self, forKey: .regime)
        salary = try c.decodeIfPresent(TaxSalary.self, forKey: .salary)
        payslips = try c.decodeIfPresent([TaxPayslip].self, forKey: .payslips) ?? []
        lines = try c.decodeIfPresent([TaxIncomeLine].self, forKey: .lines) ?? []
        payments = try c.decodeIfPresent([TaxPayment].self, forKey: .payments) ?? []
        documents = try c.decodeIfPresent([TaxDocumentRecord].self, forKey: .documents) ?? []
        debitNotes = try c.decodeIfPresent([TaxDebitNote].self, forKey: .debitNotes) ?? []
    }
}

public enum TaxRegime: String, Codable, Sendable { case new, old }

public struct TaxSalary: Codable, Equatable, Sendable {
    /// After the standard deduction and the employer's NPS.
    public var taxableIncome: Double
    /// What payroll will cut by March, cess included.
    public var taxForYear: Double
    public var taxCutToDate: Double
    /// "2026-11".
    public var asOfMonth: String
    public var source: TaxSource
    public init(taxableIncome: Double, taxForYear: Double, taxCutToDate: Double, asOfMonth: String, source: TaxSource) {
        self.taxableIncome = taxableIncome; self.taxForYear = taxForYear; self.taxCutToDate = taxCutToDate
        self.asOfMonth = asOfMonth; self.source = source
    }
}

public struct TaxPayslip: Codable, Equatable, Identifiable, Sendable {
    /// "2026-11", also the id.
    public var month: String
    public var netPay: Double
    public var incomeTax: Double
    public var source: TaxSource
    public var id: String { month }
    public init(month: String, netPay: Double, incomeTax: Double, source: TaxSource) {
        self.month = month; self.netPay = netPay; self.incomeTax = incomeTax; self.source = source
    }
}

public enum TaxLineKind: String, Codable, Sendable {
    case savingsInterest, depositInterest, otherInterest, dividend, foreignDividend,
         equityShortTerm, equityLongTerm,
         /// Gains on anything else that are taxed at slab rates: short-term, and debt funds.
         otherGains,
         /// Long-term gains on assets other than listed equity, at 12.5% with nothing exempt.
         otherLongTerm,
         other

    /// A kind added by a later build reads as `other` rather than failing the whole saved plan.
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        self = TaxLineKind(rawValue: text) ?? .other
    }
}

public struct TaxIncomeLine: Codable, Equatable, Identifiable, Sendable {
    /// Stable per origin, e.g. "bank:sbi:9333:savingsInterest".
    public var id: String
    public var kind: TaxLineKind
    /// "SBI savings ending 9333".
    public var label: String
    /// Dated amounts inside the tax year; may be negative (a loss).
    public var entries: [TaxDatedAmount]
    /// The day the source runs to, yyyy-MM-dd.
    public var through: String?
    /// For the rest of the year; nil = none expected.
    public var expectedMore: Double?
    public var source: TaxSource
    public var note: String?

    public init(id: String, kind: TaxLineKind, label: String, entries: [TaxDatedAmount], through: String? = nil,
                expectedMore: Double? = nil, source: TaxSource, note: String? = nil) {
        self.id = id; self.kind = kind; self.label = label; self.entries = entries; self.through = through
        self.expectedMore = expectedMore; self.source = source; self.note = note
    }

    /// The sum of the entries. A line does not know its record's year, so this trusts that merging dropped
    /// what fell outside it; a reckoning that must not rely on that asks `amount(in:)`.
    public var amount: Double { entries.reduce(0) { $0 + $1.amount } }

    /// The sum of the entries dated inside the tax year `year`.
    public func amount(in year: String) -> Double {
        entries.reduce(0) { TaxYearSpan.contains($1.date, year: year) ? $0 + $1.amount : $0 }
    }
}

public struct TaxDatedAmount: Codable, Hashable, Sendable {
    public var date: String
    public var amount: Double
    public init(date: String, amount: Double) {
        self.date = date; self.amount = amount
    }
}

public enum TaxPaymentKind: String, Codable, Sendable { case advanceTax, selfAssessment, taxDeductedElsewhere, foreignTax }

public struct TaxPayment: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: TaxPaymentKind
    public var date: String
    public var amount: Double
    public var source: TaxSource
    public var note: String?
    public init(id: String, kind: TaxPaymentKind, date: String, amount: Double, source: TaxSource, note: String? = nil) {
        self.id = id; self.kind = kind; self.date = date; self.amount = amount; self.source = source; self.note = note
    }
}

/// What a payment to the tax department was for. A bank statement shows only that money went there.
public enum ImportAnswer: String, Codable, Sendable, CaseIterable {
    /// The only one that is a payment towards this year's tax.
    case advanceTax
    case lastYearsReturn
    /// Tax the owner deducted when buying property: the seller's credit, never his.
    case propertyPurchase
    case somethingElse
}

/// One such payment and what it was for, as the owner said or the AIS shows.
public struct TaxDebitNote: Codable, Equatable, Sendable {
    public var date: String
    public var amount: Double
    public var answer: ImportAnswer
    /// True when the owner chose it; false when it came from the AIS.
    public var byOwner: Bool
    /// The bank debit this is about (account, day, sum); nil for what the AIS says of a challan, and for a
    /// record saved before notes named one.
    public var debit: String?
    public init(date: String, amount: Double, answer: ImportAnswer, byOwner: Bool, debit: String? = nil) {
        self.date = date; self.amount = amount; self.answer = answer; self.byOwner = byOwner; self.debit = debit
    }

    func isFor(date: String, amount: Double) -> Bool { self.date == date && abs(self.amount - amount) < 0.005 }
}

public struct TaxSource: Codable, Equatable, Sendable {
    public var kind: TaxSourceKind
    /// yyyy-MM-dd, the phone's day.
    public var importedOn: String
    public init(kind: TaxSourceKind, importedOn: String) {
        self.kind = kind; self.importedOn = importedOn
    }
}

/// Coded as one string, "manual" or "document:<kind>", so a data group can write it by hand.
public enum TaxSourceKind: Codable, Hashable, Sendable {
    case document(TaxDocumentKind)
    case manual

    private static let prefix = "document:"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        if text == "manual" {
            self = .manual
        } else if text.hasPrefix(Self.prefix), let kind = TaxDocumentKind(rawValue: String(text.dropFirst(Self.prefix.count))) {
            self = .document(kind)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown tax source")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .manual: try container.encode("manual")
        case .document(let kind): try container.encode(Self.prefix + kind.rawValue)
        }
    }
}

public enum TaxDocumentKind: String, Codable, Sendable {
    case payrollStatement, payslip, annualInformationStatement, bankStatement, brokerGains, consolidatedTaxReport
}

public struct TaxDocumentRecord: Codable, Equatable, Identifiable, Sendable {
    /// Kind and the thing it covers, e.g. "bankStatement:sbi:9333".
    public var id: String
    public var kind: TaxDocumentKind
    /// "SBI statement, 1 Apr to 25 Dec 2026".
    public var title: String
    public var periodTo: String?
    public var importedOn: String
    public init(id: String, kind: TaxDocumentKind, title: String, periodTo: String? = nil, importedOn: String) {
        self.id = id; self.kind = kind; self.title = title; self.periodTo = periodTo; self.importedOn = importedOn
    }
}

/// A tax year's days. ISO dates order as text, so a range test needs no calendar.
public enum TaxYearSpan {
    /// "2026-04-01" for "2026-27"; nil when the text is not a tax year.
    public static func start(_ year: String) -> String? { firstYear(year).map { "\($0)-04-01" } }

    /// "2027-03-31" for "2026-27".
    public static func end(_ year: String) -> String? { firstYear(year).map { "\($0 + 1)-03-31" } }

    /// "2026-27" for any day from 1 April 2026 to 31 March 2027; nil for a date that cannot be read.
    public static func year(of date: String) -> String? {
        guard HeldDay.number(date) != nil, let year = Int(date.prefix(4)), let month = Int(date.dropFirst(5).prefix(2)) else {
            return nil
        }
        let first = month >= 4 ? year : year - 1
        return String(format: "%04d-%02d", first, (first + 1) % 100)
    }

    /// False for a date that cannot be read, or a year that is not one.
    public static func contains(_ date: String, year: String) -> Bool {
        guard HeldDay.number(date) != nil, let start = start(year), let end = end(year) else { return false }
        return date >= start && date <= end
    }

    private static func firstYear(_ year: String) -> Int? {
        guard year.count == 7, let first = Int(year.prefix(4)), (1900...2200).contains(first),
              year == String(format: "%04d-%02d", first, (first + 1) % 100) else { return nil }
        return first
    }
}

// MARK: Merging an import

/// What one file gave, in the record's terms. The app converts each reader's result into this; merging it
/// is the only way a file changes the record.
public struct TaxImport: Equatable, Sendable {
    public var document: TaxDocumentRecord
    /// The first day the file covers, yyyy-MM-dd; nil when it does not say. Without it a later statement of
    /// part of the year could not be told from one that restates the whole of it.
    public var periodFrom: String?
    public var salary: TaxSalary?
    public var payslips: [TaxPayslip]
    public var lines: [TaxIncomeLine]
    public var payments: [TaxPayment]
    /// Lines and payments from earlier files that this one shows to be wrong or already counted elsewhere.
    /// One entered by hand is never taken out.
    public var removedLineIDs: [String]
    public var removedPaymentIDs: [String]
    public var debitNotes: [TaxDebitNote]
    /// False for a file that changes nothing, so it is not listed as one of the year's inputs.
    public var keepsDocument: Bool
    public init(document: TaxDocumentRecord, periodFrom: String? = nil, salary: TaxSalary? = nil,
                payslips: [TaxPayslip] = [], lines: [TaxIncomeLine] = [], payments: [TaxPayment] = [],
                removedLineIDs: [String] = [], removedPaymentIDs: [String] = [], debitNotes: [TaxDebitNote] = [],
                keepsDocument: Bool = true) {
        self.document = document; self.periodFrom = periodFrom; self.salary = salary
        self.payslips = payslips; self.lines = lines; self.payments = payments
        self.removedLineIDs = removedLineIDs; self.removedPaymentIDs = removedPaymentIDs
        self.debitNotes = debitNotes; self.keepsDocument = keepsDocument
    }
}

/// What the preview says about an import before it is applied.
public enum TaxMergeWarning: Equatable, Sendable {
    /// The file's line has the id of one entered or corrected by hand, which is kept instead.
    case handLineKept(hand: TaxIncomeLine, incoming: TaxIncomeLine)
    /// The file's line is taken, but looks like money already entered by hand, so it may count twice.
    case alsoEnteredByHand(hand: TaxIncomeLine, incoming: TaxIncomeLine)
    case handSalaryKept
    case handPayslipKept(month: String)
    case salaryOutsideYear(String)
    case payslipOutsideYear(String)
    case paymentOutsideYear(TaxPayment)
}

public struct TaxMergeResult: Equatable, Sendable {
    public let record: TaxYearRecord
    public let warnings: [TaxMergeWarning]
    /// Ids that payments kept under an older form of id have now.
    var renamed: Set<String> = []
}

extension TaxYearRecord {
    /// The record with one file's figures joined to it (spec section 1, "Merging an import"). Pure: the
    /// preview shows the difference, and nothing is saved until the owner applies it.
    public func merging(_ incoming: TaxImport) -> TaxMergeResult {
        var next = self
        var warnings: [TaxMergeWarning] = []
        next.lines.removeAll { $0.source.kind != .manual && incoming.removedLineIDs.contains($0.id) }
        next.payments.removeAll { $0.source.kind != .manual && incoming.removedPaymentIDs.contains($0.id) }
        mergeNotes(incoming, into: &next)
        mergeSalary(incoming, into: &next, &warnings)
        mergePayslips(incoming, into: &next, &warnings)
        mergeLines(incoming, into: &next, &warnings)
        let renamed = mergePayments(incoming, into: &next, &warnings)
        if incoming.keepsDocument { mergeDocument(incoming.document, into: &next) }
        return TaxMergeResult(record: next, warnings: warnings, renamed: renamed)
    }

    private func mergeNotes(_ incoming: TaxImport, into next: inout TaxYearRecord) {
        // What is said of one debit replaces only what was said of that debit.
        for note in incoming.debitNotes {
            guard let debit = note.debit else { continue }
            if let same = next.debitNotes.firstIndex(where: { $0.debit == debit && $0.byOwner == note.byOwner }) {
                next.debitNotes[same] = note
                continue
            }
            // An answer that names no debit (saved by an earlier build, or given on the AIS's card) becomes its own.
            if note.byOwner, next.challanCanBe(debit, date: note.date, amount: note.amount) {
                let unnamed = next.debitNotes.indices.filter {
                    let old = next.debitNotes[$0]
                    return old.debit == nil && old.byOwner && old.isFor(date: note.date, amount: note.amount)
                }
                if let taken = unnamed.first(where: { next.debitNotes[$0].answer == note.answer }) ?? unnamed.first {
                    next.debitNotes.remove(at: taken)
                }
            }
            next.debitNotes.append(note)
        }
        // What the AIS says of a day and sum replaces what it said before. The first time, it also speaks for the
        // owner's answer about the one debit that challan is.
        let unnamed = incoming.debitNotes.filter { $0.debit == nil }
        let fresh = unnamed.filter { note in
            !debitNotes.contains { $0.debit == nil && $0.isFor(date: note.date, amount: note.amount) }
        }
        next.debitNotes.removeAll { old in old.debit == nil && unnamed.contains { $0.isFor(date: old.date, amount: old.amount) } }
        for note in fresh {
            let answered = next.debitNotes.indices.filter {
                let old = next.debitNotes[$0]
                return old.byOwner && old.isFor(date: note.date, amount: note.amount)
                    && next.challanCanBe(old.debit ?? "", date: note.date, amount: note.amount)
            }
            if let taken = answered.first(where: { next.debitNotes[$0].answer == note.answer }) ?? answered.first {
                next.debitNotes.remove(at: taken)
            }
        }
        next.debitNotes += unnamed
        // In the order they were in among equals, so that reading a file again changes nothing.
        next.debitNotes = next.debitNotes.enumerated().sorted {
            ($0.element.date, $0.element.amount, $0.element.debit ?? "", $0.element.byOwner ? 1 : 0, $0.offset)
                < ($1.element.date, $1.element.amount, $1.element.debit ?? "", $1.element.byOwner ? 1 : 0, $1.offset)
        }.map(\.element)
    }

    /// Whether a payment can belong to this year: nothing before 1 April, and after 31 March only
    /// self-assessment, which is how a year's tax is paid once it has ended.
    func counts(_ payment: TaxPayment) -> Bool {
        guard HeldDay.number(payment.date) != nil, let start = TaxYearSpan.start(year), let end = TaxYearSpan.end(year),
              payment.date >= start else { return false }
        return payment.kind == .selfAssessment || payment.date <= end
    }

    private func holds(month: String) -> Bool { TaxYearSpan.contains(month + "-01", year: year) }

    private func mergeSalary(_ incoming: TaxImport, into next: inout TaxYearRecord, _ warnings: inout [TaxMergeWarning]) {
        guard let new = incoming.salary else { return }
        guard holds(month: new.asOfMonth) else {
            warnings.append(.salaryOutsideYear(new.asOfMonth))
            return
        }
        if let old = next.salary {
            if old.source.kind == .manual, new.source.kind != .manual {
                warnings.append(.handSalaryKept)
                return
            }
            guard new.asOfMonth >= old.asOfMonth else { return }
        }
        next.salary = new
    }

    private func mergePayslips(_ incoming: TaxImport, into next: inout TaxYearRecord, _ warnings: inout [TaxMergeWarning]) {
        for new in incoming.payslips {
            guard holds(month: new.month) else {
                warnings.append(.payslipOutsideYear(new.month))
                continue
            }
            if let index = next.payslips.firstIndex(where: { $0.month == new.month }) {
                let old = next.payslips[index]
                if old.source.kind == .manual, new.source.kind != .manual {
                    warnings.append(.handPayslipKept(month: new.month))
                } else if new.source.importedOn >= old.source.importedOn {
                    next.payslips[index] = new
                }
            } else {
                next.payslips.append(new)
            }
        }
        next.payslips.sort { $0.month < $1.month }
    }

    private func mergeLines(_ incoming: TaxImport, into next: inout TaxYearRecord, _ warnings: inout [TaxMergeWarning]) {
        let handLines = lines.filter { $0.source.kind == .manual }
        for line in incoming.lines {
            var new = line
            new.entries = Self.ordered(line.entries.filter { TaxYearSpan.contains($0.date, year: year) })
            // A file wholly of another year says nothing about this one.
            if new.entries.isEmpty, !line.entries.isEmpty { continue }
            if let index = next.lines.firstIndex(where: { $0.id == new.id }) {
                let old = next.lines[index]
                if old.source.kind == .manual, new.source.kind != .manual {
                    warnings.append(.handLineKept(hand: old, incoming: new))
                    continue
                }
                next.lines[index] = joined(old, new, from: incoming)
            } else {
                next.lines.append(new)
            }
            warnings += handLines.filter { $0.id != new.id && looksTheSame($0, new) }
                .map { .alsoEnteredByHand(hand: $0, incoming: new) }
        }
    }

    /// The stored line and the file's line of the same origin as one line.
    private func joined(_ old: TaxIncomeLine, _ new: TaxIncomeLine, from incoming: TaxImport) -> TaxIncomeLine {
        let oldEnd = old.through ?? old.entries.map(\.date).max()
        let newEnd = new.through ?? incoming.document.periodTo ?? new.entries.map(\.date).max()
        let isNewer = oldEnd.map { old in newEnd.map { $0 >= old } ?? false } ?? true

        // The AIS and the brokers' reports restate the year from 1 April each time. Their totals carry the
        // report's own date, so uniting two of them by (date, amount) would count the same gains twice.
        let restatesTheYear: Bool = switch incoming.document.kind {
        case .annualInformationStatement, .brokerGains, .consolidatedTaxReport:
            incoming.periodFrom.map { from in TaxYearSpan.start(year).map { from <= $0 } ?? false } ?? true
        case .bankStatement, .payrollStatement, .payslip:
            false
        }
        if restatesTheYear { return isNewer ? new : old }

        let newStart = incoming.periodFrom ?? new.entries.map(\.date).min()
        let covers = old.entries.map(\.date).min().map { first in newStart.map { $0 <= first } ?? false } ?? true
        if covers && isNewer { return new }

        var result = isNewer ? new : old
        // United by (date, amount) as a count, so two equal credits on one day in a file stay two.
        var held = old.entries.reduce(into: [TaxDatedAmount: Int]()) { $0[$1, default: 0] += 1 }
        var entries = old.entries
        for entry in new.entries {
            if let left = held[entry], left > 0 { held[entry] = left - 1 } else { entries.append(entry) }
        }
        result.entries = Self.ordered(entries)
        result.through = [old.through, new.through].compactMap { $0 }.max()
        return result
    }

    private static func ordered(_ entries: [TaxDatedAmount]) -> [TaxDatedAmount] {
        entries.sorted { ($0.date, $0.amount) < ($1.date, $1.amount) }
    }

    /// A hand line carries the owner's own id and label, so the same money is guessed from the sort of income
    /// with either the same figure to the rupee or the same name. A wrong guess costs one line in the preview.
    private func looksTheSame(_ hand: TaxIncomeLine, _ file: TaxIncomeLine) -> Bool {
        func family(_ kind: TaxLineKind) -> TaxLineKind {
            switch kind {
            case .savingsInterest, .depositInterest, .otherInterest: .otherInterest
            case .dividend, .foreignDividend: .dividend
            case .equityShortTerm, .equityLongTerm, .otherGains, .otherLongTerm, .other: kind
            }
        }
        guard family(hand.kind) == family(file.kind) else { return false }
        func name(_ line: TaxIncomeLine) -> String { line.label.lowercased().filter { !$0.isWhitespace } }
        func figures(_ line: TaxIncomeLine) -> [Double] {
            let amount = line.amount(in: year)
            return [amount, amount + (line.expectedMore ?? 0)].filter { abs($0) >= 1 }
        }
        return name(hand) == name(file)
            || figures(hand).contains { mine in figures(file).contains { abs(mine - $0) <= 1 } }
    }

    private func mergePayments(_ incoming: TaxImport, into next: inout TaxYearRecord,
                               _ warnings: inout [TaxMergeWarning]) -> Set<String> {
        // Only the payments kept before this file can be the same payment as one of its rows: two equal
        // challans in one file are two payments. Each kept one answers for one row.
        let before = next.payments.count
        var answered = Set<Int>()
        var ids = Set(next.payments.map(\.id)), renamed = Set<String>()
        func isBank(_ payment: TaxPayment) -> Bool { payment.source.kind == .document(.bankStatement) }
        for new in incoming.payments {
            guard counts(new) else {
                warnings.append(.paymentOutsideYear(new))
                continue
            }
            let free = (0..<before).filter {
                !answered.contains($0) && Self.samePayment(next.payments[$0], new) && next.mayJoin(next.payments[$0], new)
            }
            // Its own id first, then one from the same sort of source.
            let same = free.first { next.payments[$0].id == new.id }
                ?? free.first { isBank(next.payments[$0]) == isBank(new) } ?? free.first
            if let same {
                answered.insert(same)
                if TaxDebitID.isOld(next.payments[same].id), TaxDebitID.namesAccount(new.id) {
                    next.payments[same].id = new.id
                    ids.insert(new.id)
                    renamed.insert(new.id)
                }
                // The AIS names the head the challan was paid under; the bank only shows that tax was paid.
                if next.payments[same].source.kind == .document(.bankStatement), new.source.kind != .document(.bankStatement) {
                    next.payments[same].kind = new.kind
                    next.payments[same].source = new.source
                    next.payments[same].note = new.note ?? next.payments[same].note
                }
                continue
            }
            var added = new, number = 2
            while ids.contains(added.id) {
                added.id = "\(new.id)-\(number)"
                number += 1
            }
            ids.insert(added.id)
            next.payments.append(added)
        }
        next.payments.sort { ($0.date, $0.id) < ($1.date, $1.id) }
        return renamed
    }

    /// False when one is a bank debit and the other the challan that another account's debit has been taken to be.
    private func mayJoin(_ a: TaxPayment, _ b: TaxPayment) -> Bool {
        let debits = [a, b].filter { TaxDebitID.namesAccount($0.id) }
        guard debits.count == 1, !TaxDebitID.isOld(a.id), !TaxDebitID.isOld(b.id), let debit = debits.first else {
            return true
        }
        return challanCanBe(debit.id, date: debit.date, amount: debit.amount)
    }

    /// The same kind, date and amount. A bank statement cannot tell advance tax from self-assessment (both
    /// are a debit to CBDT), so either head matches the other when one side is the bank's.
    private static func samePayment(_ a: TaxPayment, _ b: TaxPayment) -> Bool {
        // Two debits that name their accounts are the same only when they are one and the same debit.
        if TaxDebitID.namesAccount(a.id), TaxDebitID.namesAccount(b.id) { return a.id == b.id }
        guard a.date == b.date, abs(a.amount - b.amount) < 0.005 else { return false }
        if a.kind == b.kind { return true }
        let challan: Set<TaxPaymentKind> = [.advanceTax, .selfAssessment]
        let bank = TaxSourceKind.document(.bankStatement)
        return challan.contains(a.kind) && challan.contains(b.kind) && (a.source.kind == bank || b.source.kind == bank)
    }

    private func mergeDocument(_ new: TaxDocumentRecord, into next: inout TaxYearRecord) {
        // A statement that ended before the year began says nothing about how fresh this year's inputs are.
        if let end = new.periodTo, let start = TaxYearSpan.start(year), end < start { return }
        guard let index = next.documents.firstIndex(where: { $0.id == new.id }) else {
            next.documents.append(new)
            return
        }
        if let old = next.documents[index].periodTo, let end = new.periodTo, end < old { return }
        next.documents[index] = new
    }
}

// MARK: Validation

extension TaxYearRecord {
    /// Refuses what the engine would otherwise leave out without a word: an unreadable date drops an amount
    /// from the year. Reached from PlanValidation through HubValidation, as the held money's check is.
    public func validate() throws {
        func fail(_ what: String) -> FinanceError { .invalidInput("Tax year \(what)") }
        func amount(_ value: Double) -> Bool { value.isFinite && abs(value) <= 1e12 }
        func date(_ text: String) -> Bool { HeldDay.number(text) != nil }
        func month(_ text: String) -> Bool { text.count == 7 && date(text + "-01") }
        func unique(_ ids: [String]) -> Bool { Set(ids).count == ids.count && !ids.contains("") }

        guard TaxYearSpan.start(year) != nil else { throw fail("name") }
        if let salary {
            guard month(salary.asOfMonth),
                  [salary.taxableIncome, salary.taxForYear, salary.taxCutToDate].allSatisfy({ amount($0) && $0 >= 0 }) else {
                throw fail("salary")
            }
        }
        guard unique(payslips.map(\.month)),
              payslips.allSatisfy({ month($0.month) && amount($0.netPay) && amount($0.incomeTax) }) else { throw fail("payslip") }
        guard unique(lines.map(\.id)) else { throw fail("line id") }
        for line in lines {
            guard line.entries.allSatisfy({ date($0.date) && amount($0.amount) }), line.through.map(date) ?? true,
                  line.expectedMore.map(amount) ?? true else { throw fail("line") }
        }
        guard unique(payments.map(\.id)),
              payments.allSatisfy({ date($0.date) && amount($0.amount) && $0.amount >= 0 }) else { throw fail("payment") }
        guard unique(documents.map(\.id)) else { throw fail("document id") }
        guard debitNotes.allSatisfy({ date($0.date) && amount($0.amount) }) else { throw fail("tax debit note") }
    }
}
