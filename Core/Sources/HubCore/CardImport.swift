import Foundation

public enum CardImportError: Error, Equatable, LocalizedError {
    /// No profile has this last 4 (nil when the statement printed none). Ask the owner to pick a card.
    case noMatchingCard(String?)
    /// Several profiles share this last 4. Ask the owner to pick a card.
    case ambiguousCard(String)
    /// The card the owner picked is not in the workspace.
    case unknownCard(String)
    case invalidExtraction(String)

    public var errorDescription: String? {
        switch self {
        case .noMatchingCard(let last4): return last4.map { "No card ending \($0). Choose the card." } ?? "The statement shows no card number. Choose the card."
        case .ambiguousCard(let last4): return "More than one card ends \(last4). Choose the card."
        case .unknownCard(let id): return "Card \(id) is not set up."
        case .invalidExtraction(let why): return "The extracted statement is not usable: \(why)."
        }
    }
}

/// What an import did, for the review screen. `workspace` is the result to save.
public struct CardImportResult: Equatable, Sendable {
    public let workspace: CardsWorkspace
    public let statement: CardStatement
    /// This statement's rows now in the workspace (after de-duplication).
    public let added: [CardTransaction]
    /// True when a statement with the same id was already imported and has been replaced.
    public let replacedStatement: Bool
    /// Rows already present from another statement (same id), not added again.
    public let skippedDuplicates: Int
    /// Annual-statement rows not added because a monthly statement already covers their date.
    public let skippedCoveredByMonthly: Int
    /// Earlier annual-statement rows removed because this monthly statement covers their date.
    public let removedAnnualRows: Int
    /// Provisional manual rows replaced by a statement row for the same charge.
    public let supersededManual: [CardTransaction]
    /// The extraction's row count against the statement text's own; nil when the caller passed no estimate.
    public let rowCheck: CardRowCheck?
}

/// Maps the hub's StatementExtraction into the workspace. Pure: returns a new workspace.
public enum CardImporter {
    /// A manual row is the same charge as a statement row on the same card and direction whose amount
    /// rounds to the same rupee and whose date is at most this many days away.
    public static let manualMatchDays = 3

    // MARK: card matching

    /// The profile whose last 4 equals the statement's.
    public static func matchCard(last4: String?, in profiles: [CardProfile]) throws -> CardProfile {
        guard let last4, !last4.isEmpty else { throw CardImportError.noMatchingCard(nil) }
        let found = profiles.filter { $0.last4 == last4 }
        guard let first = found.first else { throw CardImportError.noMatchingCard(last4) }
        guard found.count == 1 else { throw CardImportError.ambiguousCard(last4) }
        return first
    }

    // MARK: ids

    /// "<cardId>-<kind>-<period end, else statement date, else due date, else last row date>".
    public static func statementId(cardId: String, extraction ex: StatementExtraction) -> String {
        let key = ex.periodEnd ?? ex.statementDate ?? ex.dueDate ?? ex.transactions.map(\.date).max() ?? "undated"
        return "\(cardId)-\(ex.kind.rawValue)-\(key)"
    }

    /// The statement on the card this extraction re-imports, if any: the one with the derived id, else
    /// one of the same kind with the same statement date, the same due date, or a period overlapping
    /// this one by at least half of the shorter. The derived id alone was not enough: two extraction
    /// runs of one statement can read its dates differently (one finds the period, one only the due
    /// date), which imported it twice and doubled its rows and credits. Consecutive statements share
    /// at most a boundary day, so they never count as the same one. A statement of another kind counts
    /// only when one of the two kinds is unknown and the periods overlap too: an extraction whose kind
    /// could not be read replaced an annual or monthly statement that merely shared a date with it.
    public static func earlierImport(of ex: StatementExtraction, cardId: String, in statements: [CardStatement]) -> CardStatement? {
        earlier(id: statementId(cardId: cardId, extraction: ex), cardId: cardId, kind: ex.kind,
                periodStart: ex.periodStart, periodEnd: ex.periodEnd, statementDate: ex.statementDate,
                dueDate: ex.dueDate, in: statements)
    }

