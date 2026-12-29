import Foundation

// What Summary and Home call overdue, and how they word a day. One rule for both screens: they used
// to disagree, Summary naming one house item and no to-do while Home named a different set.

/// Declaration order is the tie order for items dated the same day.
public enum OverdueKind: String, Equatable, CaseIterable, Sendable {
    case draw, loanInterest, question, constructionTarget, task, repair, roadmap, tax, checkpoint
    /// Today's list only (TodoList): `Overdue` never names these.
    case cardDue, loanRate, held, jobStep
    /// Insurance (Insurance.swift): a call, buying or renewing a cover, and a term cover's lien.
    case advisorCall, coverDue, termCoverDue, coverLien
    case holdingsSort, holdingsStale

    /// The kinds that belong to the Home area.
    public var isHouse: Bool { area == .home }

    public var area: TodoArea {
        switch self {
        case .draw, .loanInterest, .question, .constructionTarget, .task, .repair, .loanRate, .termCoverDue, .coverLien: .home
        case .roadmap, .tax, .cardDue, .held, .jobStep, .holdingsSort, .holdingsStale: .finance
        case .checkpoint, .advisorCall, .coverDue: .health
        }
    }

    /// The route id of the page the item belongs to (HubArea.of(category:)).
    public var category: String {
        switch self {
        case .draw, .loanInterest, .loanRate: "loan-draws"
        case .question: "status"
        case .constructionTarget: "construction"
        case .task: "todos"
        case .repair: "handover"
        case .roadmap: "roadmap"
        case .tax: "tax"
        case .checkpoint: "checkpoints"
        case .advisorCall, .coverDue: "health-cover"
        case .termCoverDue, .coverLien: "term-cover"
        case .cardDue: "cards"
        case .held: "held"
        case .jobStep: "job-switch"
        case .holdingsSort, .holdingsStale: "holdings"
        }
    }
}

public enum TodoArea: String, Equatable, CaseIterable, Sendable { case home, finance, health }

/// A record a to-do also stands for, when two records were one thing to do.
public struct TodoRef: Equatable, Hashable, Sendable {
    public let kind: OverdueKind
    public let sourceID: String
    public init(kind: OverdueKind, sourceID: String) { self.kind = kind; self.sourceID = sourceID }
}

extension RoadmapCover {
    /// nil for a kind this build does not know, and for a roadmap line: a line is the owner's own to-do, and two
    /// naming each other would leave neither.
    var ref: TodoRef? {
        OverdueKind(rawValue: kind).flatMap { $0 == .roadmap ? nil : TodoRef(kind: $0, sourceID: sourceID) }
    }
}

public struct OverdueItem: Identifiable, Hashable, Sendable {
    public let kind: OverdueKind
    public let sourceID: String
    public let title: String
    /// Empty for a chore with no day; it is never late.
    public let date: String
    /// nil when the record has none: an unknown amount is never shown as zero.
    public let amount: Double?
    /// The day or the amount is worked out rather than read from a paper.
    public let estimated: Bool
    /// The other records this one stands for. Doing it settles them too.
    public let merged: [TodoRef]
    public var id: String { "\(kind.rawValue):\(sourceID)" }
    public var area: TodoArea { kind.area }

    public init(kind: OverdueKind, sourceID: String, title: String, date: String, amount: Double? = nil,
                estimated: Bool = false, merged: [TodoRef] = []) {
        self.kind = kind; self.sourceID = sourceID; self.title = title; self.date = date; self.amount = amount
        self.estimated = estimated; self.merged = merged
    }

    public func isLate(on today: String) -> Bool { !date.isEmpty && date < today }

    /// The same to-do, standing for `ref` too.
    func covering(_ ref: TodoRef, title: String? = nil, date: String? = nil, amount: Double? = nil) -> OverdueItem {
        OverdueItem(kind: kind, sourceID: sourceID, title: title ?? self.title, date: date ?? self.date,
                    amount: amount ?? self.amount, estimated: estimated, merged: merged + [ref])
    }
}

public extension HomeStatus {
    /// The draw a question asks about: the one it names, else the only unconfirmed one when the
    /// question asks whether a draw was released.
    func draw(askedBy question: HomeQuestion) -> HomeDraw? {
        let draws = loan?.draws ?? []
        if let id = question.drawID { return draws.first { $0.id == id } }
        let words = question.title.lowercased()
        guard words.contains("draw"), words.contains("released") else { return nil }
        let waiting = draws.filter { $0.status == .unconfirmed }
        return waiting.count == 1 ? waiting[0] : nil
    }
}

