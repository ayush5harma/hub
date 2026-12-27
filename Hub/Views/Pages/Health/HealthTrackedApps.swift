import SwiftUI

/// Where each thing Hub used to log by hand is kept now (owner, 26 Nov 2026): one row per thing,
/// each one tap into the app that tracks it. The apps and their URLs are HealthAppLink's; a thing
/// whose app iOS cannot open is left out rather than shown as a dead button.
struct HealthTrackedThing: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    /// A HealthAppLink id.
    let appID: String

    static let all: [HealthTrackedThing] = [
        HealthTrackedThing(id: "body", title: "Weight & body", detail: "Weight, body fat and other body measurements in Health",
                           symbol: "scalemass.fill", appID: "Health"),
        HealthTrackedThing(id: "sleep", title: "Sleep", detail: "Sleep schedule, bedtime and wake-up in Health",
                           symbol: "bed.double.fill", appID: "Health"),
        HealthTrackedThing(id: "activity", title: "Steps & workouts", detail: "Rings, steps and workouts in Fitness",
                           symbol: "figure.run", appID: "Fitness"),
        HealthTrackedThing(id: "food", title: "Food", detail: "Meals and the food log in Fitia",
                           symbol: "fork.knife", appID: "Fitia"),
        HealthTrackedThing(id: "medicines", title: "Medicines", detail: "Medications and their reminders in Health",
                           symbol: "pills.fill", appID: "Health"),
    ]

    /// Each thing with the URL that opens its app, in the order above; things whose app is not
    /// available are dropped.
    static func available(_ apps: [(link: HealthAppLink, url: URL)], things: [HealthTrackedThing] = all) -> [(thing: HealthTrackedThing, url: URL)] {
        things.compactMap { thing in
            apps.first { $0.link.id == thing.appID }.map { (thing, $0.url) }
        }
    }
}

/// "Tracked in your apps": the rows for HealthTrackedThing, or one line saying none are installed.
struct HealthTrackedAppsSection: View {
    let apps: [(link: HealthAppLink, url: URL)]
    @Environment(\.openURL) private var openURL

    var body: some View {
        let rows = HealthTrackedThing.available(apps)
        HubPageSection("Tracked in your apps") {
            HubRowGroup {
                if rows.isEmpty {
                    HealthInfoRow(title: "No linked apps found",
                                  subtitle: "Health, Fitness and Fitia appear here when they are installed.",
                                  symbol: "arrow.up.forward.app")
                } else {
                    ForEach(rows, id: \.thing.id) { row in
                        HubListRow(row.thing.title, subtitle: row.thing.detail, symbol: row.thing.symbol, area: .health,
                                   trailing: row.thing.appID, hint: "Opens \(row.thing.appID)",
                                   identifier: "health.tracks.\(row.thing.id)", tap: .action { openURL(row.url) })
                    }
                }
            }
        }
    }
}
