import Foundation
import Testing
@testable import HubCore

/// Adding, editing and researching move-in items: fictional items, sellers and prices only.
@Suite("Move-in edits and research")
struct MoveInEditTests {
    private func plan(_ moveIn: MoveInPlan) -> PlanData {
        var plan = PlanData()
        plan.moveIn = moveIn
        return plan
    }

    // MARK: Decoding

    @Test("an item without needs or research, and an option without source, decode to nil and encode without the keys")
    func olderItemsStayReadable() throws {
        let json = #"{"month":"2027-03","items":[{"id":"a","category":"Chimney","title":"Chimney","options":[{"id":"o","name":"X"}]}]}"#
        let decoded = try JSONDecoder().decode(MoveInPlan.self, from: Data(json.utf8))
        #expect(decoded.items[0].needs == nil)
        #expect(decoded.items[0].research == nil)
        #expect(decoded.items[0].options[0].source == nil)
        let bytes = try JSONEncoder().encode(decoded)
        let text = try #require(String(data: bytes, encoding: .utf8))
        #expect(!text.contains("needs") && !text.contains("research") && !text.contains("source"))
    }

    @Test("a research record round-trips; an unknown state reads as pending and missing failures as zero")
    func researchDecodes() throws {
        let json = #"{"id":"a","category":"Sofa","title":"Sofa","needs":"Fits a 2.4 m wall","research":{"state":"thinking","source":"hub","on":"2026-11-20","note":"Example"}}"#
        let item = try JSONDecoder().decode(MoveInItem.self, from: Data(json.utf8))
        #expect(item.needs == "Fits a 2.4 m wall")
        let research = try #require(item.research)
        #expect(research.state == .pending)
        #expect(research.source == "hub")
        #expect(research.on == "2026-11-20")
        #expect(research.failures == 0)
        let again = try JSONDecoder().decode(MoveInItem.self, from: JSONEncoder().encode(item))
        #expect(again == item)
    }

    // MARK: Adding

