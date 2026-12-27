import SwiftUI
import UIKit

/// The sprint runs in the owner's own apps: Calendar blocks and Reminders checkpoints, workouts in
/// Fitness, records in Health, food in Fitia. Hub links to them rather than duplicating them.
/// Each app lists URLs to try in order; a tile shows only for the first one iOS says opens an
/// installed app. Every scheme tried must be in Info.plist's LSApplicationQueriesSchemes, or
/// canOpenURL answers false and the button stays hidden.
struct HealthAppLink: Identifiable, Equatable {
    let id: String
    let symbol: String
    /// What the app holds, shown under its name on the tile.
    let purpose: String
    let candidates: [URL]

    /// x-apple-health and x-apple-reminderkit are Apple's own schemes for Health and Reminders.
    /// fitnessapp and activitytoday come from community lists of Apple schemes, not Apple's
    /// documentation; fitia is unconfirmed. An unregistered scheme only hides its button.
    static let all: [HealthAppLink] = [
        HealthAppLink(id: "Fitness", symbol: "figure.run", purpose: "Workouts", candidates: ["fitnessapp://", "activitytoday://"].compactMap(URL.init(string:))),
        HealthAppLink(id: "Health", symbol: "heart.text.square", purpose: "Records", candidates: ["x-apple-health://"].compactMap(URL.init(string:))),
        HealthAppLink(id: "Fitia", symbol: "fork.knife", purpose: "Meals", candidates: ["fitia://"].compactMap(URL.init(string:))),
        HealthAppLink(id: "Reminders", symbol: "checklist", purpose: "Checkpoints", candidates: ["x-apple-reminderkit://"].compactMap(URL.init(string:)))
    ]

    /// Each app with the first URL that can open it; apps with none are left out.
    static func available(_ links: [HealthAppLink] = all, canOpen: (URL) -> Bool) -> [(link: HealthAppLink, url: URL)] {
        links.compactMap { link in link.candidates.first(where: canOpen).map { (link, $0) } }
    }
}

/// The apps iOS says it can open right now. The fictional demo launch (`-HubDemoRich`) lists all
/// four so the tiles can be photographed on a simulator that has none of them installed.
@MainActor func installedHealthApps() -> [(link: HealthAppLink, url: URL)] {
    HealthAppLink.available { DemoSeed.isActive || UIApplication.shared.canOpenURL($0) }
}

/// One tile per installed app, each one button that opens that app. The sprint's blocks are in
/// Calendar and its checkpoints in Reminders; workouts in Fitness, records in Health, food in Fitia.
struct HealthAppTiles: View {
    let apps: [(link: HealthAppLink, url: URL)]
    @Environment(\.openURL) private var openURL

    var body: some View {
        HubGrid {
            ForEach(apps, id: \.link.id) { item in
                HubCategoryTile(item.link.id, symbol: item.link.symbol, area: .health, subtitle: item.link.purpose,
                                hint: "Opens \(item.link.id)", identifier: "health.open.\(item.link.id)",
                                tap: .action { openURL(item.url) })
            }
        }
    }
}
