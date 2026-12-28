import Foundation
import Observation
import UIKit
import HubCore

// MARK: Store edits
// Each goes through MoveInPlan's own edit, which ignores an unknown id, and writes only when
// something changed, so a stale tap neither saves nor bumps the widget.

extension PlanStore {
    func setMoveInStatus(_ itemID: String, _ status: MoveInStatus) {
        updateMoveIn { $0.settingStatus(itemID: itemID, to: status) }
    }

    /// Picks an option for an item, or clears the pick with nil.
    func chooseMoveInOption(_ itemID: String, optionID: String?) {
        updateMoveIn { $0.choosingOption(itemID: itemID, optionID: optionID) }
    }

    /// Applies the approved changes of a refresh review; nothing else in it reaches the plan.
    func applyMoveInRefresh(_ review: MoveInRefreshReview, approved: Set<String>) {
        updateMoveIn { MoveInRefresh.apply(review.changes, approved: approved, to: $0, checkedOn: review.checkedOn) }
    }

    /// Adds an item the owner typed and returns its id; nil when there is no list, the name is
    /// blank or the budget is below zero. Research is started by the caller.
    @discardableResult
    func addMoveInItem(name: String, category: String, budgetINR: Double?, needs: String?) -> String? {
        guard let current = data.moveIn,
              let added = current.addingItem(name: name, category: category, budgetINR: budgetINR, needs: needs) else { return nil }
        data.moveIn = added.plan
        return added.itemID
    }

    func updateMoveInItem(_ itemID: String, name: String, category: String, budgetINR: Double?, needs: String?) {
        updateMoveIn { $0.updatingItem(itemID: itemID, name: name, category: category, budgetINR: budgetINR, needs: needs) }
    }

    func setMoveInPriceAndNote(_ itemID: String, priceINR: Double?, note: String?) {
        updateMoveIn { $0.settingPriceAndNote(itemID: itemID, priceINR: priceINR, note: note) }
    }

    /// An option the owner typed, added or changed.
    func saveMoveInOption(_ itemID: String, option: MoveInOption, today: String) {
        updateMoveIn { $0.savingOption(itemID: itemID, option: option, today: today) }
    }

    func endMoveInResearch(_ itemID: String) {
        updateMoveIn { $0.endingResearch(itemID: itemID) }
    }

    func removeMoveInOption(_ itemID: String, optionID: String) {
        updateMoveIn { $0.removingOption(itemID: itemID, optionID: optionID) }
    }

    func removeMoveInItem(_ itemID: String) {
        updateMoveIn { $0.removingItem(itemID: itemID) }
    }

    func setMoveInOptions(_ itemID: String, options: [MoveInOption], research: MoveInResearch) {
        updateMoveIn { $0.settingOptions(itemID: itemID, options: options, research: research) }
    }

    func setMoveInResearch(_ itemID: String, _ research: MoveInResearch) {
        updateMoveIn { $0.settingResearch(itemID: itemID, research) }
    }

    func failInterruptedMoveInResearch(except liveID: String?, today: String, note: String) {
        updateMoveIn { $0.failingInterruptedResearch(except: liveID, today: today, note: note) }
    }

    private func updateMoveIn(_ edit: (MoveInPlan) -> MoveInPlan) {
        guard let current = data.moveIn else { return }
        let next = edit(current)
        if next != current { data.moveIn = next }
    }
}

// MARK: Refresh

/// The price refresh: one `shopping-refresh` job, then a review the owner approves change by
/// change. Shared, like CardRulesRefresh, so a running job survives leaving the screen.
@MainActor @Observable
final class MoveInRefreshModel {
    static let shared = MoveInRefreshModel()

    private(set) var running = false
    private(set) var progress: HubJobProgress?
    private(set) var review: MoveInRefreshReview?
    var approved: Set<String> = []
    var error: String?
    /// A job the hub was still working on at its deadline, left running until the owner keeps
    /// waiting or stops it.
    private(set) var waitingJob: String?
    /// The item a one-item review is for ("Research again" on an item that has options), else nil.
    private(set) var reviewItemID: String?
    private var waiting: (categories: Int, itemID: String?, bridge: any HubBridging)?
    private var task: Task<Void, Never>?

