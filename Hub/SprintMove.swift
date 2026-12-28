import Foundation
import Observation
import HubCore

/// Bringing Reminders and Calendar to a sprint's new dates, on the sheet that moved them. It runs the
/// same Preview and Apply as Connections and writes only on the person's tap.
@MainActor protocol SprintScheduling: AnyObject {
    /// Screen tests only: treat Reminders and Calendar as already in use.
    var assumesEarlierApply: Bool { get }
    func previewHealthReminders(store: PlanStore) async throws -> HubSchedulePreview
    func syncHealthReminders(store: PlanStore, expectedPreviewID: UUID) async throws -> String
    func previewHealthCalendar(store: PlanStore) async throws -> HubSchedulePreview
    func syncHealthCalendar(store: PlanStore, expectedPreviewID: UUID) async throws -> String
}

extension HubScheduleService: SprintScheduling {
    var assumesEarlierApply: Bool { false }
}

/// What the two previews would write, counted the way the sheet says it.
struct SprintMoveSummary: Equatable {
    var reminders = 0
    var blocks = 0
    var removals = 0
    /// Listed but not written: skipped or in conflict.
    var leftAlone = 0

    init(reminders: [HubSchedulePreviewRow], calendar: [HubSchedulePreviewRow]) {
        self.reminders = reminders.filter { ["Create", "Update"].contains($0.action) }.count
        blocks = calendar.filter { ["Create", "Update", "Replace future"].contains($0.action) }.count
        removals = (reminders + calendar).filter { ["Remove", "Remove future"].contains($0.action) }.count
        leftAlone = (reminders + calendar).filter { ["Skip", "Conflict"].contains($0.action) }.count
    }

    var headline: String {
        let parts = [reminders > 0 ? HubFormat.count(reminders, "reminder") : nil,
                     blocks > 0 ? HubFormat.count(blocks, "calendar block") : nil].compactMap { $0 }
        if !parts.isEmpty { return "Update \(parts.joined(separator: " and ")) to the new dates" }
        if removals > 0 { return "Remove \(HubFormat.count(removals, "old entry", "old entries"))" }
        return "Nothing to change"
    }
    /// The removals under a headline about updates.
    var note: String? {
        (reminders > 0 || blocks > 0) && removals > 0
            ? "Also removes \(HubFormat.count(removals, "old entry", "old entries")) that no longer belong." : nil
    }
}

@MainActor @Observable
final class SprintMove {
    private(set) var reminders: HubSchedulePreview?
    private(set) var calendar: HubSchedulePreview?
    private(set) var problems: [String] = []
    private(set) var results: [String] = []
    private(set) var busy = false
    private(set) var loaded = false
    let usesReminders: Bool
    let usesCalendar: Bool
    private let scheduler: any SprintScheduling

    /// Only what Hub has written before is moved: a person who never added reminders is not offered
    /// new ones here. A checkpoint link is that evidence; the last-sync time of reminders is not,
    /// because the money roadmap's reminders set it too.
    init(store: PlanStore, scheduler: (any SprintScheduling)? = nil) {
        let scheduler = scheduler ?? SprintMove.launchScheduler()
        self.scheduler = scheduler
        let workspace = store.healthWorkspace
        let milestones = workspace.milestones + workspace.archivedCycles.flatMap(\.milestones)
        func has(_ link: KeyPath<HealthMilestone, String?>) -> Bool { milestones.contains { !($0[keyPath: link] ?? "").isEmpty } }
        usesReminders = scheduler.assumesEarlierApply || has(\.reminderID)
        usesCalendar = scheduler.assumesEarlierApply || !store.connections.lastCalendarSync.isEmpty || has(\.calendarEventID)
    }

    var isInUse: Bool { usesReminders || usesCalendar }
    var summary: SprintMoveSummary { SprintMoveSummary(reminders: reminders?.rows ?? [], calendar: calendar?.rows ?? []) }
    var canApply: Bool { !busy && ((reminders?.writableCount ?? 0) > 0 || (calendar?.writableCount ?? 0) > 0) }

