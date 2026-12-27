import SwiftUI
import HubCore

/// The Home tab: the redesigned Home area page. What was agreed and paid before
/// registration is on Purchase record.
struct HomeHubView: View {
    var body: some View {
        HomeAreaPage()
            .toolbar { HubUpdateMenu(area: .home) }
            .accessibilityIdentifier("tab.home")
    }
}
