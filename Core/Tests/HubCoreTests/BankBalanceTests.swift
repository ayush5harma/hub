import XCTest
@testable import HubCore

/// Cash in the bank is stored once, `financeWorkspace.bankCash` with `asOf`. The forecast's starting
/// balance is that figure, and a plan saved while the forecast kept its own copy still opens showing
/// the figure the forecast was using, dated as it was.
final class BankBalanceTests: XCTestCase {
    func testTheForecastStartsFromTheOneBankBalance() {
        var finance = FinanceWorkspace()
        finance.bankCash = 400_000
        finance.asOf = "2027-01-04"
        finance.sourceNote = "From the bank app"
        finance.roadmap = FinanceRoadmap()

        XCTAssertEqual(finance.roadmap?.openingBalance,
                       RoadmapBalance(amount: 400_000, asOf: "2027-01-04", source: "From the bank app"))
        finance.bankCash = 350_000
        XCTAssertEqual(finance.roadmap?.openingBalance?.amount, 350_000)
    }

    func testSettingTheForecastsBalanceWritesTheBankBalance() {
        var finance = FinanceWorkspace()
        var roadmap = FinanceRoadmap()
        roadmap.openingBalance = RoadmapBalance(amount: 250_000, asOf: "2027-01-10", source: "Typed in")
        finance.roadmap = roadmap

        XCTAssertEqual(finance.bankCash, 250_000)
        XCTAssertEqual(finance.asOf, "2027-01-10")
        XCTAssertEqual(finance.roadmap?.openingBalance?.source, "Typed in")
    }

    func testAForecastSavedBackUnchangedRestampsNothing() {
        var finance = FinanceWorkspace()
        finance.bankCash = 400_000
        finance.asOf = "2027-01-04"
        finance.cardDues = 0
        finance.roadmap = FinanceRoadmap()
        finance.setBankBalance(300_000, asOf: "2027-02-01")
        let before = finance

        var roadmap = finance.roadmap ?? FinanceRoadmap()
        roadmap.reserveFloor = 50_000
        finance.roadmap = roadmap

        XCTAssertEqual(finance.bankCash, before.bankCash)
        XCTAssertEqual(finance.asOf, before.asOf)
        XCTAssertEqual(finance.cardsSettledThrough, "2027-01-04")
    }

    func testNoDayMeansNoStartingBalance() {
        var finance = FinanceWorkspace()
        finance.bankCash = 400_000
        finance.roadmap = FinanceRoadmap()
        XCTAssertNil(finance.roadmap?.openingBalance, "an amount with no day is not dated today")
    }

    func testTheSavedPlanHoldsNoSecondCopy() throws {
        var plan = PlanData()
        var roadmap = FinanceRoadmap()
        roadmap.openingBalance = RoadmapBalance(amount: 250_000, asOf: "2027-01-10")
        var finance = FinanceWorkspace()
        finance.roadmap = roadmap
        plan.financeWorkspace = finance

        let saved = try object(plan)
        let money = try XCTUnwrap(saved["financeWorkspace"] as? [String: Any])
        XCTAssertEqual(money["bankCash"] as? Double, 250_000)
        XCTAssertNil((money["roadmap"] as? [String: Any])?["openingBalance"])
        XCTAssertEqual(try JSONDecoder().decode(PlanData.self, from: JSONEncoder().encode(plan)).financeWorkspace, finance)
    }

    func testAnOlderPlanKeepsTheFigureTheForecastWasUsing() throws {
        let reading = try PlanData.read(older(bankCash: 900_000, asOf: "2027-01-20",
                                              opening: (400_000, "2027-01-04", "Typed in")))
        let finance = try XCTUnwrap(reading.plan.financeWorkspace)

        XCTAssertEqual(finance.bankCash, 400_000)
        XCTAssertEqual(finance.asOf, "2027-01-04", "the old amount keeps its own day")
        XCTAssertEqual(finance.roadmap?.openingBalance,
                       RoadmapBalance(amount: 400_000, asOf: "2027-01-04", source: "Typed in"))
        XCTAssertTrue(reading.replaced.contains("financeWorkspace.bankCash"), "so a copy of the old file is kept")
    }

