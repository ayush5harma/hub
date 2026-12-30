import Foundation

/// Why a set-up or hand edit was refused, in words a sheet can show as they are.
public enum SetupProblem: Error, Equatable, LocalizedError {
    case roadmapExists, noRoadmap, balance, floor
    case date
    case cardName, cardLast4, cardDay, cardDueDays, cardLimit, cardDuplicate, cardUnknown, paymentAmount
    case sprintExists, sprintLength, blockTitle, checkpointTitle, sectionTitle, gone

    public var errorDescription: String? {
        switch self {
        case .roadmapExists: "A money roadmap is already on this \(HubDevice.phone)."
        case .noRoadmap: "There is no money roadmap on this \(HubDevice.phone) yet."
        case .balance: "Enter the amount in the bank."
        case .floor: "The amount to keep in the bank cannot be below zero."
        case .date: "Choose a real date."
        case .cardName: "Give the card a name."
        case .cardLast4: "The last 4 digits are exactly four numbers, or left empty."
        case .cardDay: "A day of the month is from 1 to 31."
        case .cardDueDays: "Days from statement to due date are from 0 to 60."
        case .cardLimit: "A credit limit cannot be below zero."
        case .cardDuplicate: "A card of this kind with these last 4 digits is already here."
        case .cardUnknown: "That card is no longer on this \(HubDevice.phone)."
        case .paymentAmount: "An amount paid cannot be below zero."
        case .sprintExists: "A sprint is already set up. Change its start or length instead."
        case .sprintLength: "A sprint is from 1 to 3660 days long."
        case .blockTitle: "Give the block a name."
        case .checkpointTitle: "Give the checkpoint a name."
        case .sectionTitle: "Give the note a title."
        case .gone: "That entry is no longer in the sprint."
        }
    }
}

private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

private func usableAmount(_ value: Double) -> Bool { value.isFinite && abs(value) <= 1e12 }

// MARK: money roadmap

public extension FinanceWorkspace {
    /// A first roadmap holding only what was typed: no events and no floor unless one is given.
    func creatingRoadmap(balance: Double, on day: String, reserveFloor: Double?) throws -> FinanceWorkspace {
        guard roadmap == nil else { throw SetupProblem.roadmapExists }
        guard HealthEngine.date(day) != nil else { throw SetupProblem.date }
        guard usableAmount(balance) else { throw SetupProblem.balance }
        var copy = self
        copy.roadmap = FinanceRoadmap(asOf: day, openingBalance: RoadmapBalance(amount: balance, asOf: day, source: "You entered"))
        return try copy.settingReserveFloor(reserveFloor)
    }

    /// nil clears the floor.
    func settingReserveFloor(_ floor: Double?) throws -> FinanceWorkspace {
        guard roadmap != nil else { throw SetupProblem.noRoadmap }
        if let floor, !(usableAmount(floor) && floor >= 0) { throw SetupProblem.floor }
        var copy = self
        copy.roadmap?.reserveFloor = floor
        return copy
    }
}

// MARK: cards

public extension CardsWorkspace {
    /// Adds `draft`, or replaces the card with its id. Statements and rows are untouched.
    func savingProfile(_ draft: CardProfile) throws -> CardsWorkspace {
        var card = draft
        card.nickname = trimmed(card.nickname)
        card.last4 = card.last4.map(trimmed).flatMap { $0.isEmpty ? nil : $0 }
        guard !card.nickname.isEmpty else { throw SetupProblem.cardName }
        if let last4 = card.last4, !(last4.count == 4 && last4.allSatisfy { $0.isASCII && $0.isNumber }) {
            throw SetupProblem.cardLast4
        }
        guard [card.cycleEndDay, card.statementDay].compactMap({ $0 }).allSatisfy({ (1...31).contains($0) }) else {
            throw SetupProblem.cardDay
        }
        if let offset = card.dueOffsetDays, !(0...60).contains(offset) { throw SetupProblem.cardDueDays }
        if let limit = card.creditLimitINR, !(usableAmount(limit) && limit >= 0) { throw SetupProblem.cardLimit }
        if let last4 = card.last4, profiles.contains(where: { $0.id != card.id && $0.last4 == last4 && $0.productKey == card.productKey }) {
            throw SetupProblem.cardDuplicate
        }
        var copy = self
        if let index = copy.profiles.firstIndex(where: { $0.id == card.id }) { copy.profiles[index] = card }
        else { copy.profiles.append(card) }
        return copy
    }

    /// Records `bill` (from CardSchedule.payableBill) as paid. The amount may be left unknown.
    func recordingPayment(of bill: CardScheduleItem, paidOn: String, amountINR: Double?,
                          id: String = UUID().uuidString.lowercased()) throws -> CardsWorkspace {
        guard let index = profiles.firstIndex(where: { $0.id == bill.cardId }) else { throw SetupProblem.cardUnknown }
        guard let closed = bill.statementClosed, HealthEngine.date(paidOn) != nil else { throw SetupProblem.date }
        if let amountINR, !(usableAmount(amountINR) && amountINR >= 0) { throw SetupProblem.paymentAmount }
        var copy = self
        copy.profiles[index].billPayments = (copy.profiles[index].billPayments ?? [])
            + [CardBillPayment(id: id, statementClosed: closed, dueDate: bill.date, paidOn: paidOn, amountINR: amountINR)]
        return copy
    }

