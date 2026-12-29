import SwiftUI
import HubCore

struct HubConnectionsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(PlanStore.self) private var store
    @State private var service = HubScheduleService.shared
    @State private var preview: HubSchedulePreview?
    @State private var busy = false
    @State private var feedback: String?
    @State private var error: String?
    @State private var confirmingCalendarApply = false

    var body: some View {
        @Bindable var editable = store
        @Bindable var connection = service
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // A pill keeps to one line, and was cut to "Preview bef..." at accessibility sizes.
                    if dynamicTypeSize.isAccessibilitySize {
                        Label("Preview before apply", systemImage: "eye")
                            .font(.caption2.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
                    } else {
                        HubPill(text: "Preview before apply", tone: .tint(HubTheme.Area.home.tint), symbol: "eye")
                    }
                    Text("Your plan, where you use it.").font(.title3.weight(.semibold))
                    Text("Grant access, choose a destination, and review a preview. Hub creates and removes Apple records only when you tap Apply, after a local backup. Items it has linked can also stay in step on their own.")
                        .font(.subheadline).foregroundStyle(HubTheme.secondaryText)
                }
                .padding(.vertical, 4)
            }
            // A debug launch confined to one list and calendar says so; a test on a device waits for this.
            if let only = HubScheduleService.onlyTitle {
                Section { Text("This launch sees only the list and calendar named \(only).").accessibilityIdentifier("connections.only") }
            }
            Section("Keep in step") {
                Toggle("Keep in step automatically", isOn: Binding(
                    get: { store.connections.sync?.isAutomatic ?? true },
                    set: { HubAppleSync.shared.setAutomatic($0, store: store); preview = nil }))
                    .accessibilityIdentifier("connections.autoSync")
                Text("On, after your one-time yes: a date, time or tick changed on a linked item, and the name of a to-do or money line, is copied both ways while Hub is open. Before it, and when off, neither side changes by itself and a difference is marked Check. Making, removing and replacing always wait for Apply.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
                if LinkedSyncConsent.isAsking(store) { LinkedSyncConsent() }
            }
            Section("Reminders") {
                Button("Allow access & load lists", systemImage: "checklist") {
                    run { try await service.loadReminderDestinations(store: store); feedback = "Writable reminder lists loaded. No reminders changed." }
                }
                Picker("Destination list", selection: $editable.connections.reminderListID) {
                    Text(store.connections.calendarRules.reminderListByName
                         ? "Automatic · unique Master Plan or Hub Health" : "Automatic · default list").tag("")
                    ForEach(service.reminderDestinations) { Text($0.title).tag($0.id) }
                    if !store.connections.reminderListID.isEmpty && !service.reminderDestinations.contains(where: { $0.id == store.connections.reminderListID }) {
                        Text("Saved list · load to verify").tag(store.connections.reminderListID)
                    }
                }
                Button("Preview Health reminder changes") {
                    run { preview = try await service.previewHealthReminders(store: store) }
                }.accessibilityIdentifier("connections.previewReminders")
                Text("Milestone reminders use dates from this sprint. Missing legacy identifiers are shown as conflicts and skipped. Completed reminders are retained; open ones of a removed checkpoint or an earlier start date are listed for removal.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
                Text("Last applied: \(store.connections.lastReminderSync.isEmpty ? "Never in this app" : HubFormat.timestamp(store.connections.lastReminderSync))")
                    .font(.caption).foregroundStyle(HubTheme.secondaryText)
            }
            Section("Calendar") {
                Button("Allow access & load calendars", systemImage: "calendar") {
                    run { try await service.loadCalendarDestinations(store: store); feedback = "Writable calendars loaded. No events changed." }
                }
                NavigationLink {
                    HubLeftAloneCalendarsView()
                } label: {
                    LabeledContent("Calendars to leave alone", value: leftAloneSummary)
                }
                .accessibilityIdentifier("connections.leftAlone")
                Picker("Destination calendar", selection: Binding(
                    get: { store.connections.eventCalendarID },
                    set: { store.connections.chooseEventCalendar($0) })) {
                    Text(automaticName.isEmpty ? "Automatic · default calendar" : "Automatic · iCloud \(automaticName)").tag("")
                    ForEach(service.calendarDestinations) { Text($0.title).tag($0.id) }
                    if !store.connections.eventCalendarID.isEmpty && !service.calendarDestinations.contains(where: { $0.id == store.connections.eventCalendarID }) {
                        Text("Saved calendar · load to verify").tag(store.connections.eventCalendarID)
                    }
                }
                // Only a plan from before the setting can have Ask Hub adding elsewhere than the picker says.
                if store.connections.sendsNewEventsElsewhere(chosenTitle: chosenCalendarName) {
                    Button("Send Ask Hub and Siri events here too") { store.connections.sendNewEventsToTheChosenCalendar() }
                        .accessibilityIdentifier("connections.newEventsHere")
                }
                Button("Preview Health calendar changes") {
                    run { preview = try await service.previewHealthCalendar(store: store) }
                }.accessibilityIdentifier("connections.previewCalendar")
                Text(calendarNote + " A series you already keep in Calendar with the same title, days and start time is adopted, not copied. Timed blocks repeat through the sprint's last day. Hub replaces only its own future series, and deletes a single block only when it made it and its checkpoint was removed or is recorded on another date; the preview lists each deletion. Past entries and your own events are retained. Checkpoints are planning blocks, not appointments.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
                Text("Last applied: \(store.connections.lastCalendarSync.isEmpty ? "Never in this app" : HubFormat.timestamp(store.connections.lastCalendarSync))")
                    .font(.caption).foregroundStyle(HubTheme.secondaryText)
            }
            Section("Clinical checkpoints") {
                Toggle("I confirmed current checkpoint instructions with my clinician", isOn: $connection.clinicalItemsConfirmed)
                Text("Off by default each app session. This only allows reviewed clinical checkpoints into the preview. Medication, supplement and clinical routines are never mirrored into Calendar. A restart does not extend a course.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
            }
            if let preview {
                Section {
                    Text("\(preview.writableCount) proposed changes · \(preview.rows.count) items reviewed")
                        .font(.headline)
                        .accessibilityIdentifier("connections.headline")
                    ForEach(preview.rows) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.title).accessibilityIdentifier("connections.row.title.\(item.id)")
                                Spacer()
                                Text(item.action).font(.caption.weight(.semibold))
                                    .foregroundStyle(["Conflict", "Check", "Removed", "Remove", "Remove future"].contains(item.action) ? HubTheme.cautionText : HubTheme.secondaryText)
                                    .accessibilityIdentifier("connections.row.action.\(item.id)")
                            }
                            Text(item.detail).font(.caption).foregroundStyle(HubTheme.secondaryText)
                                .accessibilityIdentifier("connections.row.detail.\(item.id)")
                            if item.action == "Removed" {
                                Button("Add it again") { addAgain(item, in: preview.kind) }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("connections.addAgain.\(item.id)")
                            }
                        }
                    }
                    Text("Apply is in the bar below. A private local backup is saved before records are changed. Read the result below for actual counts and any skipped conflicts.")
                        .font(.footnote).foregroundStyle(HubTheme.secondaryText)
                } header: {
                    Text("\(preview.kind) preview · \(preview.destination)")
                        .accessibilityIdentifier("connections.destination")
                }
            }
            if busy { Section { ProgressView("Working…") } }
            if let error { Section("Could not complete") { Text(error).foregroundStyle(HubTheme.cautionText).textSelection(.enabled)
                .accessibilityIdentifier("connections.error") } }
            if let feedback { Section("Result") { Text(feedback).textSelection(.enabled).accessibilityIdentifier("connections.result") } }
            if !store.connections.syncNote.isEmpty { Section("Last saved result") { Text(store.connections.syncNote).font(.footnote) } }
            Section("Home Screen widget") {
                Text(store.widgetMessage ?? "Latest saved summary shared with the Hub widget.")
                    .font(.footnote).foregroundStyle(store.widgetMessage == nil ? HubTheme.secondaryText : HubTheme.cautionText)
                Button("Refresh widget", systemImage: "arrow.clockwise") { store.publishWidget() }
                Text("The widget shows a dated saved summary. On your Home Screen, touch and hold an empty area, choose Edit → Add Widget, search for Hub, and choose the extra-large portrait layout when available. Place it manually where you want it.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
                Text("Shared storage errors appear above. Open Hub and refresh after changing the saved plan.")
                    .font(.caption).foregroundStyle(HubTheme.secondaryText)
            }
            Section("Siri & Shortcuts") {
                Text("In Shortcuts, add a Hub action to open Health, review Finance, or add a reminder to your selected list. Run the shortcut by its name with Siri.")
                Text("Examples: ‘Open Health in Hub’, ‘Add a reminder in Hub’. Weight and other measurements go in Apple Health. Available actions appear under Hub in the Shortcuts app.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
            }
            Section("Existing Apple records") {
                Text("Only items Hub made or the plan links to are ever changed. This preview shows what this \(HubDevice.name) can match. Unmatched historical records are retained for review in Apple’s apps.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
            }
        }
        .hubReadableList()
        .navigationTitle("Connections")
        .task { service.readCalendarsIfAllowed() }
        // As large, the title was drawn over the rows (iOS 27.0 simulator, 27 Dec 2026).
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { applyBar }
        .disabled(busy)
        .onChange(of: store.connections.reminderListID) { _, _ in preview = nil }
        .onChange(of: store.connections.eventCalendarID) { _, _ in preview = nil }
        .onChange(of: rules) { _, _ in preview = nil }
        .onChange(of: service.clinicalItemsConfirmed) { _, _ in preview = nil }
    }
    private var rules: HubCalendarRules { store.connections.calendarRules }
    private var automaticName: String { store.connections.automaticEventCalendarName }
    private var leftAloneSummary: String {
        switch rules.leftAlone.count {
        case 0: "None"
        case 1: rules.leftAlone[0]
        default: "\(rules.leftAlone.count) calendars"
        }
    }
    private var chosenCalendarName: String? {
        service.writableCalendarsRead.first { $0.id == store.connections.eventCalendarID }?.name
    }
    /// Where new events go, and which calendars are not offered.
    private var calendarNote: String {
        let name = rules.eventCalendarName
        let goes: String
        if !name.isEmpty {
            goes = store.connections.eventCalendarID.isEmpty
                ? "Health blocks, Ask Hub and Siri add new events to your iCloud calendar named \(name). Choose a calendar here to send them all there."
                : "Health blocks go to the calendar chosen here; Ask Hub and Siri add new events to your iCloud calendar named \(name)."
        } else {
            let automatic = automaticName.isEmpty ? "this \(HubDevice.name)'s default calendar" : "your iCloud calendar named \(automaticName)"
            goes = "Health blocks, Ask Hub and Siri add new events to the calendar chosen here; on automatic, to \(automatic)."
        }
        guard !rules.leftAlone.isEmpty else { return goes }
        let they = rules.leftAlone.count == 1 ? "it is" : "they are"
        return goes + " Hub never writes to \(ListFormatter.localizedString(byJoining: rules.leftAlone)), so \(they) not listed."
    }

    /// Apply sits in a bottom bar once a preview is on screen, the one prominent
    /// action, so it stays in reach under a long preview instead of at its end.
    @ViewBuilder private var applyBar: some View {
        if let preview {
            HStack(spacing: 12) {
                Button("Discard", systemImage: "xmark") { self.preview = nil }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("connections.discardPreview")
                Button("Apply \(preview.kind) changes", systemImage: "checkmark.circle") {
                    // Calendar already holds the sprint's own blocks, so Hub's are opt-in.
                    if preview.kind == "Reminders" { apply(preview) } else { confirmingCalendarApply = true }
                }
                .buttonStyle(.glassProminent)
                .disabled(preview.writableCount == 0)
                .accessibilityIdentifier("connections.apply")
                .confirmationDialog("Add Hub’s blocks to Calendar?", isPresented: $confirmingCalendarApply, titleVisibility: .visible) {
                    Button("Add Hub’s blocks") { apply(preview) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Hub adds and deletes only what the preview lists. Blocks you already keep in Calendar with the same title, days and time are left as they are, and events you made yourself are not changed.")
                }
            }
            .controlSize(.large)
            .padding(.horizontal, HubTheme.Space.margin)
            .padding(.vertical, 8)
        }
    }

    /// The preview's row ids carry the kind of item they are about.
    private func addAgain(_ row: HubSchedulePreviewRow, in kind: String) {
        let app: LinkedApp = kind == "Calendar" ? .calendar : .reminders
        let prefixes: [(String, LinkedKind)] = [("event-", .checkpoint), ("routine-", .routine), ("todo-", .todo)]
        let match = prefixes.first { row.id.hasPrefix($0.0) }
        let key = LinkedKey(app, match?.1 ?? .checkpoint, String(row.id.dropFirst(match?.0.count ?? 0)))
        run {
            try await service.addAgain(key, store: store)
            preview = app == .calendar ? try await service.previewHealthCalendar(store: store)
                : try await service.previewHealthReminders(store: store)
        }
    }

    private func apply(_ preview: HubSchedulePreview) {
        run {
            if preview.kind == "Reminders" { feedback = try await service.syncHealthReminders(store: store, expectedPreviewID: preview.id) }
            else { feedback = try await service.syncHealthCalendar(store: store, expectedPreviewID: preview.id) }
            self.preview = nil
        }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil; feedback = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// Reminders & calendars > Calendars to leave alone: names Hub never writes to. A name can be typed before
/// Calendar access is given, so an empty plan can set this first.
struct HubLeftAloneCalendarsView: View {
    @Environment(PlanStore.self) private var store
    @State private var service = HubScheduleService.shared
    @State private var typed = ""
    @State private var error: String?

    /// The names left alone, then every other calendar that was read, once each.
    private var names: [String] {
        service.writableCalendarsRead.map(\.name).reduce(into: store.connections.calendarRules.leftAlone) { names, name in
            if !names.contains(where: { HubCalendarRules.sameName($0, name) }) { names.append(name) }
        }
    }

    var body: some View {
        HubColumnScreen {
            EmptyView()
        } primary: {
            HubCard {
                if names.isEmpty {
                    Text("No calendar is left alone.").accessibilityIdentifier("leftAlone.none")
                }
                ForEach(names, id: \.self) { name in
                    Toggle(name, isOn: Binding(
                        get: { store.connections.calendarRules.isLeftAlone(name) },
                        set: { store.connections.leaveAlone(name, $0) }))
                        .accessibilityIdentifier("leftAlone.toggle.\(name)")
                }
                Text("Hub never adds, moves or removes anything in a calendar that is on. A shared calendar is a common one to leave alone.")
                    .font(.footnote).foregroundStyle(HubTheme.secondaryText)
            }
        } secondary: {
            HubCard {
                TextField("Calendar name", text: $typed)
                    .textInputAutocapitalization(.words)
                    .onSubmit(add)
                    .accessibilityIdentifier("leftAlone.name")
                Button("Leave this calendar alone", systemImage: "plus", action: add)
                    .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("leftAlone.add")
                Button("Allow access & load calendars", systemImage: "calendar") { load() }
                    .accessibilityIdentifier("leftAlone.load")
                if let error { Text(error).font(.footnote).foregroundStyle(HubTheme.cautionText) }
            }
        }
        .navigationTitle("Leave alone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        store.connections.leaveAlone(typed, true)
        typed = ""
    }

    private func load() {
        error = nil
        Task { @MainActor in
            do { try await service.loadCalendarDestinations(store: store) }
            catch { self.error = error.localizedDescription }
        }
    }
}
