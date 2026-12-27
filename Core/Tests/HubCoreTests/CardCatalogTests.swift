import Foundation
import XCTest
@testable import HubCore

final class CardCatalogTests: XCTestCase {
    private let keys = ["axis-airtel", "amazon-icici", "icici-coral", "hdfc-diners-privilege", "indusind-pinnacle",
                        "idfc-wealth", "kiwi-neon", "sbi-debit", "indusind-debit"]

    func testBundledCatalogHasEveryProductAndValidRules() throws {
        let catalog = try CardRulesCatalog.bundled()
        XCTAssertEqual(Set(catalog.ruleSets.map(\.productKey)), Set(keys))
        for set in catalog.ruleSets {
            XCTAssertEqual(CardsValidation.ruleSetProblems(set), [], set.productKey)
            for url in set.sources.map(\.url) + set.earn.compactMap(\.sourceUrl) {
                XCTAssertTrue(url.hasPrefix("https://"), url)
            }
        }
        let axis = try XCTUnwrap(catalog.ruleSet(for: "axis-airtel"))
        XCTAssertEqual(axis.status, .verified)
        XCTAssertEqual(axis.verifiedOn, "2026-11-15")
        XCTAssertEqual(axis.effectiveFrom, "2026-04-12")
        XCTAssertEqual(catalog.ruleSet(for: "amazon-icici")?.status, .unverified)
    }

    func testUnknownFactsStayNil() throws {
        let catalog = try CardRulesCatalog.bundled()
        XCTAssertEqual(catalog.ruleSet(for: "indusind-pinnacle")?.network, .unknown)
        XCTAssertNil(catalog.ruleSet(for: "axis-airtel")?.pointValue)
        // Neither issuer states a value per point (sources checked 2026-11-15): unranked, never guessed.
        for key in ["icici-coral", "hdfc-diners-privilege"] {
            let value = try XCTUnwrap(catalog.ruleSet(for: key)?.pointValue, key)
            XCTAssertNil(value.cashINR, key)
            XCTAssertNil(value.bestINR, key)
        }
        XCTAssertNil(catalog.ruleSet(for: "idfc-wealth")?.fees.first { $0.id == "third-party-service-fee" }?.percent)
    }

    /// Values the official sources confirmed on 2026-11-15; every product but Axis stays unverified
    /// until the owner approves a refresh.
    func testConfirmedValuesFromTheOfficialSources() throws {
        let catalog = try CardRulesCatalog.bundled()
        for set in catalog.ruleSets where !set.earn.isEmpty {
            XCTAssertFalse(set.sources.isEmpty, set.productKey)
            XCTAssertTrue(set.sources.allSatisfy { $0.checkedOn == "2026-11-15" }, set.productKey)
            XCTAssertEqual(set.status, set.productKey == "axis-airtel" ? .verified : .unverified, set.productKey)
        }
        let idfc = try XCTUnwrap(catalog.ruleSet(for: "idfc-wealth"))
        XCTAssertEqual(idfc.pointValue?.cashINR, 0.25)
        XCTAssertEqual(idfc.rule(id: "base-3x")?.pointsPer, 3)
        XCTAssertEqual(idfc.rule(id: "accelerated-10x")?.perINR, 200)
        let pinnacle = try XCTUnwrap(catalog.ruleSet(for: "indusind-pinnacle"))
        XCTAssertEqual(pinnacle.rule(id: "utilities")?.pointsPer, 0.7, "0.70 RP applies to the revised categories only")
        XCTAssertEqual(pinnacle.rule(for: CardSpendFacts(category: .shopping, channel: .online))?.id, "online")
        XCTAssertEqual(catalog.ruleSet(for: "kiwi-neon")?.milestones.map(\.period), [.cardYear, .cardYear, .cardYear],
                       "Kiwi's milestones run on the membership year")
        let diners = try XCTUnwrap(catalog.ruleSet(for: "hdfc-diners-privilege"))
        let swiggy = CardSpendFacts(merchantKey: "swiggy", category: .foodDelivery, channel: .online)
        XCTAssertEqual(diners.rules(for: swiggy).map(\.id), ["base", "swiggy-zomato-5x"], "5X is base 4 RP plus a capped extra 16 RP")
    }

