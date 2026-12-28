import Foundation
import HubCore

/// One card as the Cards screens show it. Every figure comes from the Core engines over cards.json;
/// a missing rule set, limit or point value stays nil and is shown as "not known".
struct CardSummary: Identifiable {
    let profile: CardProfile
    let ruleSet: CardRuleSet?
    let currentCycle: CardCycle?
    /// Expected rewards in the cycle containing today (spend so far).
    let current: CardCycleRewards?
    /// The latest cycle whose credit can be checked against a statement.
    let lastChecked: CardCycleRewards?
    /// The newest ended cycle when it cannot be checked yet (so it is newer than `lastChecked`): its
    /// reason is shown instead of a bare "not yet".
    let waiting: CardCycleRewards?
    let shortfall: CardCycleRewards?
    let milestones: [CardMilestoneProgress]
    let schedule: [CardScheduleItem]
    /// The latest statement's bill once its date has passed; `schedule` has moved on from it by then.
    let overdueBill: CardScheduleItem?
    /// The billed bill that can be recorded as paid; nil when nothing has been billed.
    let payableBill: CardScheduleItem?
    let provisionalCount: Int
    let statements: [CardStatement]
    var id: String { profile.id }

    init(profile: CardProfile, workspace: CardsWorkspace, catalog: CardRulesCatalog, today: String) {
        self.profile = profile
        let rules = workspace.ruleSet(for: profile.productKey, catalog: catalog)
        ruleSet = rules
        statements = workspace.statements.filter { $0.cardId == profile.id }
            .sorted { ($0.periodEnd ?? $0.statementDate ?? "") > ($1.periodEnd ?? $1.statementDate ?? "") }
        let cycle = RewardsEngine.cycle(containing: today, profile: profile, statements: workspace.statements)
        currentCycle = cycle
        let cycles = rules.map {
            RewardsEngine.cycleRewards(profile: profile, ruleSet: $0, transactions: workspace.transactions,
                                       statements: workspace.statements, today: today)
        } ?? []
        if let cycle, let rules {
            current = cycles.first { $0.cycle.end == cycle.end }
                ?? RewardsEngine.expectedRewards(cycle: cycle, transactions: workspace.transactions, profile: profile, ruleSet: rules)
        } else {
            current = nil
        }
        lastChecked = cycles.last { $0.checkable }
        waiting = cycles.last { $0.cycle.end < today }.flatMap { $0.checkable ? nil : $0 }
        shortfall = cycles.last { $0.isShortfall }
        milestones = rules.map {
            RewardsEngine.milestones(profile: profile, ruleSet: $0, transactions: workspace.transactions,
                                     statements: workspace.statements, today: today)
        } ?? []
        schedule = CardSchedule.next(for: profile, statements: workspace.statements, today: today, settledThrough: workspace.settledThrough)
        overdueBill = CardSchedule.overdueBill(for: profile, statements: workspace.statements, today: today,
                                               settledThrough: workspace.settledThrough)
        payableBill = CardSchedule.payableBill(for: profile, statements: workspace.statements, today: today,
                                               settledThrough: workspace.settledThrough)
        provisionalCount = workspace.transactions.filter { $0.cardId == profile.id && $0.isProvisional }.count
    }

    var nextDue: CardScheduleItem? { schedule.first { $0.kind == .due } }
    var nextStatement: CardScheduleItem? { schedule.first { $0.kind == .statement } }
    /// The payment this card's screens lead with: a bill past its date first, else the next one.
    var payment: CardScheduleItem? { overdueBill ?? nextDue }

    /// Expected reward in the card's own unit: points for a points card, cashback rupees otherwise.
    func expectedText(_ rewards: CardCycleRewards?) -> String {
        guard let rewards, let rules = ruleSet else { return "Not known" }
        return rules.rewardCurrency == .points ? "\(CardText.number(rewards.expectedPoints)) pts" : HubFormat.fullRupees(rewards.expectedCashINR)
    }

