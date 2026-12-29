import Foundation
import Observation
@preconcurrency import EventKit
import HubCore
import UIKit

/// Where linked reminders and events are read and written: EventKit in the app, a stand-in in screen tests.
@MainActor protocol AppleRecords {
    /// nil for an app Hub has not been given access to. Never asks for it.
    func read() async -> (reminders: [LinkedSync.Record]?, events: [LinkedSync.Record]?)
    /// Writes what it can of `writes` to the items the last `read` found, and returns those written.
    /// Whether an item not among those read exists all the same.
    func stillThere(_ key: LinkedKey, plan: PlanData) -> Bool
    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write]
}

/// Keeps the plan and the reminders and events linked to it in step. Every decision is HubCore's
/// (LinkedSync); this only reads, asks and writes. It runs on open, on coming to the front, when
/// Reminders or Calendar change and after the plan changes, and never in the background.
@MainActor @Observable
final class HubAppleSync {
    static let shared = HubAppleSync()

    @ObservationIgnored var records: any AppleRecords
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var last: Task<Void, Never>?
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
                MainActor.assumeIsolated { HubAppleSync.shared.schedule() }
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
            try? await Task.sleep(for: .seconds(5))
            await run(store: store)
        }
    }

    private func pass(store: PlanStore, now: Date) async {
        guard store.recovery == nil, !store.isSample, !(records is HubScheduleService) || Self.mayReachApple else { return }
        // Nothing is written behind the person's back: an action run by Siri is taken up when Hub next opens.
        guard UIApplication.shared.applicationState != .background else { return }
        let read = await records.read()
        guard read.reminders != nil || read.events != nil else { return }
        // Nothing below waits, so the plan cannot change between being read and being written back.
        let today = HealthEngine.dateString(now)
        let observed = LinkedSync.observe(store.data, reminders: read.reminders, events: read.events, today: today,
                                          amount: HubFormat.fullRupees)
        let automatic = store.connections.sync?.isAutomatic ?? true
        let looked = LinkedSync.confirmGone(observed, stillThere: { records.stillThere($0, plan: store.data) },
                                            suspected: Set(suspected.filter { now.timeIntervalSince($0.value) >= 4 }.keys))
        let fresh = !looked.suspected.isSubset(of: suspected.keys)
        suspected = Dictionary(uniqueKeysWithValues: looked.suspected.map { ($0, suspected[$0] ?? now) })
        if fresh { lookAgain(store: store) }
        let result = LinkedSync.reconcile(store.data, observed: looked.observed, today: today, automatic: automatic)
        if result.plan.hubConnections?.sync != store.data.hubConnections?.sync { store.data = result.plan }
        guard !result.writes.isEmpty else { return }
        let written = records.write(result.writes, plan: store.data)
        if !written.isEmpty { store.data = LinkedSync.wrote(store.data, written, today: today) }
    }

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

    func setAutomatic(_ on: Bool, store: PlanStore) {
        var sync = store.connections.sync ?? AppleSync()
        sync.automatic = on ? nil : false
        store.connections.sync = sync
    }
}

#if DEBUG
/// Screen tests only: `-HubScheduleStubMoved` answers the first read with the plan's own checkpoint dates and
/// every later one with the first two open reminders moved two days on. No Apple record is read or written.
@MainActor final class MovedRecordsStub: AppleRecords {
    static let argument = "-HubScheduleStubMoved"
    private var first: [LinkedSync.Record]?

    func stillThere(_ key: LinkedKey, plan: PlanData) -> Bool { false }

    func read() async -> (reminders: [LinkedSync.Record]?, events: [LinkedSync.Record]?) {
        if let first {
            let moved = first.enumerated().map { index, record in
                var copy = record
                if index < 2, let moment = record.moment, let day = HealthEngine.date(moment.day),
                   let later = HealthEngine.calendar.date(byAdding: .day, value: 2, to: day) {
                    copy.moment = LinkedMoment(day: HealthEngine.dateString(later), time: moment.time)
                }
                return copy
            }
            return (moved, nil)
        }
        let plan = PlanStore.shared.data
        guard let workspace = plan.healthWorkspace else { return (nil, nil) }
        let cycle = workspace.cycleID ?? workspace.startDate
        let records = workspace.milestones.filter { !$0.completed }.map { milestone in
            let counted = milestone.dayOffset != nil && (milestone.fixedDate ?? "").isEmpty
            return LinkedSync.Record(
                id: "stub-\(milestone.id)",
                url: HubLink.health("milestone", milestone.id, cycle: counted ? cycle : nil).absoluteString,
                title: milestone.title, moment: plan.linkedMoment(LinkedItem(.checkpoint, milestone.id)), done: false)
        }
        first = records
        return (records, nil)
    }

    func write(_ writes: [LinkedSync.Write], plan: PlanData) -> [LinkedSync.Write] { writes }
}
#endif
