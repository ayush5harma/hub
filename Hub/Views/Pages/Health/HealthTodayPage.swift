import SwiftUI
import HubCore

/// The Today category: the sprint clock, every block of the day from the week plan, the next few
/// checkpoints, and the apps that record what was done. Nothing is ticked here since 3.1.
struct HealthTodayPage: View {
    @Environment(PlanStore.self) private var store
    @State private var apps: [(link: HealthAppLink, url: URL)] = []

    var body: some View {
        // The clock wraps the page so both columns read the same minute.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let overview = HealthOverview(store: store, now: context.date)
            // A wide iPad: the sprint and the day's blocks on the left; what is coming, the apps
            // and About on the right.
            HubCategoryPage("Today", area: .health) {
                HubPageSection(HubSectionTitle.now) {
                    HealthSprintHero(overview: overview, tap: .push { HealthCheckpointsPage() })
                    HealthDayBlocks(overview: overview, slots: overview.slots, includeDetail: true)
                }
            } secondary: {
                comingUp(overview)
                HealthTrackedAppsSection(apps: apps)
                HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.today), paragraphs: [
                    "The blocks come from your week plan, the same ones Calendar shows with their alerts.",
                    "Your Watch, Fitness, Health and Fitia record what you did; Hub links to them rather than copying it."
                ], sources: [overview.workspace.sourceTitle.isEmpty ? "No source imported" : overview.workspace.sourceTitle])
                HealthProvenanceFootnote()
            }
        }
        .onAppear { apps = installedHealthApps() }
    }

    @ViewBuilder private func comingUp(_ overview: HealthOverview) -> some View {
        if !overview.upcoming.isEmpty {
            HubPageSection(HubSectionTitle.comingUp, action: "Show All", hint: "Opens the sprint checkpoints",
                           identifier: "health.today.checkpoints", tap: .push { HealthCheckpointsPage() }) {
                HubRowGroup {
                    ForEach(overview.upcoming.prefix(3)) { milestone in
                        let date = HealthEngine.scheduledDate(for: milestone, in: overview.workspace)
                        HubListRow(milestone.title, subtitle: HealthFormat.checkpointWhen(milestone, in: overview.workspace),
                                   symbol: "flag.checkered", area: .health,
                                   trailing: date.flatMap { HealthFormat.relativeDay($0, from: overview.today) },
                                   tap: .push { HealthCheckpointsPage() })
                    }
                }
            }
        }
    }
}
