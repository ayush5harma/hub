import Foundation
import XCTest
@testable import HubCore

final class CardAdvisorTests: XCTestCase {
    private typealias F = CardFixtures
    private let today = "2026-11-15"

    private let amazon = CardRuleSet(
        productKey: "amazon-icici", issuer: "ICICI Bank", product: "Amazon Pay ICICI", network: .visa, rewardCurrency: .cashback,
        earn: [CardEarnRule(id: "amazon", label: "5% Amazon.in", priority: 20, match: CardMatch(merchants: ["amazon"]), rate: 0.05,
                            creditedTo: .amazonPayBalance),
               CardEarnRule(id: "amazon-pay", label: "2% via Amazon Pay", priority: 15, match: CardMatch(paidVia: [.amazonPay]), rate: 0.02,
                            creditedTo: .amazonPayBalance),
               CardEarnRule(id: "base", label: "1% other", isBase: true, rate: 0.01, creditedTo: .amazonPayBalance)],
        exclusions: [.fuel, .jewellery])

    private let pinnacle = CardRuleSet(
        productKey: "indusind-pinnacle", issuer: "IndusInd Bank", product: "Pinnacle", rewardCurrency: .points,
        pointValue: CardPointValue(cashINR: 0.75),
        earn: [CardEarnRule(id: "online", label: "2.5 RP per Rs 100 online", priority: 5, match: CardMatch(channels: [.online]),
                            pointsPer: 2.5, perINR: 100, creditedTo: .points),
               CardEarnRule(id: "pos", label: "1 RP per Rs 100", isBase: true, pointsPer: 1, perINR: 100, creditedTo: .points)],
        fees: [CardFee(id: "utility-fee", label: "1% + GST utility fee", match: CardMatch(categories: [.utilities]), percent: 1, gstOnFee: true)])

    private let idfc = CardRuleSet(
        productKey: "idfc-wealth", issuer: "IDFC FIRST Bank", product: "Wealth", rewardCurrency: .points, pointValue: nil,
        earn: [CardEarnRule(id: "base", label: "3x", isBase: true, creditedTo: .points)])

    private func cards(axisBills: Bool = true, dinersAccepts: [CardSpendType] = []) -> [(CardProfile, CardRuleSet?)] {
        var axis = F.profile("axis-airtel", "axis-airtel", network: .mastercard, limit: 100_000, cycleEndDay: 11)
        if axisBills {
            axis.plannedBills = [CardPlannedBill(label: "Airtel", merchantKey: "airtel", category: .telecom, paidVia: .airtelThanks,
                                                 amountINR: 1_650, dayOfMonth: 16)]
        }
        var diners = F.profile("hdfc-diners-privilege", "hdfc-diners-privilege", network: .diners, cycleEndDay: 15)
        diners.acceptedSpendTypes = dinersAccepts
        var debit = F.profile("sbi-debit", "sbi-debit", network: .rupay)
        debit.isDebit = true
        return [(axis, F.axis),
                (F.profile("amazon-icici", "amazon-icici", network: .visa), amazon),
                (F.profile("kiwi-neon", "kiwi-neon", network: .rupay, limit: 100_000, cycleEndDay: 20), F.kiwi),
                (F.profile("icici-coral", "icici-coral", network: .rupay), F.coral),
                (diners, F.diners),
                (F.profile("indusind-pinnacle", "indusind-pinnacle"), pinnacle),
                (F.profile("idfc-wealth", "idfc-wealth", network: .visa), idfc),
                (debit, nil)]
    }

    private func advise(_ type: CardSpendType, cards: [(CardProfile, CardRuleSet?)]? = nil, txns: [CardTransaction] = []) -> CardAdvice {
        CardAdvisor.advise(type, cards: cards ?? self.cards(), transactions: txns, statements: [], today: today)
    }

    func testAmazonGoesToAmazonPayIcici() {
        let a = advise(.amazon)
        XCTAssertEqual(a.best.first?.cardId, "amazon-icici")
        XCTAssertEqual(a.best.first?.valuePer100INR, 5)
        XCTAssertEqual(a.best.count, 2)
        XCTAssertFalse(a.best[0].reason.isEmpty)
    }

    func testUpiScanGoesToKiwiAndNeedsRuPayCredit() {
        let a = advise(.upiScan)
        XCTAssertEqual(a.best.first?.cardId, "kiwi-neon")
        XCTAssertEqual(a.best.first?.valuePer100INR, 2)
        let ids = Set(a.ranked.map(\.cardId) + a.unranked.map(\.cardId))
        XCTAssertEqual(ids, ["kiwi-neon", "icici-coral"], "only RuPay credit cards take UPI scan; never the debit card")
    }

