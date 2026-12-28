import Foundation

// "Update with AI" on the Finance pages: the owner pastes a bank message or types what changed, the hub's
// `assistant` job proposes changes, and nothing is saved until he applies them. This file holds what that
// adds to Ask Hub (HubAssistant.swift): each page's request, the checks of the eight money kinds, what
// each writes, undo, and the context that names the records with their ids.

/// Where "Update with AI" was opened: it fixes the question and the kinds that make sense there.
public enum HubUpdatePage: String, Sendable, CaseIterable, Identifiable {
    case finance, moneyRoadmap, investments, homeLoan

    public var id: String { rawValue }

    /// The sentence names every kind of change the page takes. A narrow one loses some: asked to "update my
    /// money roadmap", Claude completed the item and left out the new bank balance in the same message, as not
    /// part of the roadmap (a real hub run, 26 Dec 2026). The balance is asked for only as a total, because
    /// Hub keeps one figure for all accounts and a bank message gives one account's.
    public var question: String {
        switch self {
        case .finance, .moneyRoadmap:
            "Update my money records from what I pasted: roadmap items done, moved or changed, new items, "
                + "and my bank balance only if what I pasted gives the total across all my accounts."
        case .investments:
            "Update my holdings from what I pasted: new values with their date, and any holding that is not listed yet. "
                + "When one of my holdings covers several pasted rows (for example all my ETFs, or all my US shares), "
                + "add those rows up for it, and do not add a pasted row as a new holding when it is already inside one of mine."
        case .homeLoan: "Add the loan prepayments mentioned in what I pasted."
        }
    }

    public var actions: [HubActionKind] {
        switch self {
        case .finance, .moneyRoadmap:
            [.completeRoadmapItem, .rescheduleRoadmapItem, .setRoadmapAmount, .addRoadmapItem, .setBankBalance]
        case .investments: [.setHoldingValue, .addHolding]
        case .homeLoan: [.addLoanPrepayment]
        }
    }
}

extension HubAssistantRequest {
    /// The contract's limit for `pasted`, counted as the hub counts it (UTF-16 units).
    public static let pastedLimit = 8_000