public enum Overdue {
    /// Everything whose day has passed and is still open, oldest first. A day that cannot be read is
    /// left out rather than guessed at, and nothing dated today is overdue yet. `tasks` should carry
    /// the live dates and ticks of linked reminders.
    public static func items(home: HomeStatus?, tasks: [JourneyTask], repairs: [SnagItem], roadmap: FinanceRoadmap?,
                             tax: TaxYearRecord?, health: HealthWorkspace?, today: String) -> [OverdueItem] {
        sorted(covered(merged(unmerged(home: home, tasks: tasks, repairs: repairs, roadmap: roadmap, tax: tax, health: health,
                                       today: today), home: home), roadmap: roadmap).items)
    }

    static func unmerged(home: HomeStatus?, tasks: [JourneyTask], repairs: [SnagItem], roadmap: FinanceRoadmap?,
                         tax: TaxYearRecord?, health: HealthWorkspace?, today: String) -> [OverdueItem] {
        guard HealthEngine.date(today) != nil else { return [] }
        func passed(_ day: String?) -> String? {
            guard let day, HealthEngine.date(day) != nil, day < today else { return nil }
            return day
        }
        var result: [OverdueItem] = []

        for (index, draw) in (home?.loan?.draws ?? []).enumerated() where draw.isOverdue(today: today) {
            result.append(OverdueItem(kind: .draw, sourceID: draw.id, title: "Loan draw \(index + 1)",
                                      date: draw.plannedDate, amount: draw.amount))
        }
        for unpaid in home?.loan?.account?.unpaidInterest ?? [] {
            guard let day = passed(unpaid.entry.appliedOn) else { continue }
            result.append(interest(unpaid, day: day, today: today))
        }
        for question in home?.questions ?? [] where !question.resolved {
            guard let day = passed(question.dueDate) else { continue }
            result.append(OverdueItem(kind: .question, sourceID: question.id, title: question.title, date: day))
        }
        // With no stages listed there is nothing to say the build is finished, so its target stays.
        if let construction = home?.construction, let day = passed(construction.targetDate),
           construction.stages.isEmpty || construction.stages.contains(where: { $0.status != .complete }) {
            result.append(OverdueItem(kind: .constructionTarget, sourceID: "target", title: "Construction target date", date: day))
        }
        for task in tasks where task.isOpen {
            guard let day = passed(task.dueDate) else { continue }
            result.append(OverdueItem(kind: .task, sourceID: task.id, title: task.title, date: day))
        }
        for repair in repairs where repair.status != .accepted {
            guard let day = passed(repair.dueDate) else { continue }
            result.append(OverdueItem(kind: .repair, sourceID: repair.id,
                                      title: repair.issue.isEmpty ? "Repair with no description" : repair.issue, date: day))
        }
        for event in roadmap.map({ RoadmapEngine.overdue($0, today: today) }) ?? [] where passed(event.date) != nil {
            result.append(OverdueItem(kind: .roadmap, sourceID: event.id, title: event.title, date: event.date,
                                      amount: event.amount))
        }
        if let tax, !TaxPage.isEmpty(tax), let action = TaxEngine.estimate(tax, today: today)?.nextAction,
           case .overdue(let since) = action.timing {
            result.append(OverdueItem(kind: .tax, sourceID: tax.year, title: "Advance tax", date: since, amount: action.amount))
        }
        if let health {
            for milestone in health.milestones where !milestone.completed {
                guard let day = passed(HealthEngine.scheduledDate(for: milestone, in: health)) else { continue }
                result.append(OverdueItem(kind: .checkpoint, sourceID: milestone.id, title: milestone.title, date: day))
            }
        }
        return result
    }

    static func interest(_ unpaid: HomeUnpaidInterest, day: String, today: String) -> OverdueItem {
        let month = DayWording.month(day, today: today).map { " for \($0)" } ?? ""
        return OverdueItem(kind: .loanInterest, sourceID: unpaid.id, title: "Loan interest" + month, date: day,
                           amount: unpaid.owed)
    }