    func refresh(store: PlanStore, bridge: any HubBridging) {
        guard !running, waitingJob == nil, let plan = store.data.moveIn else { return }
        let input = MoveInRefresh.input(for: plan)
        guard !input.categories.isEmpty else {
            error = "Everything is bought or already in the house; there is nothing to price."
            return
        }
        run(categories: input.categories.count, itemID: nil, bridge: bridge, store: store) {
            try await bridge.refreshShopping(input, progress: $0)
        }
    }

    /// One item's check, reviewed like the whole list's: used when the item already has options,
    /// so nothing it has is overwritten without the owner's approval.
    func refreshItem(_ itemID: String, store: PlanStore, bridge: any HubBridging) {
        guard !running, waitingJob == nil, let plan = store.data.moveIn,
              let input = MoveInRefresh.input(forItem: itemID, in: plan) else { return }
        run(categories: 1, itemID: itemID, bridge: bridge, store: store) { try await bridge.refreshShopping(input, progress: $0) }
    }

    func keepWaiting(store: PlanStore) {
        guard !running, let jobId = waitingJob, let waiting else { return }
        waitingJob = nil
        let categories = waiting.categories
        run(categories: categories, itemID: waiting.itemID, bridge: waiting.bridge, store: store) { [bridge = waiting.bridge] in
            try await bridge.resumeShopping(jobId: jobId, categories: categories, progress: $0)
        }
    }

    func stopWaiting() {
        guard let jobId = waitingJob, let bridge = waiting?.bridge else { return }
        waitingJob = nil
        waiting = nil
        error = nil
        Task { await bridge.discardJob(jobId) }
    }

    func cancel() { task?.cancel() }

    private func run(categories: Int, itemID: String?, bridge: any HubBridging, store: PlanStore,
                     _ job: @escaping @Sendable (@escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse) {
        running = true
        error = nil
        progress = nil
        review = nil
        approved = []
        reviewItemID = itemID
        task = Task {
            defer { running = false; task = nil }
            do {
                let response = try await job { update in Task { @MainActor in self.progress = update } }
                waiting = nil
                guard let plan = store.data.moveIn else { return }
                review = MoveInRefresh.review(response, against: plan, today: HealthEngine.dateString(Date()), itemID: itemID)
            } catch is CancellationError {
            } catch {
                if case HubBridgeError.stillRunning(let jobId, _) = error {
                    waitingJob = jobId
                    waiting = (categories, itemID, bridge)
                }
                self.error = error.localizedDescription
            }
        }
    }

    func toggle(_ changeID: String) {
        if approved.contains(changeID) { approved.remove(changeID) } else { approved.insert(changeID) }
    }

    /// Writes the approved changes and closes the review; the unapproved ones are dropped.
    func apply(store: PlanStore) {
        guard let review else { return }
        store.applyMoveInRefresh(review, approved: approved)
        if let itemID = reviewItemID, store.data.moveIn?.item(itemID)?.research != nil {
            store.setMoveInResearch(itemID, MoveInResearch(state: .checked, source: MoveInResearch.hubSource, on: review.checkedOn,
                                                           note: review.recommendations.first.map { MoveInResearchModel.clippedNote($0.text) }))
        }
        self.review = nil
        reviewItemID = nil
        approved = []
    }

    func discardReview() {
        review = nil
        reviewItemID = nil
        approved = []
    }
}

// MARK: Research of items the owner adds

extension Notification.Name {
    /// Posted after the hub address and token are saved, so items Apple Intelligence suggested (or
    /// that failed for want of a hub) are researched by the hub at once.
    static let hubBridgeSettingsSaved = Notification.Name("HubBridgeSettingsSaved")
}

/// Researches items the owner added, one at a time: the hub's `shopping-refresh` job for that one
/// item when the hub runs it, else Apple Intelligence's suggestions (no live prices). Shared, so a
/// run survives leaving the screen. It never loops on a failing item: MoveInPlan.itemsNeedingResearch
/// backs off by day and by count, a run the app was closed in counts as a failure, and Research
/// Again is the owner's.
@MainActor @Observable
final class MoveInResearchModel {
    static let shared = MoveInResearchModel()

    /// What the research asks of the world; tests replace every part.
    struct Dependencies {
        /// A client when the hub is set up, healthy and runs `shopping-refresh`; else nil.
        var hub: @MainActor () async -> (any HubBridging)?
        var suggester: any MoveInSuggesting
        /// Which Apple model would answer now; nil when none can.
        var appleProvider: @MainActor () -> HubAIProvider?
        var appleUnavailableReason: @MainActor () -> String
        var today: @MainActor () -> String
        /// True while the whole-list refresh runs: one shopping job at a time from this phone.
        var refreshRunning: @MainActor () -> Bool

