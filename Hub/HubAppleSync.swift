import Foundation
import Observation
@preconcurrency import EventKit
import HubCore
import UIKit

/// Where linked reminders and events are read and written: EventKit in the app, a stand-in in screen tests.
@MainActor protocol AppleRecords {
    /// Never asks for access.
    func read(_ window: CalendarWindow?) async -> AppleSnapshot
    /// Which of the items not among those read exist all the same.
    func present(_ keys: [LinkedKey], plan: PlanData, window: CalendarWindow?) async -> [LinkedKey: String]
    /// Writes what it can of `writes` to the items the last `read` found, and returns those written.
    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write]
}

/// Keeps the plan and the reminders and events linked to it in step. Every decision is HubCore's
/// (LinkedSync); this only reads, asks and writes. It runs on open, on coming to the front, when
/// Reminders or Calendar change and after the plan changes, and never in the background.
@MainActor @Observable
final class HubAppleSync {
    static let shared = HubAppleSync()

    @ObservationIgnored var records: any AppleRecords
    /// What would be written once the person says yes, as the last pass found it; nil before any pass.
    private(set) var pending: [LinkedSync.Write]?
    /// What would be taken in once the person says yes.
    private(set) var incoming: [LinkedSync.Write] = []
    /// What became of the ticks the last Undo took back, until it is read.
    private(set) var undone: [String] = []
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var last: Task<Void, Never>?
    /// Counts what Reminders and Calendar reported changed, to tell a read that is already out of date.
    @ObservationIgnored private var storeChanges = 0
    /// What a pass could not find, and since when: only one still missing on a later look is reported deleted.
    @ObservationIgnored private var suspected: [LinkedKey: Date] = [:]

    init() {
        #if DEBUG
        records = ProcessInfo.processInfo.arguments.contains(MovedRecordsStub.argument)
            ? MovedRecordsStub() : HubScheduleService.shared
        #else
        records = HubScheduleService.shared
        #endif
    }

