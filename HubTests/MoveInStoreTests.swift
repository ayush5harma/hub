import Foundation
import XCTest
import HubCore
@testable import Hub

/// Move-in shopping in the app: the seed gate, the store's edits and an approved refresh. Every
/// item, seller and price here is fictional.
final class MoveInStoreTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private static let list = MoveInPlan(month: "2027-03", city: "Example City", refreshPrompt: "Find prices.", items: [
        MoveInItem(id: "geyser", category: "Geyser", title: "Example geyser", budgetINR: 10_000, options: [
            MoveInOption(id: "g-a", name: "Example Heater", priceINR: 9_000, seller: "Example Appliances",
                         url: "https://example.com/heater", checkedOn: "2026-11-01", verified: true),
        ]),
        MoveInItem(id: "sofa", category: "Sofa", title: "Example sofa"),
    ])

    @MainActor private func store(in directory: URL) -> PlanStore {
        let store = PlanStore(directory: directory)
        store.data.moveIn = Self.list
        return store
    }

    @MainActor func testOnlyAPersonalSeedFillsASavedPlansMoveIn() {
        var seed = PlanData()
        seed.moveIn = Self.list
        XCTAssertNil(PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: false).moveIn,
                     "the example's fictional list must never land in a saved plan")
        XCTAssertEqual(PlanStore.addingMissingHubModules(to: PlanData(), from: seed, seedIsPersonal: true).moveIn, Self.list)

        var saved = PlanData()
        saved.moveIn = Self.list.settingStatus(itemID: "sofa", to: .bought)
        XCTAssertEqual(PlanStore.addingMissingHubModules(to: saved, from: seed, seedIsPersonal: true).moveIn, saved.moveIn,
                       "the owner's own list is never replaced")
    }

    @MainActor func testTheBundledExampleCarriesAValidFictionalList() throws {
        let plan = PlanStore.bundledPlan()
        let moveIn = try XCTUnwrap(plan.moveIn, "the example plan should carry a move-in list")
        XCTAssertGreaterThanOrEqual(moveIn.groups.count, 8)
        XCTAssertTrue(moveIn.items.contains { $0.category.localizedCaseInsensitiveContains("geyser") })
        XCTAssertNoThrow(try PlanValidation.validate(plan))
    }

    @MainActor func testChoosingAndMarkingBoughtPersist() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.chooseMoveInOption("geyser", optionID: "g-a")
        store.setMoveInStatus("geyser", .bought)

        let restored = try XCTUnwrap(PlanStore(directory: directory).data.moveIn?.item("geyser"))
        XCTAssertEqual(restored.chosenOptionID, "g-a")
        XCTAssertEqual(restored.status, .bought)
    }

    @MainActor func testStaleIdsChangeNothing() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        store.chooseMoveInOption("geyser", optionID: "missing")
        store.chooseMoveInOption("missing", optionID: "g-a")
        store.setMoveInStatus("missing", .bought)
        XCTAssertEqual(store.data.moveIn, Self.list)
    }

    @MainActor func testOnlyApprovedRefreshChangesAreSaved() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        let response = MoveInRefreshResponse(checkedOn: "2026-11-20", categories: [
            .init(category: "geyser", options: [
                .init(name: "EXAMPLE HEATER", priceINR: 8_500, saleNote: "Example sale", verified: true),
                .init(name: "Sample Heater", priceINR: 7_000, seller: "Example Mart", url: "https://example.com/sample", verified: true),
            ], recommendation: "Example Heater."),
        ])
        let review = MoveInRefresh.review(response, against: Self.list, today: "2026-11-21")
        XCTAssertEqual(review.changes.count, 3)
        store.applyMoveInRefresh(review, approved: ["geyser/g-a/price"])

        let geyser = try XCTUnwrap(PlanStore(directory: directory).data.moveIn?.item("geyser"))
        XCTAssertEqual(geyser.options.count, 1, "the unapproved new option is not added")
        XCTAssertEqual(geyser.options[0].priceINR, 8_500)
        XCTAssertEqual(geyser.options[0].checkedOn, "2026-11-20")
        XCTAssertNil(geyser.options[0].saleNote)
    }

    @MainActor func testPromptTextCarriesTheJobsCategories() {
        let text = HomeMoveInRefreshPage.promptText(Self.list)
        XCTAssertTrue(text.hasPrefix("Find prices."))
        XCTAssertTrue(text.contains("City: Example City"))
        XCTAssertTrue(text.contains("- Geyser: Example geyser (budget INR 10000)"))
        XCTAssertTrue(text.contains("- Sofa: Example sofa"))
    }

    func testShoppingJobsWaitPerCategory() {
        XCTAssertEqual(HubBridgeClient.deadline(forType: "shopping-refresh", cards: 8), .seconds(900))
        XCTAssertEqual(HubBridgeClient.deadline(forType: "shopping-refresh", cards: 0), .seconds(270))
    }

    // MARK: Already in the house, and the walkthrough video

    @MainActor func testMarkingAnItemAlreadyInTheHousePersistsAndLeavesTheTotals() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        XCTAssertEqual(store.data.moveIn?.totals.budgetINR, 10_000)
        store.setMoveInStatus("geyser", .inHouse)

        let restored = try XCTUnwrap(PlanStore(directory: directory).data.moveIn)
        XCTAssertEqual(restored.item("geyser")?.status, .inHouse)
        XCTAssertNil(restored.totals.budgetINR, "the only item with a budget is now in the house")
        XCTAssertEqual(restored.stillToBuy.map(\.id), ["sofa"])
        XCTAssertEqual(MoveInText.status(.inHouse), "Already in the house")
        XCTAssertEqual(MoveInText.counts(restored), "1 to research · 0 shortlisted · 0 bought · 1 already in the house")
    }

    @MainActor func testReplacingTheVideoImportsItPointsThePlanAtItAndDeletesTheOldImport() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        let source = directory.appendingPathComponent("picked.MOV")
        try Data("first".utf8).write(to: source)

        try store.replaceWalkthroughVideo(from: source, recordedOn: "2026-12-01")
        let first = try XCTUnwrap(store.data.moveIn?.walkthrough)
        XCTAssertTrue(first.file.hasPrefix(HouseMedia.importedPrefix) && first.file.hasSuffix(".mov"), first.file)
        XCTAssertEqual(first.recordedOn, "2026-12-01")
        XCTAssertTrue(first.rooms.isEmpty, "a walkthrough made from a video alone has no rooms")
        let firstURL = store.mediaDirectory.appendingPathComponent(first.file)
        XCTAssertEqual(try String(contentsOf: firstURL, encoding: .utf8), "first")
        XCTAssertNoThrow(try PlanValidation.validate(store.data))

        try Data("second".utf8).write(to: source)
        try store.replaceWalkthroughVideo(from: source, recordedOn: "2026-12-02")
        let second = try XCTUnwrap(store.data.moveIn?.walkthrough)
        XCTAssertNotEqual(second.file, first.file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstURL.path), "the previous import is deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaDirectory.appendingPathComponent(second.file).path))
        XCTAssertEqual(PlanStore(directory: directory).data.moveIn?.walkthrough?.file, second.file, "the name is saved")
    }

    @MainActor func testReplacingKeepsTheRoomsAndNeverDeletesABundledOrHandPlacedFile() throws {
        let directory = try temporaryDirectory()
        let store = store(in: directory)
        let room = WalkthroughRoom(id: "living", name: "Living room", startSeconds: 0)
        store.data.moveIn?.walkthrough = HouseWalkthrough(file: "Hand Placed.mp4", recordedOn: "2026-12-01", rooms: [room])
        let handPlaced = store.mediaDirectory.appendingPathComponent("Hand Placed.mp4")
        try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: handPlaced)
        let source = directory.appendingPathComponent("picked.mp4")
        try Data("new".utf8).write(to: source)

        try store.replaceWalkthroughVideo(from: source, recordedOn: "2026-12-03")
        XCTAssertEqual(store.data.moveIn?.walkthrough?.rooms, [room])
        XCTAssertTrue(FileManager.default.fileExists(atPath: handPlaced.path), "only files Hub imported are deleted")
    }

    @MainActor func testReplacingWithNoMoveInListChangesNothing() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        store.data.moveIn = nil
        let source = directory.appendingPathComponent("picked.mp4")
        try Data("x".utf8).write(to: source)
        XCTAssertThrowsError(try store.replaceWalkthroughVideo(from: source, recordedOn: "2026-12-01"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.mediaDirectory.path), "nothing was copied")
    }

    func testTheVideoIsFoundInTheAppsOwnStorageBeforeTheBundleAndOnlyByAPlainName() throws {
        let folder = try temporaryDirectory()
        XCTAssertNil(HouseMedia.url(for: nil, mediaFolder: folder))
        XCTAssertNil(HouseMedia.url(for: "../x.mp4", mediaFolder: folder), "a path is not a name")
        XCTAssertNil(HouseMedia.url(for: "missing.mp4", mediaFolder: folder))
        let bundled = try XCTUnwrap(HouseMedia.url(for: "DemoWalkthrough.mp4", mediaFolder: folder), "the demo clip ships in the app")
        XCTAssertNotEqual(bundled.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        try Data("own".utf8).write(to: folder.appendingPathComponent("DemoWalkthrough.mp4"))
        XCTAssertEqual(HouseMedia.url(for: "DemoWalkthrough.mp4", mediaFolder: folder)?.standardizedFileURL,
                       folder.appendingPathComponent("DemoWalkthrough.mp4").standardizedFileURL, "storage wins over the bundle")
        HouseMedia.removeImported("DemoWalkthrough.mp4", from: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("DemoWalkthrough.mp4").path),
                      "removeImported refuses a name Hub did not give")
    }
}
