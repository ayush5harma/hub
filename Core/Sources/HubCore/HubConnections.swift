import Foundation

public struct HubConnections: Codable, Sendable {
    public var reminderListID = ""
    public var eventCalendarID = ""
    public var lastReminderSync = ""
    public var lastCalendarSync = ""
    public var syncNote = ""
    /// Keeping linked reminders and events in step (AppleSync.swift); nil until there is something to keep.
    public var sync: AppleSync?
    /// The names Hub goes by (CalendarRules.swift). Each is nil in a plan saved before it, which keeps
    /// what the app did then; a new plan writes all three (`forNewPlan`).
    public var calendarsLeftAlone: [String]?
    public var eventCalendarName: String?
    public var reminderListByName: Bool?
    /// Set when a calendar is picked in Connections: new events follow the pick, and on Automatic again the
    /// plan's own name stands, which overwriting the name could not give back.
    public var eventsFollowPick: Bool?
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case reminderListID, eventCalendarID, lastReminderSync, lastCalendarSync, syncNote, sync
        case calendarsLeftAlone, eventCalendarName, reminderListByName, eventsFollowPick
    }

    /// Every key is optional on the way in: the 3.1 data patch removes `eventCalendarID` so the
    /// phone falls back to the automatic destination, and the synthesized decoder threw
    /// keyNotFound for it, which would have failed the whole plan (measured 26 Nov 2026).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reminderListID = try container.decodeIfPresent(String.self, forKey: .reminderListID) ?? ""
        eventCalendarID = try container.decodeIfPresent(String.self, forKey: .eventCalendarID) ?? ""
        lastReminderSync = try container.decodeIfPresent(String.self, forKey: .lastReminderSync) ?? ""
        lastCalendarSync = try container.decodeIfPresent(String.self, forKey: .lastCalendarSync) ?? ""
        syncNote = try container.decodeIfPresent(String.self, forKey: .syncNote) ?? ""
        sync = try container.decodeIfPresent(AppleSync.self, forKey: .sync)
        calendarsLeftAlone = try container.decodeIfPresent([String].self, forKey: .calendarsLeftAlone)
        eventCalendarName = try container.decodeIfPresent(String.self, forKey: .eventCalendarName)
        reminderListByName = try container.decodeIfPresent(Bool.self, forKey: .reminderListByName)
        eventsFollowPick = try container.decodeIfPresent(Bool.self, forKey: .eventsFollowPick)
    }
}

public enum HubValidation {
    /// Partial drafts are valid persisted state. Calculation engines enforce required inputs.
    public static func validate(_ finance: FinanceWorkspace) throws {
        let input = finance.repayment
        let amounts = [finance.cardDues, input.principal, input.contractualEMI,
            input.monthlyExtra, input.oneOffAmount, input.baselineNetIncome, input.targetNetIncome,
            input.livingCosts, input.monthlySIPs, input.otherMonthlyObligations]
        // The bank balance alone may be below zero: an overdraft is a real figure.
        guard amounts.compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1e12 }),
              finance.bankCash.map({ $0.isFinite && abs($0) <= 1e12 }) ?? true,
              input.annualRate.map({ $0.isFinite && (0...100).contains($0) }) ?? true,
              input.termMonths.map({ (1...1200).contains($0) }) ?? true,
              (0...1200).contains(input.jobSwitchDelayMonths),
              input.incrementAllocationPercent.isFinite,
              (0...100).contains(input.incrementAllocationPercent) else {
            throw FinanceError.invalidInput("Finance draft values")
        }
        for date in [input.firstPaymentDate, input.oneOffDate].compactMap({ $0 }) {
            guard RepaymentEngine.parseDate(date) != nil else { throw FinanceError.invalidInput("Finance date") }
        }
        if let roadmap = finance.roadmap { try RoadmapEngine.validate(roadmap) }
        if let held = finance.heldMoney { try HeldMoneyEngine.validate(held) }
        try finance.taxYear?.validate()
        try finance.jobSwitch?.validate()
        if let accounts = finance.accounts { try BankAccount.validate(accounts) }
        guard Set(finance.cards.map(\.id)).count == finance.cards.count else {
            throw FinanceError.invalidInput("Duplicate card record")
        }
        for card in finance.cards {
            guard card.outstanding.map({ AmountLimit.holds($0) && $0 >= 0 }) ?? true,
                  card.dueDate.map({ RepaymentEngine.parseDate($0) != nil }) ?? true else {
                throw FinanceError.invalidInput("Card balance or due date")
            }
        }
    }
}
