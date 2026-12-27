import SwiftUI
import WidgetKit
import UIKit
#if !HUB_WIDGET
import HubCore
#endif

// The Hub widget's views. They live in Shared, compiled into the app as well as the extension, so
// the app's unit tests can render every family at default and accessibility text sizes
// (HubWidgetSnapshotTests); the provider and the widget itself stay in HubWidgets.
//
// Text uses Dynamic Type text styles only (fixed sizes did not grow with the reader's setting; 22 fixed
// sizes). A widget cannot grow, so each card offers shorter versions of itself through
// ViewThatFits and drops optional lines before the headline, the source date and evidence.

struct HubWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: HubSnapshot?
    let unavailable: Bool
}

extension HubTheme.Area {
    var widgetURL: URL { URL(string: "hub://\(rawValue)")! }

    func section(in snapshot: HubSnapshot) -> HubSnapshot.Section {
        switch self {
        case .home: snapshot.home
        case .finance: snapshot.finance
        case .health: snapshot.health
        }
    }
}

/// Cards share the app's shape and area hues. The widget shows a saved, dated summary
/// and says so; it never advances a day or a balance on its own.
struct HubWidgetDashboardView: View {
    let entry: HubWidgetEntry
    let family: WidgetFamily
    @Environment(\.dynamicTypeSize) private var typeSize

    private var medium: Bool { family == .systemMedium }
    /// Beyond these the smallest version of each card no longer fits: one headline line per area
    /// in a medium widget's row, or in a large widget's third. Larger settings render at the cap;
    /// the app itself has none.
    private var largestTextSize: DynamicTypeSize { medium ? .accessibility1 : .accessibility3 }
    private var expanded: Bool { family == .systemExtraLargePortrait || family == .systemExtraLarge }
    private var padding: CGFloat { medium ? 12 : (expanded ? 18 : HubTheme.Space.cardPadding) }