    /// Amazon Pay ICICI pays nothing on international spend or on bills paid outside Amazon (from
    /// 11 Oct 2025), so the advisor must never rank it above zero for them.
    func testAmazonPayICICIEarnsNothingAbroadOrOnBillsOutsideAmazon() throws {
        let amazon = try XCTUnwrap(try CardRulesCatalog.bundled().ruleSet(for: "amazon-icici"))
        let p = CardFixtures.profile("amazon-icici", "amazon-icici", network: .visa)
        func advice(_ type: CardSpendType) -> CardOption? {
            CardAdvisor.advise(type, cards: [(p, amazon)], transactions: [], statements: [], today: "2026-11-15").ranked.first
        }
        XCTAssertEqual(advice(.international)?.valuePer100INR, 0)
        XCTAssertEqual(advice(.amazon)?.valuePer100INR, 5)
        for type in [CardSpendType.utilityBill, .airtelBill] {
            let best = try XCTUnwrap(advice(type))
            XCTAssertEqual(best.route, .amazonPay, "only a bill paid through Amazon Pay earns")
            XCTAssertEqual(best.valuePer100INR, 2)
        }
        for route in [CardPaidVia.cardDirect, .airtelThanks] {
            let rule = amazon.rule(for: CardSpendFacts(merchantKey: "airtel", category: .telecom, channel: .online, paidVia: route))
            XCTAssertEqual(rule?.rate, 0, "telecom outside Amazon via \(route)")
        }
    }

    func testAxisWorkedExampleWithTheBundledRules() throws {
        let axis = try XCTUnwrap(try CardRulesCatalog.bundled().ruleSet(for: "axis-airtel"))
        let p = CardFixtures.profile("axis", "axis-airtel", network: .mastercard, limit: 100_000, cycleEndDay: 11)
        let txns = [CardFixtures.txn("axis", "2026-09-15", 25_000),
                    CardFixtures.txn("axis", "2026-09-16", 2_500, merchant: "airtel", category: .telecom, paidVia: .airtelThanks),
                    CardFixtures.txn("axis", "2026-09-17", 4_000, category: .utilities, paidVia: .airtelThanks),
                    CardFixtures.txn("axis", "2026-09-18", 1_000, category: .utilities, paidVia: .cardDirect),
                    CardFixtures.txn("axis", "2026-09-19", 5_000, category: .rent)]
        let r = try XCTUnwrap(RewardsEngine.cycleRewards(profile: p, ruleSet: axis, transactions: txns, statements: [], today: "2026-09-20").first)
        XCTAssertEqual(r.expectedCashINR, 1_000)
        XCTAssertEqual(r.excludedSpendINR, 5_000)

        // Zomato earns base 1% on the statement and its value back in the partner wallet.
        let zomato = CardFixtures.txn("axis", "2026-09-19", 1_000, merchant: "zomato", category: .foodDelivery)
        let z = try XCTUnwrap(RewardsEngine.cycleRewards(profile: p, ruleSet: axis, transactions: [zomato], statements: [],
                                                         today: "2026-09-20").first)
        XCTAssertEqual(z.rules.first { $0.ruleId == "base" }?.capped, 10)
        XCTAssertEqual(z.rules.first { $0.ruleId == "partner-zomato-blinkit" }?.capped, 100)
        XCTAssertEqual(z.expectedOnStatement, 10)
        XCTAssertEqual(z.expectedCashINR, 110)
    }

    func testBundledKiwiCapAndExampleSeed() throws {
        let catalog = try CardRulesCatalog.bundled()
        let seed = try CardsSeed.bundledExample()
        XCTAssertFalse(seed.profiles.isEmpty)
        let ws = CardsWorkspace().seeded(with: seed)
        XCTAssertNoThrow(try CardsValidation.validate(ws))
        for p in seed.profiles {
            XCTAssertNotNil(catalog.ruleSet(for: p.productKey), p.productKey)
            XCTAssertTrue(p.last4.map { $0.hasPrefix("000") } ?? true, "example cards use obviously fake numbers")
        }
        XCTAssertTrue(ws.transactions.allSatisfy(\.isProvisional))
        let kiwi = try XCTUnwrap(ws.profile(id: "kiwi-neon"))
        let txn = CardFixtures.txn("kiwi-neon", "2026-11-01", 50_000, channel: .upiScan)
        let r = try XCTUnwrap(RewardsEngine.cycleRewards(profile: kiwi, ruleSet: try XCTUnwrap(catalog.ruleSet(for: "kiwi-neon")),
                                                         transactions: [txn], statements: [], today: "2026-11-02").first)
        XCTAssertEqual(r.expectedCashINR, 500, "2% of 50,000 is 1,000, capped at 1% of the 50,000 limit")
        let advice = CardAdvisor.adviseAll(workspace: ws, catalog: catalog, today: "2026-11-15")
        XCTAssertEqual(advice.first { $0.spendType == .amazon }?.best.first?.cardId, "amazon-icici")
        XCTAssertEqual(advice.first { $0.spendType == .upiScan }?.best.first?.cardId, "kiwi-neon")
        XCTAssertFalse(CardSchedule.reminders(ws, today: "2026-11-15").isEmpty)
    }

