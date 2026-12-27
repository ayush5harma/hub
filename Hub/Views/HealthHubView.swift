import SwiftUI
import HubCore

/// The Health area as Browse, `hub://health`, the intents and the widget open it. Its body is
/// `HealthAreaPage`; the Tools button opens Show All Tools.
struct HealthHubView: View {
    var body: some View {
        HealthAreaPage()
            .toolbar { HubUpdateMenu(area: .health) }
            .accessibilityIdentifier("tab.health")
    }
}

// The two Health tools keep their names for the Tools catalogue (HubToolsView, owned by the
// navigation work) until it routes to the new pages.

/// Milestones: now the Checkpoints page.
struct HealthMilestonesView: View {
    var body: some View { HealthCheckpointsPage() }
}

/// Plan reference: now the Plan & apps page, which lists the imported reference sections.
struct HealthReferencesView: View {
    var body: some View { HealthPlanAppsPage() }
}
