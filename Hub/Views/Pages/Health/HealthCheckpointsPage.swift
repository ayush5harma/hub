import SwiftUI
import HubCore

/// The Checkpoints category: milestones by date, each one marked recorded with a tap, and
/// the sprint start, which is changed here and nowhere else.
struct HealthCheckpointsPage: View {
    @Environment(PlanStore.self) private var store
    @State private var showingRestart = false
    @State private var confirmingUndo = false

    var body: some View {
        let overview = HealthOverview(store: store, now: Date())
        let workspace = overview.workspace
        HubCategoryPage("Checkpoints", area: .health) {
            sprintStart(overview)
            group(HubSectionTitle.comingUp, overview.upcoming, in: workspace)
            group("Earlier, not yet marked", overview.overdue, in: workspace)
        } secondary: {
            group("Date not set", workspace.milestones.filter { !$0.completed && HealthEngine.scheduledDate(for: $0, in: workspace) == nil },
                  in: workspace)
            group("Recorded", workspace.milestones.filter(\.completed).sorted {
                (HealthEngine.scheduledDate(for: $0, in: workspace) ?? "") > (HealthEngine.scheduledDate(for: $1, in: workspace) ?? "")
            }, in: workspace)
            earlierCycles(workspace)
            if workspace.milestones.isEmpty {
                HubPageSection(HubSectionTitle.notSetUp) {
                    HubRowGroup {
                        HealthInfoRow(title: "Checkpoints", subtitle: "Add one under Health, Edit sprint.", symbol: "flag.checkered",
                                      trailing: HubMetricValue.notSet)
                    }
                }
            }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.checkpoints), paragraphs: [
                "Sprint checkpoints move with the start date. Fixed dates, including medication and clinical entries, never move.",
                "A checkpoint is a planning marker, not an appointment. Tap one to mark it recorded."
            ], sources: workspace.sourceTitle.isEmpty ? [] : [workspace.sourceTitle])
            HealthProvenanceFootnote()
        }
        .columnsOnPadOnly()
        .sheet(isPresented: $showingRestart) { HealthRestartSheet() }
        .healthUndoRestart(confirming: $confirmingUndo)
    }

    private func sprintStart(_ overview: HealthOverview) -> some View {
        let workspace = overview.workspace
        let set = !workspace.startDate.isEmpty
        return HubPageSection("Sprint") {
            HubRowGroup {
                HubListRow("Sprint start",
                           subtitle: HealthEngine.endDate(in: workspace).map { "Ends \(HubFormat.date($0)) · \(workspace.durationDays) days" }
                               ?? "Day 1 anchors the routines and the checkpoints",
                           symbol: "calendar", area: .health,
                           trailing: set ? HubFormat.weekdayDate(workspace.startDate) : HubMetricValue.notSet,
                           hint: "Changes the day the sprint starts", identifier: "health.restart",
                           tap: .action { showingRestart = true })
                if let previous = SprintUndoSlot.shared.previousStart(for: workspace) {
                    HealthUndoRestartRow(previous: previous, confirming: $confirmingUndo)
                }
            }
        }
    }

    /// What each earlier cycle had ticked, newest first. A restart keeps them; nothing else showed them.
    @ViewBuilder private func earlierCycles(_ workspace: HealthWorkspace) -> some View {
        if !workspace.archivedCycles.isEmpty {
            HubPageSection("Earlier cycles") {
                HubRowGroup {
                    ForEach(workspace.archivedCycles.reversed()) { cycle in
                        HubListRow("Started \(HubFormat.date(cycle.startDate))", subtitle: Self.caption(cycle),
                                   symbol: "clock.arrow.circlepath", area: .health, identifier: "health.cycle.\(cycle.id)",
                                   tap: .push { HealthEarlierCyclePage(cycle: cycle) })
                    }
                }
            }
        }
    }

    private static func caption(_ cycle: HealthCycleArchive) -> String {
        let ticked = cycle.milestones.filter(\.completed).count
        let planned = cycle.endDate.map { "Planned to \(HubFormat.date($0))" }
        return [planned, "\(ticked) of \(cycle.milestones.count) ticked"].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func group(_ title: String, _ milestones: [HealthMilestone], in workspace: HealthWorkspace) -> some View {
        if !milestones.isEmpty {
            HubPageSection(title) {
                HubRowGroup {
                    ForEach(milestones) { milestone in
                        HealthCheckpointRow(milestone: milestone, when: HealthFormat.checkpointWhen(milestone, in: workspace)) {
                            HealthActions.toggleCheckpoint(milestone.id, in: store)
                        }
                    }
                }
            }
        }
    }
}