    /// Takes back a payment recorded by mistake; the last one gone leaves the card as it was before any.
    func removingPayment(id: String, cardId: String) -> CardsWorkspace {
        guard let index = profiles.firstIndex(where: { $0.id == cardId }) else { return self }
        var copy = self
        let kept = (copy.profiles[index].billPayments ?? []).filter { $0.id != id }
        copy.profiles[index].billPayments = kept.isEmpty ? nil : kept
        return copy
    }

    /// Removes the card with its statements and rows, and records it as seeded so a bundled seed that
    /// names it cannot bring it back. Rule overrides stay: they belong to the product, not the card.
    func removingProfile(id: String) throws -> CardsWorkspace {
        guard profiles.contains(where: { $0.id == id }) else { throw SetupProblem.cardUnknown }
        var copy = self
        copy.profiles.removeAll { $0.id == id }
        copy.statements.removeAll { $0.cardId == id }
        copy.transactions.removeAll { $0.cardId == id }
        var record = copy.seededIds ?? CardsSeedRecord()
        if !record.profiles.contains(id) { record.profiles.append(id) }
        copy.seededIds = record
        return copy
    }
}

// MARK: health sprint

public extension HealthWorkspace {
    /// A sprint exists once it has a Day 1; blocks brought in without one can still be given one.
    var hasStart: Bool { !startDate.isEmpty }

    func settingUpSprint(start: String, days: Int, today: String) throws -> HealthWorkspace {
        guard !hasStart else { throw SetupProblem.sprintExists }
        guard HealthEngine.date(start) != nil else { throw SetupProblem.date }
        var copy = try settingLength(days)
        copy.startDate = start
        copy.cycleID = copy.cycleID ?? UUID().uuidString
        if copy.sourceTitle.isEmpty { copy.sourceTitle = "Set up on this \(HubDevice.phone)"; copy.sourceDate = today }
        return try checked(copy)
    }

    func settingLength(_ days: Int) throws -> HealthWorkspace {
        guard (1...3660).contains(days) else { throw SetupProblem.sprintLength }
        var copy = self
        copy.durationDays = days
        return try checked(copy)
    }

    func savingHabit(_ draft: HealthHabit) throws -> HealthWorkspace {
        var habit = draft
        habit.title = trimmed(habit.title)
        guard !habit.title.isEmpty else { throw SetupProblem.blockTitle }
        habit.weekdays = Array(Set(habit.weekdays)).sorted()
        habit.category = trimmed(habit.category)
        if habit.category.isEmpty { habit.category = "Routine" }
        var copy = self
        if let index = copy.habits.firstIndex(where: { $0.id == habit.id }) { copy.habits[index] = habit }
        else { copy.habits.append(habit) }
        return try checked(copy)
    }

    func removingHabit(id: String) throws -> HealthWorkspace {
        guard habits.contains(where: { $0.id == id }) else { throw SetupProblem.gone }
        var copy = self
        copy.habits.removeAll { $0.id == id }
        return try checked(copy)
    }

    /// Replaces the whole checkpoint, so an edit starts from the saved one and keeps its links.
    func savingMilestone(_ draft: HealthMilestone) throws -> HealthWorkspace {
        var milestone = draft
        milestone.title = trimmed(milestone.title)
        guard !milestone.title.isEmpty else { throw SetupProblem.checkpointTitle }
        var copy = self
        if let index = copy.milestones.firstIndex(where: { $0.id == milestone.id }) {
            let saved = copy.milestones[index]
            // A day chosen here replaces the one it was moved to outside.
            if milestone.dayOffset != saved.dayOffset || milestone.fixedDate != saved.fixedDate { milestone.movedDate = nil }
            copy.milestones[index] = milestone
        }
        else { copy.milestones.append(milestone) }
        return try checked(copy)
    }

    func removingMilestone(id: String) throws -> HealthWorkspace {
        guard milestones.contains(where: { $0.id == id }) else { throw SetupProblem.gone }
        var copy = self
        copy.milestones.removeAll { $0.id == id }
        copy.removedCheckpointIDs = (copy.removedCheckpointIDs ?? []).filter { $0 != id } + [id]
        return try checked(copy)
    }

    /// Adds or replaces one of the plan's reference notes.
    func savingReferenceSection(_ draft: HealthReferenceSection) throws -> HealthWorkspace {
        var section = draft
        section.title = trimmed(section.title)
        section.body = trimmed(section.body)
        guard !section.title.isEmpty else { throw SetupProblem.sectionTitle }
        var copy = self
        if let index = copy.referenceSections.firstIndex(where: { $0.id == section.id }) { copy.referenceSections[index] = section }
        else { copy.referenceSections.append(section) }
        return try checked(copy)
    }

    func removingReferenceSection(id: String) throws -> HealthWorkspace {
        guard referenceSections.contains(where: { $0.id == id }) else { throw SetupProblem.gone }
        var copy = self
        copy.referenceSections.removeAll { $0.id == id }
        return try checked(copy)
    }

    private func checked(_ workspace: HealthWorkspace) throws -> HealthWorkspace {
        try HealthEngine.validate(workspace)
        return workspace
    }
}
