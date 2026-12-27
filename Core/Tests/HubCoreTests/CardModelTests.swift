import Foundation
import XCTest
@testable import HubCore

final class CardModelTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testUnknownEnumStringsFallBack() throws {
        XCTAssertEqual(try decode([CardCategory].self, #"["food-delivery","crypto"]"#), [.foodDelivery, .other])
        XCTAssertEqual(try decode([CardChannel].self, #"["upi-scan","telepathy"]"#), [.upiScan, .unknown])
        XCTAssertEqual(try decode([CardPaidVia].self, #"["airtel-thanks","phonepe"]"#), [.airtelThanks, .unknown])
        XCTAssertEqual(try decode([CardNetwork].self, #"["rupay","discover"]"#), [.rupay, .unknown])
        XCTAssertEqual(try decode([CardSpendType].self, #"["upi-scan","lottery"]"#), [.upiScan, .unknown])
        XCTAssertEqual(try decode(CardRuleStatus.self, #""guessed""#), .stale)
    }

    func testRuleSetDecodesWithMissingFieldsAndKeepsUnknownAsNil() throws {
        let json = #"""
        {"productKey":"x","rewardCurrency":"points","network":"zeta","status":"new",
         "earn":[{"id":"base","match":{"categories":["shopping","moon"]},"caps":[{"period":"fortnight","kind":"weird"}]}],
         "milestones":[{"id":"m","thresholdINR":100000,"reward":{"kind":"gold"}}]}
        """#
        let set = try decode(CardRuleSet.self, json)
        XCTAssertEqual(set.network, .unknown)
        XCTAssertEqual(set.status, .stale)
        XCTAssertNil(set.pointValue)
        XCTAssertEqual(set.earn[0].label, "base")
        XCTAssertNil(set.earn[0].rate)
        XCTAssertFalse(set.earn[0].isRateKnown)
        XCTAssertTrue(set.earn[0].countsTowardBase)
        XCTAssertEqual(set.earn[0].match.categories, [.shopping, .other])
        XCTAssertEqual(set.earn[0].caps[0].period, .unknown)
        XCTAssertEqual(set.earn[0].caps[0].kind, .unknown)
        XCTAssertEqual(set.milestones[0].period, .unknown)
        XCTAssertEqual(set.milestones[0].reward.kind, .other)
        XCTAssertNil(set.creditLagDays)
    }

    func testRuleSelectionPrefersPriorityThenSpecificityAndHonoursExclusions() {
        let set = CardRuleSet(productKey: "p", issuer: "", product: "", rewardCurrency: .cashback, earn: [
            CardEarnRule(id: "base", label: "Base", isBase: true, rate: 0.01),
            CardEarnRule(id: "telecom-zero", label: "Telecom", priority: 5, match: CardMatch(categories: [.telecom]), rate: 0),
            CardEarnRule(id: "airtel", label: "Airtel", priority: 10,
                         match: CardMatch(merchants: ["Airtel"], categories: [.telecom], paidVia: [.airtelThanks]), rate: 0.25),
            CardEarnRule(id: "tie-a", label: "A", priority: 1, match: CardMatch(categories: [.dining]), rate: 0.02),
            CardEarnRule(id: "tie-b", label: "B", priority: 1, match: CardMatch(categories: [.dining], channels: [.pos]), rate: 0.03),
        ], exclusions: [.fuel])
        XCTAssertEqual(set.rule(for: CardSpendFacts(merchantKey: "airtel", category: .telecom, paidVia: .airtelThanks))?.id, "airtel")
        XCTAssertEqual(set.rule(for: CardSpendFacts(merchantKey: "airtel", category: .telecom))?.id, "telecom-zero")
        XCTAssertEqual(set.rule(for: CardSpendFacts(category: .dining, channel: .pos))?.id, "tie-b")
        XCTAssertEqual(set.rule(for: CardSpendFacts(category: .dining, channel: .online))?.id, "tie-a")
        XCTAssertNil(set.rule(for: CardSpendFacts(category: .fuel)))
        XCTAssertEqual(set.rule(for: CardSpendFacts(category: .other))?.id, "base")
    }

    func testWorkspaceRoundTripsAndOldTransactionsDefaultToStatementProvenance() throws {
        let json = #"""
        {"profiles":[{"id":"c1","productKey":"axis-airtel","network":"mastercard"}],
         "transactions":[{"id":"t","cardId":"c1","date":"2026-10-01","amountINR":10,"statementId":"s"}]}
        """#
        let ws = try decode(CardsWorkspace.self, json)
        XCTAssertEqual(ws.schemaVersion, 1)
        XCTAssertEqual(ws.profiles[0].nickname, "c1")
        XCTAssertTrue(ws.profiles[0].active)
        XCTAssertFalse(ws.profiles[0].hasStoredPassword)
        XCTAssertNil(ws.profiles[0].creditLimitINR)
        XCTAssertEqual(ws.transactions[0].provenance, .statement)
        XCTAssertFalse(ws.transactions[0].isProvisional)
        let again = try JSONDecoder().decode(CardsWorkspace.self, from: try JSONEncoder().encode(ws))
        XCTAssertEqual(again, ws)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(ws.profiles[0])) as? [String: Any]).keys
        XCTAssertEqual(keys.filter { $0.lowercased().contains("password") }, ["hasStoredPassword"])
    }

    func testOverridesKeepFiveVersionsAndUndoFallsBackToCatalog() {
        let catalog = CardRulesCatalog(ruleSets: [CardRuleSet(productKey: "p", issuer: "", product: "catalog", rewardCurrency: .points)])
        var ws = CardsWorkspace()
        for n in 1...7 {
            ws = ws.approving(CardRuleSet(productKey: "p", issuer: "", product: "v\(n)", rewardCurrency: .points), on: "2026-11-1\(n % 10)")
        }
        XCTAssertEqual(ws.ruleSet(for: "p", catalog: catalog)?.product, "v7")
        XCTAssertEqual(ws.ruleOverrides[0].history.map(\.product), ["v6", "v5", "v4", "v3", "v2"])
        for _ in 0..<5 { ws = ws.undoingOverride(for: "p") }
        XCTAssertEqual(ws.ruleSet(for: "p", catalog: catalog)?.product, "v2")
        ws = ws.undoingOverride(for: "p")
        XCTAssertEqual(ws.ruleSet(for: "p", catalog: catalog)?.product, "catalog")
    }

    /// A version set aside for failing a check stays only until the owner approves a newer one for the
    /// product (or dismisses it): its warning used to stay on the card for good.
    func testApprovingANewerVersionDropsTheProductsSetAsideOnes() {
        func rules(_ product: String, _ name: String) -> CardRuleSet {
            CardRuleSet(productKey: product, issuer: "", product: name, rewardCurrency: .points)
        }
        let aside = CardRuleOverride(productKey: "p", current: rules("p", "old"), approvedOn: "2026-10-01")
        let undated = CardRuleOverride(productKey: "p", current: rules("p", "older"), approvedOn: "")
        let other = CardRuleOverride(productKey: "q", current: rules("q", "other"), approvedOn: "2026-10-01")
        let ws = CardsWorkspace(quarantinedOverrides: [aside, other, undated])

        let approved = ws.approving(rules("p", "new"), on: "2026-11-15")
        XCTAssertEqual(approved.quarantinedOverrides, [other], "both of p's, and only p's")
        XCTAssertEqual(approved.ruleSet(for: "p", catalog: CardRulesCatalog(ruleSets: []))?.product, "new")
        // Approving again with nothing set aside changes nothing else.
        XCTAssertEqual(approved.approving(rules("p", "newer"), on: "2026-11-16").quarantinedOverrides, [other])

        // Dismissing a warning drops that one version only.
        XCTAssertEqual(ws.droppingQuarantined(aside).quarantinedOverrides, [other, undated])
        XCTAssertEqual(ws.droppingQuarantined(aside).droppingQuarantined(undated).droppingQuarantined(other).quarantinedOverrides, [])
        XCTAssertEqual(ws.droppingQuarantined(CardRuleOverride(productKey: "z", current: rules("z", "x"), approvedOn: "")), ws)
    }

    func testUndoRestoresTheApprovalDateOfTheVersionItBringsBack() throws {
        func rules(_ name: String) -> CardRuleSet { CardRuleSet(productKey: "p", issuer: "", product: name, rewardCurrency: .points) }
        var ws = CardsWorkspace().approving(rules("v1"), on: "2026-09-01").approving(rules("v2"), on: "2026-10-01")
            .approving(rules("v3"), on: "2026-11-01")
        XCTAssertEqual(ws.ruleOverrides[0].approvedOn, "2026-11-01")
        ws = ws.undoingOverride(for: "p")
        XCTAssertEqual(ws.ruleOverrides[0].current.product, "v2")
        XCTAssertEqual(ws.ruleOverrides[0].approvedOn, "2026-10-01", "not v3's date")
        ws = ws.undoingOverride(for: "p")
        XCTAssertEqual(ws.ruleOverrides[0].approvedOn, "2026-09-01")

        // A file saved before the dates were kept: its history has no dates, which stay unknown.
        let legacy = try JSONDecoder().decode(CardRuleOverride.self, from: Data(#"""
            {"productKey":"p","approvedOn":"2026-11-01","current":{"productKey":"p","product":"v3"},
             "history":[{"productKey":"p","product":"v2"}]}
            """#.utf8))
        XCTAssertEqual(legacy.historyApprovedOn, [])
        var old = CardsWorkspace(ruleOverrides: [legacy]).approving(rules("v4"), on: "2026-11-15")
        XCTAssertEqual(old.ruleOverrides[0].historyApprovedOn, ["2026-11-01"])
        old = old.undoingOverride(for: "p")
        XCTAssertEqual(old.ruleOverrides[0].approvedOn, "2026-11-01")
        old = old.undoingOverride(for: "p")
        XCTAssertEqual(old.ruleOverrides[0].current.product, "v2")
        XCTAssertEqual(old.ruleOverrides[0].approvedOn, "", "not known, never another version's date")
    }

    func testSeedOnlyAddsMissingDataAndMarksTransactionsManual() {
        var ws = CardsWorkspace(profiles: [CardProfile(id: "a", productKey: "axis-airtel", nickname: "Mine", creditLimitINR: 1)],
                                maskTerms: ["Jane Doe"])
        let seed = CardsSeed(profiles: [CardProfile(id: "a", productKey: "axis-airtel", nickname: "Seed", creditLimitINR: 2),
                                        CardProfile(id: "b", productKey: "kiwi-neon", nickname: "Kiwi")],
                             maskTerms: ["JANE DOE", "1 Test Street"],
                             transactions: [CardTransaction(id: "m1", cardId: "a", date: "2026-11-01", description: "x", amountINR: 5,
                                                            statementId: "bogus")])
        ws = ws.seeded(with: seed)
        XCTAssertEqual(ws.profiles.map(\.nickname), ["Mine", "Kiwi"])
        XCTAssertEqual(ws.profiles[0].creditLimitINR, 1)
        XCTAssertEqual(ws.maskTerms, ["Jane Doe", "1 Test Street"])
        XCTAssertEqual(ws.transactions[0].provenance, .manual)
        XCTAssertNil(ws.transactions[0].statementId)
        XCTAssertEqual(ws.seeded(with: seed), ws)
    }

    func testAMalformedProposedRuleSetFailsOnlyItsOwnCard() throws {
        let json = #"{"cards":[{"cardKey":"a","status":"verified","ruleSet":{"productKey":"a","earn":"not a list"}},{"cardKey":"b","status":"verified","ruleSet":{"productKey":"b","rewardCurrency":"cashback"}}]}"#
        let r = try decode(TermsResult.self, json)
        XCTAssertEqual(r.cards.map(\.cardKey), ["a", "b"])
        XCTAssertEqual(r.cards[0].status, .failed)
        XCTAssertNil(r.cards[0].ruleSet)
        XCTAssertEqual(r.cards[0].notes.count, 1)
        XCTAssertEqual(r.cards[1].status, .verified)
        XCTAssertEqual(r.cards[1].ruleSet?.productKey, "b")
    }

    func testTermsResultDropsRuleSetOfFailedCard() throws {
        let json = #"{"cards":[{"cardKey":"a","status":"failed","ruleSet":{"productKey":"a","rewardCurrency":"points"}},{"cardKey":"b","status":"verified","sources":[{"url":"https://x","ok":true,"fetchedVia":"pigeon"}],"ruleSet":{"productKey":"b","rewardCurrency":"cashback"}}]}"#
        let r = try decode(TermsResult.self, json)
        XCTAssertNil(r.cards[0].ruleSet)
        XCTAssertEqual(r.cards[1].ruleSet?.rewardCurrency, .cashback)
        XCTAssertEqual(r.cards[1].sources[0].fetchedVia, .unknown)
    }
}
