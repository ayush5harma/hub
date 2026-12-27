import SwiftUI
import HubCore

// The Hub design system. One card shape, one hue per area, sentence headlines,
// rounded digits for numbers, explicit provenance. Content never uses Liquid Glass;
// the system navigation layer does that on its own.

extension HubSection {
    var area: HubTheme.Area {
        switch self {
        case .home: .home
        case .finance: .finance
        case .health: .health
        }
    }
}

/// Scroll container for an overview: grouped background, readable width on iPad.
struct HubScreen<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubTheme.stackSpacing) { content }
                .frame(maxWidth: HubTheme.readableWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, HubTheme.gutter)
                .padding(.top, 4)
                .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// A content card. Cards carry an optional tinted category row, like the category
/// line above a Health insight, then a headline sentence and its supporting facts.
struct HubCard<Content: View>: View {
    var category: String? = nil
    var symbol: String? = nil
    var tint: Color = .secondary
    var trailing: String? = nil
    var chevron = false
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if category != nil || symbol != nil || chevron || trailing != nil {
                HStack(spacing: 8) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                    }
                    if let category {
                        Text(category)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                    Spacer(minLength: 4)
                    if let trailing {
                        Text(trailing).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if chevron {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.bottom, 2)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(HubTheme.cardPadding)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: HubTheme.cardRadius))
    }
}

/// A whole card that navigates. Keeps the card look; the chevron tells the story.
struct HubCardLink<Destination: View, Content: View>: View {
    var category: String? = nil
    var symbol: String? = nil
    var tint: Color = .secondary
    var trailing: String? = nil
    var spacing: CGFloat = 12
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let content: Content

    var body: some View {
        NavigationLink(destination: destination) {
            HubCard(category: category, symbol: symbol, tint: tint, trailing: trailing, chevron: true, spacing: spacing) { content }
        }
        .buttonStyle(HubPressStyle())
    }
}

/// Subtle press feedback for card-sized links; no motion when Reduce Motion is on.
struct HubPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// The sentence a card is about. Title case is avoided on purpose; it reads as a statement.
struct HubHeadline: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A large number with its label beneath, rounded digits, and the exact value read aloud.
struct HubMetricTile: View {
    let label: String
    let value: String
    var detail: String? = nil
    var tint: Color? = nil
    var spoken: String? = nil
    var unknown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(unknown ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint ?? .primary))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue([spoken ?? value, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Metric tiles flow into columns and wrap at accessibility sizes.
struct HubTileGrid<Content: View>: View {
    var minimum: CGFloat = 132
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            content
        }
    }
}

enum HubTone { case neutral, tint(Color), caution, positive }

/// A small capsule for evidence status, sanction state or clinical flags.
struct HubPill: View {
    let text: String
    var tone: HubTone = .neutral
    var symbol: String? = nil

    static let fillOpacity: CGFloat = 0.14

    /// Text in the pill's hue, shaded until it reads on the pill's own 14% fill.
    static func textColor(of base: UIColor) -> UIColor { HubTheme.textShade(of: base, onTint: fillOpacity) }

    private var color: Color {
        switch tone {
        case .neutral: .secondary
        case .tint(let tint): tint
        case .caution: .orange
        case .positive: .green
        }
    }

    private var textColor: Color {
        if case .neutral = tone { return HubTheme.secondaryText }
        return Color(uiColor: Self.textColor(of: UIColor(color)))
    }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .foregroundStyle(textColor)
        .background(color.opacity(Self.fillOpacity), in: Capsule())
        .lineLimit(1)
    }
}

