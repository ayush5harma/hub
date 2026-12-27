import Foundation
@testable import HubCore

/// Synthetic rule sets shaped like the catalog's, and helpers. No personal data.
enum CardFixtures {
    static let axis = CardRuleSet(
        productKey: "axis-airtel", issuer: "Axis Bank", product: "Airtel Axis", network: .mastercard, rewardCurrency: .cashback,
        status: .verified,
        earn: [
            CardEarnRule(id: "base", label: "Base 1%", isBase: true, rate: 0.01),
            CardEarnRule(id: "airtel", label: "Airtel via Airtel Thanks", priority: 20,
                         match: CardMatch(merchants: ["airtel"], categories: [.telecom], paidVia: [.airtelThanks]), rate: 0.25,
                         caps: [CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "base", multiple: 2)]),
            CardEarnRule(id: "utility", label: "Utilities via Airtel Thanks", priority: 20,
                         match: CardMatch(categories: [.utilities], paidVia: [.airtelThanks]), rate: 0.10,
                         caps: [CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "base", multiple: 1)]),
            CardEarnRule(id: "partner", label: "Zomato, Blinkit", priority: 15, match: CardMatch(merchants: ["zomato", "blinkit"]),
                         rate: 0.10, minTxnINR: 499, caps: [CardCap(period: .month, kind: .absolute, amountINR: 200, perMerchant: true)],
                         creditedTo: .partnerWallet, stacks: true),
            CardEarnRule(id: "telecom-utility-elsewhere", label: "Telecom and utilities elsewhere", priority: 10,
                         match: CardMatch(categories: [.telecom, .utilities]), rate: 0),
        ],
        exclusions: [.fuel, .rent, .wallet, .cash], creditLagDays: 31)

    static let kiwi = CardRuleSet(
        productKey: "kiwi-neon", issuer: "YES Bank", product: "Kiwi", network: .rupay, rewardCurrency: .cashback,
        earn: [
            CardEarnRule(id: "upi-scan", label: "UPI scan and pay", priority: 10, match: CardMatch(channels: [.upiScan]), rate: 0.02,
                         creditedTo: .partnerWallet),
            CardEarnRule(id: "upi-online", label: "Online UPI", priority: 10, match: CardMatch(channels: [.upiOnline]), rate: 0.005,
                         creditedTo: .partnerWallet),
        ],
        exclusions: [.telecom, .utilities, .fuel],
        cardCaps: [CardCap(period: .month, kind: .percentOfLimit, percent: 1)])

    static let diners = CardRuleSet(
        productKey: "hdfc-diners-privilege", issuer: "HDFC Bank", product: "Diners Privilege", network: .diners,
        rewardCurrency: .points, pointValue: CardPointValue(cashINR: 0.20, bestINR: 0.50),
        earn: [CardEarnRule(id: "base", label: "4 RP per Rs 200", isBase: true, pointsPer: 4, perINR: 200, creditedTo: .points)],
        exclusions: [.fuel],
        cardCaps: [CardCap(period: .cycle, kind: .absolute, points: 50_000)],
        milestones: [CardMilestone(id: "quarterly", label: "Rs 1.5 lakh in a quarter", period: .quarter, thresholdINR: 150_000,
                                   reward: CardMilestoneReward(kind: .voucher, valueINR: 1_500))])

    static let coral = CardRuleSet(
        productKey: "icici-coral", issuer: "ICICI Bank", product: "Coral", network: .rupay, rewardCurrency: .points,
        pointValue: CardPointValue(cashINR: 0.25),
        earn: [CardEarnRule(id: "retail", label: "2 RP per Rs 100", isBase: true, pointsPer: 2, perINR: 100, creditedTo: .points)],
        exclusions: [.fuel],
        milestones: [CardMilestone(id: "annual", label: "Annual spend", period: .cardYear, thresholdINR: 200_000, repeatEveryINR: 100_000,
                                   maxPerPeriod: 9, reward: CardMilestoneReward(kind: .points, points: 2_000),
                                   repeatReward: CardMilestoneReward(kind: .points, points: 1_000))])

    static func profile(_ id: String, _ product: String, network: CardNetwork = .unknown, limit: Double? = nil,
                        cycleEndDay: Int? = nil) -> CardProfile {
        CardProfile(id: id, productKey: product, nickname: id, network: network, last4: nil, creditLimitINR: limit, cycleEndDay: cycleEndDay)
    }

    static func txn(_ card: String, _ date: String, _ amount: Double, merchant: String? = nil, category: CardCategory = .shopping,
                    channel: CardChannel = .online, paidVia: CardPaidVia? = nil, direction: CardTxnDirection = .debit,
                    kind: CardTxnKind = .purchase, manual: Bool = false) -> CardTransaction {
        CardTransaction(id: "\(card)-\(date)-\(amount)-\(merchant ?? "")-\(kind.rawValue)", cardId: card, date: date, description: "row",
                        merchantKey: merchant, category: category, channel: channel, paidVia: paidVia, amountINR: amount,
                        direction: direction, kind: kind, provenance: manual ? .manual : .statement)
    }
}
