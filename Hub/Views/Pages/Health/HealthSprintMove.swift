import SwiftUI
import HubCore

/// The step after the sprint start changes: what Reminders and Calendar would have to change, one Apply,
/// and, after a restart, the way back. Nothing is written to either app before the tap.
struct HealthSprintMovedView: View {
    enum Change: Equatable { case restarted, fixed, undone }

    @Environment(PlanStore.self) private var store
    let done: () -> Void
    @State private var change: Change
    @State private var move: SprintMove?
    /// Raised to read Reminders and Calendar again, after an undo.
    @State private var round = 0
    @State private var confirmingUndo = false
    @State private var problem: String?

    init(change: Change, done: @escaping () -> Void) {
        _change = State(initialValue: change)
        self.done = done
    }

    var body: some View {
        let workspace = store.healthWorkspace
        Form {
            Section {
                LabeledContent("Day 1", value: HubFormat.weekdayDate(workspace.startDate))
                    .accessibilityIdentifier("health.move.start")
                if let end = HealthEngine.endDate(in: workspace) {
                    LabeledContent("Day \(workspace.durationDays)", value: HubFormat.weekdayDate(end))
                }
            } header: {
                Text("Saved")
            } footer: {
                Text(what)
            }
            let kept = HealthEngine.movedByHand(workspace)
            if !kept.isEmpty {
                Section {
                    ForEach(kept) { milestone in
                        LabeledContent(milestone.title, value: milestone.movedDate.map(HubFormat.weekdayDate) ?? "")
                            .accessibilityIdentifier("health.move.kept.\(milestone.id)")
                    }
                } header: {
                    Text("Kept where you moved them")
                } footer: {
                    Text("You moved these yourself, so the new start date leaves them. Choose a day in a checkpoint to move it.")
                }
            }
            Section {
                schedule
            } header: {
                Text("Reminders and calendar")
            }
            if let previous = SprintUndoSlot.shared.previousStart(for: workspace) {
                Section {
                    Button("Undo the new cycle") { confirmingUndo = true }
                        .accessibilityIdentifier("health.move.undo")
                        // Apply reads the plan between awaits, so the plan must not move under it.
                        .disabled(move?.busy == true)
                        .confirmationDialog("Undo the new cycle?", isPresented: $confirmingUndo, titleVisibility: .visible) {
                            Button("Undo", role: .destructive) { undo() }
                        } message: {
                            Text(HealthSprintMovedView.undoEffect(previous))
                        }
                } footer: {
                    Text(HealthSprintMovedView.undoEffect(previous))
                }
            }
            if let problem {
                Section { HubCaution(text: problem) }
            }
        }
        .navigationTitle("Start date")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { done() }
                    .disabled(move?.busy == true)
                    .accessibilityIdentifier("health.move.done")
            }
        }
        .safeAreaBar(edge: .bottom) { applyBar }
        .task(id: round) {
            let move = SprintMove(store: store)
            self.move = move
            if move.isInUse { await move.load(store: store) }
        }
    }

    /// Exactly what Undo does (HealthRestartUndo), said wherever it is offered.
    static func undoEffect(_ previous: String) -> String {
        "Goes back to the start of \(HubFormat.weekdayDate(previous)). That cycle's ticks come back, as does any checkpoint removed since. Ticks made in the new cycle stay."
    }

    private var what: String {
        switch change {
        case .restarted: "A new cycle started. Sprint checkpoints are unticked; the old cycle is listed under Earlier cycles."
        case .fixed: "The date is corrected. Ticks and history are as they were."
        case .undone: "The earlier cycle is back, with its ticks."
        }
    }

    @ViewBuilder private var schedule: some View {
        if let move {
            if !move.isInUse {
                Text("Hub has made no reminders or calendar blocks for this sprint, so there is nothing to move. To add them, open Plan & apps, then Reminders & calendars.")
                    .accessibilityIdentifier("health.move.nothing")
            } else if !move.loaded {
                ProgressView("Comparing dates…")
            } else {
                preview(move)
            }
        }
    }

    @ViewBuilder private func preview(_ move: SprintMove) -> some View {
        let shown = (move.reminders?.rows ?? []) + (move.calendar?.rows ?? [])
        let written = shown.filter { !["Keep", "Keep completed", "Skip"].contains($0.action) }
        ForEach(move.results, id: \.self) { result in
            Text(result).accessibilityIdentifier("health.move.result")
        }
        // Whatever Apply can still write is on screen, also after one side has been written.
        if move.reminders != nil || move.calendar != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text(move.summary.headline).font(.headline)
                    .accessibilityIdentifier("health.move.headline")
                if let note = move.summary.note { Text(note).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText) }
                if move.summary.leftAlone > 0 {
                    Text("\(HubFormat.count(move.summary.leftAlone, "item is", "items are")) left as they are. Reminders & calendars says why.")
                        .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                }
            }
            ForEach(written) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.title)
                        Spacer()
                        Text(item.action).font(.caption.weight(.semibold))
                            .foregroundStyle(["Conflict", "Check", "Removed", "Remove", "Remove future"].contains(item.action)
                                             ? HubTheme.cautionText : HubTheme.secondaryText)
                    }
                    Text(item.detail).font(.caption).foregroundStyle(HubTheme.secondaryText)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("health.move.row.\(item.id)")
            }
        }
        ForEach(move.problems, id: \.self) { text in
            HubCaution(text: text).accessibilityIdentifier("health.move.problem")
        }
    }

    @ViewBuilder private var applyBar: some View {
        if let move, move.loaded, move.canApply {
            Button("Apply these changes", systemImage: "checkmark.circle") {
                Task { await move.apply(store: store) }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.vertical, 8)
            .accessibilityIdentifier("health.move.apply")
        }
    }

    private func undo() {
        do {
            try SprintUndoSlot.shared.undo(in: store)
            change = .undone
            move = nil
            round += 1
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// "Undo the new cycle" on the pages that show the start, while it can still be taken back. The page
/// owns the state: the row itself goes as soon as the undo is done, and a sheet hung on it with it.
struct HealthUndoRestartRow: View {
    let previous: String
    @Binding var confirming: Bool

    var body: some View {
        HubListRow("Undo the new cycle", subtitle: "Back to \(HubFormat.weekdayDate(previous))", symbol: "arrow.uturn.backward",
                   area: .health, identifier: "health.undoRestart", tap: .action { confirming = true })
    }
}

private struct HealthUndoRestart: ViewModifier {
    @Environment(PlanStore.self) private var store
    @Binding var confirming: Bool
    @State private var moving = false
    @State private var problem: String?

    private var effect: String {
        SprintUndoSlot.shared.previousStart(for: store.healthWorkspace).map(HealthSprintMovedView.undoEffect) ?? ""
    }

    func body(content: Content) -> some View {
        content
            .alert("Undo the new cycle?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Undo", role: .destructive) {
                    do { try SprintUndoSlot.shared.undo(in: store); moving = true }
                    catch { problem = error.localizedDescription }
                }
            } message: {
                Text("\(effect) Next, Hub offers to move the reminders and calendar blocks it made.")
            }
            .alert("Not undone", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(isPresented: $moving) {
                NavigationStack { HealthSprintMovedView(change: .undone) { moving = false } }
                    .tint(HubTheme.Area.health.tint)
            }
    }
}

extension View {
    func healthUndoRestart(confirming: Binding<Bool>) -> some View { modifier(HealthUndoRestart(confirming: confirming)) }
}