    func start() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    HubAppleSync.shared.storeChanges += 1
                    HubAppleSync.shared.schedule()
                }
            }
        }
        schedule()
    }

    /// One pass a second after the last reason for one, so a burst of changes makes one.
    func schedule() {
        // A test of the app's own code has its own stores and must not reach the simulator's or device's.
        guard NSClassFromString("XCTestCase") == nil else { return }
        waiting?.cancel()
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            waiting = nil
            await run(store: PlanStore.shared)
        }
    }

    /// One pass at a time: two overlapping could read before the other wrote, and take what it replaced for a
    /// change made outside.
    func run(store: PlanStore, now: Date = Date()) async {
        let previous = last
        let next = Task { @MainActor in
            await previous?.value
            await pass(store: store, now: now)
        }
        last = next
        await next.value
    }

    private func lookAgain(store: PlanStore) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(LinkedSync.removalGap + 1))
            await run(store: store)
        }
    }

    private func pass(store: PlanStore, now: Date) async {
        guard store.recovery == nil, !store.isSample, !(records is HubScheduleService) || Self.mayReachApple else { return }
        // Nothing is written behind the person's back: an action run by Siri is taken up when Hub next opens.
        guard UIApplication.shared.applicationState != .background else { return }
        // The reading is off the main thread, so the plan or the stores can change under it, as when a preview is
        // applied. Such a read would give an old date back to the plan, so it is made again.
        for _ in 0..<3 {
            let revision = store.revision, changes = storeChanges
            let window = LinkedSync.eventWindow(store.data, today: now)
            let read = await records.read(window)
            guard read.reminders != nil || read.events != nil else { return }
            #if DEBUG
            linkTestToDo(store: store, reminders: read.reminders)
            #endif
            guard revision == store.revision, changes == storeChanges else { continue }
            let today = HealthEngine.dateString(now)
            let observed = LinkedSync.observe(store.data, reminders: read.reminders, events: read.events, today: today,
                                              amount: HubFormat.fullRupees)
            let missing = observed.filter { $0.found == nil }.map(\.key)
            let there = missing.isEmpty ? [:] : await records.present(missing, plan: store.data, window: window)
            guard revision == store.revision, changes == storeChanges else { continue }
            // Nothing below waits, so the plan cannot change between being read and being written back.
            let looked = LinkedSync.confirmGone(observed, plan: store.data, places: read.places,
                                                held: LinkedSync.held(read.reminders, read.events),
                                                stillThere: { there[$0] != nil }, placeOf: { there[$0] },
                                                suspected: suspected, now: now)
            let fresh = looked.suspected.keys.contains { suspected[$0] == nil }
            suspected = looked.suspected
            if fresh { lookAgain(store: store) }
            let result = LinkedSync.reconcile(store.data, observed: looked.observed, today: today, now: now)
            pending = result.pending
            incoming = result.incoming
            if result.plan.hubConnections?.sync != store.data.hubConnections?.sync { store.data = result.plan }
            guard !result.writes.isEmpty else { return }
            let written = records.write(result.writes, plan: store.data)
            if !written.isEmpty { store.data = LinkedSync.wrote(store.data, written, today: today) }
            return
        }
        schedule()
    }

    #if DEBUG
    /// `-HubLinkToDo <title>`, only in a launch confined to a test's list: links the plan's first open to-do to
    /// the reminder of that title there, since the app has no screen that does it.
    private func linkTestToDo(store: PlanStore, reminders: [LinkedSync.Record]?) {
        let arguments = ProcessInfo.processInfo.arguments
        guard HubScheduleService.onlyTitle != nil, let index = arguments.firstIndex(of: "-HubLinkToDo"),
              index + 1 < arguments.count, let found = reminders?.first(where: { $0.title == arguments[index + 1] }),
              let task = store.data.tasks.firstIndex(where: { !$0.isRetired && !$0.complete }) else { return }
        let identifier = found.externalID.isEmpty ? found.id : found.externalID
        if store.data.tasks[task].reminderID != identifier { store.data.tasks[task].reminderID = identifier }
    }
    #endif

    private static let mayReachApple: Bool = {
        #if DEBUG
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        return LinkedSync.maySync(underTest: NSClassFromString("XCTestCase") != nil,
                                  stubbedSchedule: ProcessInfo.processInfo.arguments.contains(SprintScheduleStub.argument),
                                  standInPlan: PlanStore.launchDirectory() != nil,
                                  confined: HubScheduleService.onlyTitle != nil, simulator: simulator)
        #else
        return true
        #endif
    }()

    /// The one-time yes, given after the list of waiting edits was on screen.
    func agree(store: PlanStore) {
        var sync = store.connections.sync ?? AppleSync()
        sync.agreed = true
        store.connections.sync = sync
        pending = nil
        incoming = []
        schedule()
    }

    /// Undo on the notice. A tick is taken off its reminder by the pass that follows, and what that came to is
    /// said from what was written, not from what was meant.
    func undo(store: PlanStore) async {
        let ticks = store.data.linkedNotices().filter { $0.kind == .done }.map(\.key)
        store.data.undoLinkedChanges()
        undone = []
        guard !ticks.isEmpty else { return }
        await run(store: store)
        let said = LinkedSync.afterUndo(store.data, ticks)
        store.data = said.plan
        undone = said.lines
    }

    func readUndone() { undone = [] }

    /// Either way the yes is forgotten: switched on again, Hub shows what is waiting before it writes.
    func setAutomatic(_ on: Bool, store: PlanStore) {
        var sync = store.connections.sync ?? AppleSync()
        sync.automatic = on ? nil : false
        sync.agreed = nil
        pending = nil
        incoming = []
        store.connections.sync = sync
    }
}

#if DEBUG
/// Screen tests only: `-HubScheduleStubMoved` answers the first read with the plan's own checkpoint dates and
/// every later one with the first two open reminders moved two days on. No Apple record is read or written.
@MainActor final class MovedRecordsStub: AppleRecords {
    static let argument = "-HubScheduleStubMoved"
    private var first: [LinkedSync.Record]?

    func present(_ keys: [LinkedKey], plan: PlanData, window: CalendarWindow?) async -> [LinkedKey: String] { [:] }

    func read(_ window: CalendarWindow?) async -> AppleSnapshot {
        if let first {
            let moved = first.enumerated().map { index, record in
                var copy = record
                if index < 2, let moment = record.moment, let day = HealthEngine.date(moment.day),
                   let later = HealthEngine.calendar.date(byAdding: .day, value: 2, to: day) {
                    copy.moment = LinkedMoment(day: HealthEngine.dateString(later), time: moment.time)
                }
                return copy
            }
            return AppleSnapshot(reminders: moved, places: ["stub"])
        }
        let plan = PlanStore.shared.data
        guard let workspace = plan.healthWorkspace else { return AppleSnapshot() }
        let cycle = workspace.cycleID ?? workspace.startDate
        let records = workspace.milestones.filter { !$0.completed }.map { milestone in
            let counted = milestone.dayOffset != nil && (milestone.fixedDate ?? "").isEmpty
            return LinkedSync.Record(
                id: "stub-\(milestone.id)",
                url: HubLink.health("milestone", milestone.id, cycle: counted ? cycle : nil).absoluteString,
                title: milestone.title, moment: plan.linkedMoment(LinkedItem(.checkpoint, milestone.id)), done: false,
                place: "stub")
        }
        first = records
        return AppleSnapshot(reminders: records, places: ["stub"])
    }

    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write] { writes }
}
#endif
