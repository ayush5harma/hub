import Foundation
import Testing
@testable import HubCore

/// The house walkthrough video and the "already in the house" status: fictional rooms and items only.
@Suite("House walkthrough")
struct HouseWalkthroughTests {
    static func sample() -> MoveInPlan {
        MoveInPlan(month: "2027-03", city: "Example City", items: [
            MoveInItem(id: "geyser", category: "Geyser", title: "Bathroom geyser", status: .toResearch, budgetINR: 12_000,
                       seenAt: 95, houseNote: "Only the wall bracket is there."),
            MoveInItem(id: "fan", category: "Fans", title: "Ceiling fan", status: .inHouse, budgetINR: 4_000,
                       chosenOptionID: "f-a", options: [MoveInOption(id: "f-a", name: "Example Fan", priceINR: 3_500)],
                       seenAt: 20, houseNote: "Fitted and working."),
            MoveInItem(id: "sofa", category: "Sofa", title: "Sofa", status: .bought, budgetINR: 30_000,
                       chosenOptionID: "s-a", options: [MoveInOption(id: "s-a", name: "Example Sofa", priceINR: 28_000)]),
            MoveInItem(id: "desk", category: "Desk", title: "Desk", status: .shortlisted),
        ], walkthrough: HouseWalkthrough(file: "Example Walkthrough.mp4", recordedOn: "2026-12-01", note: "Filmed at noon.", rooms: [
            WalkthroughRoom(id: "living", name: "Living room", startSeconds: 0, present: ["Ceiling fan"], missing: ["Curtain rods"],
                            itemIDs: ["fan", "sofa", "gone"]),
            WalkthroughRoom(id: "bath", name: "Bathroom", startSeconds: 90, present: ["Wall bracket"], missing: ["Geyser"],
                            itemIDs: ["geyser"]),
            WalkthroughRoom(id: "study", name: "Study", startSeconds: 150, itemIDs: ["fan"]),
        ]))
    }

    private func plan(_ moveIn: MoveInPlan?) -> PlanData {
        var plan = PlanData()
        plan.moveIn = moveIn
        return plan
    }

    // MARK: Coding

    @Test("a plan saved before the walkthrough decodes unchanged and re-encodes without its keys")
    func oldPlanRoundTrips() throws {
        let old = MoveInTests.sample()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(plan(old))
        let text = String(decoding: bytes, as: UTF8.self)
        for key in ["walkthrough", "seenAt", "houseNote"] { #expect(!text.contains("\"\(key)\"")) }
        let decoded = try JSONDecoder().decode(PlanData.self, from: bytes)
        #expect(decoded.moveIn == old)
        #expect(decoded.moveIn?.walkthrough == nil)
        #expect(try encoder.encode(decoded) == bytes)
    }

    @Test("a plan with a walkthrough round-trips")
    func newPlanRoundTrips() throws {
        let original = plan(Self.sample())
        let bytes = try JSONEncoder().encode(original)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text.contains("\"walkthrough\"") && text.contains("\"inHouse\"") && text.contains("\"seenAt\""))
        #expect(try JSONDecoder().decode(PlanData.self, from: bytes).moveIn == original.moveIn)
    }

    @Test("absent keys in a walkthrough read as empty, never as a made-up room")
    func absentKeys() throws {
        let json = #"{"month":"2027-03","walkthrough":{"file":"a.mp4","recordedOn":"2026-12-01","rooms":[{"id":"r"}]}}"#
        let decoded = try JSONDecoder().decode(MoveInPlan.self, from: Data(json.utf8))
        let room = try #require(decoded.walkthrough?.rooms.first)
        #expect(room.name == "" && room.startSeconds == 0 && room.present.isEmpty && room.missing.isEmpty && room.itemIDs.isEmpty)
        #expect(decoded.walkthrough?.note == nil)
    }

    @Test("inHouse decodes by its raw value")
    func inHouseRawValue() throws {
        let json = #"{"month":"2027-03","items":[{"id":"a","category":"C","title":"T","status":"inHouse"}]}"#
        #expect(try JSONDecoder().decode(MoveInPlan.self, from: Data(json.utf8)).items[0].status == .inHouse)
    }

