import SwiftUI
import HubCore

/// Health in Hub as a sprint coach (owner, 26 Nov 2026): the day number, today's blocks from the
/// week plan, the next checkpoint, and which of Apple's apps tracks each thing. Hub keeps no
/// measurements or check-offs; those live in Health, Fitness and Fitia. Shown as the body of
/// `HealthHubView`, the Health area page.
struct HealthAreaPage: View {
    @Environment(PlanStore.self) private var store
    @State private var apps: [(link: HealthAppLink, url: URL)] = []
    @State private var settingUp = false
    /// Beyond this many blocks the page opens on the next few and "Show All" opens the day.
    private let upNextLimit = 5

    var body: some View {
        // The clock wraps the whole page now that it has two columns: inside the page it was one
        // stack, and each column would otherwise need a clock of its own.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let overview = HealthOverview(store: store, now: context.date)
            // A wide iPad: the sprint and today's blocks on the left, the next checkpoint, the
            // apps and About on the right.
            HubCategoryPage("Health", area: .health) {
                if !overview.overdue.isEmpty { overdueAlert(overview) }
                if !overview.workspace.hasStart { setUp }
                HealthSprintHero(overview: overview, tap: .category(.checkpoints))
                    .hubTourAnchor(HubTourAnchorID.healthHero)
                blocks(overview)
                    .hubTourAnchor(HubTourAnchorID.healthToday)
                HealthCoverSection()
            } secondary: {
                checkpoint(overview)
                HealthTrackedAppsSection(apps: apps)
                planAndApps
                HubAboutSection(howTo: HubPageHelp.lines(for: HubTheme.Area.health), paragraphs: [])
                HealthProvenanceFootnote()
                HubTourReplayRow(area: .health)
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AskHubButton(section: .health) } }
        .sheet(isPresented: $settingUp) { HealthSprintSheet() }
        .onAppear { apps = installedHealthApps() }
    }

    private var setUp: some View {
        HubPageSection(HubSectionTitle.notSetUp) {
            HubRowGroup {
                HubListRow("Set up", subtitle: "Choose Day 1 and how long the sprint is", symbol: "figure.walk", area: .health,
                           identifier: "health.setup", tap: .action { settingUp = true })
            }
        }
    }

    private func overdueAlert(_ overview: HealthOverview) -> some View {
        HubAlertCard(HubFormat.count(overview.overdue.count, "earlier checkpoint") + " not yet marked",
                     message: "Mark the ones you have done, or see what is left.",
                     actionTitle: "Review checkpoints", hint: "Opens the checkpoints",
                     identifier: "health.overdue", tap: .category(.checkpoints))
    }

    private func blocks(_ overview: HealthOverview) -> some View {
        HubPageSection("Today", action: "Show All", hint: "Opens today's blocks",
                       identifier: "health.routines.toggle", tap: .category(.today)) {
            HealthDayBlocks(overview: overview, slots: overview.upNext(limit: upNextLimit))
        }
    }

    @ViewBuilder private func checkpoint(_ overview: HealthOverview) -> some View {
        let hint = "Opens the sprint checkpoints"
        if let next = overview.upcoming.first {
            let date = HealthEngine.scheduledDate(for: next, in: overview.workspace).map(HubFormat.weekdayDate) ?? "Date not set"
            let status = next.requiresClinicalConfirmation ? "\(date) · Confirm with your clinician" : date
            HubMetricCard("Next checkpoint", area: .health, symbol: "flag.checkered", status: status,
                          metric: .sentence(next.title), hint: hint, identifier: "health.checkpoint",
                          tap: .category(.checkpoints))
        } else if overview.workspace.milestones.isEmpty {
            HubMetricCard("Next checkpoint", area: .health, symbol: "flag.checkered", status: "Not set",
                          metric: .notSet("Add checkpoints under Edit sprint."), hint: hint,
                          identifier: "health.checkpoint", tap: .category(.checkpoints))
        } else {
            HubMetricCard("Next checkpoint", area: .health, symbol: "flag.checkered", status: "None ahead",
                          metric: .sentence("Every scheduled checkpoint is recorded."), hint: hint,
                          identifier: "health.checkpoint", tap: .category(.checkpoints))
        }
    }

    private var planAndApps: some View {
        HubPageSection("Plan & apps", action: "Show All", hint: "Opens the plan and the linked apps",
                       identifier: "health.planApps", tap: .category(.planApps)) {
            HubRowGroup {
                HubListRow("Edit sprint", subtitle: "Blocks, checkpoints and length", symbol: "pencil", area: .health,
                           identifier: "health.edit", tap: .push { HealthPlanEditPage() })
                HubListRow("Plan reference", subtitle: "Training, meals and care notes", symbol: "text.book.closed",
                           area: .health, tap: .category(.planApps))
                HubListRow("Reminders & calendars", subtitle: "Calendar blocks and Reminders checkpoints",
                           symbol: "calendar.badge.clock", area: .health, identifier: "health.area.connections",
                           tap: .push { HubConnectionsView() })
            }
        }
    }
}