    @Test("adding gives a stable id from the name and suffix, status to research, research pending")
    func adding() throws {
        let start = MoveInTests.sample()
        let (next, id) = try #require(start.addingItem(name: "  Bedside lamp ", category: "Lighting", budgetINR: 2_500,
                                                       needs: " Warm light, fits a 40 cm table ", suffix: "x7q2"))
        #expect(id == "mi-bedside-lamp-x7q2")
        let item = try #require(next.item(id))
        #expect(item.title == "Bedside lamp")
        #expect(item.category == "Lighting")
        #expect(item.budgetINR == 2_500)
        #expect(item.needs == "Warm light, fits a 40 cm table")
        #expect(item.status == .toResearch)
        #expect(item.options.isEmpty)
        #expect(item.research == MoveInResearch(state: .pending))
        #expect(next.items.count == start.items.count + 1)
        #expect(next.items.last?.id == id, "a new item goes to the end of the list")
        try PlanValidation.validate(plan(next))
    }

    @Test("adding to an existing category takes its spelling; no category reads Other; empty needs is nil")
    func addingCategory() throws {
        let start = MoveInTests.sample()
        let (next, id) = try #require(start.addingItem(name: "Spare geyser", category: " GEYSER ", budgetINR: nil, needs: "  ",
                                                       suffix: "a1b2"))
        #expect(next.item(id)?.category == "Geyser")
        #expect(next.item(id)?.needs == nil)
        #expect(next.groups.count == start.groups.count, "it joins the Geyser group")
        let (other, otherID) = try #require(start.addingItem(name: "Doormat", category: "  ", budgetINR: nil, needs: nil, suffix: "zz99"))
        #expect(other.item(otherID)?.category == "Other")
    }

    @Test("a taken id is numbered; a blank name or a bad budget adds nothing")
    func addingRefusals() throws {
        let start = MoveInTests.sample()
        let (once, first) = try #require(start.addingItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil, suffix: "aaaa"))
        let (twice, second) = try #require(once.addingItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil, suffix: "aaaa"))
        #expect(first == "mi-lamp-aaaa")
        #expect(second == "mi-lamp-aaaa-2")
        try PlanValidation.validate(plan(twice))
        #expect(start.addingItem(name: "   ", category: "Lighting", budgetINR: nil, needs: nil) == nil)
        #expect(start.addingItem(name: "Lamp", category: "Lighting", budgetINR: -1, needs: nil) == nil)
        #expect(start.addingItem(name: "Lamp", category: "Lighting", budgetINR: .nan, needs: nil) == nil)
    }

    @Test("a name of symbols only still gets an id; long text is cut to the limits")
    func addingOddNames() throws {
        let start = MoveInTests.sample()
        let (next, id) = try #require(start.addingItem(name: "🛋️ !!", category: "Sofa", budgetINR: nil,
                                                       needs: String(repeating: "n", count: 900), suffix: "q1w2"))
        #expect(id == "mi-item-q1w2")
        #expect((next.item(id)?.needs?.count ?? 0) <= MoveInPlan.needsLimit)
        let long = String(repeating: "Lamp ", count: 60)
        let (cut, cutID) = try #require(start.addingItem(name: long, category: long, budgetINR: nil, needs: nil, suffix: "r2d2"))
        #expect((cut.item(cutID)?.title.count ?? 0) <= MoveInPlan.nameLimit)
        #expect((cut.item(cutID)?.category.count ?? 0) <= MoveInPlan.categoryLimit)
        #expect(cutID.count <= 60)
        try PlanValidation.validate(plan(cut))
    }

    @Test("the random suffix is four lowercase letters or digits")
    func randomSuffix() {
        let suffix = MoveInPlan.randomSuffix()
        #expect(suffix.count == 4)
        #expect(suffix.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) })
    }

    // MARK: Editing and removing

    @Test("updating changes name, category, budget and needs; a blank name, bad budget or unknown id changes nothing")
    func updating() throws {
        let start = MoveInTests.sample()
        let next = start.updatingItem(itemID: "sofa", name: " Corner sofa ", category: "Living room", budgetINR: 45_000,
                                      needs: "L-shape, 2.6 m")
        let sofa = try #require(next.item("sofa"))
        #expect(sofa.title == "Corner sofa")
        #expect(sofa.category == "Living room")
        #expect(sofa.budgetINR == 45_000)
        #expect(sofa.needs == "L-shape, 2.6 m")
        let cleared = next.updatingItem(itemID: "sofa", name: "Corner sofa", category: "Living room", budgetINR: nil, needs: "")
        #expect(cleared.item("sofa")?.budgetINR == nil)
        #expect(cleared.item("sofa")?.needs == nil)
        #expect(start.updatingItem(itemID: "sofa", name: " ", category: "Sofa", budgetINR: nil, needs: nil) == start)
        #expect(start.updatingItem(itemID: "sofa", name: "Sofa", category: "Sofa", budgetINR: -3, needs: nil) == start)
        #expect(start.updatingItem(itemID: "missing", name: "Sofa", category: "Sofa", budgetINR: nil, needs: nil) == start)
    }

    @Test("removing drops only that item; an unknown id changes nothing")
    func removing() {
        let start = MoveInTests.sample()
        let next = start.removingItem(itemID: "sofa")
        #expect(next.item("sofa") == nil)
        #expect(next.items.count == start.items.count - 1)
        #expect(start.removingItem(itemID: "missing") == start)
    }

    // MARK: Options and research

    @Test("setting options replaces them, keeps a pick still present, clears one that is gone, and records research")
    func settingOptions() throws {
        let start = MoveInTests.sample()
        let research = MoveInResearch(state: .checked, source: "hub", on: "2026-11-20", note: "Example pick")
        let kept = start.settingOptions(itemID: "geyser", options: [
            MoveInOption(id: "g-a", name: "Example Heater 15", priceINR: 11_000, verified: true, source: "hub"),
        ], research: research)
        #expect(kept.item("geyser")?.chosenOptionID == "g-a")
        #expect(kept.item("geyser")?.research == research)
        let gone = start.settingOptions(itemID: "geyser", options: [
            MoveInOption(id: "g-z", name: "Other", priceINR: 9_000),
        ], research: research)
        #expect(gone.item("geyser")?.chosenOptionID == nil)
        #expect(gone.item("geyser")?.options.map(\.id) == ["g-z"])
        try PlanValidation.validate(plan(gone))
        #expect(start.settingOptions(itemID: "missing", options: [], research: research) == start)
    }

    @Test("setting research changes only the record")
    func settingResearch() {
        let start = MoveInTests.sample()
        let next = start.settingResearch(itemID: "sofa", MoveInResearch(state: .researching, source: "hub", on: "2026-11-20"))
        #expect(next.item("sofa")?.research?.state == .researching)
        #expect(next.item("sofa")?.options == start.item("sofa")?.options)
    }

    @Test("the sweep picks pending and, with the hub, Apple's suggestions; failures back off; researching is never picked")
    func sweep() throws {
        var moveIn = MoveInTests.sample()
        func with(_ id: String, _ research: MoveInResearch?, status: MoveInStatus = .toResearch) -> MoveInItem {
            MoveInItem(id: id, category: "Lighting", title: id, status: status, research: research)
        }
        moveIn.items += [
            with("pending", MoveInResearch(state: .pending)),
            with("stale", MoveInResearch(state: .researching, source: "hub", on: "2026-11-20")),
            with("apple", MoveInResearch(state: .suggested, source: "privateCloud", on: "2026-11-19")),
            with("checked", MoveInResearch(state: .checked, source: "hub", on: "2026-11-19")),
            with("failed-yesterday", MoveInResearch(state: .failed, on: "2026-11-19", note: "x", failures: 1)),
            with("failed-today", MoveInResearch(state: .failed, on: "2026-11-20", note: "x", failures: 1)),
            with("failed-out", MoveInResearch(state: .failed, on: "2026-11-01", note: "x", failures: MoveInResearch.maxAutomaticFailures)),
            with("bought", MoveInResearch(state: .pending), status: .bought),
        ]
        try PlanValidation.validate(plan(moveIn))
        #expect(moveIn.itemsNeedingResearch(hubRunsShopping: false, today: "2026-11-20")
                == ["pending", "failed-yesterday"],
                "items without a record (the owner's own list) are never researched on their own")
        #expect(moveIn.itemsNeedingResearch(hubRunsShopping: true, today: "2026-11-20")
                == ["pending", "apple", "failed-yesterday"])
        #expect(moveIn.itemsNeedingResearch(hubRunsShopping: true, today: "2026-11-20", hubJustConnected: true)
                == ["pending", "apple", "failed-yesterday", "failed-today"])
    }

    @Test("research an earlier launch left running becomes a failure with a reason; the live run is kept")
    func interruptedResearch() throws {
        var moveIn = MoveInTests.sample()
        func with(_ id: String, _ research: MoveInResearch?) -> MoveInItem {
            MoveInItem(id: id, category: "Lighting", title: id, research: research)
        }
        moveIn.items += [
            with("stale", MoveInResearch(state: .researching, source: "hub", on: "2026-11-18", failures: 1)),
            with("live", MoveInResearch(state: .researching, source: "hub", on: "2026-11-20")),
            with("pending", MoveInResearch(state: .pending)),
        ]
        let next = moveIn.failingInterruptedResearch(except: "live", today: "2026-11-20", note: "Closed mid-run.")
        #expect(next.item("stale")?.research == MoveInResearch(state: .failed, source: "hub", on: "2026-11-20",
                                                               note: "Closed mid-run.", failures: 2))
        #expect(next.item("live")?.research == moveIn.item("live")?.research)
        #expect(next.item("pending")?.research == moveIn.item("pending")?.research)
        try PlanValidation.validate(plan(next))
        #expect(next.itemsNeedingResearch(hubRunsShopping: true, today: "2026-11-20") == ["pending"],
                "not again the same day")
        #expect(next.itemsNeedingResearch(hubRunsShopping: true, today: "2026-11-21") == ["stale", "pending"])
        var outOfTries = next
        outOfTries = outOfTries.settingResearch(itemID: "stale", MoveInResearch(state: .researching, failures: MoveInResearch.maxAutomaticFailures - 1))
            .failingInterruptedResearch(except: nil, today: "2026-11-21", note: "Closed mid-run.")
        #expect(!outOfTries.itemsNeedingResearch(hubRunsShopping: true, today: "2026-11-30").contains("stale"),
                "after the last automatic try it waits for Research Again")
    }

    @Test("bad research data is refused", arguments: ["on", "failures", "source", "option-source", "needs", "note"])
    func refused(_ case: String) {
        var moveIn = MoveInTests.sample()
        moveIn.items[1].research = MoveInResearch(state: .checked, source: "hub", on: "2026-11-20")
        switch `case` {
        case "on": moveIn.items[1].research?.on = "2026-02-30"
        case "failures": moveIn.items[1].research?.failures = -1
        case "source": moveIn.items[1].research?.source = "not a provider!"
        case "option-source": moveIn.items[0].options[0].source = ""
        case "needs": moveIn.items[1].needs = String(repeating: "n", count: MoveInPlan.needsLimit + 1)
        default: moveIn.items[1].research?.note = String(repeating: "n", count: MoveInResearch.noteLimit + 1)
        }
        #expect(throws: FinanceError.self) { try PlanValidation.validate(plan(moveIn)) }
    }

    @Test("the fictional demo seed validates and carries one added item in each research state")
    func demoSeed() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Hub/Resources/DemoRichPlan.json")
        let plan = try PlanData.read(Data(contentsOf: url)).plan
        try PlanValidation.validate(plan)
        let states = try #require(plan.moveIn).items.compactMap(\.research?.state)
        #expect(states.sorted { $0.rawValue < $1.rawValue } == MoveInResearchState.allCases.sorted { $0.rawValue < $1.rawValue })
    }

    // MARK: One-item job

    @Test("one item's job input carries its category and a constraints line from name, budget and needs")
    func oneItemInput() throws {
        var moveIn = MoveInTests.sample()
        moveIn.items[1].needs = "Fits a 2.4 m wall"
        moveIn.items[1].budgetINR = 40_000
        let input = try #require(MoveInRefresh.input(forItem: "sofa", in: moveIn))
        #expect(input.city == "Example City")
        #expect(input.month == "2027-03")
        #expect(input.prompt == "Find current prices.")
        #expect(input.categories == [.init(category: "Sofa", constraints: "Three-seat sofa (budget INR 40000; Fits a 2.4 m wall)")])
        #expect(MoveInRefresh.input(forItem: "missing", in: moveIn) == nil)

        moveIn.items[1].category = " "
        moveIn.items[1].needs = String(repeating: "n", count: 500)
        let other = try #require(MoveInRefresh.input(forItem: "sofa", in: moveIn))
        #expect(other.categories[0].category == "Other")
        #expect(other.categories[0].constraints.count <= 300)
    }

    @Test("a one-item answer becomes the item's options, stamped and marked as the hub's, with its recommendation")
    func researchedOptions() throws {
        let item = MoveInItem(id: "mi-lamp-aaaa", category: "Lighting", title: "Lamp", options: [
            MoveInOption(id: "mi-lamp-aaaa-apple-value", name: "Example Lamp", priceINR: 900, saleNote: "Apple suggestion",
                         verified: false, source: "privateCloud"),
        ])
        let response = MoveInRefreshResponse(checkedOn: "2026-11-21", categories: [
            .init(category: "lighting", options: [
                .init(name: "Example Lamp", priceINR: 1_100, seller: "Example Mart", url: "https://example.com/lamp", verified: true),
                .init(name: "Sample Glow", priceINR: 2_400, url: "http://example.com/glow", verified: false),
                .init(name: " ", priceINR: 1),
            ], recommendation: " Example Lamp for the price. "),
        ])
        let result = MoveInRefresh.researchedOptions(response, for: item, today: "2026-11-22")
        #expect(result.checkedOn == "2026-11-21")
        #expect(result.recommendation == "Example Lamp for the price.")
        #expect(result.options.map(\.name) == ["Example Lamp", "Sample Glow"], "Apple's options are replaced, not matched")
        #expect(result.options.allSatisfy { $0.source == MoveInResearch.hubSource && $0.checkedOn == "2026-11-21" })
        #expect(result.options[0].priceINR == 1_100 && result.options[0].verified)
        #expect(result.options[1].url == nil, "a link that is not https is dropped")
        #expect(Set(result.options.map(\.id)).count == 2)
        #expect(result.options.allSatisfy { $0.id.hasPrefix("mi-lamp-aaaa-") })
    }

    @Test("a renamed single category still lands on the item; an answer for nothing gives no options")
    func researchedOptionsLenient() {
        let item = MoveInItem(id: "lamp", category: "Lighting", title: "Lamp")
        let renamed = MoveInRefreshResponse(categories: [.init(category: "Lamps", options: [.init(name: "Example Lamp", priceINR: 800)])])
        #expect(MoveInRefresh.researchedOptions(renamed, for: item, today: "2026-11-22").options.map(\.name) == ["Example Lamp"])
        let two = MoveInRefreshResponse(categories: [.init(category: "Lamps"), .init(category: "Rugs")])
        let none = MoveInRefresh.researchedOptions(two, for: item, today: "2026-11-22")
        #expect(none.options.isEmpty)
        #expect(none.checkedOn == "2026-11-22")
    }

    @Test("a review scoped to one item puts new options on that item, not the first in its category")
    func scopedReview() throws {
        var moveIn = MoveInTests.sample()
        let (next, id) = try #require(moveIn.addingItem(name: "Spare geyser", category: "Geyser", budgetINR: nil, needs: nil, suffix: "s1s1"))
        moveIn = next
        let response = MoveInRefreshResponse(categories: [.init(category: "Geyser", options: [.init(name: "Brand New Heater", priceINR: 5_000)])])
        let review = MoveInRefresh.review(response, against: moveIn, today: "2026-11-22", itemID: id)
        #expect(review.changes.count == 1)
        #expect(review.changes.first?.itemID == id)
        if case .newOption(let option) = review.changes.first?.kind {
            #expect(option.source == MoveInResearch.hubSource)
        } else {
            Issue.record("expected a new option")
        }
    }
}