    /// Reads and compares; writes nothing. Either side may fail without hiding the other.
    func load(store: PlanStore) async {
        guard !busy, !loaded else { return }
        busy = true
        defer { busy = false; loaded = true }
        if usesReminders {
            do { reminders = try await scheduler.previewHealthReminders(store: store) }
            catch { problems.append("Reminders: \(error.localizedDescription)") }
        }
        if usesCalendar {
            do { calendar = try await scheduler.previewHealthCalendar(store: store) }
            catch { problems.append("Calendar: \(error.localizedDescription)") }
        }
    }

    func apply(store: PlanStore) async {
        guard canApply else { return }
        busy = true; problems = []
        defer { busy = false }
        do {
            if let shown = reminders, shown.writableCount > 0 {
                results.append(try await scheduler.syncHealthReminders(store: store, expectedPreviewID: shown.id))
                reminders = nil
            }
            if let shown = calendar, shown.writableCount > 0 {
                // Applying reminders can relink checkpoints, which an earlier calendar preview does
                // not allow for. Read again, and write only if it lists exactly what was on screen.
                let fresh = try await scheduler.previewHealthCalendar(store: store)
                guard fresh.rows == shown.rows else {
                    calendar = fresh
                    problems = ["Calendar changed since the preview. Look at it again, then tap Apply."]
                    return
                }
                results.append(try await scheduler.syncHealthCalendar(store: store, expectedPreviewID: fresh.id))
                calendar = nil
            }
            // Everything with a change is written; what was only listed is no longer of use.
            reminders = nil
            calendar = nil
        } catch {
            problems = [error.localizedDescription]
            // A preview goes stale (ten minutes, or a change in Apple's app) and is then refused for
            // good, so whatever is still unwritten is read again and shown for another tap.
            if reminders != nil { reminders = try? await scheduler.previewHealthReminders(store: store) }
            if calendar != nil { calendar = try? await scheduler.previewHealthCalendar(store: store) }
        }
    }

    static func launchScheduler() -> any SprintScheduling {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(SprintScheduleStub.argument) { return SprintScheduleStub() }
        #endif
        return HubScheduleService.shared
    }
}

/// The last restart, so it can be taken back once. In memory only: it goes when Hub quits.
@MainActor @Observable
final class SprintUndoSlot {
    static let shared = SprintUndoSlot()
    private var held: HealthRestartUndo?

    func hold(before: HealthWorkspace, after: HealthWorkspace) {
        let undo = HealthRestartUndo(before: before, after: after)
        held = undo.applies(to: after) ? undo : nil
    }
    /// The start the undo would bring back, while it still applies.
    func previousStart(for workspace: HealthWorkspace) -> String? {
        held.flatMap { $0.applies(to: workspace) ? $0.before.startDate : nil }
    }
    func undo(in store: PlanStore) throws {
        guard let held else { return }
        store.healthWorkspace = try held.undone(store.healthWorkspace)
        self.held = nil
    }
}

#if DEBUG
/// Reminders and Calendar for screen tests (`-HubScheduleStub`): lists what the plan's dates would
/// write and says it saved, touching neither app.
@MainActor final class SprintScheduleStub: SprintScheduling {
    static let argument = "-HubScheduleStub"
    let assumesEarlierApply = true

    private func preview(_ kind: String, _ rows: [HubSchedulePreviewRow]) -> HubSchedulePreview {
        HubSchedulePreview(kind: kind, destination: "Stub", rows: rows, createdAt: Date())
    }
    func previewHealthReminders(store: PlanStore) async throws -> HubSchedulePreview {
        let workspace = store.healthWorkspace
        return preview("Reminders", workspace.milestones.filter { !$0.completed }.compactMap { milestone in
            HealthEngine.scheduledDate(for: milestone, in: workspace).map {
                HubSchedulePreviewRow(id: milestone.id, title: milestone.title, action: "Update", detail: $0, revision: "")
            }
        })
    }
    func previewHealthCalendar(store: PlanStore) async throws -> HubSchedulePreview {
        preview("Calendar", store.healthWorkspace.habits.filter(\.enabled).map {
            HubSchedulePreviewRow(id: "routine-\($0.id)", title: $0.title, action: "Replace future",
                                  detail: "From \(store.healthWorkspace.startDate)", revision: "")
        })
    }
    func syncHealthReminders(store: PlanStore, expectedPreviewID: UUID) async throws -> String { "Stub saved the reminders." }
    func syncHealthCalendar(store: PlanStore, expectedPreviewID: UUID) async throws -> String { "Stub saved the calendar blocks." }
}
#endif