    /// `earlierImport` for a statement already read, as a profile folder carries it.
    static func earlier(id: String, cardId: String, kind: CardStatementKind, periodStart: String?, periodEnd: String?,
                        statementDate: String?, dueDate: String?, in statements: [CardStatement]) -> CardStatement? {
        if let same = statements.first(where: { $0.id == id }) { return same }
        let period = periodStart.flatMap { start in periodEnd.flatMap { end in start <= end ? start...end : nil } }
        let candidates = statements.filter { s in
            guard s.cardId == cardId else { return false }
            if s.kind == kind { return true }
            return (s.kind == .unknown || kind == .unknown) && period.flatMap { overlapDays($0, s) } != nil
        }
        if let date = statementDate, let s = candidates.first(where: { $0.statementDate == date }) { return s }
        if let due = dueDate, let s = candidates.first(where: { $0.dueDate == due }) { return s }
        guard let period else { return nil }
        return candidates.compactMap { s -> (CardStatement, Int)? in
            guard let overlap = overlapDays(period, s) else { return nil }
            return (s, overlap)
        }.max { $0.1 < $1.1 }?.0
    }

    /// Days two periods share, when that is at least half of the shorter one.
    private static func overlapDays(_ period: ClosedRange<String>, _ s: CardStatement) -> Int? {
        guard let start = s.periodStart, let end = s.periodEnd, start <= end,
              let a = CardDates.days(from: period.lowerBound, to: period.upperBound), let b = CardDates.days(from: start, to: end),
              let shared = CardDates.days(from: Swift.max(period.lowerBound, start), to: Swift.min(period.upperBound, end)),
              shared >= 0 else { return nil }
        let overlap = shared + 1
        return overlap * 2 >= Swift.min(a, b) + 1 ? overlap : nil
    }

    /// Lowercase, single-spaced, trimmed.
    public static func normalisedDescription(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// A stable id: the same row in the same or another statement always gets the same id. `ordinal`
    /// separates identical rows (same date, amount, direction and description) within one statement.
    public static func transactionId(cardId: String, date: String, amountINR: Double, direction: CardTxnDirection,
                                     description: String, ordinal: Int) -> String {
        let key = [cardId, date, String(format: "%.2f", amountINR), direction.rawValue, normalisedDescription(description), String(ordinal)]
            .joined(separator: "|")
        return "t" + fnv1a(key)
    }

    /// A provisional row the owner entered before its statement arrived. It counts like a statement row
    /// until a statement brings the same charge.
    public static func manualTransaction(cardId: String, date: String, description: String, merchantKey: String? = nil,
                                         category: CardCategory = .other, channel: CardChannel = .unknown,
                                         paidVia: CardPaidVia? = nil, amountINR: Double, direction: CardTxnDirection = .debit,
                                         kind: CardTxnKind = .purchase, international: Bool = false, note: String? = nil) -> CardTransaction {
        let key = [cardId, date, String(format: "%.2f", amountINR), direction.rawValue, normalisedDescription(description)].joined(separator: "|")
        return CardTransaction(id: "manual-" + fnv1a(key), cardId: cardId, date: date, description: description, merchantKey: merchantKey,
                               category: category, channel: channel, paidVia: paidVia, amountINR: amountINR, direction: direction,
                               kind: kind, international: international, statementId: nil, provenance: .manual, note: note)
    }

    static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(format: "%016llx", hash)
    }

    // MARK: rows and reconciliation

    /// The extraction's rows as transactions of `cardId`, ids assigned, with the payment route inferred
    /// where the extraction gives none (see `route(of:)`).
    public static func transactions(from ex: StatementExtraction, cardId: String, statementId: String) -> [CardTransaction] {
        var seen: [String: Int] = [:]
        return ex.transactions.map { r in
            let base = [r.date, String(format: "%.2f", r.amount), r.direction.rawValue, normalisedDescription(r.description)].joined(separator: "|")
            let ordinal = seen[base, default: 0]
            seen[base] = ordinal + 1
            let route = route(of: r)
            return CardTransaction(id: transactionId(cardId: cardId, date: r.date, amountINR: r.amount, direction: r.direction,
                                                     description: r.description, ordinal: ordinal),
                                   cardId: cardId, date: r.date, description: r.description, merchantKey: route.merchantKey,
                                   category: route.category, channel: r.channel, paidVia: route.paidVia, amountINR: r.amount,
                                   direction: r.direction, kind: r.kind, international: r.international, currency: r.currency,
                                   foreignAmount: r.foreignAmount, statementId: statementId)
        }
    }