    func testValidationRejectsBrokenWorkspaces() {
        let good = CardProfile(id: "a", productKey: "axis-airtel", nickname: "A", last4: "1234", statementDay: 12)
        XCTAssertNoThrow(try CardsValidation.validate(CardsWorkspace(profiles: [good])))
        var bad = good; bad.last4 = "12a4"
        XCTAssertThrowsError(try CardsValidation.validate(CardsWorkspace(profiles: [bad])))
        bad = good; bad.statementDay = 32
        XCTAssertThrowsError(try CardsValidation.validate(CardsWorkspace(profiles: [bad])))
        bad = good; bad.id = "a/b"
        XCTAssertThrowsError(try CardsValidation.validate(CardsWorkspace(profiles: [bad])))
        let orphan = CardTransaction(id: "t", cardId: "missing", date: "2026-11-01", description: "", amountINR: 1)
        XCTAssertThrowsError(try CardsValidation.validate(CardsWorkspace(profiles: [good], transactions: [orphan])))
        let broken = CardRuleSet(productKey: "p", issuer: "", product: "", rewardCurrency: .cashback, earn: [
            CardEarnRule(id: "x", label: "x", rate: 0.1, caps: [CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "nope", multiple: 2)])])
        XCTAssertFalse(CardsValidation.ruleSetProblems(broken).isEmpty)
        XCTAssertThrowsError(try CardsValidation.validate(CardsWorkspace(profiles: [good]).approving(broken, on: "2026-11-15")))
    }

    /// A refresh proposal with a figure in the wrong unit would multiply rewards; each one is refused.
    func testRuleSetFiguresOutsideTheirUnitsAreProblems() throws {
        let fine = try XCTUnwrap(CardFixtures.axis.earn.first)
        func set(earn: [CardEarnRule] = [CardFixtures.axis.earn[0]], cardCaps: [CardCap] = [], milestones: [CardMilestone] = [],
                 fees: [CardFee] = [], pointValue: CardPointValue? = nil) -> CardRuleSet {
            CardRuleSet(productKey: "p", issuer: "", product: "", rewardCurrency: .cashback, pointValue: pointValue, earn: earn,
                        cardCaps: cardCaps, milestones: milestones, fees: fees)
        }
        func rule(_ change: (inout CardEarnRule) -> Void) -> CardRuleSet {
            var r = fine; change(&r); return set(earn: [r])
        }
        let milestone = CardMilestone(id: "m", label: "m", period: .year, thresholdINR: 100_000, reward: CardMilestoneReward(kind: .voucher))
        XCTAssertEqual(CardsValidation.ruleSetProblems(set()), [])
        XCTAssertEqual(CardsValidation.ruleSetProblems(rule { $0.rate = 1 }), [], "100% is the most a rate can be")
        XCTAssertEqual(CardsValidation.ruleSetProblems(rule { $0.rate = nil; $0.pointsPer = 0; $0.perINR = 100 }), [],
                       "zero points says the spend earns nothing")
        var m0 = milestone; m0.thresholdINR = 0
        var mStep = milestone; mStep.repeatEveryINR = 0
        let bad: [(String, CardRuleSet)] = [
            ("rate written as a percent", rule { $0.rate = 25 }),
            ("negative rate", rule { $0.rate = -0.01 }),
            ("points per rupee", rule { $0.rate = nil; $0.pointsPer = 400; $0.perINR = 200 }),
            ("perINR", rule { $0.rate = nil; $0.pointsPer = 4; $0.perINR = 0 }),
            ("huge perINR", rule { $0.rate = nil; $0.pointsPer = 4; $0.perINR = 1e9 }),
            ("cap multiple", rule { $0.caps = [CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "base", multiple: 25)] }),
            ("zero cap multiple", rule { $0.caps = [CardCap(period: .cycle, kind: .multipleOfRule, ruleId: "base", multiple: 0)] }),
            ("cap percent", set(cardCaps: [CardCap(period: .month, kind: .percentOfLimit, percent: 150)])),
            ("negative cap", rule { $0.caps = [CardCap(period: .cycle, kind: .absolute, amountINR: -1)] }),
            ("fee percent", set(fees: [CardFee(id: "f", label: "f", percent: 101)])),
            ("milestone threshold", set(milestones: [m0])),
            ("milestone repeat", set(milestones: [mStep])),
            ("point value", set(pointValue: CardPointValue(cashINR: 25))),
        ]
        for (what, rules) in bad {
            XCTAssertFalse(CardsValidation.ruleSetProblems(rules).isEmpty, what)
        }
    }
}
