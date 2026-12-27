import SwiftUI
import HubCore

/// Changing the sprint start: a new cycle that keeps every earlier checkpoint.
/// The picker opens on today: it used to open on the old start, so the calendar showed that month and
/// a restart meant for today saved a day near the old start instead. It uses the date field every form uses,
/// and shows the new last day before saving, so it does not have to be worked out afterwards.
struct HealthRestartSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var iso = HealthRestartSheet.startDate(for: HealthRestartSheet.initialDate())
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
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
                    Text("A changed date creates a new cycle. Checkpoint history is retained. Sprint checkpoints move; fixed medical or medication dates stay as recorded. Review connected reminders and calendars after changing the start.")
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
            .confirmationDialog("Start a cycle on \(HubFormat.weekdayDate(iso))?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Save sprint start") {
                    do {
                        store.healthWorkspace = try HealthEngine.restart(store.healthWorkspace, startDate: iso)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            } message: {
                Text("Your existing history will be kept. Connected records need explicit reconciliation.")
            }
        }
        .tint(HubTheme.Area.health.tint)
        .presentationDetents([.medium, .large])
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
