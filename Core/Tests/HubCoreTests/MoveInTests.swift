import Foundation
import Testing
@testable import HubCore

/// Move-in shopping: fictional items, sellers and prices only.
@Suite("Move-in shopping")
struct MoveInTests {
    static func sample() -> MoveInPlan {
        MoveInPlan(month: "2027-03", city: "Example City", refreshPrompt: "Find current prices.", items: [
            MoveInItem(id: "geyser", category: "Geyser", title: "Bathroom geyser 15 L", status: .shortlisted, budgetINR: 12_000,
                       chosenOptionID: "g-a", note: "Wall-mounted", options: [
                        MoveInOption(id: "g-a", name: "Example Heater 15", priceINR: 11_500, seller: "Example Appliances",
                                     url: "https://example.com/g-a", checkedOn: "2026-11-01", verified: true),
                        MoveInOption(id: "g-b", name: "Sample Geyser Pro", priceINR: 9_900, verified: false),
                        MoveInOption(id: "g-c", name: "Demo Instant", priceINR: 10_400, verified: true),
                       ]),
            MoveInItem(id: "sofa", category: "Sofa", title: "Three-seat sofa", budgetINR: nil),
            MoveInItem(id: "geyser-2", category: " geyser", title: "Kitchen geyser 3 L", status: .bought, budgetINR: 5_000,
                       chosenOptionID: "k-a", options: [MoveInOption(id: "k-a", name: "Example Mini", priceINR: nil, verified: true)]),
            MoveInItem(id: "desk", category: "Standing desk", title: "Desk", status: .toResearch, budgetINR: 20_000,
                       options: [MoveInOption(id: "d-a", name: "Sample Desk", priceINR: 18_000)]),
        ])
    }

    private func plan(_ moveIn: MoveInPlan?) -> PlanData {
        var plan = PlanData()
        plan.moveIn = moveIn
        return plan
    }

    // MARK: Decoding

    @Test("a plan without moveIn decodes to nil and encodes without the key")
    func olderPlanStaysReadable() throws {
        let bytes = try JSONEncoder().encode(PlanData())
        let object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(object["moveIn"] == nil)
        #expect(try JSONDecoder().decode(PlanData.self, from: bytes).moveIn == nil)
    }

    @Test("absent optional keys decode to nil or empty, never zero")
    func absentKeys() throws {
        let json = #"{"month":"2027-03","items":[{"id":"a","category":"Chimney","title":"Chimney","options":[{"id":"o","name":"X"}]},{"id":"b"}]}"#
        let decoded = try JSONDecoder().decode(MoveInPlan.self, from: Data(json.utf8))
        #expect(decoded.city == "")
        #expect(decoded.refreshPrompt == "")
        let first = decoded.items[0]
        #expect(first.status == .toResearch)
        #expect(first.budgetINR == nil)
        #expect(first.chosenOptionID == nil)
        #expect(first.note == nil)
        let option = first.options[0]
        #expect(option.priceINR == nil)
        #expect(option.seller == nil && option.url == nil && option.saleNote == nil && option.checkedOn == nil)
        #expect(option.verified == false)
        #expect(decoded.items[1].options.isEmpty)
        #expect(decoded.items[1].category == "")
    }