    // MARK: Validation

    @Test("the sample validates; a room's item that was deleted is allowed")
    func sampleValidates() throws {
        try PlanValidation.validate(plan(Self.sample()))
    }

    @Test("bad walkthrough data is refused", arguments: [
        "slash", "dot", "extension", "long-name", "date", "room-id", "room-id-blank", "room-name", "order", "negative", "too-many-rooms",
        "long-list", "long-entry", "seenAt", "houseNote", "note", "backslash",
    ])
    func refused(_ kind: String) {
        var moveIn = Self.sample()
        switch kind {
        case "slash": moveIn.walkthrough?.file = "../x.mp4"
        case "backslash": moveIn.walkthrough?.file = "a\\x.mp4"
        case "dot": moveIn.walkthrough?.file = ".hidden.mp4"
        case "extension": moveIn.walkthrough?.file = "tour.avi"
        case "long-name": moveIn.walkthrough?.file = String(repeating: "a", count: 117) + ".mp4"
        case "date": moveIn.walkthrough?.recordedOn = "2026-02-30"
        case "room-id": moveIn.walkthrough?.rooms[1].id = "living"
        case "room-id-blank": moveIn.walkthrough?.rooms[1].id = " "
        case "room-name": moveIn.walkthrough?.rooms[1].name = "  "
        case "order": moveIn.walkthrough?.rooms[2].startSeconds = 10
        case "negative": moveIn.walkthrough?.rooms[0].startSeconds = -1
        case "too-many-rooms":
            moveIn.walkthrough?.rooms = (0...HouseWalkthrough.maxRooms).map { WalkthroughRoom(id: "r\($0)", name: "Room", startSeconds: $0) }
        case "long-list": moveIn.walkthrough?.rooms[0].present = Array(repeating: "x", count: HouseWalkthrough.maxListEntries + 1)
        case "long-entry": moveIn.walkthrough?.rooms[0].missing = [String(repeating: "x", count: HouseWalkthrough.entryLimit + 1)]
        case "seenAt": moveIn.items[0].seenAt = -5
        case "houseNote": moveIn.items[0].houseNote = String(repeating: "x", count: MoveInItem.houseNoteLimit + 1)
        default: moveIn.walkthrough?.note = String(repeating: "x", count: HouseWalkthrough.noteLimit + 1)
        }
        #expect(throws: FinanceError.self) { try PlanValidation.validate(plan(moveIn)) }
    }

    @Test("the limits themselves are allowed")
    func limitsAllowed() throws {
        var moveIn = Self.sample()
        moveIn.walkthrough?.file = String(repeating: "a", count: 116) + ".MOV"
        moveIn.walkthrough?.rooms = (0..<HouseWalkthrough.maxRooms).map {
            WalkthroughRoom(id: "r\($0)", name: "Room", startSeconds: 0,
                            present: Array(repeating: String(repeating: "x", count: HouseWalkthrough.entryLimit), count: HouseWalkthrough.maxListEntries))
        }
        moveIn.items[0].houseNote = String(repeating: "x", count: MoveInItem.houseNoteLimit)
        moveIn.items[0].seenAt = 0
        try PlanValidation.validate(plan(moveIn))
    }

    @Test("video names", arguments: [("a.mp4", true), ("A B.MOV", true), ("tour.m4v", true), ("tour.mp4 ", false), ("tour", false),
                                     ("tour.pdf", false), ("", false), ("a/b.mp4", false), (".a.mp4", false)])
    func fileNames(name: String, valid: Bool) {
        #expect(HouseWalkthrough.isValidFile(name) == valid)
    }

    // MARK: inHouse

    @Test("an item already in the house adds to no total and is not missing a price")
    func totalsSkipInHouse() {
        let plan = Self.sample()
        let totals = plan.totals
        #expect(totals.budgetINR == 42_000, "geyser 12,000 + sofa 30,000; the fan's 4,000 is out")
        #expect(totals.itemsWithoutBudget == 1)
        #expect(totals.chosenINR == 28_000, "the fan's chosen option is out")
        #expect(totals.itemsWithoutChosenPrice == 2)
    }