/// One checkpoint: a check toggle, the title, when it falls, whether it moves with the start date,
/// and a words-not-colour clinical flag. The whole row is one toggle button.
private struct HealthCheckpointRow: View {
    let milestone: HealthMilestone
    let when: String
    let toggle: @MainActor () -> Void

    @Environment(PlanStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol
    private let area = HubTheme.Area.health

    private var kind: String { (milestone.fixedDate?.isEmpty ?? true) ? "Sprint checkpoint" : "Fixed date" }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: milestone.completed ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(milestone.completed ? Color.white : Color(uiColor: .systemGray),
                                     milestone.completed ? area.tint : Color.clear)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: symbolWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(milestone.title).font(.body).foregroundStyle(.primary)
                    Text("\(when) · \(kind)").font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    if !milestone.detail.isEmpty {
                        Text(milestone.detail).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                    LinkedSyncLines(item: LinkedItem(.checkpoint, milestone.id), actions: false)
                    if milestone.requiresClinicalConfirmation {
                        Label("Confirm with your clinician", systemImage: "stethoscope")
                            .font(HubType.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .animation(reduceMotion ? nil : .snappy, value: milestone.completed)
        .sensoryFeedback(.selection, trigger: milestone.completed)
        .accessibilityLabel(Text(([milestone.title, when, kind]
            + LinkedSync.lines(store.data, LinkedItem(.checkpoint, milestone.id)).map(\.text)
            + [milestone.requiresClinicalConfirmation ? "Confirm with your clinician" : ""])
            .filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityValue(Text(milestone.completed ? "Recorded" : "Not recorded"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityHint(Text(milestone.completed ? "Marks it not recorded" : "Marks it recorded"))
        .accessibilityIdentifier("health.checkpoint.\(milestone.id)")
    }
}

/// One earlier cycle as it stood when the next one started: read only.
struct HealthEarlierCyclePage: View {
    let cycle: HealthCycleArchive

    var body: some View {
        ScrollView {
            HubPageColumn {
                group("Ticked", cycle.milestones.filter(\.completed), symbol: "checkmark.circle.fill")
                group("Not ticked", cycle.milestones.filter { !$0.completed }, symbol: "circle")
                if cycle.milestones.isEmpty {
                    HubRowGroup {
                        HealthInfoRow(title: "No checkpoints", subtitle: "This cycle had none.", symbol: "flag.checkered")
                    }
                }
            }
            .padding(.top, HubTheme.Space.inner)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Started \(HubFormat.date(cycle.startDate))")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func group(_ title: String, _ milestones: [HealthMilestone], symbol: String) -> some View {
        if !milestones.isEmpty {
            let workspace = HealthWorkspace(startDate: cycle.startDate, durationDays: cycle.durationDays)
            HubPageSection(title) {
                HubRowGroup {
                    ForEach(milestones) { milestone in
                        HealthInfoRow(title: milestone.title,
                                      subtitle: HealthEngine.scheduledDate(for: milestone, in: workspace).map(HubFormat.weekdayDate) ?? "Date not set",
                                      symbol: symbol)
                            .accessibilityIdentifier("health.cycle.checkpoint.\(milestone.id)")
                    }
                }
            }
        }
    }
}