    @Test("an unknown status reads as to research; the plan round-trips")
    func statusFallbackAndRoundTrip() throws {
        let json = #"{"month":"2027-03","items":[{"id":"a","category":"C","title":"T","status":"ordered"}]}"#
        #expect(try JSONDecoder().decode(MoveInPlan.self, from: Data(json.utf8)).items[0].status == .toResearch)
        let original = plan(Self.sample())
        let bytes = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(PlanData.self, from: bytes).moveIn == original.moveIn)
        #expect(String(decoding: bytes, as: UTF8.self).contains("\"shortlisted\""))
    }

    // MARK: Validation

    @Test("the sample validates")
    func sampleValidates() throws {
        try PlanValidation.validate(plan(Self.sample()))
    }

    @Test("bad move-in data is refused", arguments: [
        "month", "month-13", "item-id", "empty-id", "option-id", "chosen", "price", "budget", "url", "checkedOn",
    ])
    func refused(_ case: String) {
        var moveIn = Self.sample()
        switch `case` {
        case "month": moveIn.month = "2027-3"
        case "month-13": moveIn.month = "2027-13"
        case "item-id": moveIn.items[1].id = "geyser"
        case "empty-id": moveIn.items[1].id = " "
        case "option-id": moveIn.items[0].options[1].id = "g-a"
        case "chosen": moveIn.items[0].chosenOptionID = "k-a"
        case "price": moveIn.items[0].options[0].priceINR = -1
        case "budget": moveIn.items[0].budgetINR = -5
        case "url": moveIn.items[0].options[0].url = "http://example.com/g-a"
        default: moveIn.items[0].options[0].checkedOn = "2026-02-30"
        }
        #expect(throws: FinanceError.self) { try PlanValidation.validate(plan(moveIn)) }
    }

    @Test("option ids may repeat across items")
    func optionIDsAreScopedToTheirItem() throws {
        var moveIn = Self.sample()
        moveIn.items[3].options[0].id = "g-a"
        try PlanValidation.validate(plan(moveIn))
    }

    // MARK: Helpers

    @Test("groups follow first appearance and merge case and spaces")
    func groups() {
        let groups = Self.sample().groups
        #expect(groups.map(\.category) == ["Geyser", "Sofa", "Standing desk"])
        #expect(groups[0].items.map(\.id) == ["geyser", "geyser-2"])
    }

    @Test("cheapest verified price ignores unverified quotes and unknown prices")
    func cheapestVerified() {
        let sample = Self.sample()
        #expect(sample.items[0].cheapestVerifiedPriceINR == 10_400)
        #expect(sample.items[0].cheapestVerifiedOption?.id == "g-c")
        #expect(sample.items[2].cheapestVerifiedPriceINR == nil, "a verified option with no price is not a price")
        #expect(sample.items[3].cheapestVerifiedPriceINR == nil, "unverified only")
        #expect(sample.items[1].cheapestVerifiedPriceINR == nil)
    }

    @Test("totals add only what is known and count what is missing")
    func totals() {
        let totals = Self.sample().totals
        #expect(totals.budgetINR == 37_000)
        #expect(totals.itemsWithoutBudget == 1)
        #expect(totals.chosenINR == 11_500)
        #expect(totals.itemsWithoutChosenPrice == 3, "sofa and desk have no pick; the kitchen pick has no price")
        let empty = MoveInPlan(month: "2027-03", items: [MoveInItem(id: "a", category: "C", title: "T")]).totals
        #expect(empty.budgetINR == nil)
        #expect(empty.chosenINR == nil)
        #expect(empty.itemsWithoutBudget == 1)
    }

    @Test("status counts")
    func counts() {
        let counts = Self.sample().statusCounts
        #expect(counts[.toResearch] == 2)
        #expect(counts[.shortlisted] == 1)
        #expect(counts[.bought] == 1)
    }

    @Test("choosing an option shortlists a researched item; unknown ids change nothing")
    func edits() {
        let sample = Self.sample()
        let chosen = sample.choosingOption(itemID: "desk", optionID: "d-a")
        #expect(chosen.item("desk")?.chosenOptionID == "d-a")
        #expect(chosen.item("desk")?.status == .shortlisted)
        #expect(sample.choosingOption(itemID: "desk", optionID: "g-a") == sample)
        #expect(sample.choosingOption(itemID: "missing", optionID: "d-a") == sample)
        let bought = chosen.settingStatus(itemID: "desk", to: .bought)
        #expect(bought.item("desk")?.status == .bought)
        #expect(bought.choosingOption(itemID: "desk", optionID: nil).item("desk")?.status == .bought)
        #expect(sample.settingStatus(itemID: "missing", to: .bought) == sample)
    }

    // MARK: Refresh contract

    @Test("the job input lists categories with something left to buy, in order, with short constraints")
    func input() throws {
        let input = MoveInRefresh.input(for: Self.sample())
        #expect(input.currency == "INR")
        #expect(input.city == "Example City")
        #expect(input.month == "2027-03")
        #expect(input.prompt == "Find current prices.")
        #expect(input.categories.map(\.category) == ["Geyser", "Sofa", "Standing desk"])
        #expect(input.categories[0].constraints == "Bathroom geyser 15 L (budget INR 12000; Wall-mounted)",
                "the bought kitchen geyser is left out")
        #expect(input.categories[1].constraints == "Three-seat sofa")
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        #expect(Set(object.keys) == ["city", "month", "currency", "categories", "prompt"])
        let long = MoveInItem(id: "x", category: "C", title: String(repeating: "a", count: 500))
        #expect(MoveInRefresh.constraints([long]).count == MoveInRefresh.constraintsLimit)
        #expect(MoveInRefresh.omittedCategories(for: Self.sample()).isEmpty)
    }

    @Test("the job carries at most 12 open categories and every text within the hub's limits")
    func inputLimits() {
        let items = (1...14).map { MoveInItem(id: "i\($0)", category: "Category \($0)", title: "Item \($0)") }
            + [MoveInItem(id: "b", category: "Bought only", title: "Done", status: .bought)]
        var plan = MoveInPlan(month: "2027-03", city: String(repeating: "c", count: 150),
                              refreshPrompt: String(repeating: "p", count: 5_000), items: items)
        plan.items[0].category = String(repeating: "k", count: 120)
        let input = MoveInRefresh.input(for: plan)
        #expect(input.categories.count == MoveInRefresh.maxCategories)
        #expect(input.categories.allSatisfy { $0.category.count <= 100 && $0.constraints.count <= 500 })
        #expect(input.city.count == 100)
        #expect(input.prompt.count == 4_096)
        #expect(MoveInRefresh.omittedCategories(for: plan) == ["Category 13", "Category 14"])
    }

    @Test("the response decodes nulls, a notes string and missing lists")
    func responseDecoding() throws {
        let json = #"""
        {"checkedOn":"2026-11-20","categories":[{"category":"geyser","options":[{"name":"X","priceINR":null,"seller":null,"url":null,"saleNote":null,"verified":true}]},{"category":"Sofa"}],"notes":"One note"}
        """#
        let response = try JSONDecoder().decode(MoveInRefreshResponse.self, from: Data(json.utf8))
        #expect(response.notes == ["One note"])
        #expect(response.categories[0].options[0].priceINR == nil)
        #expect(response.categories[0].options[0].verified)
        #expect(response.categories[1].options.isEmpty)
        #expect(response.categories[1].recommendation == nil)
        let list = try JSONDecoder().decode(MoveInRefreshResponse.self, from: Data(#"{"notes":["a","b"]}"#.utf8))
        #expect(list.notes == ["a", "b"])
        #expect(list.checkedOn == nil)
    }

    static func response() -> MoveInRefreshResponse {
        MoveInRefreshResponse(checkedOn: "2026-11-20", categories: [
            .init(category: "GEYSER", options: [
                .init(name: "example heater 15", priceINR: 10_999, saleNote: "Festive sale", verified: true),
                .init(name: "Sample Geyser Pro", priceINR: 9_900, saleNote: nil, verified: true),
                .init(name: "Fresh Heater", priceINR: 8_000, seller: "Example Mart", url: "https://example.com/fresh", verified: true),
                .init(name: "Bad Link", priceINR: -3, url: "http://example.com/bad"),
            ], recommendation: "Example Heater 15 at the sale price."),
            .init(category: "Curtains", options: [.init(name: "Any")], recommendation: nil),
        ], notes: ["Prices from seller pages.", " "])
    }

    @Test("the review finds price, sale note and new options, and maps categories by name")
    func review() throws {
        let review = MoveInRefresh.review(Self.response(), against: Self.sample(), today: "2026-11-21")
        #expect(review.checkedOn == "2026-11-20")
        #expect(review.unmatchedCategories == ["Curtains"])
        #expect(review.notes == ["Prices from seller pages."])
        #expect(review.recommendations == [MoveInRecommendation(category: "GEYSER", text: "Example Heater 15 at the sale price.")])
        #expect(review.changes.map(\.id) == ["geyser/g-a/price", "geyser/g-a/sale", "geyser/geyser-fresh-heater/new",
                                             "geyser/geyser-bad-link/new"])
        guard case .price(_, _, let old, let new, let verified) = review.changes[0].kind else { Issue.record("not a price"); return }
        #expect(old == 11_500 && new == 10_999 && verified)
        guard case .newOption(let fresh) = review.changes[2].kind else { Issue.record("not new"); return }
        #expect(fresh.seller == "Example Mart" && fresh.url == "https://example.com/fresh" && fresh.checkedOn == "2026-11-20")
        guard case .newOption(let bad) = review.changes[3].kind else { Issue.record("not new"); return }
        #expect(bad.priceINR == nil, "a negative price is dropped, never kept")
        #expect(bad.url == nil, "an http link is dropped")
    }

    @Test("a new option goes to the first item not bought; an unreal checkedOn falls back to today")
    func reviewTargetsAndDates() {
        var sample = Self.sample()
        sample.items[0].status = .bought
        let response = MoveInRefreshResponse(checkedOn: "soon", categories: [.init(category: "Geyser", options: [.init(name: "New")])])
        let review = MoveInRefresh.review(response, against: sample, today: "2026-11-21")
        #expect(review.checkedOn == "2026-11-21")
        #expect(review.changes.isEmpty, "every geyser is bought")
        #expect(review.unmatchedCategories == ["Geyser"])
        sample.items[2].status = .shortlisted
        let second = MoveInRefresh.review(response, against: sample, today: "2026-11-21")
        #expect(second.changes.map(\.itemID) == ["geyser-2"])
    }

    @Test("apply keeps only approved changes, stamps checkedOn and still validates")
    func apply() throws {
        let sample = Self.sample()
        let review = MoveInRefresh.review(Self.response(), against: sample, today: "2026-11-21")
        let approved: Set<String> = ["geyser/g-a/price", "geyser/geyser-fresh-heater/new"]
        let applied = MoveInRefresh.apply(review.changes, approved: approved, to: sample, checkedOn: review.checkedOn)
        let geyser = try #require(applied.item("geyser"))
        let a = try #require(geyser.options.first { $0.id == "g-a" })
        #expect(a.priceINR == 10_999)
        #expect(a.checkedOn == "2026-11-20")
        #expect(a.saleNote == nil, "the sale note was not approved")
        #expect(geyser.options.map(\.id) == ["g-a", "g-b", "g-c", "geyser-fresh-heater"])
        #expect(geyser.options.last?.checkedOn == "2026-11-20")
        let untouched = try #require(geyser.options.first { $0.id == "g-b" })
        #expect(untouched.checkedOn == nil)
        try PlanValidation.validate(plan(applied))

        #expect(MoveInRefresh.apply(review.changes, approved: [], to: sample, checkedOn: "2026-11-20") == sample)
        let twice = MoveInRefresh.apply(review.changes, approved: approved, to: applied, checkedOn: "2026-11-20")
        #expect(twice.item("geyser")?.options.count == 4, "applying the same new option again adds nothing")
        var gone = sample
        gone.items[0].options.removeFirst()
        #expect(MoveInRefresh.apply(review.changes, approved: ["geyser/g-a/price"], to: gone, checkedOn: "2026-11-20") == gone)
    }
}