    @Test("lists of what is left leave out bought and in-the-house items")
    func stillToBuy() {
        let plan = Self.sample()
        #expect(plan.stillToBuy.map(\.id) == ["geyser", "desk"])
        #expect(plan.itemsToBuy.map(\.id) == ["geyser", "sofa", "desk"])
        #expect(plan.inHouseItems.map(\.id) == ["fan"])
        #expect(plan.count(.inHouse) == 1 && plan.statusCounts[.inHouse] == 1)
        #expect(MoveInStatus.allCases.filter(\.isStillToBuy) == [.toResearch, .shortlisted])
    }

    @Test("setting a status works for inHouse and keeps the item's record")
    func settingInHouse() {
        let plan = Self.sample().settingStatus(itemID: "desk", to: .inHouse)
        #expect(plan.item("desk")?.status == .inHouse)
        #expect(plan.settingStatus(itemID: "missing", to: .inHouse) == plan)
        #expect(plan.settingStatus(itemID: "desk", to: .toResearch).item("desk")?.status == .toResearch)
    }

    @Test("the research sweep and the refresh job skip in-the-house items")
    func researchSkipsInHouse() {
        var plan = MoveInPlan(month: "2027-03", items: [
            MoveInItem(id: "a", category: "Fans", title: "Fan", status: .inHouse, research: MoveInResearch(state: .pending)),
            MoveInItem(id: "b", category: "Fans", title: "Second fan", status: .toResearch, research: MoveInResearch(state: .pending)),
            MoveInItem(id: "c", category: "Lamps", title: "Lamp", status: .inHouse),
        ])
        #expect(plan.itemsNeedingResearch(hubRunsShopping: true, today: "2026-12-01") == ["b"])
        let input = MoveInRefresh.input(for: plan)
        #expect(input.categories.map(\.category) == ["Fans"], "Lamps has only an item the house already has")
        #expect(input.categories[0].constraints == "Second fan")
        plan.items[1].status = .inHouse
        #expect(MoveInRefresh.input(for: plan).categories.isEmpty)
    }

    @Test("a refresh answer's new option goes to an item still to buy, not one the house has")
    func reviewTargetsOpenItem() {
        let plan = MoveInPlan(month: "2027-03", items: [
            MoveInItem(id: "a", category: "Fans", title: "Fan", status: .inHouse),
            MoveInItem(id: "b", category: "Fans", title: "Second fan"),
        ])
        let response = MoveInRefreshResponse(checkedOn: "2026-12-01", categories: [
            .init(category: "Fans", options: [.init(name: "Example Fan", priceINR: 3_000, verified: true)])])
        let review = MoveInRefresh.review(response, against: plan, today: "2026-12-01")
        #expect(review.changes.map(\.itemID) == ["b"])
    }

    @Test("Outlook is on track once everything is bought or in the house", arguments: [
        (0, 2, "Everything is already in the house."),
        (2, 1, "All 2 items are bought; 1 already in the house."),
        (2, 0, "All 2 items are bought."),
    ])
    func outlook(bought: Int, inHouse: Int, reason: String) {
        let items = (0..<bought).map { MoveInItem(id: "b\($0)", category: "R", title: "B", status: .bought) }
            + (0..<inHouse).map { MoveInItem(id: "h\($0)", category: "R", title: "H", status: .inHouse) }
        let result = OutlookRules.moveIn(MoveInPlan(month: "2027-03", items: items), daysToPossession: 5)
        #expect(result.verdict == .onTrack)
        #expect(result.reason == reason)
    }

    @Test("an item in the house is out of the not-bought count")
    func outlookWatch() {
        let items = [MoveInItem(id: "a", category: "R", title: "A", status: .bought),
                     MoveInItem(id: "b", category: "R", title: "B", status: .inHouse),
                     MoveInItem(id: "c", category: "R", title: "C", status: .toResearch)]
        let result = OutlookRules.moveIn(MoveInPlan(month: "2027-03", items: items), daysToPossession: 10)
        #expect(result.verdict == .watch)
        #expect(result.reason.contains("1 of 2 items is not bought"), "\(result.reason)")
    }

    // MARK: Rooms and time