    func expectedDetail(_ rewards: CardCycleRewards) -> String {
        var parts: [String] = []
        if rewards.rules.contains(where: { !$0.rateKnown }) { parts.append("a rate is not known") }
        if rewards.cardCapUnknown { parts.append("card cap not known") } else if let cap = rewards.cardCap { parts.append("card cap \(reward(cap))") }
        if rewards.provisionalCount > 0 { parts.append("\(rewards.provisionalCount) provisional") }
        return parts.isEmpty ? "on eligible spend" : parts.joined(separator: " · ")
    }

    /// "cycle to 11 Nov: rewards for this cycle can post until 12 Dec 2026"; nil for a checkable cycle.
    func uncheckableText(_ rewards: CardCycleRewards) -> String? {
        rewards.uncheckableReason.map { "cycle to \(HubFormat.shortDate(rewards.cycle.end)): \(CardText.reason($0))" }
    }

    /// An amount in the card's reward unit: rupees for cashback cards, points otherwise.
    func reward(_ value: Double?) -> String {
        guard let value else { return "Not known" }
        if ruleSet?.rewardCurrency == .points { return "\(CardText.number(value)) pts" }
        return HubFormat.fullRupees(value)
    }
}

/// The Finance overview of every active card.
struct CardsOverview {
    let today: String
    let summaries: [CardSummary]
    let advice: [CardAdvice]
    let upcoming: [CardScheduleItem]
    let verifiedRules: Int
    let creditCards: Int
    let latestStatement: String?
    let isExample: Bool

    /// The spend types the Finance card answers for: the everyday ones.
    static let headlineSpendTypes: [CardSpendType] = [.amazon, .upiScan, .applePayTap]

    /// `settledThrough` is the plan's day of no card dues (`FinanceWorkspace.cardsSettledThrough`).
    @MainActor init(store: CardsStore, today: String = HealthEngine.dateString(Date()), settledThrough: String? = nil) {
        self.today = today
        let ws = store.workspace.settled(through: settledThrough)
        summaries = ws.profiles.filter(\.active).map { CardSummary(profile: $0, workspace: ws, catalog: store.catalog, today: today) }
        advice = CardAdvisor.adviseAll(workspace: ws, catalog: store.catalog, today: today)
        upcoming = CardSchedule.upcoming(ws, today: today)
        verifiedRules = summaries.filter { !$0.profile.isDebit && $0.ruleSet?.status == .verified }.count
        creditCards = summaries.filter { !$0.profile.isDebit }.count
        latestStatement = ws.statements.compactMap { $0.statementDate ?? $0.periodEnd }.max()
        isExample = store.seedKind == .example
    }

    var nextDue: CardScheduleItem? { upcoming.first { $0.kind == .due } }
    var overdue: [CardScheduleItem] { summaries.compactMap(\.overdueBill) }
    var shortfalls: [CardSummary] { summaries.filter { $0.shortfall != nil } }

    /// Soonest payment first, cards without a date last; ties keep the order they were set up in.
    static func byPaymentDate(_ summaries: [CardSummary]) -> [CardSummary] {
        summaries.enumerated().sorted {
            ($0.element.payment?.date ?? "9999-99-99", $0.offset) < ($1.element.payment?.date ?? "9999-99-99", $1.offset)
        }.map(\.element)
    }
    func advice(for type: CardSpendType) -> CardAdvice? { advice.first { $0.spendType == type } }

    var headline: String {
        if let first = shortfalls.first, let cycle = first.shortfall {
            let gap = -cycle.difference
            return "\(first.profile.nickname) credited \(first.reward(gap)) less than expected for the cycle to \(HubFormat.shortDate(cycle.cycle.end))"
        }
        if let due = nextDue {
            // A statement in credit (saved negative, often after a sign correction) has nothing to pay.
            if let credit = due.amountINR, credit < 0 {
                return "\(due.nickname) is \(HubFormat.compactRupees(-credit)) in credit: nothing to pay by \(HubFormat.weekdayDate(due.date))"
            }
            let amount = due.amountINR.map { " · \(HubFormat.compactRupees($0))" } ?? ""
            return "\(due.nickname) is due \(HubFormat.weekdayDate(due.date))\(amount)" + (due.estimated ? " (estimated)" : "")
        }
        return summaries.isEmpty ? "No cards set up on this \(HubDevice.phone)" : "No card payment dates ahead"
    }