    /// Description fragments that mean the charge went through the Airtel Thanks app. On Airtel Axis
    /// statements a bill paid in Airtel Thanks is printed as "AIRTEL PAYMENTS BANK ..." (seen on the
    /// owner's statements, 2026); the extraction cannot see the app, so the importer infers it.
    public static let airtelThanksMarkers = ["airtel payments bank", "airtel thanks"]

    /// The row's paidVia, category and merchant. The extraction's own paidVia wins; with none (or an
    /// unknown one), a spend row whose description carries an Airtel Thanks marker is paid via
    /// `airtel-thanks`, its category telecom unless the extraction says utilities, its merchant
    /// "airtel" for telecom when none is given. Payments and other non-spend rows are left as they are.
    static func route(of r: StatementExtractionTransaction) -> (paidVia: CardPaidVia?, category: CardCategory, merchantKey: String?) {
        let merchant = r.merchantKey?.lowercased()
        if let given = r.paidVia, given != .unknown { return (given, r.category, merchant) }
        let text = normalisedDescription(r.description)
        guard [.purchase, .refund, .reversal].contains(r.kind), airtelThanksMarkers.contains(where: text.contains) else {
            return (r.paidVia, r.category, merchant)
        }
        let category: CardCategory = r.category == .utilities ? .utilities : .telecom
        return (.airtelThanks, category, merchant ?? (category == .telecom ? "airtel" : nil))
    }

    /// opening + debits - credits against the printed total due (signed: negative is a credit balance).
    /// `n/a` when the opening balance or the total due is not printed.
    public static func reconcile(opening: Double?, debits: Double, credits: Double, printed: Double?) -> CardReconciliation {
        let d = paise(debits), c = paise(credits)
        guard let opening, let printed else {
            return CardReconciliation(status: .notApplicable, openingINR: opening, debitsINR: d, creditsINR: c,
                                      computedINR: nil, printedINR: printed, differenceINR: nil)
        }
        let computed = paise(opening + debits - credits)
        let difference = paise(computed - printed)
        return CardReconciliation(status: abs(difference) <= CardReconciliation.tolerance + 1e-9 ? .ok : .mismatch,
                                  openingINR: opening, debitsINR: d, creditsINR: c, computedINR: computed,
                                  printedINR: printed, differenceINR: difference)
    }

    /// Reconciles every row of the extraction; annual statements never reconcile (spec: cycles only).
    /// A monthly statement that does not balance but does once a positive opening balance and/or total
    /// due is read as a credit balance is accepted with `signsCorrected`: statements print a credit
    /// balance as an unsigned amount with "Cr", and extractions have dropped the "Cr" (seen on the
    /// owner's statements, 2026).
    public static func reconcile(_ ex: StatementExtraction) -> CardReconciliation {
        let debits = ex.transactions.filter { $0.direction == .debit }.reduce(0) { $0 + $1.amount }
        let credits = ex.transactions.filter { $0.direction == .credit }.reduce(0) { $0 + $1.amount }
        if ex.kind == .annual {
            return CardReconciliation(status: .notApplicable, openingINR: ex.totals.openingBalance, debitsINR: paise(debits),
                                      creditsINR: paise(credits), computedINR: nil, printedINR: ex.totals.totalDue, differenceINR: nil)
        }
        let plain = reconcile(opening: ex.totals.openingBalance, debits: debits, credits: credits, printed: ex.totals.totalDue)
        guard plain.status == .mismatch, let opening = ex.totals.openingBalance, let printed = ex.totals.totalDue else { return plain }
        let flips = [(true, false), (false, true), (true, true)].filter { (o, p) in (!o || opening > 0) && (!p || printed > 0) }
        for (flipOpening, flipPrinted) in flips {
            var r = reconcile(opening: flipOpening ? -opening : opening, debits: debits, credits: credits,
                              printed: flipPrinted ? -printed : printed)
            guard r.status == .ok else { continue }
            r.signsCorrected = true
            return r
        }
        return plain
    }

    /// The note an import adds when it corrected signs to reconcile.
    static func signNote(_ r: CardReconciliation, totals: StatementExtractionTotals) -> String? {
        guard r.signsCorrected else { return nil }
        var fixed: [String] = []
        if r.openingINR != totals.openingBalance { fixed.append("opening balance") }
        if r.printedINR != totals.totalDue { fixed.append("total due") }
        return "Reconciled after reading the \(fixed.joined(separator: " and ")) as a credit balance (Cr)."
    }