    func testApplePayTapPrefersAxisWhileAirtelHeadroomRemainsElseTheNextBest() {
        let open = advise(.applePayTap)
        XCTAssertEqual(open.best.first?.cardId, "axis-airtel")
        XCTAssertEqual(open.best.first?.directINR, 1)
        XCTAssertEqual(open.best.first?.unlockINR, 2)
        XCTAssertEqual(open.best.first?.valuePer100INR, 3)
        XCTAssertTrue(open.best.first?.reason.contains("unlocks") == true)
        XCTAssertFalse(open.ranked.contains { $0.cardId == "kiwi-neon" || $0.cardId == "icici-coral" }, "no RuPay on Apple Pay")

        // Rs 30,000 of base spend this cycle already covers 2 x base for the Rs 1,650 Airtel bill.
        let covered = advise(.applePayTap, txns: [F.txn("axis-airtel", "2026-11-13", 30_000)])
        XCTAssertEqual(covered.ranked.first { $0.cardId == "axis-airtel" }?.unlockINR, 0)
        XCTAssertEqual(covered.ranked.first { $0.cardId == "axis-airtel" }?.valuePer100INR, 1)
        XCTAssertEqual(covered.best.first?.cardId, "amazon-icici", "a tie at 1% goes to the next card in id order")
        XCTAssertEqual(covered.best.map(\.cardId), ["amazon-icici", "axis-airtel"])

        let noBills = advise(.applePayTap, cards: cards(axisBills: false))
        XCTAssertEqual(noBills.ranked.first { $0.cardId == "axis-airtel" }?.unlockINR, 0, "nothing to unlock without a planned bill")
    }

    func testAPerMerchantCapReachedThisMonthLeavesOnlyThatMerchantWithoutValueBack() throws {
        // Rs 2,000 at Zomato on 2 Nov earned the Rs 200 a month the partner rule allows per merchant.
        let used = [F.txn("axis-airtel", "2026-11-02", 2_000, merchant: "zomato", category: .foodDelivery)]
        let zomato = try XCTUnwrap(advise(.zomato, txns: used).ranked.first { $0.cardId == "axis-airtel" })
        XCTAssertEqual(zomato.directINR, 1, "base 1% only: the Zomato value back is used up")
        XCTAssertTrue(zomato.reason.contains("cap reached"), zomato.reason)
        let blinkit = try XCTUnwrap(advise(.blinkit, txns: used).ranked.first { $0.cardId == "axis-airtel" })
        XCTAssertEqual(blinkit.directINR, 11, "Blinkit has its own Rs 200")
    }

    func testAQuarterCapUsedInAnEarlierCycleLimitsTheDirectReward() throws {
        var set = amazon
        set.earn[0].caps = [CardCap(period: .quarter, kind: .absolute, amountINR: 300)]
        let profile = F.profile("amazon-icici", "amazon-icici", network: .visa, cycleEndDay: 11)
        // Rs 6,000 in the cycle ending 11 Oct earned Rs 300: the whole quarter's cap, two cycles ago.
        let used = [F.txn("amazon-icici", "2026-10-01", 6_000, merchant: "amazon")]
        let a = CardAdvisor.advise(.amazon, cards: [(profile, set)], transactions: used, statements: [], today: today)
        let option = try XCTUnwrap(a.ranked.first)
        XCTAssertEqual(option.directINR, 0)
        XCTAssertTrue(option.reason.contains("cap reached"), option.reason)
        let nextQuarter = CardAdvisor.advise(.amazon, cards: [(profile, set)], transactions: used, statements: [], today: "2027-01-15")
        XCTAssertEqual(nextQuarter.ranked.first?.directINR, 5)
    }

    func testNoUnlockValueOnceTheBaseRulesOwnCapIsReached() throws {
        var set = F.axis
        set.earn[0].caps = [CardCap(period: .cycle, kind: .absolute, amountINR: 100)]
        var cards = cards()
        cards[0].1 = set
        // Rs 20,000 of base spend in the cycle running to 11 Dec: base earned its Rs 100 cap.
        let used = [F.txn("axis-airtel", "2026-11-13", 20_000)]
        let axis = try XCTUnwrap(advise(.applePayTap, cards: cards, txns: used).ranked.first { $0.cardId == "axis-airtel" })
        XCTAssertEqual(axis.directINR, 0)
        XCTAssertEqual(axis.unlockINR, 0, "base spend past its own cap raises no other cap")
        let fresh = try XCTUnwrap(advise(.applePayTap, cards: cards).ranked.first { $0.cardId == "axis-airtel" })
        XCTAssertEqual(fresh.unlockINR, 2, "with room left, the base 1% still raises the Airtel cap")
    }