        static var live: Dependencies {
            Dependencies(
                hub: {
                    guard HubBridgeSettings.isConfigured, let client = try? HubBridgeSettings.makeClient() else { return nil }
                    return await HubAIRouter.hubRuns("shopping-refresh", bridge: client) ? client : nil
                },
                suggester: MoveInAppleSuggester(),
                appleProvider: { HubAIRouter.appleModel()?.provider },
                appleUnavailableReason: { HubAIRouter.appleUnavailableReason() },
                today: { HealthEngine.dateString(Date()) },
                refreshRunning: { MoveInRefreshModel.shared.running })
        }
    }

    struct Current: Equatable {
        var itemID: String
        /// Who is working on it; nil while the app is still finding out.
        var provider: HubAIProvider?
    }

    @ObservationIgnored var dependencies: Dependencies
    private(set) var current: Current?
    private(set) var queue: [String] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private weak var store: PlanStore?

    init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
    }

    func isWaiting(_ itemID: String) -> Bool { queue.contains(itemID) }

    /// True while an item is being researched; the whole-list refresh waits, so its review cannot
    /// add options to an item whose research is about to land.
    var isResearching: Bool { current != nil }

    /// The reason an item left researching by an earlier launch shows; Research Again starts it over.
    static let interruptedNote = "Hub closed before this research finished. Tap Research Again to try once more."