    /// What goes to the hub from the pasted box: account and card numbers down to their last 4, as in every digest.
    private static func prepared(_ text: String) -> String {
        HubAssistantDigest.mask(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func isPasteCut(_ text: String) -> Bool { prepared(text).utf16.count > pastedLimit }

    public static func update(_ page: HubUpdatePage, pasted: String, today: String, context: String) throws -> HubAssistantRequest {
        var text = prepared(pasted)
        guard !text.isEmpty else { throw HubAssistantError.emptyQuestion }
        if text.utf16.count > pastedLimit {
            var used = 0
            text = String(text.prefix { used += $0.utf16.count; return used <= pastedLimit })
        }
        var request = try make(section: .finance, question: page.question, today: today, context: context, actions: page.actions)
        request.pasted = text
        return request
    }
}

// MARK: Targets

/// The money records an update may name, read from the plan when the owner pressed Send.
public struct HubMoneyTargets: Equatable, Sendable {
    public var roadmap: FinanceRoadmap?
    public var bankCash: Double?
    public var bankAsOf: String
    public var cardDues: Double?
    public var holdings: [HoldingSnapshot]
    public var hasLoan: Bool

    public init(roadmap: FinanceRoadmap? = nil, bankCash: Double? = nil, bankAsOf: String = "", cardDues: Double? = nil,
                holdings: [HoldingSnapshot] = [], hasLoan: Bool = false) {
        self.roadmap = roadmap; self.bankCash = bankCash; self.bankAsOf = bankAsOf; self.cardDues = cardDues
        self.holdings = holdings; self.hasLoan = hasLoan
    }

    public init(plan: PlanData) {
        let finance = plan.financeWorkspace
        self.init(roadmap: finance?.roadmap, bankCash: finance?.bankCash, bankAsOf: finance?.asOf ?? "",
                  cardDues: finance?.cardDues, holdings: plan.holdings, hasLoan: plan.homeStatus?.loan != nil)
    }
}

extension HubAssistantMoment {
    /// "5 Jan", with the year for a day in another year (DayWording).
    public static func shortDay(_ day: String, today: String) -> String {
        DayWording.short(day, today: today) ?? "no date"
    }
}

// MARK: Checks

extension HubAssistantValidator {
    /// Recorded on every figure an update writes, so a page can say where it came from.
    public static let updateSource = "Ask Hub, from what you pasted"

    static func checkMoney(_ p: HubProposedAction, kind: HubActionKind, id: Int, why: String, money: HubMoneyTargets,
                           today: String) -> Result<HubAssistantAction, Reason> {
        func fail(_ text: String) -> Result<HubAssistantAction, Reason> { .failure(Reason(text: "Left out: \(text)")) }
        func ok(_ change: HubActionChange, _ target: String, before: String? = nil, after: String,
                caution: String? = nil) -> Result<HubAssistantAction, Reason> {
            .success(HubAssistantAction(id: id, why: why, change: change, target: target, before: before, after: after,
                                        caution: caution))
        }
        func short(_ day: String) -> String { HubAssistantMoment.shortDay(day, today: today) }
        func text(_ value: String?, _ limit: Int, lines: Bool = false) -> String? {
            let cleaned = plain(value ?? "", lines: lines)
            return cleaned.isEmpty ? nil : clip(cleaned, limit)
        }
        func usable(_ amount: Double?, orZero: Bool = false) -> Double? {
            amount.flatMap { $0.isFinite && $0 <= 1e12 && (orZero ? $0 >= 0 : $0 > 0) ? $0 : nil }
        }
        func moment(_ value: String?) -> HubAssistantMoment? { value.flatMap(HubAssistantMoment.init) }
        func item() -> RoadmapEvent? {
            HubAssistantTargets.cleanID(p.itemID).flatMap { id in money.roadmap?.events.first { $0.id == id } }
        }
        let same = { (a: String, b: String) in a.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(b) == .orderedSame }

        let optionals: [HubActionKind: Set<String>] = [.completeRoadmapItem: ["doneOn"],
                                                       .addRoadmapItem: ["amountINR", "notes"], .addHolding: ["access"]]
        if !p.malformed.isDisjoint(with: optionals[kind] ?? []) { return fail("a change had a field that could not be read.") }

        switch kind {
        case .completeRoadmapItem:
            guard let event = item() else { return fail("no roadmap item matches this change.") }
            var doneOn: String?
            if let asked = text(p.doneOn, 30) {
                guard let day = moment(asked)?.day else { return fail("‘\(asked)’ is not a real date.") }
                guard day <= today else { return fail("the day it was done, \(short(day)), is in the future.") }
                doneOn = day
            }
            guard event.status != .done || (doneOn != nil && doneOn != event.date) else {
                return fail("‘\(event.title)’ is already done, so there is no change.")
            }
            let before = switch event.status {
            case .done: "done on \(short(event.date))"
            case .skipped: "skipped"
            case .planned, .toConfirm: "to do on \(short(event.date))"
            }
            return ok(.completeRoadmapItem(itemID: event.id, doneOn: doneOn), event.title, before: before,
                      after: doneOn.map { "done on \(short($0))" } ?? "done")
        case .rescheduleRoadmapItem:
            guard let event = item() else { return fail("no roadmap item matches this change.") }
            guard let due = moment(p.due) else { return fail("the new date is missing or not a real date.") }
            guard due.day >= today else { return fail("the new date \(short(due.day)) is in the past.") }
            guard due.day != event.date || (due.time != nil && due.time != event.time) else {
                return fail("‘\(event.title)’ is already on \(short(event.date)), so there is no change.")
            }
            return ok(.rescheduleRoadmapItem(itemID: event.id, date: due.day, time: due.time), event.title,
                      before: short(event.date), after: short(due.day) + (due.time.map { ", \($0)" } ?? ""))
        case .setRoadmapAmount:
            guard let event = item() else { return fail("no roadmap item matches this change.") }
            guard let amount = usable(p.amountINR) else { return fail("the amount must be above zero.") }
            guard amount != event.amount else { return fail("‘\(event.title)’ already has that amount, so there is no change.") }
            return ok(.setRoadmapAmount(itemID: event.id, amountINR: amount), event.title,
                      before: event.amount.map(Rupees.text) ?? "no amount", after: Rupees.text(amount))
        case .addRoadmapItem:
            guard let roadmap = money.roadmap else { return fail("there is no money roadmap on this \(HubDevice.phone).") }
            guard let title = text(p.title, titleLimit) else { return fail("an item needs a title.") }
            guard let due = moment(p.due) else { return fail("the date is missing or not a real date.") }
            let directions: [String: RoadmapDirection] = ["in": .inflow, "out": .outflow, "none": .neutral]
            guard let direction = p.direction.flatMap({ directions[$0] }) else { return fail("the direction must be in, out or none.") }
            var amount: Double?
            if let asked = p.amountINR {
                guard let value = usable(asked) else { return fail("the amount must be above zero.") }
                amount = value
            }
            guard !roadmap.events.contains(where: { same(title, $0.title) && $0.date == due.day }) else {
                return fail("‘\(title)’ on \(short(due.day)) is already on the roadmap.")
            }
            let way = switch (direction, amount) {
            case (.inflow, let amount?): ", \(Rupees.text(amount)) in"
            case (.outflow, let amount?): ", \(Rupees.text(amount)) out"
            case (.neutral, let amount?): ", \(Rupees.text(amount)), neither in nor out"
            case (.inflow, nil): ", money in, amount not set"
            case (.outflow, nil): ", money out, amount not set"
            case (.neutral, nil): ""
            }
            let time = due.time.map { ", \($0)" } ?? ""
            let notes = text(p.notes, notesLimit, lines: true)
            return ok(.addRoadmapItem(title: title, date: due.day, time: due.time, direction: direction, amountINR: amount,
                                      notes: notes),
                      "New", after: "\(title), \(short(due.day))\(time)\(way)" + (notes.map { "\nNote: \($0)" } ?? ""))
        case .setBankBalance:
            guard let amount = usable(p.amountINR, orZero: true) else { return fail("the balance must be zero or more.") }
            guard let day = moment(p.asOf)?.day else { return fail("the balance's date is missing or not a real date.") }
            guard day <= today else { return fail("the balance's date \(short(day)) is in the future.") }
            if money.bankCash != nil, HealthEngine.date(money.bankAsOf) != nil, day < money.bankAsOf {
                return fail("that balance, of \(short(day)), is older than the one saved on \(short(money.bankAsOf)).")
            }
            if money.bankCash == amount, money.bankAsOf == day {
                return fail("that is the balance already saved, so there is no change.")
            }
            func dated(_ value: Double, _ date: String) -> String { "\(Rupees.text(value)) (\(short(date)))" }
            let before = money.bankCash.map { dated($0, money.bankAsOf) } ?? "not set"
            let caution = "Hub's bank balance is all your accounts together. A bank message shows one account. "
                + "Tick this only if \(Rupees.text(amount)) is the total."
            return ok(.setBankBalance(amountINR: amount, asOf: day), "Bank balance", before: before, after: dated(amount, day),
                      caution: caution)
        case .setHoldingValue:
            guard let wanted = HubAssistantTargets.cleanID(p.holdingID),
                  let holding = money.holdings.first(where: { $0.id == wanted }) else { return fail("no holding matches this change.") }
            guard let value = usable(p.valueINR) else { return fail("the value must be above zero.") }
            guard let day = moment(p.asOf)?.day else { return fail("the value's date is missing or not a real date.") }
            guard day <= today else { return fail("the value's date \(short(day)) is in the future.") }
            if HealthEngine.date(holding.asOf) != nil, day < holding.asOf {
                return fail("that value, of \(short(day)), is older than the one saved on \(short(holding.asOf)).")
            }
            guard value != holding.value || day != holding.asOf else {
                return fail("‘\(holding.name)’ already has that value, so there is no change.")
            }
            return ok(.setHoldingValue(holdingID: holding.id, valueINR: value, asOf: day), holding.name,
                      before: "\(Rupees.text(holding.value)) (\(short(holding.asOf)))",
                      after: "\(Rupees.text(value)) (\(short(day)))")
        case .addHolding:
            guard let title = text(p.title, titleLimit) else { return fail("a holding needs a name.") }
            guard let value = usable(p.valueINR) else { return fail("the value must be above zero.") }
            guard let day = moment(p.asOf)?.day else { return fail("the value's date is missing or not a real date.") }
            guard day <= today else { return fail("the value's date \(short(day)) is in the future.") }
            let access = p.access.flatMap(HoldingAccess.init(rawValue:))
            guard p.access == nil || access != nil else { return fail("the group must be anytime or locked.") }
            // A second holding of the same name would count the money twice in the total.
            guard !money.holdings.contains(where: { same(title, $0.name) }) else {
                return fail("there is already a holding called ‘\(title)’.")
            }
            let group = access.map { $0 == .anytime ? ", can sell any time" : ", locked" } ?? ""
            return ok(.addHolding(title: title, valueINR: value, asOf: day, access: access), "New holding",
                      after: "\(title), \(Rupees.text(value)) (\(short(day)))\(group)")
        case .addLoanPrepayment:
            guard money.hasLoan else { return fail("there is no home loan on this \(HubDevice.phone).") }
            guard let roadmap = money.roadmap else { return fail("there is no money roadmap on this \(HubDevice.phone).") }
            guard let day = moment(p.due)?.day else { return fail("the date is missing or not a real date.") }
            guard let amount = usable(p.amountINR) else { return fail("the amount must be above zero.") }
            guard !roadmap.events.contains(where: {
                $0.kind == .prepayment && $0.status != .skipped && $0.date == day && $0.amount == amount
            }) else { return fail("a prepayment of \(Rupees.text(amount)) on \(short(day)) is already on the roadmap.") }
            return ok(.addLoanPrepayment(date: day, amountINR: amount), "New loan prepayment",
                      after: "\(Rupees.text(amount)) on \(short(day))")
        default:
            return fail("it is not a money change.")
        }
    }
}

// MARK: Applying

public enum HubUpdateError: LocalizedError, Equatable {
    /// The record the change names is no longer in the plan.
    case missing
    case notAnUpdate

    public var errorDescription: String? {
        switch self {
        case .missing: "Something these changes refer to is no longer in your plan."
        case .notAnUpdate: "That is not a money change."
        }
    }
}

extension PlanData {
    /// The plan with every change made, or none: the first that cannot be made throws. The result is checked
    /// as a plan is on load, so what is saved can always be read again.
    public func applyingUpdates(_ changes: [HubActionChange],
                                newID: () -> String = { UUID().uuidString.lowercased() }) throws -> PlanData {
        var plan = self
        for change in changes { try plan.applyUpdate(change, newID: newID) }
        try PlanValidation.validate(plan)
        return plan
    }

    private mutating func applyUpdate(_ change: HubActionChange, newID: () -> String) throws {
        func editEvent(_ id: String, _ edit: (inout RoadmapEvent) -> Void) throws {
            guard let index = financeWorkspace?.roadmap?.events.firstIndex(where: { $0.id == id }) else { throw HubUpdateError.missing }
            edit(&financeWorkspace!.roadmap!.events[index])
        }
        func append(_ event: RoadmapEvent) throws {
            guard financeWorkspace?.roadmap != nil else { throw HubUpdateError.missing }
            financeWorkspace!.roadmap!.events.append(event)
        }
        let source = HubAssistantValidator.updateSource
        switch change {
        case .completeRoadmapItem(let id, let doneOn):
            try editEvent(id) { $0.status = .done; if let doneOn { $0.date = doneOn } }
        case .rescheduleRoadmapItem(let id, let date, let time):
            try editEvent(id) { $0.date = date; if let time { $0.time = time } }
        case .setRoadmapAmount(let id, let amount):
            try editEvent(id) { $0.amount = amount }
        case .addRoadmapItem(let title, let date, let time, let direction, let amount, let notes):
            // Money out, or no money, is something to do and is listed under To do, as an item added by hand is.
            // Money coming in is not.
            try append(RoadmapEvent(id: "own-" + newID(), date: date, time: time, title: title, direction: direction,
                                    amount: amount, status: .planned, source: "Added with Ask Hub", note: notes,
                                    action: direction == .inflow ? nil : RoadmapAction()))
        case .setBankBalance(let amount, let asOf):
            var finance = financeWorkspace ?? FinanceWorkspace()
            finance.setBankBalance(amount, asOf: asOf, source: source)
            financeWorkspace = finance
        case .setHoldingValue(let id, let value, let asOf):
            guard let index = holdings.firstIndex(where: { $0.id == id }) else { throw HubUpdateError.missing }
            holdings[index].value = value
            holdings[index].asOf = asOf
            holdings[index].source = source
            holdings[index].status = .reported
        case .addHolding(let title, let value, let asOf, let access):
            holdings.append(HoldingSnapshot(id: "own-" + newID(), name: title, value: value, asOf: asOf, status: .reported,
                                            source: source, access: access))
        case .addLoanPrepayment(let date, let amount):
            try append(LoanPlan.event(date: date, amount: amount, id: "loan-prepay-\(date)-\(newID().prefix(8))"))
        case .createReminder, .rescheduleReminder, .completeReminder, .appendReminderNote, .createEvent, .moveEvent, .addTodo,
             .rescheduleTodo, .completeTodo, .addMoveInItem, .markInterestPaid:
            throw HubUpdateError.notAnUpdate
        }
    }
}

/// Takes back one applied batch. Only the money records are put back, so an edit elsewhere in the plan stays.
public struct HubUpdateUndo: Equatable, Sendable {
    private let financeBefore: FinanceWorkspace?
    private let financeAfter: FinanceWorkspace?
    private let holdingsBefore: [HoldingSnapshot]
    private let holdingsAfter: [HoldingSnapshot]

    public init(before: PlanData, after: PlanData) {
        financeBefore = before.financeWorkspace; financeAfter = after.financeWorkspace
        holdingsBefore = before.holdings; holdingsAfter = after.holdings
    }

    /// Nil when those records have changed since, so undoing would take the later change with it.
    public func undone(_ plan: PlanData) -> PlanData? {
        guard plan.financeWorkspace == financeAfter, plan.holdings == holdingsAfter else { return nil }
        var result = plan
        result.financeWorkspace = financeBefore
        result.holdings = holdingsBefore
        return result
    }
}

// MARK: Context

extension HubAssistantDigest {
    /// How many loan prepayments ahead are listed, however far off they are.
    static let prepaymentCount = 3

    /// The `context` of an update: every record it can name, each with its id. The bank balance, holdings and
    /// next prepayments always stay; roadmap items that do not fit are dropped from the furthest date in.
    public static func updates(plan: PlanData, today: String, now: Date? = nil, budget: Int = hubBudget) -> String {
        let finance = plan.financeWorkspace ?? FinanceWorkspace()
        var lines = ["Today: \(HubAssistantMoment.displayDay(today)) (\(today)), \(HubCalendar.timeZoneName). For an update from pasted text."]
        if let now { lines.append(nowLine(now)) }
        if let cash = finance.bankCash {
            lines.append("Bank balance, all accounts together: \(rupees(cash))" + (finance.asOf.isEmpty ? ", date not set." : " as of \(finance.asOf)."))
        } else {
            lines.append("Bank balance, all accounts together: not set.")
        }
        if plan.holdings.isEmpty {
            lines.append("Holdings: none recorded.")
        } else {
            lines.append("Holdings (holdingID: name, value, as of):")
            lines += plan.holdings.map { holding in
                "- holdingID \(holding.id): \(clean(holding.name, limit: 80)), \(rupees(holding.value)), "
                    + (holding.asOf.isEmpty ? "no date" : "as of \(holding.asOf)")
            }
        }
        if let loan = plan.homeStatus?.loan { lines.append("Home loan on record with \(clean(loan.lender, limit: 60)).") }
        guard let roadmap = finance.roadmap else {
            lines.append("Money roadmap: none on this \(HubDevice.phone).")
            return fit(lines, budget: budget)
        }
        let open = RoadmapEngine.sorted(roadmap.events).filter(\.status.isOpen)
        let prepayments = Array(open.filter { $0.kind == .prepayment && $0.date >= today }.prefix(prepaymentCount))
        if !prepayments.isEmpty {
            lines.append("Next loan prepayments (itemID: date, amount):")
            lines += prepayments.map { "- itemID \($0.id): \(day($0.date)), \($0.amount.map(rupees) ?? "amount not set")" }
        }
        let horizon = addingDays(financeDays, to: today)
        let listed = Set(prepayments.map(\.id))
        let items = open.filter { $0.date <= horizon && !listed.contains($0.id) }
        guard !items.isEmpty else {
            lines.append("Money roadmap: nothing else open up to \(horizon).")
            return fit(lines, budget: budget)
        }
        lines.append("Open roadmap items, overdue and next \(financeDays) days (itemID: date, title, money in or out):")
        func line(_ event: RoadmapEvent) -> String {
            let way = event.direction == .inflow ? "in" : event.direction == .outflow ? "out" : "no money"
            let amount = event.amount.map { "\(way) \(rupees($0))" } ?? (event.direction == .neutral ? way : "\(way), amount not set")
            return "- itemID \(event.id): \(day(event.date)), \(clean(event.title, limit: 100)), \(amount)"
                + (event.date < today ? ", overdue" : "") + (event.status == .toConfirm ? ", to confirm" : "")
        }
        func leftOut(_ count: Int) -> String {
            "[\(count) more roadmap item\(count == 1 ? "" : "s"), further from today, left out to fit]"
        }
        let distance = { (event: RoadmapEvent) in abs(DayWording.days(from: today, to: event.date) ?? .max) }
        let nearest = items.indices.sorted { (distance(items[$0]), $0) < (distance(items[$1]), $1) }
        var used = lines.joined(separator: "\n").count
        var kept: Set<Int> = []
        for index in nearest {
            let cost = line(items[index]).count + 1
            let reserve = kept.count + 1 == items.count ? 0 : leftOut(items.count).count + 1
            guard used + cost + reserve <= budget else { break }
            used += cost
            kept.insert(index)
        }
        lines += items.indices.filter(kept.contains).map { line(items[$0]) }
        if kept.count < items.count { lines.append(leftOut(items.count - kept.count)) }
        return fit(lines, budget: budget)
    }
}