    func testZomatoOnAxisIsBasePlusValueBackPlusUnlock() throws {
        let a = advise(.zomato)
        let axis = try XCTUnwrap(a.ranked.first { $0.cardId == "axis-airtel" })
        XCTAssertEqual(a.best.first?.cardId, "axis-airtel")
        XCTAssertEqual(axis.directINR, 11, "base 1% + 10% value back")
        XCTAssertEqual(axis.unlockINR, 2, "the base 1% raises the Airtel cap by 2 x Rs 1")
        XCTAssertEqual(axis.valuePer100INR, 13)
        XCTAssertTrue(axis.reason.contains("partner wallet"), axis.reason)
        XCTAssertTrue(axis.reason.contains("unlocks"), axis.reason)
        let noBills = advise(.blinkit, cards: cards(axisBills: false))
        XCTAssertEqual(noBills.ranked.first { $0.cardId == "axis-airtel" }?.valuePer100INR, 11)
    }

    func testAirtelBillUsesAirtelThanksOnlyWhenBaseSpendCoversIt() {
        let none = advise(.airtelBill)
        XCTAssertEqual(none.best.first?.cardId, "amazon-icici")
        XCTAssertEqual(none.best.first?.route, .amazonPay)
        XCTAssertEqual(none.ranked.first { $0.cardId == "axis-airtel" }?.valuePer100INR, 0)
        let covered = advise(.airtelBill, txns: [F.txn("axis-airtel", "2026-11-13", 30_000)])
        XCTAssertEqual(covered.best.first?.cardId, "axis-airtel")
        XCTAssertEqual(covered.best.first?.route, .airtelThanks)
        XCTAssertEqual(covered.best.first?.valuePer100INR, 25)
    }

    func testUnknownValuesAreUnrankedDinersNeedsAcceptanceAndFeesSubtract() {
        XCTAssertEqual(advise(.onlineCard).best.first?.cardId, "axis-airtel", "online base spend unlocks Airtel headroom too")
        let tap = advise(.onlineCard, cards: cards(axisBills: false))
        XCTAssertTrue(tap.unranked.contains { $0.cardId == "idfc-wealth" })
        XCTAssertFalse(tap.ranked.contains { $0.cardId == "idfc-wealth" })
        XCTAssertFalse((tap.ranked + tap.unranked).contains { $0.cardId == "hdfc-diners-privilege" })
        XCTAssertEqual(tap.best.first?.cardId, "indusind-pinnacle")
        XCTAssertEqual(tap.best.first?.valuePer100INR, 1.88, "2.5 RP x Rs 0.75 = 1.875")

        let accepted = advise(.onlineCard, cards: cards(dinersAccepts: [.onlineCard]))
        XCTAssertEqual(accepted.ranked.first { $0.cardId == "hdfc-diners-privilege" }?.valuePer100INR, 0.4)

        let utility = advise(.utilityBill)
        let pin = utility.ranked.first { $0.cardId == "indusind-pinnacle" }
        XCTAssertEqual(pin?.feeINR, 1.18)
        XCTAssertEqual(pin?.valuePer100INR, 0.70, "1.875 - 1.18")
    }

    func testChasedMilestoneAddsProRataValue() {
        var list = cards()
        var coral = list[3].0
        coral.anniversary = "04-01"
        coral.chasingMilestoneIds = ["annual"]
        list[3] = (coral, F.coral)
        let a = advise(.upiScan, cards: list)
        let c = a.ranked.first { $0.cardId == "icici-coral" }
        XCTAssertEqual(c?.milestoneINR, 0.25, "2,000 RP x Rs 0.25 over Rs 2 lakh = Rs 0.25 per Rs 100")
        XCTAssertEqual(c?.valuePer100INR, 0.75)
    }

    func testAdviseAllUsesWorkspaceAndCatalog() {
        let ws = CardsWorkspace(profiles: [F.profile("amazon-icici", "amazon-icici", network: .visa)])
        let all = CardAdvisor.adviseAll(workspace: ws, catalog: CardRulesCatalog(ruleSets: [amazon]), today: today)
        XCTAssertEqual(all.count, CardSpendType.advised.count)
        XCTAssertEqual(all.first { $0.spendType == .amazon }?.best.first?.valuePer100INR, 5)
        XCTAssertTrue(all.first { $0.spendType == .upiScan }?.best.isEmpty == true)
    }
}