/// Where a figure came from and when. Always present under a number that could be mistaken for live data.
struct HubProvenance: View {
    let parts: [String]
    init(_ parts: String...) { self.parts = parts.filter { !$0.isEmpty } }
    init(parts: [String]) { self.parts = parts.filter { !$0.isEmpty } }
    var body: some View {
        Text(parts.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// An unknown or missing input, stated rather than hidden.
struct HubCaution: View {
    let text: String
    var symbol = "exclamationmark.circle"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(HubTheme.cautionText).font(.footnote.weight(.semibold)).accessibilityHidden(true)
            Text(text).font(.footnote).foregroundStyle(HubTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Section title between card groups, with an optional trailing note. Renamed from HubSectionHeader
/// so the redesign's component (Views/Design) can take the name; retired with the old screens.
struct HubLegacySectionHeader: View {
    let title: String
    var note: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A navigable row inside a card: tinted symbol, title, optional subtitle, chevron.
struct HubRow: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color = .secondary
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct HubRowLink<Destination: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color = .secondary
    var trailing: String? = nil
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HubRow(title: title, subtitle: subtitle, symbol: symbol, tint: tint, trailing: trailing)
        }
        .buttonStyle(.plain)
    }
}

/// Rows stacked inside one card, separated by hairlines that start after the symbol.
struct HubRowStack<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HubCard(spacing: 0) {
            VStack(spacing: 0) { content }
        }
    }
}

struct HubRowDivider: View {
    var body: some View { Divider().padding(.leading, 48) }
}

/// The check control used for routines, milestones and tasks. 28pt mark, 44pt row.
struct HubCheckCircle: View {
    let done: Bool
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(done ? tint : Color.secondary.opacity(0.45), lineWidth: 1.8)
            if done {
                Circle().fill(tint).padding(1)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 28, height: 28)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: done)
        .accessibilityHidden(true)
    }
}

/// A check-off row with a title, caption and an optional clinical flag.
struct HubCheckRow: View {
    let title: String
    var caption: String? = nil
    var detail: String? = nil
    var clinical = false
    let done: Bool
    var tint: Color
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 14) {
                HubCheckCircle(done: done, tint: tint).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .strikethrough(done, color: .secondary)
                        .opacity(done ? 0.6 : 1)
                    if let caption, !caption.isEmpty {
                        Text(caption).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if clinical {
                        HubPill(text: "Confirm with clinician", tone: .caution, symbol: "stethoscope")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: done)
    }
}

/// Eight segments, one per purchase stage. Solid when every task in the stage is complete,
/// half tone for the current stage, faint for the rest.
struct HubSegmentTrack: View {
    let count: Int
    let current: Int
    let completed: Set<Int>
    var tint: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(count, 1), id: \.self) { index in
                Capsule()
                    .fill(completed.contains(index) ? tint : index == current ? tint.opacity(0.45) : tint.opacity(0.14))
                    .frame(height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stage \(min(current + 1, count)) of \(count)")
    }
}

/// A single progress ring. Only for a genuinely measured fraction.
struct HubRing<Center: View>: View {
    let progress: Double
    var lineWidth: CGFloat = 9
    var tint: Color
    var size: CGFloat = 84
    @ViewBuilder let center: Center

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

/// A thin linear track for completion inside a card.
struct HubTrack: View {
    let value: Double
    var tint: Color
    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(tint.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: geometry.size.width * min(1, max(0, value)))
                }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// An honest empty state that fits inside a card.
struct HubEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.1), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The engine adds these to the purchase price only when entered; while any is blank the
/// acquisition cost and every gap derived from it are known minimums, never totals.
enum HubPurchaseFacts {
    static let acquisitionCostKeys = ["stampDuty", "registrationFee", "gst", "otherFees", "mortgageCharges", "renovationBudget"]
    static func costsIncomplete(_ result: PurchaseResult) -> Bool {
        result.missingInputs.contains { acquisitionCostKeys.contains($0) }
    }
    static func missingCostCount(_ result: PurchaseResult) -> Int {
        result.missingInputs.filter { acquisitionCostKeys.contains($0) }.count
    }
}

/// Display helpers for optional amounts: compact in headlines, exact in rows and speech.
enum HubAmount {
    static func compact(_ value: Double?, unknown: String = "Unknown") -> String {
        value.map(HubFormat.compactRupees) ?? unknown
    }
    static func full(_ value: Double?, unknown: String = "Not set") -> String {
        value.map(HubFormat.fullRupees) ?? unknown
    }
}

