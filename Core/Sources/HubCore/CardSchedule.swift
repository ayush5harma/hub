import Foundation

public enum CardScheduleKind: String, Codable, Equatable, Sendable, CaseIterable {
    case due, statement
}

/// A coming statement or payment date for one card.
public struct CardScheduleItem: Equatable, Sendable, Identifiable {
    public let cardId: String
    public let nickname: String
    public let kind: CardScheduleKind
    public let date: String
    /// True when the date comes from the owner's estimated profile days rather than a statement.
    public let estimated: Bool
    /// The printed total due, when the date is the latest statement's own due date.
    public let amountINR: Double?
    /// For a due date, the day the statement that raised the bill closed: what a recorded payment names.
    public var statementClosed: String? = nil
    public var id: String { "\(cardId)/\(kind.rawValue)/\(date)" }
    /// `hub://finance/cards/<cardId>/<due|statement>/<date>`: the marker the reminder carries.
    public var marker: URL { CardSchedule.marker(cardId: cardId, kind: kind, date: date) }
}

/// A row for the app's Preview then Apply reminders flow, shaped like RoadmapReminder.
public struct CardReminder: Equatable, Sendable, Identifiable {
    public let item: CardScheduleItem
    public let title: String
    public let date: String
    /// "HH:mm", on the phone's clock.
    public let time: String
    public let due: Date
    public let marker: URL
    public var id: String { item.id }
}

/// Next statement and due dates (spec, Engine semantics 7). Pure.
public enum CardSchedule {
    public static let reminderTime = RoadmapEngine.defaultReminderTime

    public static func marker(cardId: String, kind: CardScheduleKind, date: String) -> URL {
        URL(string: "hub://finance/cards")!.appendingPathComponent(cardId).appendingPathComponent(kind.rawValue).appendingPathComponent(date)
    }

    /// The card id, kind and date of a card reminder marker; nil for any other URL.
    public static func parseMarker(_ url: URL?) -> (cardId: String, kind: CardScheduleKind, date: String)? {
        guard let url, url.scheme == "hub", url.host == "finance" else { return nil }
        let p = url.pathComponents
        guard p.count == 5, p[1] == "cards", let kind = CardScheduleKind(rawValue: p[3]), HealthEngine.date(p[4]) != nil else { return nil }
        return (p[2], kind, p[4])
    }

    /// The next statement date after the latest imported one (on or after today), and the next due
    /// date: the latest statement's own due date while it is still ahead, else the bill of a cycle
    /// that closed without its statement being imported, else the next statement plus the due offset. Days come from the profile, else from the latest statement. Debit and
    /// inactive cards have no schedule; a date that cannot be worked out is left out, never guessed.
    /// A bill whose statement closed on or before `settledThrough`, or one recorded as paid on the card, is
    /// passed over.
    public static func next(for profile: CardProfile, statements: [CardStatement], today: String,
                            settledThrough: String? = nil) -> [CardScheduleItem] {
        guard profile.active, !profile.isDebit else { return [] }
        let settledThrough = paidThrough(profile, settledThrough)
        let latest = statements.filter { $0.cardId == profile.id && $0.kind == .monthly }
            .max { ($0.statementDate ?? $0.periodEnd ?? "") < ($1.statementDate ?? $1.periodEnd ?? "") }
        let latestDate = latest.flatMap { $0.statementDate ?? $0.periodEnd }
        let statementDay = profile.statementDay ?? latestDate.flatMap { CardDates.parts($0)?.d } ?? profile.cycleEndDay
        let fromProfile = profile.statementDay != nil || latestDate == nil
        let estimated = fromProfile && (profile.datesEstimated || profile.statementDay == nil)
        var items: [CardScheduleItem] = []
        var nextStatement: String?
        if let day = statementDay, (1...31).contains(day) {
            let after = latestDate.flatMap { CardDates.adding(days: 1, to: $0) }.map { Swift.max($0, today) } ?? today
            nextStatement = CardDates.nextDay(day, onOrAfter: after)
            if let date = nextStatement {
                items.append(CardScheduleItem(cardId: profile.id, nickname: profile.nickname, kind: .statement, date: date,
                                              estimated: estimated, amountINR: nil))
            }
        }
        let latestIsPaid = settledThrough.map { settled in latestDate.map { $0 <= settled } ?? false } ?? false
        if let latest, let due = latest.dueDate, HealthEngine.date(due) != nil, due >= today, !latestIsPaid {
            items.append(CardScheduleItem(cardId: profile.id, nickname: profile.nickname, kind: .due, date: due, estimated: false,
                                          amountINR: latest.totals.totalDue, statementClosed: latestDate))
        } else {
            let printedOffset = latest.flatMap { s in s.statementDate.flatMap { a in s.dueDate.flatMap { CardDates.days(from: a, to: $0) } } }
            if let offset = profile.dueOffsetDays ?? printedOffset, let day = statementDay, let coming = nextStatement {
                // A statement closing today may already be recorded as paid: the bill to show is then the next one's.
                let unpaid = settledThrough.flatMap { settled in
                    coming <= settled ? CardDates.adding(days: 1, to: settled).flatMap { CardDates.nextDay(day, onOrAfter: $0) } : nil
                } ?? coming
                let open = openBill(day: day, before: coming, offset: offset, latest: latest, latestDate: latestDate, today: today,
                                    settledThrough: settledThrough)
                if let bill = open ?? CardDates.adding(days: offset, to: unpaid).map({ (due: $0, closed: unpaid) }) {
                    items.append(CardScheduleItem(cardId: profile.id, nickname: profile.nickname, kind: .due, date: bill.due,
                                                  estimated: estimated || profile.dueOffsetDays == nil && printedOffset == nil,
                                                  amountINR: nil, statementClosed: bill.closed))
                }
            }
        }
        return items.sorted { $0.date < $1.date }
    }

