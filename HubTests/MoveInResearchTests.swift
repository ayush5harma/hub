import Foundation
import Synchronization
import XCTest
import HubCore
@testable import Hub

/// Research of items the owner adds: the hub (the DEBUG stub, or a fake) when it runs shopping
/// jobs, else a fake standing in for Apple Intelligence. No test calls a real model or hub; every
/// item, seller and price is fictional.
final class MoveInResearchTests: XCTestCase {
    /// Stands in for Apple's model: three fixed options, or an error, counting calls.
    final class FakeSuggester: MoveInSuggesting {
        let calls = Mutex(0)
        let failure: (any Error & Sendable)?
        init(failure: (any Error & Sendable)? = nil) { self.failure = failure }

        func suggest(_ request: MoveInSuggestionRequest) async throws -> MoveInSuggestion {
            calls.withLock { $0 += 1 }
            if let failure { throw failure }
            return MoveInSuggestion(options: [
                .init(tier: .value, name: "Example Basic \(request.title)", typicalPriceINR: 1_000, whereSold: "Example Mart", why: "Cheap"),
                .init(tier: .best, name: "Example Plus", typicalPriceINR: 2_000, whereSold: "Example Online", why: "Balanced"),
                .init(tier: .premium, name: "Example Max", typicalPriceINR: 4_000, whereSold: nil, why: nil),
            ], provider: .privateCloud)
        }

        var count: Int { calls.withLock { $0 } }
    }

    /// A hub whose shopping job always throws `error`, counting calls.
    final class FailingHub: HubBridging {
        let error: HubBridgeError
        let calls = Mutex(0)
        init(error: HubBridgeError) { self.error = error }
        func health() async throws -> HubBridgeHealth {
            HubBridgeHealth(ok: true, types: ["shopping-refresh"], defaultModel: nil, running: 0, queued: 0)
        }
        func extractStatement(_ input: StatementJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
            throw HubBridgeError.jobGone
        }
        func extractTerms(_ input: TermsJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
            throw HubBridgeError.jobGone
        }
        func refreshShopping(_ input: MoveInRefreshInput,
                             progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
            calls.withLock { $0 += 1 }
            throw error
        }
    }

    /// A hub that answers every shopping job with two fixed options, after running `during` (the
    /// owner acting while the job runs) on the first call; it records each job's constraints.
    final class ScriptedHub: HubBridging {
        let during: @MainActor @Sendable (MoveInRefreshResponse) async -> Void
        let asked = Mutex<[String]>([])
        init(during: @escaping @MainActor @Sendable (MoveInRefreshResponse) async -> Void = { _ in }) { self.during = during }

        static let response = MoveInRefreshResponse(checkedOn: MoveInResearchTests.today, categories: [
            .init(category: "Lighting", options: [
                .init(name: "Example Glow", priceINR: 1_200, seller: "Example Lights", url: "https://example.com/glow",
                      saleNote: nil, verified: true),
                .init(name: "Example Beam", priceINR: 2_400, seller: "Example Lights", url: "https://example.com/beam",
                      saleNote: nil, verified: true),
            ], recommendation: "Example pick."),
        ], notes: [])

        func health() async throws -> HubBridgeHealth {
            HubBridgeHealth(ok: true, types: ["shopping-refresh"], defaultModel: nil, running: 0, queued: 0)
        }
        func extractStatement(_ input: StatementJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
            throw HubBridgeError.jobGone
        }
        func extractTerms(_ input: TermsJobInput, progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
            throw HubBridgeError.jobGone
        }
        func refreshShopping(_ input: MoveInRefreshInput,
                             progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
            let first = asked.withLock { list in
                list.append(input.categories.map(\.constraints).joined(separator: " | "))
                return list.count == 1
            }
            if first { await during(Self.response) }
            return Self.response
        }
        var calls: [String] { asked.withLock { $0 } }
    }

    /// Apple's stand-in that runs `during` on its first call, before answering like FakeSuggester.
    final class ScriptedSuggester: MoveInSuggesting {
        let during: @MainActor @Sendable () async -> Void
        let inner = FakeSuggester()
        init(during: @escaping @MainActor @Sendable () async -> Void) { self.during = during }
        func suggest(_ request: MoveInSuggestionRequest) async throws -> MoveInSuggestion {
            if inner.count == 0 { await during() }
            return try await inner.suggest(request)
        }
    }

    fileprivate static let today = "2026-11-20"