    var body: some View {
        VStack(alignment: .leading, spacing: medium ? 6 : 10) {
            HubWidgetHeader(entry: entry, family: family)
            if let snapshot = entry.snapshot {
                sections(snapshot)
            } else {
                HubWidgetEmptyState(unavailable: entry.unavailable, family: family)
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .dynamicTypeSize(...largestTextSize)
        .widgetURL(URL(string: "hub://summary"))
    }

    @ViewBuilder
    private func sections(_ snapshot: HubSnapshot) -> some View {
        if medium && typeSize.isAccessibilitySize {
            // A third of the width holds about six large letters, so each area gets a row instead.
            VStack(alignment: .leading, spacing: 2) {
                ForEach(HubTheme.Area.allCases, id: \.self) { area in
                    Link(destination: area.widgetURL) {
                        HubWidgetRow(area: area, section: displayed(area, in: snapshot))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        } else if medium {
            HStack(alignment: .top, spacing: 8) {
                ForEach(HubTheme.Area.allCases, id: \.self) { area in
                    Link(destination: area.widgetURL) {
                        HubWidgetMiniSection(area: area, section: displayed(area, in: snapshot))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        } else if family == .systemExtraLarge {
            HStack(spacing: 10) {
                ForEach(HubTheme.Area.allCases, id: \.self) { area in
                    Link(destination: area.widgetURL) {
                        HubWidgetSection(area: area, section: displayed(area, in: snapshot), expanded: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            VStack(spacing: 6) {
                ForEach(HubTheme.Area.allCases, id: \.self) { area in
                    Link(destination: area.widgetURL) {
                        HubWidgetSection(area: area, section: displayed(area, in: snapshot), expanded: expanded)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    /// A timed timeline entry at India midnight also handles deferred provider
    /// reloads: old daily check-offs and day labels are never advanced locally.
    private func displayed(_ area: HubTheme.Area, in snapshot: HubSnapshot) -> HubSnapshot.Section {
        area == .health ? snapshot.healthForWidget(at: entry.date) : area.section(in: snapshot)
    }
}

private struct HubWidgetHeader: View {
    let entry: HubWidgetEntry
    let family: WidgetFamily
    @Environment(\.dynamicTypeSize) private var typeSize

    private var expanded: Bool { family == .systemExtraLargePortrait || family == .systemExtraLarge }
    /// At accessibility sizes a medium widget's wordmark would take half its height; the saved
    /// time or stale warning stays, and the widget gallery already names it.
    private var showsWordmark: Bool { !(family == .systemMedium && typeSize.isAccessibilitySize) }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if showsWordmark {
                Text("Hub")
                    .font(.system(expanded ? .title2 : .title3, design: .rounded, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if let snapshot = entry.snapshot {
                let stale = snapshot.isStale(at: entry.date)
                // The full pill, then the time alone, then the symbol: the state is never dropped.
                ViewThatFits(in: .horizontal) {
                    pill(stale: stale, text: stale ? "Stale · open Hub" : "Saved \(saved(snapshot, withDay: true))")
                    pill(stale: stale, text: stale ? "Stale" : saved(snapshot, withDay: false))
                    pill(stale: stale, text: nil)
                }
            } else {
                Text("Your daily overview")
                    .font(.caption)
                    .foregroundStyle(HubTheme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HubWidgetSpeech.header(entry))
    }

    private func saved(_ snapshot: HubSnapshot, withDay: Bool) -> String {
        withDay ? snapshot.generatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            : snapshot.generatedAt.formatted(.dateTime.hour().minute())
    }

    /// Stale is an orange symbol beside primary text: orange text is about 2.3:1 on white.
    private func pill(stale: Bool, text: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: stale ? "exclamationmark.triangle.fill" : "clock")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(stale ? Color.orange : HubTheme.secondaryText)
            if let text {
                Text(text)
                    .font(.caption2.weight(stale ? .semibold : .medium))
                    .foregroundStyle(stale ? Color.primary : HubTheme.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background((stale ? Color.orange : Color.secondary).opacity(0.14), in: Capsule())
        .fixedSize()
    }
}

private struct HubWidgetEmptyState: View {
    let unavailable: Bool
    let family: WidgetFamily

    private var medium: Bool { family == .systemMedium }

    var body: some View {
        VStack(alignment: .leading, spacing: medium ? 4 : 12) {
            ViewThatFits(in: .vertical) {
                message(lines: nil)
                message(lines: 2)
                title.lineLimit(2).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            // Symbols alone once the names no longer fit; each link keeps its name for VoiceOver.
            ViewThatFits(in: .horizontal) {
                areaLinks(iconOnly: false)
                areaLinks(iconOnly: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func areaLinks(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(HubTheme.Area.allCases, id: \.self) { area in
                Link(destination: area.widgetURL) {
                    label(area, iconOnly: iconOnly)
                        .font((medium ? Font.caption : Font.subheadline).weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(area.textTint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, medium ? 6 : 10)
                        .padding(.horizontal, 6)
                        .background(area.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: HubTheme.Radius.inner))
                }
            }
        }
    }

    @ViewBuilder
    private func label(_ area: HubTheme.Area, iconOnly: Bool) -> some View {
        if iconOnly {
            Label(area.title, systemImage: area.symbol).labelStyle(.iconOnly)
        } else {
            Label(area.title, systemImage: area.symbol)
        }
    }

    private var title: some View {
        Text(unavailable ? "Open Hub to reconnect" : "Your day starts in Hub")
            .font(.system(medium ? .headline : .title2, design: .rounded, weight: .semibold))
    }

    private func message(lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            title
            Text(unavailable
                 ? "The saved summary is unavailable. Open the app to refresh widget sharing."
                 : "Open the app to publish your Home, Finance and Health summary.")
                .font(medium ? .footnote : .subheadline)
                .foregroundStyle(HubTheme.secondaryText)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One area in the large and extra-large families.
private struct HubWidgetSection: View {
    let area: HubTheme.Area
    let section: HubSnapshot.Section
    let expanded: Bool

    /// From everything the family can hold down to the area's symbol and headline, each step
    /// dropping the least needed line: the source outlasts the progress bar and the area's name
    /// (its symbol stays), and the next payment outlasts both.
    private enum Fit: Int { case spacious, full, standard, compact, glance, glanceSource, glanceDate, glanceOnly }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content(.spacious)
            content(.full)
            content(.standard)
            content(.compact)
            content(.glance)
            content(.glanceSource)
            content(.glanceDate)
            content(.glanceOnly)
        }
        // A Link centres wrapped lines like a button; cards read from the leading edge.
        .multilineTextAlignment(.leading)
        .padding(.horizontal, expanded ? 14 : 10)
        .padding(.vertical, expanded ? 12 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: expanded ? HubTheme.Radius.card - 4 : HubTheme.Radius.inner))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HubWidgetSpeech.section(area.title, section))
        .accessibilityHint("Opens \(area.title) in Hub")
    }

    private func content(_ fit: Fit) -> some View {
        let level = fit.rawValue
        let glance = level >= Fit.glance.rawValue
        // Wide enough cards wrap a line to two rather than cut off its date.
        let lines = expanded ? 2 : 1
        return VStack(alignment: .leading, spacing: expanded ? 6 : 2) {
            if !glance { HubWidgetAreaTitle(area: area, chevron: true, font: expanded ? .footnote : .caption) }
            headline(fit, glance: glance)
            if let next = section.nextEvent, level <= Fit.glance.rawValue {
                line(HubWidgetText.nextEvent(next), font: expanded ? .footnote : .caption, color: area.textTint, lines: lines)
            }
            if expanded, level <= Fit.full.rawValue, let card = section.cardDue {
                line(HubWidgetText.cardDue(card), font: .footnote, color: HubTheme.secondaryText, lines: lines)
            }
            if expanded, fit == .spacious {
                Text(section.detail)
                    .font(.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if expanded, level <= Fit.full.rawValue, !section.metrics.isEmpty {
                metrics
            }
            if level <= Fit.standard.rawValue {
                if let progress = section.progress {
                    HubWidgetProgress(value: progress, label: fit == .spacious ? section.progressLabel : nil, tint: area.tint,
                                      height: expanded ? 5 : 3)
                } else if fit == .spacious, let label = section.progressLabel {
                    line(label, font: .caption2, color: HubTheme.secondaryText, lines: 1)
                }
            }
            Spacer(minLength: 0)
            if fit != .glanceOnly {
                HubWidgetSource(section: section, lines: lines, dateOnly: fit == .glanceDate, font: expanded ? .caption : .caption2)
            }
        }
    }

    /// The area's name above the headline, or its symbol in front of it once there is no room for
    /// the name; VoiceOver reads the name either way.
    @ViewBuilder
    private func headline(_ fit: Fit, glance: Bool) -> some View {
        let font = Font.system(expanded ? .title2 : .headline, design: .rounded, weight: .semibold)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if glance {
                Image(systemName: area.filledSymbol).foregroundStyle(area.tint).font(font)
            }
            Text(section.headline)
                .font(font)
                .lineLimit(expanded ? 2 : 1)
                // At its smallest a card keeps the whole headline, smaller, rather than cut it short.
                .minimumScaleFactor(glance ? 0.4 : 0.75)
            Spacer(minLength: 0)
            // The first figure beside the headline where the family has no metrics row.
            if !expanded, !glance, let metric = section.metrics.first {
                Text(metric.value)
                    .font(.system(.footnote, design: .rounded, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private var metrics: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(section.metrics.prefix(3).enumerated()), id: \.offset) { _, metric in
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.value)
                        .font(.system(.headline, design: .rounded, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(metric.label)
                        .font(.caption)
                        .foregroundStyle(HubTheme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func line(_ text: String, font: Font, color: Color, lines: Int) -> some View {
        Text(text)
            .font(font.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
    }
}

/// One area in the medium family: a third of the width.
private struct HubWidgetMiniSection: View {
    let area: HubTheme.Area
    let section: HubSnapshot.Section

    var body: some View {
        ViewThatFits(in: .vertical) {
            labelled(headlineLines: 2, progress: true)
            labelled(headlineLines: 2, progress: false)
            labelled(headlineLines: 1, progress: false)
            glance(headlineLines: 2, date: true)
            glance(headlineLines: 1, date: true)
            glance(headlineLines: 2, date: false)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HubWidgetSpeech.section(area.title, section))
        .accessibilityHint("Opens \(area.title) in Hub")
    }

    private func labelled(headlineLines: Int, progress: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HubWidgetAreaTitle(area: area, chevron: false, font: .caption)
            Text(section.headline)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(headlineLines)
                .minimumScaleFactor(0.75)
            if progress {
                if let value = section.progress {
                    HubWidgetProgress(value: value, label: nil, tint: area.tint, height: 3)
                } else {
                    Text(section.progressLabel ?? "Not measured")
                        .font(.caption2)
                        .foregroundStyle(HubTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            HubWidgetSource(section: section, lines: 3, dateOnly: false, font: .caption2)
        }
    }

    /// The symbol alone when the name no longer fits; VoiceOver reads the name.
    private func glance(headlineLines: Int, date: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: area.filledSymbol).font(.caption.weight(.semibold)).foregroundStyle(area.tint)
            Text(section.headline)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(headlineLines)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            if date { HubWidgetSource(section: section, lines: 1, dateOnly: true, font: .caption2) }
        }
    }
}

/// One area as a full-width row: the medium family at accessibility sizes.
private struct HubWidgetRow: View {
    let area: HubTheme.Area
    let section: HubSnapshot.Section

    var body: some View {
        // The short date ("20 Nov") so the three rows line up; the full one is in the VoiceOver label.
        ViewThatFits(in: .horizontal) {
            row(date: section.sourceDate.map(HubFormat.shortDate) ?? "Date unknown")
            row(date: nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HubWidgetSpeech.section(area.title, section))
        .accessibilityHint("Opens \(area.title) in Hub")
    }

    private func row(date: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: area.filledSymbol).foregroundStyle(area.tint)
            Text(section.headline)
                .lineLimit(1)
                .minimumScaleFactor(date == nil ? 0.6 : 1)
            Spacer(minLength: 4)
            if let date {
                Text(date).font(.caption2).foregroundStyle(HubTheme.secondaryText).lineLimit(1)
            }
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
    }
}

/// The area's symbol in its hue and its name in the text shade of that hue (HubTheme.Area.textTint).
private struct HubWidgetAreaTitle: View {
    let area: HubTheme.Area
    let chevron: Bool
    let font: Font

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: area.filledSymbol).foregroundStyle(area.tint)
            Text(area.title).foregroundStyle(area.textTint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if chevron {
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .font(font.weight(.semibold))
    }
}

/// "20 Nov 2026 · Checks pending": every card ends with where its figures came from, down to the
/// date alone when the card is at its smallest.
private struct HubWidgetSource: View {
    let section: HubSnapshot.Section
    /// Three is the medium column, about 100 points wide: the date, then the evidence on up to two lines.
    let lines: Int
    let dateOnly: Bool
    let font: Font

    private var date: String { section.sourceDate.map(HubFormat.date) ?? "Date unknown" }

    var body: some View {
        Text(dateOnly ? date : "\(date)\(lines > 2 ? "\n" : " · ")\(section.evidence)")
            .font(font)
            .foregroundStyle(HubTheme.secondaryText)
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
    }
}

private struct HubWidgetProgress: View {
    let value: Double
    let label: String?
    let tint: Color
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let label {
                Text(label).font(.caption2).foregroundStyle(HubTheme.secondaryText).lineLimit(1)
            }
            GeometryReader { geometry in
                Capsule().fill(tint.opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint)
                            .frame(width: geometry.size.width * min(1, max(0, value)))
                    }
            }
            .frame(height: height)
        }
    }
}

/// The lines the cards show, built from the snapshot's raw fields.
enum HubWidgetText {
    /// "Next: Example EMI · −₹12,345 · Sat, 15 Mar". The sign shows direction; no amount means no figure.
    static func nextEvent(_ next: HubSnapshot.NextEvent) -> String {
        let sign = next.direction == "inflow" ? "+" : (next.direction == "outflow" ? "−" : "")
        let amount = next.amount.map { " · " + sign + HubFormat.compactRupees($0) } ?? ""
        return "Next: \(next.title)\(amount) · \(HubFormat.weekdayDate(next.date))"
    }

    /// "Card due: Example card · Tue, 11 Mar", or "· about Tue, 11 Mar" for an estimated date. The snapshot
    /// carries no amount for a card.
    static func cardDue(_ due: HubSnapshot.NextEvent) -> String {
        "Card due: \(due.title) · \(due.estimated == true ? "about " : "")\(HubFormat.weekdayDate(due.date))"
    }
}

/// What VoiceOver reads for each card: one sentence per line of the card, with rupees and dates in
/// words ("12345 rupees", "Saturday, 15 March 2031") rather than the screen's "₹12,345 · Sat, 15 Mar".
/// Digits are left ungrouped so every English voice reads them as one number.
enum HubWidgetSpeech {
    static func header(_ entry: HubWidgetEntry) -> String {
        guard let snapshot = entry.snapshot else { return "Hub. Your daily overview" }
        if snapshot.isStale(at: entry.date) { return "Hub. The saved summary is out of date; open Hub to refresh it" }
        return "Hub. Saved " + snapshot.generatedAt.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }

    static func section(_ area: String, _ section: HubSnapshot.Section) -> String {
        var parts = [area, text(section.headline)]
        if !section.detail.isEmpty { parts.append(text(section.detail)) }
        if let next = section.nextEvent { parts.append(nextEvent(next)) }
        if let card = section.cardDue {
            parts.append("Card due: \(card.title), \(card.estimated == true ? "about " : "")\(date(card.date))")
        }
        parts += section.metrics.map { "\(text($0.label)): \(text($0.value))" }
        if let progress = section.progress {
            let percent = Int((min(1, max(0, progress)) * 100).rounded())
            parts.append("\(text(section.progressLabel ?? "Progress")), \(percent) percent")
        } else if let label = section.progressLabel {
            parts.append(text(label))
        }
        parts.append("Source: \(section.sourceDate.map(date) ?? "date unknown"), \(text(section.evidence))")
        return parts.joined(separator: ". ")
    }

    static func nextEvent(_ next: HubSnapshot.NextEvent) -> String {
        let way = next.direction == "inflow" ? " coming in" : (next.direction == "outflow" ? " going out" : "")
        let amount = next.amount.map { ", " + rupees($0) + way } ?? ""
        return "Next: \(next.title)\(amount), \(date(next.date))"
    }

    /// An exact amount: "12345 rupees", "minus 678 rupees".
    static func rupees(_ value: Double) -> String {
        // Bounded before Int(), which traps beyond its range; the widget does not link Core (2026-12-27).
        guard value.isFinite, abs(value) < 1e15 else { return "unknown amount" }
        let whole = Int(abs(value).rounded())
        return (value < 0 && whole > 0 ? "minus " : "") + "\(whole) rupees"
    }

    /// "2031-03-15" as "Saturday, 15 March 2031"; anything else read as text.
    static func date(_ ymd: String) -> String {
        guard let day = HubFormat.parse(ymd) else { return text(ymd) }
        var style = Date.FormatStyle(locale: Locale(identifier: "en_IN"), calendar: Calendar(identifier: .gregorian),
                                     timeZone: HubCalendar.timeZone)
        style = style.weekday(.wide).day().month(.wide).year()
        return day.formatted(style)
    }

    private static let weekdays = ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday", "Fri": "Friday",
                                   "Sat": "Saturday", "Sun": "Sunday"]
    private static let months = ["Jan": "January", "Feb": "February", "Mar": "March", "Apr": "April", "May": "May", "Jun": "June",
                                 "Jul": "July", "Aug": "August", "Sep": "September", "Oct": "October", "Nov": "November",
                                 "Dec": "December"]

    /// A line the app already formatted, made to read aloud: "₹2.5 L" or "Rs 2.5 L" as "2.5 lakh
    /// rupees", "₹12,345" as "12345 rupees", "Thu 13 Mar" as "Thursday 13 March", "·" as a pause.
    /// Abbreviations are expanded only beside a day number, so a name such as "Sun Cottage" stays.
    static func text(_ display: String) -> String {
        var result = display.replacing(/(?<sign>[−-])?(?:₹|Rs\.?)\s?(?<number>\d[\d,]*(?:\.\d+)?)(?:\s?(?<unit>Cr|L|K)\b)?/) { match in
            let number = match.output.number.replacingOccurrences(of: ",", with: "")
            let unit = match.output.unit.map { [ "Cr": " crore", "L": " lakh", "K": " thousand"][String($0)] ?? "" } ?? ""
            return (match.output.sign == nil ? "" : "minus ") + number + unit + " rupees"
        }
        result = result.replacing(/\b(?<day>Mon|Tue|Wed|Thu|Fri|Sat|Sun)\b(?=,? \d{1,2}\b)/) { match in
            weekdays[String(match.output.day)] ?? String(match.output.day)
        }
        result = result.replacing(/\b(?<day>\d{1,2}) (?<month>Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\b/) { match in
            "\(match.output.day) " + (months[String(match.output.month)] ?? String(match.output.month))
        }
        return result.replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: "·", with: ",")
    }
}

#if DEBUG
extension HubSnapshot {
    /// Invented values for the widget previews and HubWidgetSnapshotTests; never the owner's plan.
    static func widgetPreview(generatedAt: Date) -> HubSnapshot {
        HubSnapshot(
            generatedAt: generatedAt,
            home: .init(headline: "Example Cottage 7", detail: "Book the example plumber", progress: 5.0 / 12,
                        progressLabel: "5 of 12 tasks", metrics: [.init(label: "Discussion", value: "Thu 13 Mar")],
                        sourceDate: "2031-03-03", evidence: "Checks pending"),
            finance: .init(headline: "₹12,345 EMI", detail: "First payment 15 Jun 2032",
                           metrics: [.init(label: "EMI-only term", value: "180 months"),
                                     .init(label: "Job-switch term", value: "132 months")],
                           sourceDate: "2031-03-05", evidence: "User-entered loan terms",
                           nextEvent: .init(title: "Example EMI", date: "2031-03-15", amount: 12_345, direction: "outflow"),
                           cardDue: .init(title: "Example card", date: "2031-03-11", amount: nil, direction: "outflow", estimated: true)),
            health: .init(headline: "Day 12 of 90", detail: "3 blocks planned today", progress: 11.0 / 90,
                          progressLabel: "Sprint progress", metrics: [.init(label: "Day 90", value: "31 May 2031")],
                          sourceDate: "2031-02-25", evidence: "Your sprint plan"))
    }
}
#endif
