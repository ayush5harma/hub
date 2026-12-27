import Foundation
import SwiftUI
import Testing
import UIKit
import WidgetKit
import HubCore
@testable import Hub

// The widget's views rendered with ImageRenderer outside WidgetKit, for every family at the default
// text size and an accessibility size, light and dark. With HUB_WIDGET_SHOT_DIR set (prefix it with
// TEST_RUNNER_ under xcodebuild) each render is written there as a PNG to look at; without it the
// renders are only checked for size. Sizes are WidgetKit's on a 393-point-wide iPhone (medium and
// large) and an 11-inch iPad (extra large); extra large portrait is that turned upright. The
// snapshot is the fictional HubSnapshot.widgetPreview.

@Suite("Widget at default and accessibility text sizes", .serialized)
@MainActor
struct HubWidgetSnapshotTests {
    private static let families: [(name: String, family: WidgetFamily, size: CGSize)] = [
        ("medium", .systemMedium, CGSize(width: 338, height: 158)),
        ("large", .systemLarge, CGSize(width: 338, height: 354)),
        ("extraLarge", .systemExtraLarge, CGSize(width: 715, height: 338)),
        ("extraLargePortrait", .systemExtraLargePortrait, CGSize(width: 338, height: 715))
    ]
    /// The widget caps text at AX1 (medium) and AX3 (the rest; HubWidgetDashboardView); AX5 checks the cap holds.
    private static let textSizes: [(name: String, size: DynamicTypeSize)] = [("default", .large), ("xxxl", .xxxLarge),
                                                                             ("ax1", .accessibility1), ("ax3", .accessibility3),
                                                                             ("ax5", .accessibility5)]
    private static let schemes: [(name: String, scheme: ColorScheme)] = [("light", .light), ("dark", .dark)]
    /// Margin around each widget in the PNG, so its corners show against the page.
    private static let margin: CGFloat = 16
    private static let scale: CGFloat = 2

    /// 8 Mar 2031, 08:30 India time, read an hour later: a fresh summary.
    private let saved = HubAssistantMoment("2031-03-08T08:30")!.date
    private var now: Date { saved.addingTimeInterval(3_600) }

    @Test("Every family renders at its size in light and dark, at the default and an accessibility text size")
    func everyFamily() throws {
        let entry = HubWidgetEntry(date: now, snapshot: .widgetPreview(generatedAt: saved), unavailable: false)
        for family in Self.families {
            for text in Self.textSizes {
                for scheme in Self.schemes {
                    try render(entry, family, text.size, scheme.scheme, name: "\(family.name)-\(text.name)-\(scheme.name)")
                }
            }
        }
    }

    @Test("A stale summary, an empty widget and an unreadable one render in every family")
    func otherStates() throws {
        let stale = HubWidgetEntry(date: now, snapshot: .widgetPreview(generatedAt: saved.addingTimeInterval(-86_400)),
                                   unavailable: false)
        let empty = HubWidgetEntry(date: now, snapshot: nil, unavailable: false)
        let unavailable = HubWidgetEntry(date: now, snapshot: nil, unavailable: true)
        for family in Self.families {
            for text in Self.textSizes {
                try render(stale, family, text.size, .light, name: "stale-\(family.name)-\(text.name)-light")
                try render(empty, family, text.size, .light, name: "empty-\(family.name)-\(text.name)-light")
                try render(unavailable, family, text.size, .dark, name: "unavailable-\(family.name)-\(text.name)-dark")
            }
        }
    }

