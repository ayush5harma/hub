import SwiftUI
import HubCore

/// The Plan & apps category: tiles that open Fitness, Health, Fitia and Reminders, the
/// imported plan's reference sections, and where the plan came from. Everything about the plan
/// is read from the imported record; nothing about it is written into the app.
struct HealthPlanAppsPage: View {
    @Environment(PlanStore.self) private var store
    @State private var apps: [(link: HealthAppLink, url: URL)] = []

    var body: some View {
        let workspace = store.healthWorkspace
        // A wide iPad: the apps and the plan on the left, tools and About on the right.
        HubCategoryPage("Plan & apps", area: .health) {
            HubPageSection("Open") {
                if apps.isEmpty {
                    HubRowGroup {
                        HealthInfoRow(title: "No linked apps found",
                                      subtitle: "Fitness, Health, Fitia and Reminders appear here when they are installed.",
                                      symbol: "arrow.up.forward.app")
                    }
                } else {
                    HealthAppTiles(apps: apps)
                }
            }
            HubPageSection("Plan") {
                HubRowGroup {
                    if workspace.referenceSections.isEmpty {
                        HealthInfoRow(title: "Plan reference", subtitle: "Meals, training and care notes come with an imported plan.",
                                      symbol: "text.book.closed", trailing: HubMetricValue.notSet)
                    } else {
                        ForEach(workspace.referenceSections) { section in
                            HubListRow(section.title, symbol: "text.book.closed", area: .health,
                                       hint: "Opens the imported note", tap: .push { HealthReferenceTextPage(section: section) })
                        }
                    }
                }
            }
        } secondary: {
            HubPageSection(HubSectionTitle.tools) {
                HubRowGroup {
                    HubListRow("Reminders & calendars", subtitle: "Calendar blocks and Reminders checkpoints",
                               symbol: "calendar.badge.clock", area: .health, identifier: "health.connections",
                               tap: .push { HubConnectionsView() })
                }
            }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.planApps), paragraphs: [
                "The sprint runs in your own apps: Calendar holds its blocks and Reminders its checkpoints, Fitness the workouts, Health the records and Fitia the meals. Hub links to them rather than copying them.",
                "Imported targets and treatment notes describe a historical plan. Confirm current medical, diet, exercise and medication instructions with your clinician. A sprint restart does not extend a medication course."
            ], sources: [source(workspace)])
            HealthProvenanceFootnote()
        }
        .onAppear { apps = installedHealthApps() }
    }

    private func source(_ workspace: HealthWorkspace) -> String {
        let title = workspace.sourceTitle.isEmpty ? "No source imported" : workspace.sourceTitle
        guard !workspace.sourceDate.isEmpty else { return title + ", source date unknown" }
        return "\(title), source date \(HubFormat.date(workspace.sourceDate))"
    }
}

/// One imported reference section, as text.
struct HealthReferenceTextPage: View {
    let section: HealthReferenceSection

    var body: some View {
        ScrollView {
            HubPageColumn {
                Text(section.body)
                    .font(.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .hubCardSurface()
            }
            .padding(.top, HubTheme.Space.inner)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