    @Test("rooms for an item and items for a room; a deleted item is skipped")
    func lookups() {
        let plan = Self.sample()
        #expect(plan.rooms(forItem: "fan").map(\.id) == ["living", "study"])
        #expect(plan.rooms(forItem: "geyser").map(\.id) == ["bath"])
        #expect(plan.rooms(forItem: "desk").isEmpty)
        #expect(plan.items(inRoom: "living").map(\.id) == ["fan", "sofa"], "the room names an item that is gone")
        #expect(plan.items(inRoom: "nowhere").isEmpty)
        #expect(MoveInTests.sample().rooms(forItem: "geyser").isEmpty)
    }

    @Test("the room at a time is the last one started")
    func roomAt() throws {
        let walkthrough = try #require(Self.sample().walkthrough)
        #expect(walkthrough.room(at: 0)?.id == "living")
        #expect(walkthrough.room(at: 89)?.id == "living")
        #expect(walkthrough.room(at: 90)?.id == "bath")
        #expect(walkthrough.room(at: 10_000)?.id == "study")
        #expect(HouseWalkthrough(file: "a.mp4", recordedOn: "2026-12-01", rooms: [WalkthroughRoom(id: "r", name: "R", startSeconds: 5)]).room(at: 2) == nil)
    }

    @Test("m:ss and the spoken form", arguments: [
        (0, "0:00", "0 seconds"), (1, "0:01", "1 second"), (59, "0:59", "59 seconds"), (60, "1:00", "1 minute"),
        (72, "1:12", "1 minute 12 seconds"), (121, "2:01", "2 minutes 1 second"), (4_503, "75:03", "75 minutes 3 seconds"),
        (-4, "0:00", "0 seconds"),
    ])
    func clock(seconds: Int, shown: String, spoken: String) {
        #expect(HouseWalkthrough.clock(seconds) == shown)
        #expect(HouseWalkthrough.spokenClock(seconds) == spoken)
    }

    // MARK: Replacing the video

    @Test("replacing the file keeps the rooms; none yet makes a walkthrough with no rooms; a bad name changes nothing")
    func replacingFile() {
        let plan = Self.sample()
        let replaced = plan.replacingWalkthroughFile("new.mov", recordedOn: "2026-12-20")
        #expect(replaced.walkthrough?.file == "new.mov" && replaced.walkthrough?.recordedOn == "2026-12-20")
        #expect(replaced.walkthrough?.rooms == plan.walkthrough?.rooms)
        let fresh = MoveInPlan(month: "2027-03").replacingWalkthroughFile("a.mp4", recordedOn: "2026-12-20")
        #expect(fresh.walkthrough == HouseWalkthrough(file: "a.mp4", recordedOn: "2026-12-20"))
        #expect(plan.replacingWalkthroughFile("../a.mp4", recordedOn: "2026-12-20") == plan)
        #expect(MoveInPlan(month: "2027-03").replacingWalkthroughFile("a.txt", recordedOn: "2026-12-20").walkthrough == nil)
    }

    // MARK: Ask Hub

    @Test("Ask Hub's move-in digest carries the room notes and each item's house note")
    func digest() {
        var plan = PlanData()
        plan.moveIn = Self.sample()
        let text = HubAssistantDigest.build(.moveIn, plan: plan, today: "2026-11-26", now: Date(timeIntervalSince1970: 1_795_000_000),
                                            budget: HubAssistantDigest.hubBudget)
        #expect(text.contains("- Ceiling fan: already in the house, seen in the walkthrough at 0:20, walkthrough: Fitted and working."))
        #expect(text.contains("- Bathroom geyser: toResearch, budget ₹12,000, seen in the walkthrough at 1:35, walkthrough: Only the wall bracket is there."))
        #expect(text.contains("- Bathroom (from 1:30); seen: Wall bracket; not seen: Geyser"))
        #expect(text.contains("rooms in order"))
        for budget in [HubAssistantDigest.onDeviceBudget, HubAssistantDigest.privateCloudBudget] {
            #expect(HubAssistantDigest.build(.moveIn, plan: plan, today: "2026-11-26", now: Date(), budget: budget).count <= budget)
        }
    }
}