    /// The latest imported statement's bill once its date has passed, which `next` leaves behind, unless it
    /// is recorded as paid. A payment may have been made without being recorded, so this claims only that
    /// the date passed. It ends when the next statement closes, because anything left unpaid is carried onto
    /// that one.
    public static func overdueBill(for profile: CardProfile, statements: [CardStatement], today: String,
                                   settledThrough: String? = nil) -> CardScheduleItem? {
        guard profile.active, !profile.isDebit else { return nil }
        let settledThrough = paidThrough(profile, settledThrough)
        let latest = statements.filter { $0.cardId == profile.id && $0.kind == .monthly }
            .max { ($0.statementDate ?? $0.periodEnd ?? "") < ($1.statementDate ?? $1.periodEnd ?? "") }
        guard let latest, let due = latest.dueDate, HealthEngine.date(due) != nil, due < today,
              let total = latest.totals.totalDue, total > 0,
              let closed = latest.statementDate ?? latest.periodEnd,
              settledThrough.map({ closed > $0 }) ?? true,
              let day = profile.statementDay ?? CardDates.parts(closed)?.d ?? profile.cycleEndDay, (1...31).contains(day),
              let after = CardDates.adding(days: 1, to: closed),
              let following = CardDates.nextDay(day, onOrAfter: after), today < following else { return nil }
        return CardScheduleItem(cardId: profile.id, nickname: profile.nickname, kind: .due, date: due, estimated: false,
                                amountINR: total, statementClosed: closed)
    }

    /// The bill that has been raised and can be recorded as paid: the overdue one, else the next due date
    /// whose statement has closed. Nil when nothing has been billed, or the statement printed nothing to pay.
    public static func payableBill(for profile: CardProfile, statements: [CardStatement], today: String,
                                   settledThrough: String? = nil) -> CardScheduleItem? {
        if let late = overdueBill(for: profile, statements: statements, today: today, settledThrough: settledThrough) { return late }
        return next(for: profile, statements: statements, today: today, settledThrough: settledThrough)
            .first { $0.kind == .due && ($0.statementClosed.map { $0 <= today } ?? false) && ($0.amountINR.map { $0 > 0 } ?? true) }
    }

    /// The last statement day whose bill is paid: the plan's day of no card dues, or the card's latest
    /// recorded payment. A week is allowed past the recorded day, because a bill worked out from the card's
    /// usual day can print a few days later than that, and the next statement is weeks away.
    private static func paidThrough(_ profile: CardProfile, _ settled: String?) -> String? {
        let recorded = (profile.billPayments ?? []).map(\.statementClosed).max()
            .flatMap { CardDates.adding(days: 7, to: $0) }
        return [settled, recorded].compactMap { $0 }.max()
    }

    /// The due date of the statement before `coming`, while it is still ahead and no import covers it.
    private static func openBill(day: Int, before coming: String, offset: Int, latest: CardStatement?, latestDate: String?,
                                 today: String, settledThrough: String?) -> (due: String, closed: String)? {
        guard let (y, m, _) = CardDates.parts(coming) else { return nil }
        let closed = CardDates.make(y, m - 1, day)
        if let settledThrough, closed <= settledThrough { return nil }
        if let latestDate, closed < latestDate || (closed == latestDate && latest?.dueDate != nil) { return nil }
        return CardDates.adding(days: offset, to: closed).flatMap { $0 >= today ? (due: $0, closed: closed) : nil }
    }

    /// Every card's coming dates, soonest first.
    public static func upcoming(_ workspace: CardsWorkspace, today: String) -> [CardScheduleItem] {
        workspace.profiles.flatMap { next(for: $0, statements: workspace.statements, today: today, settledThrough: workspace.settledThrough) }
            .sorted { ($0.date, $0.cardId, $0.kind.rawValue) < ($1.date, $1.cardId, $1.kind.rawValue) }
    }

    /// Reminder rows for the app's Preview then Apply flow. Cards whose id is not safe in a URL are skipped.
    public static func reminders(_ workspace: CardsWorkspace, today: String) -> [CardReminder] {
        upcoming(workspace, today: today).compactMap { item in
            guard RoadmapEngine.isSafeID(item.cardId), let due = RoadmapEngine.dueDate(date: item.date, time: reminderTime) else { return nil }
            var title = item.kind == .due ? "\(item.nickname) payment due" : "\(item.nickname) statement"
            if let amount = item.amountINR, amount > 0 { title += " · " + Rupees.text(CardImporter.paise(amount)) }
            if item.estimated { title += " (estimated)" }
            return CardReminder(item: item, title: title, date: item.date, time: reminderTime, due: due, marker: item.marker)
        }
    }
}
