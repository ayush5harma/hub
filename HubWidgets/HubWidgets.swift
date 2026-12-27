import SwiftUI
import WidgetKit
import UIKit

// The views are in Shared/HubWidgetViews.swift, so the app's tests can render them.

private struct HubProvider: TimelineProvider {
    func placeholder(in context: Context) -> HubWidgetEntry {
        HubWidgetEntry(date: Date(), snapshot: nil, unavailable: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (HubWidgetEntry) -> Void) {
        completion(readEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HubWidgetEntry>) -> Void) {
        let entry = readEntry()
        // A dated entry at the freshness boundary updates the warning even if a
        // background reload is deferred. Publication itself happens in the app.
        var entries = [entry]
        if let snapshot = entry.snapshot {
            let staleDate = snapshot.expiresAt
            if staleDate > entry.date {
                entries.append(HubWidgetEntry(date: staleDate, snapshot: snapshot, unavailable: false))
            }
        }
        completion(Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(900))))
    }

    private func readEntry() -> HubWidgetEntry {
        do { return HubWidgetEntry(date: Date(), snapshot: try HubSnapshotStore.read(), unavailable: false) }
        catch { return HubWidgetEntry(date: Date(), snapshot: nil, unavailable: true) }
    }
}

@main
struct HubWidgets: WidgetBundle {
    var body: some Widget { HubDashboardWidget() }
}

struct HubDashboardWidget: Widget {
    let kind = "HubDashboard"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HubProvider()) { entry in
            HubDashboardEntryView(entry: entry)
                .containerBackground(Color(uiColor: .systemBackground), for: .widget)
                .privacySensitive()
        }
        .configurationDisplayName("Hub dashboard")
        .description("Home, finance and health, with source dates and progress at a glance.")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge, .systemExtraLargePortrait])
        .contentMarginsDisabled()
    }
}

/// The family is read here and passed down, because only WidgetKit can set it: the snapshot tests
/// pass each family to the dashboard directly.
private struct HubDashboardEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HubWidgetEntry

    var body: some View { HubWidgetDashboardView(entry: entry, family: family) }
}

#if DEBUG
private let previewEntry = HubWidgetEntry(date: .now, snapshot: .widgetPreview(generatedAt: .now), unavailable: false)
private let staleEntry = HubWidgetEntry(date: .now, snapshot: .widgetPreview(generatedAt: .now.addingTimeInterval(-90_000)),
                                        unavailable: false)

#Preview("Medium", as: .systemMedium) { HubDashboardWidget() } timeline: { previewEntry; staleEntry }
#Preview("Large", as: .systemLarge) { HubDashboardWidget() } timeline: { previewEntry; staleEntry }
#Preview("Extra large", as: .systemExtraLarge) { HubDashboardWidget() } timeline: { previewEntry }
#Preview("Extra large portrait", as: .systemExtraLargePortrait) { HubDashboardWidget() } timeline: { previewEntry }
#Preview("Empty", as: .systemMedium) { HubDashboardWidget() } timeline: {
    HubWidgetEntry(date: .now, snapshot: nil, unavailable: false)
}
#endif
