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
    @State private var gone: LinkedApp?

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
                // Only the person can know that a list or calendar was deleted and is not just out of sight.
                if actions && line.kind == .unseen {
                    Button("It was deleted, make a new one", systemImage: "arrow.clockwise") { gone = line.app }
                        .buttonStyle(.bordered)
                        .disabled(busy)
                        .accessibilityIdentifier("linked.makeAgain.\(line.app.rawValue)")
                        .confirmationDialog("Make a new one?", isPresented: Binding(get: { gone == line.app }, set: { if !$0 { gone = nil } }),
                                            titleVisibility: .visible) {
                            Button("Make a new one") { add(LinkedKey(line.app, item), listIsGone: true) }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text(item.kind == .routine
                                ? "Only if that calendar was deleted: if it comes back, there will be two series. Then apply the Calendar preview in Connections."
                                : "Only if that list or calendar was deleted: if it comes back, there will be two.")
                        }
                }
            }
        }
        if let problem { Text(problem).font(HubType.footnote).foregroundStyle(HubTheme.cautionText) }
    }

    private func add(_ key: LinkedKey, listIsGone: Bool = false) {
        busy = true; problem = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await HubScheduleService.shared.addAgain(key, store: store, listIsGone: listIsGone) }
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
/// it, and until it is answered, the question before Hub writes to them on its own.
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
        if LinkedSyncConsent.isAsking(store) {
            LinkedSyncConsent().hubCardSurface()
        }
    }
}

/// The one-time yes (`AppleSync.agreed`): what keeping in step means and the edits waiting to go out. Until it
/// is given on this device nothing is written without a preview.
struct LinkedSyncConsent: View {
    @Environment(PlanStore.self) private var store
    @State private var sync = HubAppleSync.shared

    /// Once something is linked and a pass has looked at what is waiting.
    static func isAsking(_ store: PlanStore) -> Bool {
        store.connections.sync?.mode == .ask && store.connections.sync?.items?.isEmpty == false
            && HubAppleSync.shared.pending != nil
    }

    var body: some View {
        let pending = sync.pending ?? []
        VStack(alignment: .leading, spacing: 10) {
            Text("Keep Reminders and Calendar in step?").font(HubType.cardTitle)
                .accessibilityIdentifier("sync.consent.title")
            Text("If you say yes, a date, time, tick or to-do and money line name you change in Hub is written to its linked reminder or event without a preview. Nothing is made or removed that way.")
                .font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
            Text(pending.isEmpty ? "No edits are waiting." : "It would send these now:")
                .font(HubType.supporting)
            ForEach(Array(pending.enumerated()), id: \.offset) { index, write in
                Text(LinkedSync.describe(write, store.data))
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    .accessibilityIdentifier("sync.consent.line.\(index)")
            }
            HStack(spacing: 12) {
                Button("Keep in step") { sync.agree(store: store) }
                    .buttonStyle(.borderedProminent).tint(HubTheme.prominentFill)
                    .accessibilityIdentifier("sync.consent.agree")
                Button("Turn it off") { sync.setAutomatic(false, store: store) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("sync.consent.off")
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