    func testAnOlderPlanWithTheSameFigureTwiceLosesNothing() throws {
        let reading = try PlanData.read(older(bankCash: 400_000, asOf: "2027-01-04",
                                              opening: (400_000, "2027-01-04", "Typed in")))
        XCTAssertEqual(reading.plan.financeWorkspace?.bankCash, 400_000)
        XCTAssertEqual(reading.replaced, [])
    }

    func testAnOlderPlanWithOnlyAForecastBalance() throws {
        let reading = try PlanData.read(older(bankCash: nil, asOf: "", opening: (400_000, "2027-01-04", "")))
        XCTAssertEqual(reading.plan.financeWorkspace?.bankCash, 400_000)
        XCTAssertEqual(reading.plan.financeWorkspace?.asOf, "2027-01-04")
        XCTAssertEqual(reading.replaced, [])
    }

    func testAnOlderPlanKeepsTheDayItsCardDuesWereRead() throws {
        let reading = try PlanData.read(older(bankCash: 900_000, asOf: "2027-01-20", cardDues: 0,
                                              opening: (400_000, "2027-01-04", "Typed in")))
        XCTAssertEqual(reading.plan.financeWorkspace?.cardsSettledThrough, "2027-01-20")
    }

    func testAVersionOnePlanIsUpgradedTheSameWay() throws {
        let reading = try PlanData.read(older(version: 1, bankCash: 900_000, asOf: "2027-01-20",
                                              opening: (400_000, "2027-01-04", "Typed in")))
        XCTAssertEqual(reading.upgradedFrom, 1)
        XCTAssertEqual(reading.plan.financeWorkspace?.bankCash, 400_000)
    }

    func testCardDuesKeepTheirDayWhenOnlyTheBalanceMoves() {
        var finance = FinanceWorkspace()
        finance.asOf = "2027-01-04"
        finance.cardDues = 0
        finance.setBankBalance(300_000, asOf: "2027-02-01")

        XCTAssertEqual(finance.cardsSettledThrough, "2027-01-04")
        finance.setBankBalance(310_000, asOf: "2027-02-02")
        XCTAssertEqual(finance.cardsSettledThrough, "2027-01-04")
        finance.cardDues = 500
        XCTAssertNil(finance.cardDuesAsOf, "new dues are dated with the snapshot again")
    }

    func testAnOverdrawnBalanceIsAccepted() throws {
        var finance = FinanceWorkspace()
        finance.bankCash = -5_000
        finance.asOf = "2027-01-04"
        XCTAssertNoThrow(try HubValidation.validate(finance))
    }

    func testThePurchaseToolReadsTheSameBalance() {
        var plan = PlanData()
        plan.inputs.bankCash = 100
        XCTAssertEqual(plan.purchaseInputs.bankCash, 100, "no bank balance saved: the tool keeps its own figure")
        var finance = FinanceWorkspace()
        finance.bankCash = 400_000
        plan.financeWorkspace = finance
        XCTAssertEqual(plan.purchaseInputs.bankCash, 400_000)
    }

    /// The finance record writes its own coding keys, so a field added without one is silently lost.
    func testEveryStoredFinanceFieldIsSaved() {
        let stored = Mirror(reflecting: FinanceWorkspace()).children.compactMap(\.label)
            .map { $0 == "savedRoadmap" ? "roadmap" : $0 }
        XCTAssertEqual(stored.sorted(), FinanceWorkspace.CodingKeys.allCases.map(\.stringValue).sorted())
    }

    private func object(_ plan: PlanData) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any])
    }

    /// A plan as builds before the single balance wrote it.
    private func older(version: Int = 2, bankCash: Double?, asOf: String, cardDues: Double? = nil,
                       opening: (Double, String, String)) throws -> Data {
        var plan = PlanData()
        plan.financeWorkspace = FinanceWorkspace()
        plan.financeWorkspace?.roadmap = FinanceRoadmap()
        var root = try object(plan)
        var money = try XCTUnwrap(root["financeWorkspace"] as? [String: Any])
        var roadmap = try XCTUnwrap(money["roadmap"] as? [String: Any])
        roadmap["openingBalance"] = ["amount": opening.0, "asOf": opening.1, "source": opening.2]
        money["roadmap"] = roadmap
        money["bankCash"] = bankCash
        money["asOf"] = asOf
        money["cardDues"] = cardDues
        root["financeWorkspace"] = money
        root["schemaVersion"] = version
        return try JSONSerialization.data(withJSONObject: root)
    }
}