    @Test("Today, a stored day and the summary's midnight follow the phone's zone")
    func theClockFollowsThePhone() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        HubCalendar.$pinnedTimeZone.withValue(zone) {
            // 09:30 in New York on 8 Mar 2031; the summary is stale at the next midnight there.
            let generated = ISO8601DateFormatter().date(from: "2031-03-08T14:30:00Z")!
            let midnight = ISO8601DateFormatter().date(from: "2031-03-09T05:00:00Z")!
            #expect(HubSnapshot.widgetPreview(generatedAt: generated).expiresAt == midnight)
            #expect(HubFormat.parse("2031-03-09") == midnight)
            #expect(HubFormat.date("2031-03-09") == "9 Mar 2031")
            #expect(HubFormat.today == HubCalendar.dateString(Date()))
        }
    }

    private func render(_ entry: HubWidgetEntry, _ family: (name: String, family: WidgetFamily, size: CGSize),
                        _ textSize: DynamicTypeSize, _ scheme: ColorScheme, name: String) throws {
        let page = HubWidgetDashboardView(entry: entry, family: family.family)
            .frame(width: family.size.width, height: family.size.height)
            .background(Color(uiColor: .systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(Self.margin)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: page)
        renderer.scale = Self.scale
        let image = try #require(renderer.uiImage, "\(name) rendered")
        #expect(image.size == CGSize(width: family.size.width + 2 * Self.margin, height: family.size.height + 2 * Self.margin),
                "\(name) keeps the family's size whatever the text size")
        guard let folder = ProcessInfo.processInfo.environment["HUB_WIDGET_SHOT_DIR"], !folder.isEmpty else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try #require(image.pngData()).write(to: directory.appendingPathComponent(name + ".png"))
    }
}

@Suite("What VoiceOver reads on the widget")
struct HubWidgetSpeechTests {
    @Test("Rupees read as rupees, short dates as dates, and nothing else changes")
    func displayText() {
        #expect(HubWidgetSpeech.text("₹2.5 L EMI") == "2.5 lakh rupees EMI")
        #expect(HubWidgetSpeech.text("₹3.75 Cr") == "3.75 crore rupees")
        #expect(HubWidgetSpeech.text("−₹12,345") == "minus 12345 rupees")
        #expect(HubWidgetSpeech.text("Rs 12,345 EMI") == "12345 rupees EMI")
        #expect(HubWidgetSpeech.text("Discussion · Thu 13 Mar") == "Discussion, Thursday 13 March")
        #expect(HubWidgetSpeech.text("First payment 15 Jun 2032") == "First payment 15 June 2032")
        #expect(HubWidgetSpeech.text("Sun Cottage, Day 12 of 90") == "Sun Cottage, Day 12 of 90", "a name is not a weekday")
        #expect(HubWidgetSpeech.text("180 months") == "180 months")
    }

    @Test("Exact amounts and whole dates")
    func amountsAndDates() {
        #expect(HubWidgetSpeech.rupees(12_345) == "12345 rupees")
        #expect(HubWidgetSpeech.rupees(-678.4) == "minus 678 rupees")
        #expect(HubWidgetSpeech.rupees(-0.2) == "0 rupees", "a rounded zero carries no sign")
        let date = HubWidgetSpeech.date("2031-03-15")
        #expect(date.contains("Saturday") && date.contains("15 March 2031"), "got \(date)")
        #expect(HubWidgetSpeech.date("Not set") == "Not set")
    }

    @Test("A card reads as its lines in order, with the source last")
    func financeCard() {
        let finance = HubSnapshot.widgetPreview(generatedAt: Date()).finance
        let label = HubWidgetSpeech.section("Finance", finance)
        #expect(label.hasPrefix("Finance. 12345 rupees EMI. First payment 15 June 2032. Next: Example EMI, 12345 rupees going out, Saturday"))
        #expect(label.contains("Card due: Example card, about Tuesday"))
        #expect(label.contains("EMI-only term: 180 months. Job-switch term: 132 months."))
        #expect(label.hasSuffix("Source: Wednesday, 5 March 2031, User-entered loan terms"), "got \(label)")
        #expect(!label.contains("₹") && !label.contains("·"))
        let health = HubWidgetSpeech.section("Health", HubSnapshot.widgetPreview(generatedAt: Date()).health)
        #expect(health.contains("Sprint progress, 12 percent"))
    }

    @Test("The visible lines are the ones the widget showed before")
    func visibleLines() {
        // The preview is dated 2031, another year than any run, so the lines carry it.
        let finance = HubSnapshot.widgetPreview(generatedAt: Date()).finance
        #expect(HubWidgetText.nextEvent(finance.nextEvent!) == "Next: Example EMI · −₹12,345 · 15 Mar 2031")
        #expect(HubWidgetText.cardDue(finance.cardDue!) == "Card due: Example card · about 11 Mar 2031")
    }
}