    /// Listens, once, for the app becoming active and for the hub being connected, and sweeps now.
    /// The fictional demo seed without the stub hub is left as it is, so its screenshots keep one
    /// item in each research state.
    func start(store: PlanStore) {
        self.store = store
        guard Self.automaticResearchAllowed else { return }
        // No task survives a relaunch, so an item still marked researching (other than the one this
        // launch is running) failed: it counts toward the automatic retries instead of starting over
        // on every launch.
        store.failInterruptedMoveInResearch(except: current?.itemID, today: dependencies.today(), note: Self.interruptedNote)
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MoveInResearchModel.shared.sweepSavedStore(hubJustConnected: false) }
            })
            observers.append(center.addObserver(forName: .hubBridgeSettingsSaved, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MoveInResearchModel.shared.sweepSavedStore(hubJustConnected: true) }
            })
        }
        sweep(store: store)
    }

    static var automaticResearchAllowed: Bool {
        #if DEBUG
        if DemoSeed.isActive { return ProcessInfo.processInfo.arguments.contains("-HubCardsStubBridge") }
        #endif
        return true
    }

    private func sweepSavedStore(hubJustConnected: Bool) {
        guard let store else { return }
        sweep(store: store, hubJustConnected: hubJustConnected)
    }

    /// Queues the items that need research on their own (MoveInPlan.itemsNeedingResearch) whose
    /// options can be replaced without asking, and researches them in list order.
    func sweep(store: PlanStore, hubJustConnected: Bool = false) {
        self.store = store
        guard worker == nil else { return }
        worker = Task {
            let hub = await dependencies.hub()
            let plan = store.data.moveIn
            let ids = plan?.itemsNeedingResearch(hubRunsShopping: hub != nil, today: dependencies.today(),
                                                 hubJustConnected: hubJustConnected) ?? []
            for id in ids where !queue.contains(id) {
                if let item = plan?.item(id), Self.canReplaceOptions(item) { queue.append(id) }
            }
            await drain(store: store)
        }
    }

    /// Researches one item ahead of anything queued: on Add, Retry and Research again. An explicit
    /// request clears the failure count, so automatic retries start over.
    func research(itemID: String, store: PlanStore) {
        self.store = store
        guard let item = store.data.moveIn?.item(itemID), item.status.isStillToBuy, current?.itemID != itemID else { return }
        if var research = item.research {
            if research.state == .failed || research.failures > 0 {
                research.state = .pending
                research.failures = 0
                store.setMoveInResearch(itemID, research)
            }
        } else {
            store.setMoveInResearch(itemID, MoveInResearch(state: .pending))
        }
        queue.removeAll { $0 == itemID }
        queue.insert(itemID, at: 0)
        guard worker == nil else { return }
        worker = Task { await drain(store: store) }
    }

    /// After the owner edits an item: a new name or category makes its research about something
    /// else, so it is researched again when its options may be replaced without asking. A run under
    /// way for it is discarded when it returns (`stillAsked`), and the item runs again next.
    func itemEdited(_ itemID: String, before: MoveInItem, store: PlanStore) {
        self.store = store
        guard let item = store.data.moveIn?.item(itemID), item.research != nil, item.status.isStillToBuy,
              Subject(item) != Subject(before), Self.canReplaceOptions(item) else { return }
        guard current?.itemID == itemID else {
            research(itemID: itemID, store: store)
            return
        }
        queue.removeAll { $0 == itemID }
        queue.insert(itemID, at: 0)
    }

    /// Waits until nothing is running; tests only.
    func waitUntilIdle() async {
        while let worker { await worker.value }
    }

    private func drain(store: PlanStore) async {
        defer { worker = nil; current = nil }
        while !queue.isEmpty {
            guard !dependencies.refreshRunning() else { return }
            let itemID = queue.removeFirst()
            guard await run(itemID, store: store) else { return }
        }
    }

    /// Options the app may replace without asking: none yet, or only Apple's suggestions with none
    /// of them chosen. Anything else goes through the reviewed refresh.
    static func canReplaceOptions(_ item: MoveInItem) -> Bool {
        if item.options.isEmpty { return true }
        guard item.chosenOptionID == nil else { return false }
        return item.options.allSatisfy { option in option.source.map { $0 != MoveInResearch.hubSource } ?? false }
    }

    /// What a run asked about. A result that returns after the owner renamed the item or moved it to
    /// another category describes something else and is dropped.
    private struct Subject: Equatable {
        let title: String
        let category: String
        init(_ item: MoveInItem) {
            title = item.title
            category = MoveInPlan.categoryKey(item.category)
        }
    }

    /// The item as it is now when it is still what `asked` described; else nil, with the research
    /// record put back as it was (the edit queues the item again when its options may be replaced).
    private func stillAsked(_ itemID: String, _ asked: Subject, previous: MoveInResearch, store: PlanStore) -> MoveInItem? {
        guard let item = store.data.moveIn?.item(itemID) else { return nil }
        guard Subject(item) == asked else {
            store.setMoveInResearch(itemID, previous)
            return nil
        }
        return item
    }

    /// `found` without the options `existing` already has, by id or by name (trimmed, ignoring
    /// case), and without repeats among themselves: two options with one id fail PlanValidation,
    /// and then every later save of the plan.
    nonisolated static func adding(_ found: [MoveInOption], to existing: [MoveInOption]) -> [MoveInOption] {
        func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var ids = Set(existing.map(\.id))
        var names = Set(existing.map { key($0.name) })
        var result = existing
        for option in found where !ids.contains(option.id) && !names.contains(key(option.name)) {
            ids.insert(option.id)
            names.insert(key(option.name))
            result.append(option)
        }
        return result
    }

    /// One item's research. False when the queue should stop: the hub is busy.
    private func run(_ itemID: String, store: PlanStore) async -> Bool {
        guard let item = store.data.moveIn?.item(itemID), item.status.isStillToBuy else { return true }
        guard Self.canReplaceOptions(item) else {
            // Asked again (Retry) after the owner typed an option: left pending, it would wait for ever.
            if let research = item.research, research.state == .pending { putBack(itemID, research, store: store) }
            return true
        }
        current = Current(itemID: itemID, provider: nil)
        let previous = item.research ?? MoveInResearch(state: .pending)
        if let bridge = await dependencies.hub() {
            return await runHub(itemID, bridge: bridge, previous: previous, store: store)
        }
        return await runApple(itemID, previous: previous, store: store)
    }

    private func runHub(_ itemID: String, bridge: any HubBridging, previous: MoveInResearch, store: PlanStore) async -> Bool {
        current = Current(itemID: itemID, provider: .hub)
        let today = dependencies.today()
        store.setMoveInResearch(itemID, MoveInResearch(state: .researching, source: MoveInResearch.hubSource, on: today,
                                                       failures: previous.failures))
        guard let plan = store.data.moveIn, let asked = plan.item(itemID).map(Subject.init),
              let input = MoveInRefresh.input(forItem: itemID, in: plan) else { return true }
        do {
            let response = try await bridge.refreshShopping(input) { _ in }
            guard let item = stillAsked(itemID, asked, previous: previous, store: store) else { return true }
            let result = MoveInRefresh.researchedOptions(response, for: item, today: today)
            guard !result.options.isEmpty else {
                fail(itemID, source: .hub, reason: "Your Hub found no options for this item.", previous: previous, store: store)
                return true
            }
            // An option chosen during the run stays, with the hub's beside it; one the item gained
            // meanwhile (a reviewed refresh) is not added twice.
            let options = Self.canReplaceOptions(item) ? result.options : Self.adding(result.options, to: item.options)
            store.setMoveInOptions(itemID, options: options,
                                   research: MoveInResearch(state: .checked, source: MoveInResearch.hubSource, on: result.checkedOn,
                                                            note: result.recommendation.map(Self.clippedNote)))
            return true
        } catch HubBridgeError.busy {
            // The hub's own queue is full: leave the item as it was for the next sweep.
            putBack(itemID, previous, store: store)
            return false
        } catch HubBridgeError.stillRunning(let jobId, _) {
            await bridge.discardJob(jobId)
            guard stillAsked(itemID, asked, previous: previous, store: store) != nil else { return true }
            fail(itemID, source: .hub, reason: "Your Hub took too long; it tries again tomorrow.", previous: previous, store: store)
            return true
        } catch {
            guard stillAsked(itemID, asked, previous: previous, store: store) != nil else { return true }
            fail(itemID, source: .hub, reason: error.localizedDescription, previous: previous, store: store)
            return true
        }
    }

    private func runApple(_ itemID: String, previous: MoveInResearch, store: PlanStore) async -> Bool {
        guard let provider = dependencies.appleProvider() else {
            fail(itemID, source: nil, reason: dependencies.appleUnavailableReason(), previous: previous, store: store)
            return true
        }
        current = Current(itemID: itemID, provider: provider)
        let today = dependencies.today()
        store.setMoveInResearch(itemID, MoveInResearch(state: .researching, source: provider.rawValue, on: today,
                                                       failures: previous.failures))
        guard let plan = store.data.moveIn, let item = plan.item(itemID) else { return true }
        let asked = Subject(item)
        do {
            let suggestion = try await dependencies.suggester.suggest(MoveInSuggestionRequest(item: item, plan: plan))
            guard let now = stillAsked(itemID, asked, previous: previous, store: store) else { return true }
            guard Self.canReplaceOptions(now) else {
                putBack(itemID, previous, store: store)
                return true
            }
            store.setMoveInOptions(itemID, options: Self.options(suggestion, itemID: itemID),
                                   research: MoveInResearch(state: .suggested, source: suggestion.provider.rawValue, on: today))
            return true
        } catch {
            guard stillAsked(itemID, asked, previous: previous, store: store) != nil else { return true }
            fail(itemID, source: provider, reason: error.localizedDescription, previous: previous, store: store)
            return true
        }
    }

    static let appleSaleNote = "Apple Intelligence suggestion, no live price"

    /// Apple's suggestions as options: unverified, never checked on a page, with a typical price.
    static func options(_ suggestion: MoveInSuggestion, itemID: String) -> [MoveInOption] {
        suggestion.options.map { option in
            let why = option.why.map { ". \(option.tier.label): \($0)" } ?? ""
            return MoveInOption(id: "\(itemID)-apple-\(option.tier.rawValue)", name: option.name, priceINR: option.typicalPriceINR,
                                seller: option.whereSold, saleNote: appleSaleNote + why, verified: false,
                                source: suggestion.provider.rawValue)
        }
    }

    private func fail(_ itemID: String, source: HubAIProvider?, reason: String, previous: MoveInResearch, store: PlanStore) {
        putBack(itemID, MoveInResearch(state: .failed, source: source?.rawValue, on: dependencies.today(),
                                       note: Self.clippedNote(reason), failures: previous.failures + 1), store: store)
    }

    /// Writes where a run left an item. Once the owner has typed an option no run starts over the item's
    /// options, so a record that still asks for one (waiting, failed, suggested) is dropped instead.
    private func putBack(_ itemID: String, _ research: MoveInResearch, store: PlanStore) {
        if research.state != .checked, store.data.moveIn?.item(itemID)?.options.contains(where: { $0.source == nil }) == true {
            store.endMoveInResearch(itemID)
        } else {
            store.setMoveInResearch(itemID, research)
        }
    }

    static func clippedNote(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count <= MoveInResearch.noteLimit ? text : String(text.prefix(MoveInResearch.noteLimit - 1)) + "…"
    }
}
