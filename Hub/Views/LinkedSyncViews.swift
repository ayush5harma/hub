import SwiftUI
import HubCore

/// What an item's own page says about its reminder or event, and "Add it again" for one deleted in Apple's
/// app. The words and their order are HubCore's (LinkedSync.lines).
struct LinkedSyncLines: View {
    let item: LinkedItem
    /// A row that is itself a button shows the words only.
    var actions = true

    @Environment(PlanStore.self) private var store
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        ForEach(Array(LinkedSync.lines(store.data, item).enumerated()), id: \.offset) { _, line in
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                Text(line.text)
                    .font(HubType.footnote)
                    .foregroundStyle(line.kind == .changed ? HubTheme.secondaryText : HubTheme.cautionText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("linked.\(line.kind).\(line.app.rawValue)")
                if actions && line.kind == .removed {
                    if item.kind == .routine {
                        Text("Add it again from the Calendar preview in Connections.")
                            .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    } else {
                        Button("Add it again", systemImage: "arrow.clockwise") { add(LinkedKey(line.app, item)) }
                            .buttonStyle(.bordered)
                            .disabled(busy)
                            .accessibilityIdentifier("linked.addAgain.\(line.app.rawValue)")
                    }
                }
            }
        }
        if let problem { Text(problem).font(HubType.footnote).foregroundStyle(HubTheme.cautionText) }
    }

    private func add(_ key: LinkedKey) {
        busy = true; problem = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await HubScheduleService.shared.addAgain(key, store: store) }
            catch { problem = error.localizedDescription }
        }
    }
}

/// The same in a Form, with no section at all where there is nothing to say.
struct LinkedSyncSection: View {
    let item: LinkedItem
    @Environment(PlanStore.self) private var store

    var body: some View {
        if !LinkedSync.lines(store.data, item).isEmpty {
            Section("Reminders and Calendar") { LinkedSyncLines(item: item) }
        }
    }
}

/// On Today: what was taken in from Reminders and Calendar since it was last read, with one Undo for all of
/// it, and once, that Hub has started writing to them on its own.
struct LinkedSyncNotices: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        let notices = store.data.linkedNotices()
        if !notices.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(LinkedSync.headline(notices)).font(HubType.cardTitle)
                    .accessibilityIdentifier("today.dates.headline")
                ForEach(Array(notices.enumerated()), id: \.offset) { index, notice in
                    Text(LinkedSync.line(notice))
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .accessibilityIdentifier("today.dates.line.\(index)")
                }
                Text("Undo changes Hub only. Reminders and Calendar keep theirs until you apply a preview in Connections.")
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                HStack(spacing: 12) {
                    Button("OK") { store.data.markLinkedNoticesSeen() }
                        .buttonStyle(.borderedProminent).tint(HubTheme.prominentFill)
                        .accessibilityIdentifier("today.dates.dismiss")
                    Button("Undo") { store.data.undoLinkedChanges() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("today.dates.undo")
                }
                .buttonBorderShape(.capsule)
                .controlSize(.large)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubCardSurface()
        }
        if let sync = store.connections.sync, sync.firstWrite != nil, sync.firstWriteSeen != true {
            VStack(alignment: .leading, spacing: 10) {
                Text("Hub updated a reminder or event").font(HubType.cardTitle)
                Text("Linked items now stay in step on their own. Turn this off under Reminders & calendars.")
                    .font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    .accessibilityIdentifier("today.sync.first")
                Button("OK") {
                    var next = sync
                    next.firstWriteSeen = true
                    store.connections.sync = next
                }
                .buttonStyle(.borderedProminent).tint(HubTheme.prominentFill)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("today.sync.ok")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hubCardSurface()
        }
    }
}