    var provenance: [String] {
        var parts = ["Rules verified for \(verifiedRules) of \(HubFormat.count(creditCards, "credit card"))"]
        parts.append(latestStatement.map { "statements to \(HubFormat.date($0))" } ?? "no statements imported")
        parts.append("expected rewards, not bank balances")
        if isExample { parts.append("example cards") }
        return parts
    }
}

/// Display words for Core's vocabularies.
enum CardText {
    /// How far off a payment date is. A passed date is "overdue if not paid": nothing records a payment.
    static func dueTiming(_ date: String, today: String) -> String {
        guard let days = FinanceDays.between(today, date) else { return HubFormat.date(date) }
        return days < 0 ? "Overdue if not paid · \(FinanceDays.phrase(days).lowercased())" : FinanceDays.phrase(days)
    }

    static func spendType(_ type: CardSpendType) -> String {
        switch type {
        case .amazon: "Amazon"
        case .swiggy: "Swiggy"
        case .zomato: "Zomato"
        case .blinkit: "Blinkit"
        case .applePayTap: "Tap to pay"
        case .onlineCard: "Online by card"
        case .upiScan: "UPI scan"
        case .airtelBill: "Airtel bill"
        case .utilityBill: "Utility bill"
        case .fuel: "Fuel"
        case .insurance: "Insurance"
        case .international: "International"
        case .unknown: "Other"
        }
    }

    static func words(_ raw: String) -> String {
        let spaced = raw.replacingOccurrences(of: "-", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    static func category(_ category: CardCategory) -> String { words(category.rawValue) }

    /// The app or route a bill was paid through, to read after "via".
    static func paidVia(_ route: CardPaidVia) -> String {
        switch route {
        case .airtelThanks: "Airtel Thanks"
        case .amazonPay: "Amazon Pay"
        case .smartbuy: "SmartBuy"
        case .cardDirect: "the card directly"
        case .upi: "UPI"
        case .unknown: "an app this version does not know"
        }
    }

    /// The routes the owner can choose; `.unknown` is only ever decoded from a newer hub.
    static let choosablePaidVia = CardPaidVia.allCases.filter { $0 != .unknown }

    /// A picker entry: "via Airtel Thanks", or "Route not stated" for nil.
    static func route(_ route: CardPaidVia?) -> String { route.map { "via " + paidVia($0) } ?? "Route not stated" }

    private static let isoDate = try! NSRegularExpression(pattern: #"\b\d{4}-\d{2}-\d{2}\b"#)

    /// Core's reasons name dates as "2026-12-12"; the screens show "12 Dec 2026".
    static func reason(_ text: String) -> String {
        var out = text
        for match in isoDate.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: out) else { continue }
            out.replaceSubrange(range, with: HubFormat.date(String(out[range])))
        }
        return out
    }

    static func status(_ status: CardRuleStatus) -> String {
        switch status {
        case .verified: "Verified"
        case .unverified: "Unverified"
        case .stale: "Needs a refresh"
        }
    }

    private static let rsAmount = try! NSRegularExpression(pattern: #"\bRs\.?\s?(?=[0-9])"#)

    /// Catalog and hub rule labels say "2 RP per Rs 100"; the screens use the rupee sign. Display only:
    /// the stored label is untouched, so a rules refresh never sees a change it did not make.
    static func rupeeSign(_ text: String) -> String {
        rsAmount.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "₹")
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_IN")))
    }

    static func period(_ period: CardPeriod) -> String {
        switch period {
        case .txn: "per transaction"
        case .cycle: "per statement cycle"
        case .month: "per month"
        case .quarter: "per quarter"
        case .year: "per year"
        case .cardYear: "per card year"
        case .unknown: "period not known"
        }
    }
}