    static func paise(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    // MARK: import

    /// Validates the extraction, finds the card (by `cardId` when the owner chose one, else by last 4),
    /// replaces an earlier import of the same statement (`earlierImport`, keeping its id and the
    /// owner's edits), de-duplicates rows
    /// against other statements, lets monthly rows win over annual rows for the dates a monthly
    /// statement covers, and removes provisional manual rows the statement now accounts for.
    /// `estimatedRows` is `estimatedTransactionRows(in:)` of the raw statement text, when the caller has
    /// it: the result's `rowCheck` then says whether the extraction looks short.
    public static func importStatement(_ ex: StatementExtraction, into workspace: CardsWorkspace, cardId: String? = nil,
                                       importedAt: String, model: String?, estimatedRows: Int? = nil) throws -> CardImportResult {
        try validate(ex)
        let card: CardProfile
        if let cardId {
            guard let found = workspace.profile(id: cardId) else { throw CardImportError.unknownCard(cardId) }
            card = found
        } else {
            card = try matchCard(last4: ex.cardLast4, in: workspace.profiles)
        }
        let sid = earlierImport(of: ex, cardId: card.id, in: workspace.statements)?.id ?? statementId(cardId: card.id, extraction: ex)
        let reconciliation = reconcile(ex)
        var totals = ex.totals.asStatementTotals
        if reconciliation.signsCorrected {
            totals.openingBalance = reconciliation.openingINR
            totals.totalDue = reconciliation.printedINR
        }
        let statement = CardStatement(id: sid, cardId: card.id, kind: ex.kind, periodStart: ex.periodStart, periodEnd: ex.periodEnd,
                                      statementDate: ex.statementDate, dueDate: ex.dueDate, totals: totals,
                                      rewardLines: ex.rewardLines, rewardSummary: ex.rewardSummary, importedAt: importedAt,
                                      model: model, reconciliation: reconciliation,
                                      notes: ex.notes + [signNote(reconciliation, totals: ex.totals)].compactMap { $0 })

        var ws = workspace
        let replaced = ws.statements.contains { $0.id == sid }
        let edited = Dictionary(ws.transactions.filter { $0.statementId == sid && $0.ownerEdited }.map { ($0.id, $0) },
                                uniquingKeysWith: { a, _ in a })
        ws.statements.removeAll { $0.id == sid }
        ws.transactions.removeAll { $0.statementId == sid }

        var rows = transactions(from: ex, cardId: card.id, statementId: sid)
        var coveredSkipped = 0, removedAnnual = 0
        if ex.kind == .annual {
            let monthly = ws.statements.filter { $0.cardId == card.id && $0.kind == .monthly }.compactMap { coverage(of: $0, in: ws) }
            let before = rows.count
            rows.removeAll { r in monthly.contains { $0.contains(r.date) } }
            coveredSkipped = before - rows.count
        } else if ex.kind == .monthly, let range = coverage(start: ex.periodStart, end: ex.periodEnd, dates: rows.map(\.date)) {
            let annualIds = Set(ws.statements.filter { $0.cardId == card.id && $0.kind == .annual }.map(\.id))
            let before = ws.transactions.count
            ws.transactions.removeAll { t in t.statementId.map(annualIds.contains) == true && range.contains(t.date) }
            removedAnnual = before - ws.transactions.count
        }
        let existing = Set(ws.transactions.map(\.id))
        let beforeDup = rows.count
        rows.removeAll { existing.contains($0.id) }
        let duplicates = beforeDup - rows.count
        rows = rows.map { r in
            guard var e = edited[r.id] else { return r }
            e.statementId = sid; e.provenance = .statement
            return e
        }

        var superseded: [CardTransaction] = []
        for i in rows.indices {
            guard let j = ws.transactions.firstIndex(where: { isSameCharge(manual: $0, statementRow: rows[i]) }) else { continue }
            let manual = ws.transactions.remove(at: j)
            if rows[i].note == nil { rows[i].note = manual.note }
            superseded.append(manual)
        }

        ws.statements.append(statement)
        ws.transactions += rows
        ws.forget(superseded.map(\.id))
        return CardImportResult(workspace: ws, statement: statement, added: rows, replacedStatement: replaced,
                                skippedDuplicates: duplicates, skippedCoveredByMonthly: coveredSkipped,
                                removedAnnualRows: removedAnnual, supersededManual: superseded,
                                rowCheck: estimatedRows.map { CardRowCheck(extracted: ex.transactions.count, estimated: $0) })
    }

    static func isSameCharge(manual m: CardTransaction, statementRow r: CardTransaction) -> Bool {
        guard m.provenance == .manual, m.cardId == r.cardId, m.direction == r.direction,
              m.amountINR.rounded() == r.amountINR.rounded(),
              let a = HealthEngine.date(m.date), let b = HealthEngine.date(r.date),
              let days = HealthEngine.calendar.dateComponents([.day], from: a, to: b).day else { return false }
        return abs(days) <= manualMatchDays
    }

    /// The dates a statement covers: its printed period, else the span of its rows.
    static func coverage(of s: CardStatement, in ws: CardsWorkspace) -> ClosedRange<String>? {
        coverage(start: s.periodStart, end: s.periodEnd, dates: ws.transactions.filter { $0.statementId == s.id }.map(\.date))
    }

    private static func coverage(start: String?, end: String?, dates: [String]) -> ClosedRange<String>? {
        if let start, let end, start <= end { return start...end }
        guard let lo = dates.min(), let hi = dates.max() else { return nil }
        return lo...hi
    }

    private static func validate(_ ex: StatementExtraction) throws {
        for d in [ex.periodStart, ex.periodEnd, ex.statementDate, ex.dueDate].compactMap({ $0 }) where HealthEngine.date(d) == nil {
            throw CardImportError.invalidExtraction("date \(d)")
        }
        if let last4 = ex.cardLast4, !(last4.count == 4 && last4.allSatisfy(\.isNumber)) {
            throw CardImportError.invalidExtraction("card last 4")
        }
        for r in ex.transactions {
            guard HealthEngine.date(r.date) != nil else { throw CardImportError.invalidExtraction("row date \(r.date)") }
            guard r.amount.isFinite, r.amount > 0, r.amount <= 1e9 else { throw CardImportError.invalidExtraction("row amount") }
            guard r.foreignAmount.map(AmountLimit.holds) ?? true else { throw CardImportError.invalidExtraction("row amount") }
        }
        let t = ex.totals, s = ex.rewardSummary
        let figures = [t.openingBalance, t.totalDue, t.minimumDue, t.creditLimit, t.availableLimit, t.purchases, t.payments,
                       s?.pointsOpening, s?.pointsEarned, s?.pointsRedeemed, s?.pointsClosing, s?.cashbackEarned]
            + ex.rewardLines.map(\.amount)
        guard figures.compactMap({ $0 }).allSatisfy(AmountLimit.holds) else { throw CardImportError.invalidExtraction("statement total") }
    }
}

// MARK: - masking

// Groups may be split by up to eight spaces, tabs or no-break spaces (justified PDF text pads the
// gaps: four spaces went through unmasked), by dots or dashes, or by up to two line breaks with
// such padding around them. A run of groups has no upper length: two numbers on consecutive lines
// form one run, and a run cut at five groups took the second number's first group and left its other
// twelve digits unmasked. The last group may have three characters (a 19-digit number prints 4-4-4-4-3).
// Which runs across line breaks are numbers is decided in `cardNumberRanges`.
private let cardGroupSeparator = #"(?:[\h.\-]{1,8}|[\h.\-]{0,8}(?:\R[\h.\-]{0,8}){1,2})"#
private let cardNumberPattern = try! NSRegularExpression(
    pattern: #"(?<![0-9Xx*])(?:[0-9Xx*]{12,19}|[0-9Xx*]{4,6}(?:"# + cardGroupSeparator + #"[0-9Xx*]{4,6}){2,}(?:"# +
        cardGroupSeparator + #"[0-9Xx*]{3})?)(?![0-9Xx*])"#)

/// How the groups of a card number are sized when it is printed across line breaks: most 16-digit
/// numbers, Amex, Diners, and 19-digit numbers.
private let cardGroupShapes = [[4, 4, 4, 4], [4, 6, 5], [4, 6, 4], [4, 4, 4, 4, 3]]

private func isCardSeparator(_ c: Character) -> Bool { c.isWhitespace || c == "." || c == "-" }

private let panPattern = try! NSRegularExpression(
    pattern: #"(?<![A-Za-z0-9])(?:[0-9]{2}[A-Za-z]{5}[0-9]{4}[A-Za-z][A-Za-z0-9]{3}|[A-Za-z]{5}[0-9]{4}[A-Za-z])(?![A-Za-z0-9])"#)
private let emailPattern = try! NSRegularExpression(
    pattern: #"[\p{L}\p{N}._%+\-]+@[\p{L}\p{N}.\-]+\.\p{L}{2,}"#)
// Possessive, so a long amount with paise ("123456789.00") is not cut back to eight digits and a tail.
private let longNumberPattern = try! NSRegularExpression(pattern: #"(?<![0-9])[0-9]{9,}+(?!\.[0-9]{2}(?![0-9]))"#)

/// Masked statement text and how much of each kind was taken out of it, for the "what will be sent" screen.
public struct MaskedStatement: Equatable, Sendable {
    public var text: String
    public var terms = 0
    public var cardNumbers = 0
    public var emails = 0
    public var pans = 0
    public var longNumbers = 0

    public var total: Int { terms + cardNumbers + emails + pans + longNumbers }

    /// Terms and card numbers are named even at zero, because zero terms is what the person must notice.
    public var summary: String {
        func counted(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts = [counted(terms, "name or address match", "name or address matches"),
                     counted(cardNumbers, "card number", "card numbers")]
        if emails > 0 { parts.append(counted(emails, "e-mail address", "e-mail addresses")) }
        if pans > 0 { parts.append(counted(pans, "PAN", "PANs")) }
        if longNumbers > 0 { parts.append(counted(longNumbers, "long number", "long numbers")) }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1] + " masked"
    }

    /// Exactly what the rules above cover; screens quote it so that they cannot promise more.
    public static let coverage = "card numbers, PAN, e-mail addresses, numbers of 9 or more digits in a row and the terms you list"
}

/// Masks statement text before it leaves the phone, in this order:
/// 1. E-mail addresses become "[EMAIL]", first so that a listed name cannot mask half of one and leave the domain.
/// 2. Every mask term (case-insensitive, any run of whitespace matching any other, whole words) becomes "[MASKED]".
/// 3. Every card number, its groups split by up to eight spaces, tabs or no-break spaces, dots or dashes, or by
///    line breaks (see `cardNumberRanges`), becomes "XXXX XXXX XXXX <last4>": a number partly printed as X or *
///    when it has 12-19 characters and 4-6 digits after the masked part, and a number printed in full only when
///    it has 13-19 digits and passes the Luhn check (grouped amounts were masked as card numbers before).
/// 4. PANs, also inside a GST number, become "[PAN]".
/// 5. Any other run of nine or more digits (account, phone and reference numbers) becomes "XXXX<last4>".
/// UPI ids have no dot after the "@" and are not e-mail addresses; numbers split into groups that are not a
/// card number are left as they are.
public func maskStatement(_ text: String, terms: [String]) -> MaskedStatement {
    var masked = MaskedStatement(text: text)
    masked.emails = replace(emailPattern, in: &masked.text) { _ in "[EMAIL]" }
    let cleaned = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    for term in cleaned.sorted(by: { $0.count > $1.count }) {
        let words = term.split(whereSeparator: { $0.isWhitespace }).map { NSRegularExpression.escapedPattern(for: String($0)) }
        var pattern = words.joined(separator: #"\s+"#)
        if term.first.map({ $0.isLetter || $0.isNumber }) == true { pattern = #"(?<![\p{L}\p{N}])"# + pattern }
        if term.last.map({ $0.isLetter || $0.isNumber }) == true { pattern += #"(?![\p{L}\p{N}])"# }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
        masked.terms += replace(regex, in: &masked.text) { _ in "[MASKED]" }
    }
    (masked.text, masked.cardNumbers) = maskingCardNumbers(masked.text, mask: "XXXX XXXX XXXX ")
    masked.pans = replace(panPattern, in: &masked.text) { _ in "[PAN]" }
    masked.longNumbers = replace(longNumberPattern, in: &masked.text) { "XXXX" + $0.suffix(4) }
    return masked
}

/// Card numbers alone, each replaced by `mask` and its last four digits, and how many changed.
/// With `leavingMasked`, one that already shows no more than four digits is left as written.
func maskingCardNumbers(_ text: String, mask: String, leavingMasked: Bool = false) -> (String, Int) {
    var out = "", count = 0
    var cursor = text.startIndex
    for match in cardNumberPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let range = Range(match.range, in: text) else { continue }
        for keep in cardNumberRanges(text[range]) {
            if leavingMasked, text[keep].filter(\.isNumber).count <= 4 { continue }
            let replacement = mask + String(text[keep].filter { !isCardSeparator($0) }.suffix(4))
            if replacement != text[keep] { count += 1 }
            out += text[cursor..<keep.lowerBound]
            out += replacement
            cursor = keep.upperBound
        }
    }
    out += text[cursor...]
    return (out, count)
}

/// Replaces every match of `regex`, and says how many there were.
private func replace(_ regex: NSRegularExpression, in text: inout String, with replacement: (Substring) -> String) -> Int {
    let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
    var out = ""
    var cursor = text.startIndex
    for match in matches {
        guard let range = Range(match.range, in: text) else { continue }
        out += text[cursor..<range.lowerBound]
        out += replacement(text[range])
        cursor = range.upperBound
    }
    out += text[cursor...]
    text = out
    return matches.count
}

/// `maskStatement` without the counts.
public func maskStatementText(_ text: String, terms: [String]) -> String {
    maskStatement(text, terms: terms).text
}

/// The stretches of a run of groups to mask, in order: every reading (up to five whole groups) that
/// reads as a card number, readings that share a group merged into one stretch whose last 4 are
/// those of the reading that ends last. A single reading could be the wrong one: "Ref 100000 4111
/// 1111 1111 1111" also passes Luhn as "100000 4111 1111 1111", and masking only that left twelve
/// card digits in the text. An amount beside a card ("... 0002 1250", "1250 4111 ...") stays unless
/// it and the card's other groups happen to read as a card number too; then it is masked, which
/// loses a figure but never shows a card digit. A reading that crosses a line break counts only
/// when its groups are sized like a card (`cardGroupShapes`) or it holds X or *: otherwise a column of
/// plain 4-6 digit numbers, one per line, passed the Luhn check about one time in ten and was masked
/// as a card number (641 of 1000 random 12-line columns), which can make a statement look short.
private func cardNumberRanges(_ candidate: Substring) -> [Range<String.Index>] {
    var groups: [Range<String.Index>] = []
    var start: String.Index?
    for i in candidate.indices {
        if isCardSeparator(candidate[i]) {
            if let s = start { groups.append(s..<i); start = nil }
        } else if start == nil {
            start = i
        }
    }
    if let s = start { groups.append(s..<candidate.endIndex) }
    let breakAfter = groups.indices.dropLast().map {
        candidate[groups[$0].upperBound..<groups[$0 + 1].lowerBound].contains(where: \.isNewline)
    }
    func readsAsNumber(_ a: Int, _ b: Int) -> Bool {
        let reading = candidate[groups[a].lowerBound..<groups[b].upperBound]
        guard readsAsCardNumber(reading) else { return false }
        guard (a..<b).contains(where: { breakAfter[$0] }) else { return true }
        return cardGroupShapes.contains((a...b).map { candidate[groups[$0]].count }) || reading.contains { "Xx*".contains($0) }
    }
    var stretches: [(first: Int, last: Int)] = []
    for a in groups.indices {
        for b in a..<Swift.min(groups.count, a + 5) where readsAsNumber(a, b) {
            if let open = stretches.last, a <= open.last {
                stretches[stretches.count - 1].last = Swift.max(open.last, b)
            } else {
                stretches.append((a, b))
            }
        }
    }
    return stretches.map { groups[$0.first].lowerBound..<groups[$0.last].upperBound }
}

/// A masked number shows 4-6 digits after the mask; more means the run swallowed a following amount.
private func readsAsCardNumber(_ text: Substring) -> Bool {
    let chars = text.filter { !isCardSeparator($0) }
    guard chars.suffix(4).allSatisfy(\.isNumber) else { return false }
    guard chars.allSatisfy(\.isNumber) else {
        let tail = chars.reversed().prefix { $0.isNumber }.count
        return (12...19).contains(chars.count) && (4...6).contains(tail)
    }
    return (13...19).contains(chars.count) && passesLuhn(chars)
}

/// The Luhn checksum every issued card number satisfies (ISO/IEC 7812).
func passesLuhn(_ digits: String) -> Bool {
    var sum = 0
    for (i, c) in digits.reversed().enumerated() {
        guard var d = c.wholeNumberValue else { return false }
        if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
        sum += d
    }
    return !digits.isEmpty && sum % 10 == 0
}