    private static let list = MoveInPlan(month: "2027-03", city: "Example City", refreshPrompt: "Find prices.", items: [
        MoveInItem(id: "geyser", category: "Geyser", title: "Example geyser", budgetINR: 10_000, options: [
            MoveInOption(id: "g-a", name: "Example Heater", priceINR: 9_000, verified: true),
        ]),
        MoveInItem(id: "sofa", category: "Sofa", title: "Example sofa"),
    ])

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor private func store() throws -> PlanStore {
        let store = PlanStore(directory: try temporaryDirectory())
        store.data.moveIn = Self.list
        return store
    }

    @MainActor private func model(hub: (any HubBridging)?, suggester: FakeSuggester = FakeSuggester(),
                                  apple: HubAIProvider? = .privateCloud, refreshRunning: Bool = false) -> MoveInResearchModel {
        MoveInResearchModel(dependencies: .init(hub: { hub }, suggester: suggester, appleProvider: { apple },
                                                appleUnavailableReason: { "Example: Apple Intelligence is off." },
                                                today: { Self.today }, refreshRunning: { refreshRunning }))
    }

    // MARK: Without the hub

    @MainActor func testAppleSuggestionsAreStoredUnverifiedWithNoLivePrice() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let research = model(hub: nil, suggester: suggester)
        let id = try XCTUnwrap(store.addMoveInItem(name: "Bedside lamp", category: "Lighting", budgetINR: 2_500, needs: "Warm light"))
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(suggester.count, 1)
        XCTAssertEqual(item.research?.state, .suggested)
        XCTAssertEqual(item.research?.source, HubAIProvider.privateCloud.rawValue)
        XCTAssertEqual(item.research?.on, Self.today)
        XCTAssertEqual(item.options.map(\.id), ["\(id)-apple-value", "\(id)-apple-best", "\(id)-apple-premium"])
        XCTAssertTrue(item.options.allSatisfy { !$0.verified && $0.checkedOn == nil && $0.url == nil })
        XCTAssertTrue(item.options.allSatisfy { $0.saleNote?.hasPrefix(MoveInResearchModel.appleSaleNote) == true })
        XCTAssertTrue(item.options.allSatisfy { $0.source == HubAIProvider.privateCloud.rawValue })
        XCTAssertEqual(item.options[0].priceINR, 1_000)
        XCTAssertNil(item.cheapestVerifiedOption, "an estimate never counts as a verified price")
        XCTAssertNil(research.current)
        XCTAssertNoThrow(try PlanValidation.validate(store.data))
    }

    @MainActor func testNoModelFailsWithTheReasonAndIsNotRetriedTheSameDay() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let research = model(hub: nil, suggester: suggester, apple: nil)
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        let failed = try XCTUnwrap(store.data.moveIn?.item(id)?.research)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.note, "Example: Apple Intelligence is off.")
        XCTAssertEqual(failed.failures, 1)
        XCTAssertEqual(suggester.count, 0)

        research.sweep(store: store)
        await research.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn?.item(id)?.research, failed, "a failure waits for another day or for Retry")
    }

    @MainActor func testRetryAfterAFailureClearsTheCountAndSucceeds() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let broken = model(hub: nil, suggester: FakeSuggester(failure: HubAIError.invalidAnswer("Example failure.")))
        broken.research(itemID: id, store: store)
        await broken.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.state, .failed)
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.note, "The answer could not be used: Example failure.")

        let working = model(hub: nil)
        working.research(itemID: id, store: store)
        await working.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.state, .suggested)
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.failures, 0)
    }

    // MARK: With the hub

    @MainActor func testTheStubHubFillsANewItemsOptionsWithoutAReview() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let research = model(hub: HubBridgeStub(delay: .milliseconds(1)), suggester: suggester)
        let id = try XCTUnwrap(store.addMoveInItem(name: "Bedside lamp", category: "Lighting", budgetINR: nil, needs: nil))
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(suggester.count, 0, "Apple is not asked when the hub runs the job")
        XCTAssertEqual(item.research?.state, .checked)
        XCTAssertEqual(item.research?.source, MoveInResearch.hubSource)
        XCTAssertEqual(item.research?.note, "Stub recommendation: a synthetic pick for tests.")
        XCTAssertTrue(item.options.contains { $0.name == "Stub Example Model" && $0.verified && $0.priceINR == 7_499 })
        XCTAssertTrue(item.options.allSatisfy { $0.source == MoveInResearch.hubSource && $0.checkedOn != nil })
        XCTAssertEqual(store.data.moveIn?.item("geyser"), Self.list.items[0], "the other items are untouched")
        XCTAssertNoThrow(try PlanValidation.validate(store.data))
    }

    @MainActor func testAppleSuggestionsAreReplacedOnceTheHubConnects() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let offline = model(hub: nil)
        offline.research(itemID: id, store: store)
        await offline.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.state, .suggested)

        let online = model(hub: HubBridgeStub(delay: .milliseconds(1)))
        online.sweep(store: store, hubJustConnected: true)
        await online.waitUntilIdle()
        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(item.research?.state, .checked)
        XCTAssertFalse(item.options.contains { $0.source == HubAIProvider.privateCloud.rawValue }, "Apple's options are replaced")
        XCTAssertTrue(item.options.contains { $0.name == "Stub Example Model" })
    }

    @MainActor func testAChosenSuggestionIsNeverReplacedAutomatically() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let offline = model(hub: nil)
        offline.research(itemID: id, store: store)
        await offline.waitUntilIdle()
        store.chooseMoveInOption(id, optionID: "\(id)-apple-best")
        let before = store.data.moveIn

        let hub = FailingHub(error: .server(500))
        let online = model(hub: hub)
        online.sweep(store: store, hubJustConnected: true)
        await online.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn, before)
        XCTAssertEqual(hub.calls.withLock { $0 }, 0)
    }

    @MainActor func testABusyHubLeavesTheItemAsItWasAndStopsTheQueue() async throws {
        let store = try store()
        let first = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let second = try XCTUnwrap(store.addMoveInItem(name: "Rug", category: "Floor", budgetINR: nil, needs: nil))
        let hub = FailingHub(error: .busy)
        let research = model(hub: hub)
        research.sweep(store: store)
        await research.waitUntilIdle()

        XCTAssertEqual(hub.calls.withLock { $0 }, 1, "the queue stops at the first busy answer")
        XCTAssertEqual(store.data.moveIn?.item(first)?.research, MoveInResearch(state: .pending))
        XCTAssertEqual(store.data.moveIn?.item(second)?.research, MoveInResearch(state: .pending))
    }

    @MainActor func testAHubErrorIsRecordedAsAFailureWithItsReason() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let research = model(hub: FailingHub(error: .server(503)))
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()
        let failed = try XCTUnwrap(store.data.moveIn?.item(id)?.research)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.source, MoveInResearch.hubSource)
        XCTAssertEqual(failed.failures, 1)
        XCTAssertFalse((failed.note ?? "").isEmpty)
    }

    // MARK: Options are never duplicated

    func testAddingDropsOptionsTheItemAlreadyHasByIdOrName() {
        let existing = [MoveInOption(id: "lamp-example-glow", name: "Example Glow", priceINR: 1_000),
                        MoveInOption(id: "lamp-apple-best", name: "Example Plus", priceINR: 2_000)]
        let found = [MoveInOption(id: "lamp-example-glow", name: "Example Glow", priceINR: 1_100),
                     MoveInOption(id: "lamp-other", name: "  example PLUS ", priceINR: 2_100),
                     MoveInOption(id: "lamp-example-beam", name: "Example Beam", priceINR: 2_400),
                     MoveInOption(id: "lamp-example-beam", name: "Example Beam again", priceINR: 2_500)]
        let merged = MoveInResearchModel.adding(found, to: existing)
        XCTAssertEqual(merged.map(\.id), ["lamp-example-glow", "lamp-apple-best", "lamp-example-beam"])
        XCTAssertEqual(merged[0].priceINR, 1_000, "an option the item has is kept as it is")
    }

    /// The reviewed whole-list refresh lands the hub's options on the item while its own research
    /// runs, and the owner picks one: the research's answer then has the same option ids. Before the
    /// fix both were appended, PlanValidation refused the plan, and every later save failed.
    @MainActor func testAResultThatLandsAfterARefreshAddedTheSameOptionsKeepsThePlanValid() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Bedside lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let hub = ScriptedHub { response in
            guard let item = store.data.moveIn?.item(id) else { return }
            let options = MoveInRefresh.researchedOptions(response, for: item, today: Self.today).options
            store.setMoveInOptions(id, options: options, research: item.research ?? MoveInResearch(state: .researching))
            store.chooseMoveInOption(id, optionID: options[0].id)
        }
        let research = model(hub: hub)
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(item.options.count, 2, item.options.map(\.id).joined(separator: ", "))
        XCTAssertEqual(Set(item.options.map(\.id)).count, item.options.count)
        XCTAssertNotNil(item.chosenOptionID, "the owner's pick stays")
        XCTAssertEqual(item.research?.state, .checked)
        XCTAssertNoThrow(try PlanValidation.validate(store.data))
        XCTAssertNil(store.persistenceMessage, "the plan still saves")
    }

    // MARK: Editing an item while it is researched

    @MainActor func testRenamingDuringAHubRunDropsTheOldResultAndResearchesTheNewName() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Bedside lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let research = model(hub: nil)
        let hub = ScriptedHub { _ in
            guard let before = store.data.moveIn?.item(id) else { return }
            store.updateMoveInItem(id, name: "Ceiling fan", category: "Fans", budgetINR: nil, needs: nil)
            research.itemEdited(id, before: before, store: store)
        }
        research.dependencies.hub = { hub }
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        XCTAssertEqual(hub.calls.count, 2, "the item is researched again under its new name")
        XCTAssertTrue(hub.calls[0].contains("Bedside lamp"))
        XCTAssertTrue(hub.calls[1].contains("Ceiling fan"), hub.calls[1])
        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(item.title, "Ceiling fan")
        XCTAssertEqual(item.research?.state, .checked)
        XCTAssertNoThrow(try PlanValidation.validate(store.data))
    }

    /// The owner types an option while the model is still thinking: theirs stays, nothing of the answer
    /// replaces it, and the item does not wait for ever for a run that will not start.
    @MainActor func testAnOptionTypedDuringARunLeavesNothingWaiting() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let research = model(hub: nil)
        research.dependencies.suggester = ScriptedSuggester {
            store.saveMoveInOption(id, option: MoveInOption(id: "mine", name: "Shop lamp", priceINR: 900), today: Self.today)
        }
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        var item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(item.options.map(\.name), ["Shop lamp"])
        XCTAssertNil(item.research)

        // Asked again (the Retry button), it ends the same way.
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()
        item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertNil(item.research)
        XCTAssertEqual(item.options.map(\.name), ["Shop lamp"])
    }

    @MainActor func testRenamingDuringAnAppleRunNeverKeepsTheOldNamesSuggestions() async throws {
        let store = try store()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let research = model(hub: nil)
        let suggester = ScriptedSuggester {
            guard let before = store.data.moveIn?.item(id) else { return }
            store.updateMoveInItem(id, name: "Rug", category: "Floor", budgetINR: nil, needs: nil)
            research.itemEdited(id, before: before, store: store)
        }
        research.dependencies.suggester = suggester
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()

        let item = try XCTUnwrap(store.data.moveIn?.item(id))
        XCTAssertEqual(suggester.inner.count, 2)
        XCTAssertEqual(item.research?.state, .suggested)
        XCTAssertTrue(item.options.contains { $0.name == "Example Basic Rug" })
        XCTAssertFalse(item.options.contains { $0.name == "Example Basic Lamp" }, "the old name's answer is dropped")
    }

    @MainActor func testRenamingAnItemWithSuggestionsResearchesItAgainButAChosenOneIsLeftAlone() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let research = model(hub: nil, suggester: suggester)
        let open = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let chosen = try XCTUnwrap(store.addMoveInItem(name: "Rug", category: "Floor", budgetINR: nil, needs: nil))
        research.research(itemID: open, store: store)
        await research.waitUntilIdle()
        research.research(itemID: chosen, store: store)
        await research.waitUntilIdle()
        store.chooseMoveInOption(chosen, optionID: "\(chosen)-apple-best")
        XCTAssertEqual(suggester.count, 2)

        for (id, name) in [(open, "Desk lamp"), (chosen, "Wool rug")] {
            let before = try XCTUnwrap(store.data.moveIn?.item(id))
            store.updateMoveInItem(id, name: name, category: before.category, budgetINR: 900, needs: nil)
            research.itemEdited(id, before: before, store: store)
            await research.waitUntilIdle()
        }
        XCTAssertEqual(suggester.count, 3, "only the item whose options may be replaced is asked again")
        XCTAssertTrue(store.data.moveIn?.item(open)?.options.contains { $0.name == "Example Basic Desk lamp" } == true)
        XCTAssertTrue(store.data.moveIn?.item(chosen)?.options.contains { $0.name == "Example Basic Rug" } == true)

        let before = try XCTUnwrap(store.data.moveIn?.item(open))
        store.updateMoveInItem(open, name: "Desk lamp", category: "Lighting", budgetINR: 1_500, needs: "Warm light")
        research.itemEdited(open, before: before, store: store)
        await research.waitUntilIdle()
        XCTAssertEqual(suggester.count, 3, "a new budget or need alone does not start research")
    }

    // MARK: A run an earlier launch left behind

    @MainActor func testAnItemLeftResearchingByAnEarlierLaunchIsMarkedFailedNotRetriedAtOnce() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        store.setMoveInResearch(id, MoveInResearch(state: .researching, source: HubAIProvider.privateCloud.rawValue, on: "2026-11-19"))
        let research = model(hub: nil, suggester: suggester)
        research.start(store: store)
        await research.waitUntilIdle()

        let failed = try XCTUnwrap(store.data.moveIn?.item(id)?.research)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.note, MoveInResearchModel.interruptedNote)
        XCTAssertEqual(failed.failures, 1)
        XCTAssertEqual(failed.on, Self.today)
        XCTAssertEqual(suggester.count, 0, "not started again on the same launch")

        research.research(itemID: id, store: store)
        await research.waitUntilIdle()
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.state, .suggested, "Research Again still works")
    }

    // MARK: What is picked

    @MainActor func testThePlansOwnItemsAreNeverResearchedOnTheirOwn() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let research = model(hub: nil, suggester: suggester)
        research.sweep(store: store)
        await research.waitUntilIdle()
        XCTAssertEqual(suggester.count, 0)
        XCTAssertEqual(store.data.moveIn, Self.list)
    }

    @MainActor func testNothingStartsWhileTheWholeListRefreshRuns() async throws {
        let store = try store()
        let suggester = FakeSuggester()
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "Lighting", budgetINR: nil, needs: nil))
        let research = model(hub: nil, suggester: suggester, refreshRunning: true)
        research.research(itemID: id, store: store)
        await research.waitUntilIdle()
        XCTAssertEqual(suggester.count, 0)
        XCTAssertTrue(research.isWaiting(id), "it waits in the queue for the next trigger")
        XCTAssertEqual(store.data.moveIn?.item(id)?.research?.state, .pending)
    }

    @MainActor func testEditAndDeletePersist() throws {
        let directory = try temporaryDirectory()
        let store = PlanStore(directory: directory)
        store.data.moveIn = Self.list
        let id = try XCTUnwrap(store.addMoveInItem(name: "Lamp", category: "lighting", budgetINR: 900, needs: nil))
        store.updateMoveInItem(id, name: "Floor lamp", category: "Lighting", budgetINR: 1_500, needs: "1.5 m tall")
        store.removeMoveInItem("sofa")

        let restored = try XCTUnwrap(PlanStore(directory: directory).data.moveIn)
        XCTAssertEqual(restored.item(id)?.title, "Floor lamp")
        XCTAssertEqual(restored.item(id)?.budgetINR, 1_500)
        XCTAssertEqual(restored.item(id)?.needs, "1.5 m tall")
        XCTAssertNil(restored.item("sofa"))
        XCTAssertNil(store.addMoveInItem(name: "  ", category: "Lighting", budgetINR: nil, needs: nil))
    }

    @MainActor func testTheDemoSeedHasOneAddedItemInEachResearchState() throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: DemoSeed.anchor)?.moveIn, "the demo seed must decode and validate")
        let states = plan.items.compactMap(\.research?.state)
        XCTAssertEqual(Set(states), Set(MoveInResearchState.allCases))
        XCTAssertEqual(states.count, MoveInResearchState.allCases.count)
        let suggested = try XCTUnwrap(plan.items.first { $0.research?.state == .suggested })
        XCTAssertTrue(suggested.options.allSatisfy { !$0.verified && MoveInText.isApple($0) })
    }

    func testThePromptCarriesTheItemAndWhatItMustFit() {
        var plan = Self.list
        plan.items[1].needs = "Fits a 2.4 m wall"
        plan.items[1].budgetINR = 30_000
        let prompt = MoveInAppleSuggester.prompt(MoveInSuggestionRequest(item: plan.items[1], plan: plan))
        XCTAssertTrue(prompt.contains("Item: Example sofa"))
        XCTAssertTrue(prompt.contains("Budget: about INR 30000"))
        XCTAssertTrue(prompt.contains("It must fit: Fits a 2.4 m wall"))
        XCTAssertTrue(prompt.contains("City: Example City"))
    }
}
