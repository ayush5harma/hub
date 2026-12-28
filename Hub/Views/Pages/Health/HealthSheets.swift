import SwiftUI
import HubCore

/// Changing the sprint start: a new cycle that keeps every earlier checkpoint, or the same cycle with a
/// mistyped day corrected. After saving, the same sheet offers to bring Reminders and Calendar along.
/// The picker opens on today for a new cycle: it used to open on the old start, so the calendar showed
/// that month and a restart meant for today saved a day near the old start instead. It uses the date field
/// every form uses, and shows the new last day before saving, so it does not have to be worked out afterwards.
struct HealthRestartSheet: View {
    enum Change: Equatable { case newCycle, fixDate }

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var change = Change.newCycle
    @State private var iso = HealthRestartSheet.startDate(for: HealthRestartSheet.initialDate())
    @State private var confirm = false
    @State private var saved: HealthSprintMovedView.Change?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            if let saved {
                HealthSprintMovedView(change: saved) { dismiss() }
            } else {
                form
            }
        }
        .tint(HubTheme.Area.health.tint)
        .presentationDetents(saved == nil ? [.medium, .large] : [.large])
    }

    private var form: some View {
        Form {
            if currentStart != nil {
                Section("What changed") {
                    choice(.newCycle, "Start a new cycle",
                           "The sprint begins again. Sprint checkpoints are unticked and the old cycle is kept.",
                           identifier: "health.restart.newCycle")
                    choice(.fixDate, "Fix the date",
                           "The day was entered wrongly. Dates move, ticks stay and no new cycle starts.",
                           identifier: "health.restart.fix")
                }
            }
            Section {
                HubDateField("Sprint starts", iso: $iso, identifier: "health.restart.date", clearable: false)
                if let last = lastDay {
                    LabeledContent("Day \(store.healthWorkspace.durationDays)", value: HubFormat.weekdayDate(last))
                        .accessibilityIdentifier("health.restart.lastDay")
                }
                if let current = currentStart {
                    LabeledContent("Current start", value: HubFormat.weekdayDate(current))
                }
            } header: {
                Text("Day 1")
            } footer: {
                Text("Sprint checkpoints move; fixed medical or medication dates stay as recorded. Next, Hub offers to move the reminders and calendar blocks it made.")
            }
            if let error {
                Section {
                    Label {
                        Text(error)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
        }
        .navigationTitle("Sprint start")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Continue") { confirm = true } }
        }
        .confirmationDialog(change == .fixDate ? "Move the sprint start to \(HubFormat.weekdayDate(iso))?"
                                               : "Start a cycle on \(HubFormat.weekdayDate(iso))?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Save sprint start") { save() }
        } message: {
            Text(change == .fixDate ? "Ticks and history stay as they are."
                                    : "Your existing history will be kept, and this can be undone until Hub is closed.")
        }
    }

    private func choice(_ value: Change, _ title: String, _ detail: String, identifier: String) -> some View {
        Button {
            // Each choice starts on its usual day, unless a day was already picked.
            let today = Self.startDate(for: Self.initialDate())
            if value == .fixDate, iso == today, let current = currentStart { iso = current }
            if value == .newCycle, iso == currentStart { iso = today }
            change = value
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark").fontWeight(.semibold)
                    .opacity(change == value ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(change == value ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func save() {
        let before = store.healthWorkspace
        let fixing = change == .fixDate && currentStart != nil
        do {
            let next = fixing ? try HealthEngine.correctingStart(before, startDate: iso)
                              : try HealthEngine.restart(before, startDate: iso)
            guard next != before else { dismiss(); return }
            store.healthWorkspace = next
            if !fixing { SprintUndoSlot.shared.hold(before: before, after: next) }
            // A first start has nothing behind it to move or take back.
            if before.startDate.isEmpty { dismiss() } else { saved = fixing ? .fixed : .restarted }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var lastDay: String? { Self.lastDay(start: iso, days: store.healthWorkspace.durationDays) }

    /// The cycle's last day for a start, in the plan's calendar; nil without a length or a real day.
    static func lastDay(start: String, days: Int) -> String? {
        guard days > 0, let first = HubISODate.date(start),
              let end = HealthEngine.calendar.date(byAdding: .day, value: days - 1, to: first) else { return nil }
        return HealthEngine.dateString(end)
    }

    private var currentStart: String? {
        let start = store.healthWorkspace.startDate
        return HealthEngine.date(start) == nil ? nil : start
    }

    /// Today, never the current start: the restart is almost always "from today".
    static func initialDate(now: Date = Date()) -> Date { HealthEngine.calendar.startOfDay(for: now) }

    /// The day saved for a picked date: the calendar day in India time, the zone the picker shows.
    static func startDate(for picked: Date) -> String { HealthEngine.dateString(picked) }
}

/// Marking a checkpoint writes to the store here, so each page stays a view of the record. Routines
/// have no check-off since 3.1: nothing here writes a health log.
@MainActor enum HealthActions {
    static func toggleCheckpoint(_ milestoneID: String, in store: PlanStore) {
        var next = store.healthWorkspace
        guard let index = next.milestones.firstIndex(where: { $0.id == milestoneID }) else { return }
        next.milestones[index].completed.toggle()
        store.healthWorkspace = next
    }
}