    /// A question asking about a draw is that draw's to-do, not a second one. It takes the question's
    /// words and the earlier of the two days; a question naming a draw already released is answered.
    static func merged(_ items: [OverdueItem], home: HomeStatus?) -> [OverdueItem] {
        guard let home else { return items }
        var result = items
        for question in home.questions where !question.resolved {
            guard let draw = home.draw(askedBy: question) else { continue }
            let ref = TodoRef(kind: .question, sourceID: question.id)
            if draw.status != .drawn {
                guard let at = result.firstIndex(where: { $0.kind == .draw && $0.sourceID == draw.id }),
                      !result[at].merged.contains(where: { $0.kind == .question }) else { continue }
                let asked = question.dueDate.flatMap { HealthEngine.date($0) == nil ? nil : $0 }
                result[at] = result[at].covering(ref, title: question.title,
                                                 date: [result[at].date, asked].compactMap { $0 }.min())
            }
            result.removeAll { $0.kind == .question && $0.sourceID == question.id }
        }
        return result
    }

    /// An open roadmap line that names a to-do (RoadmapEvent.covers) is the owner's plan for it, so their day
    /// wins: the record's own rows go, late or coming, and the line, where it is listed, stands for them. On
    /// 27 Dec 2026 a payment planned on the roadmap was listed twice, the record's copy red on its first day.
    /// `lines` names the roadmap lines that took a row's place.
    static func covered(_ items: [OverdueItem], roadmap: FinanceRoadmap?) -> (items: [OverdueItem], lines: Set<String>) {
        var result = items
        var lines = Set<String>()
        for event in roadmap?.events ?? [] where event.status.isOpen {
            for ref in (event.covers ?? []).compactMap(\.ref) {
                let rows = result.filter { $0.kind == ref.kind && $0.sourceID == ref.sourceID }
                guard let row = rows.first else { continue }
                result.removeAll { $0.kind == ref.kind && $0.sourceID == ref.sourceID }
                lines.insert(event.id)
                guard let at = result.firstIndex(where: { $0.kind == .roadmap && $0.sourceID == event.id }) else { continue }
                // One bill's figure stands in for a line with none; of two it would be neither's total.
                let amount = result[at].amount == nil && event.covers?.count == 1 ? row.amount : nil
                result[at] = result[at].covering(ref, amount: amount)
                // A draw brings the question that was asking about it.
                for also in row.merged { result[at] = result[at].covering(also) }
            }
        }
        return (result, lines)
    }

    /// Oldest first, chores with no day last, and the kinds' declared order within a day.
    static func sorted(_ items: [OverdueItem]) -> [OverdueItem] {
        let order = Dictionary(uniqueKeysWithValues: OverdueKind.allCases.enumerated().map { ($0.element, $0.offset) })
        func key(_ item: OverdueItem) -> String { item.date.isEmpty ? "9999-99-99" : item.date }
        return items.enumerated()
            .sorted {
                (key($0.element), order[$0.element.kind] ?? 0, $0.offset) < (key($1.element), order[$1.element.kind] ?? 0, $1.offset)
            }
            .map(\.element)
    }
}

public enum DayWording {
    /// Whole calendar days from `today` to `day`; negative once passed, nil when either cannot be read.
    public static func days(from today: String, to day: String) -> Int? {
        guard let from = HealthEngine.date(today), let to = HealthEngine.date(day) else { return nil }
        return HealthEngine.calendar.dateComponents([.day], from: from, to: to).day
    }

    /// "Today", "Tomorrow", "Yesterday", "In 9 days", "3 days ago".
    public static func relative(_ day: String, today: String) -> String? {
        guard let days = days(from: today, to: day) else { return nil }
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...: return "In \(days) days"
        default: return "\(-days) days ago"
        }
    }

    /// A day in any other calendar year carries its year. Until 27 Dec 2026 a day within 180 days
    /// went without, and Finance's "5 Jan" for 5 Jan 2029 read as nine days away.
    public static func needsYear(_ day: String, today: String) -> Bool {
        days(from: today, to: day) != nil && day.prefix(4) != today.prefix(4)
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let fullMonths = ["January", "February", "March", "April", "May", "June", "July", "August",
                                     "September", "October", "November", "December"]

    /// "October", or "October 2026" in another year; nil when either day cannot be read.
    public static func month(_ day: String, today: String) -> String? {
        guard let date = HealthEngine.date(day), HealthEngine.date(today) != nil else { return nil }
        let parts = HealthEngine.calendar.dateComponents([.month, .year], from: date)
        return fullMonths[parts.month! - 1] + (needsYear(day, today: today) ? " \(parts.year!)" : "")
    }

    /// "5 Jan", or "5 Jan 2029" in another year; nil when either day cannot be read.
    public static func short(_ day: String, today: String) -> String? {
        guard let date = HealthEngine.date(day), HealthEngine.date(today) != nil else { return nil }
        let parts = HealthEngine.calendar.dateComponents([.day, .month, .year], from: date)
        return "\(parts.day!) \(months[parts.month! - 1])" + (needsYear(day, today: today) ? " \(parts.year!)" : "")
    }
}

/// The date line of a to-do row, one text for every caller, so lateness reads the same everywhere
/// (it was drawn eight ways).
public struct DueLine: Equatable, Sendable {
    public enum State: Equatable, Sendable { case late, today, upcoming, done, undated }

    public let text: String
    public let state: State
    /// The only state drawn in the overdue colour.
    public var isLate: Bool { state == .late }

    /// A retired item: its old day says nothing any more.
    public static let noLongerApplies = DueLine(text: "No longer applies", state: .done)

    private init(text: String, state: State) {
        self.text = text
        self.state = state
    }

    /// `estimated` is a day worked out rather than read from a paper; `ifNotPaid` is for a bill Hub
    /// keeps no record of paying, which may well be paid already.
    public init(day: String?, today: String, estimated: Bool = false, done: Bool = false, ifNotPaid: Bool = false) {
        guard let day, let short = DayWording.short(day, today: today),
              let days = DayWording.days(from: today, to: day) else {
            text = done ? "Done" : "No date"
            state = done ? .done : .undated
            return
        }
        if done {
            text = "\(short) · done"
            state = .done
        } else if days < 0 {
            text = "\(short) · \(-days) \(days == -1 ? "day" : "days") late" + (ifNotPaid ? ", if not paid" : "")
            state = .late
        } else if days == 0 {
            text = estimated ? "About today" : "Today"
            state = .today
        } else if days == 1 {
            text = estimated ? "About tomorrow" : "Tomorrow"
            state = .upcoming
        } else {
            text = (estimated ? "About " : "") + "\(short) · in \(days) days"
            state = .upcoming
        }
    }
}

public extension HomeDraw {
    /// Not marked drawn and its planned day has passed.
    func isOverdue(today: String) -> Bool {
        status != .drawn && HealthEngine.date(plannedDate) != nil && plannedDate < today
    }
}

public extension HomeLoanStatus {
    /// The draws that carry the one-tap "Mark as Drawn": every missed or unconfirmed one; with none
    /// of those, the next one if it is due within `days`. A draw months off must not look like the
    /// thing to do.
    func drawsToMark(today: String, within days: Int = 30) -> Set<String> {
        let pressing = draws.filter { $0.status == .unconfirmed || $0.isOverdue(today: today) }
        if !pressing.isEmpty { return Set(pressing.map(\.id)) }
        let next = draws.filter { $0.status != .drawn }
            .compactMap { draw in DayWording.days(from: today, to: draw.plannedDate).map { (id: draw.id, days: $0) } }
            .filter { (0...days).contains($0.days) }
            .min { $0.days < $1.days }
        return next.map { [$0.id] } ?? []
    }
}

/// A month of loan interest still owing, and how much of it.
public struct HomeUnpaidInterest: Identifiable, Equatable, Sendable {
    public let entry: HomeLoanInterestEntry
    public let owed: Double
    public var id: String { entry.id }
}

public extension HomeLoanAccount {
    /// Oldest first. The same split HomeStatusSummary totals: not ticked, less what payments on the
    /// account already covered.
    var unpaidInterest: [HomeUnpaidInterest] {
        let covered = HomeLoanPaymentAllocation(payments: payments ?? [], interest: interest).covered
        func paise(_ value: Double) -> Int { Int(saturating: (value * 100).rounded()) }
        return interest.filter { !$0.isPaid }
            .compactMap { entry in
                let owed = paise(entry.amount) - paise(covered[entry.id] ?? 0)
                return owed > 0 ? HomeUnpaidInterest(entry: entry, owed: Double(owed) / 100) : nil
            }
            .sorted { $0.entry.appliedOn < $1.entry.appliedOn }
    }
}
