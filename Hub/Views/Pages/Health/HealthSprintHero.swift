import SwiftUI
import HubCore

/// The sprint clock: Day N of the sprint as one large rounded numeral over a thin progress bar
/// (no ring, no Activity colours). The whole card is one button that opens the
/// checkpoints, where the start date lives. Unknowns say "Not set".
struct HealthSprintHero: View {
    let overview: HealthOverview
    var hint: String? = "Opens the sprint checkpoints"
    let tap: HubTap

    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize: CGFloat = 64
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let area = HubTheme.Area.health

    var body: some View {
        tap.control {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Sprint", area: area, symbol: "figure.walk", status: status)
                figure
                if showsBar { bar }
                if let footer {
                    Text(footer)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .hubCardSurface()
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(Text(spoken))
        .hubHint(hint)
        .hubIdentifier("health.sprint")
    }

    /// The card's provenance slot: today's date, or what the sprint is waiting for.
    private var status: String {
        switch overview.phase {
        case .unset: "Not set"
        case .beforeStart: "Starts \(HubFormat.weekdayDate(overview.workspace.startDate))"
        case .active: HubFormat.weekdayDate(overview.today)
        case .complete: "Complete"
        }
    }

    private var numeral: String? {
        switch overview.phase {
        case .unset: nil
        case .beforeStart(let days): "\(days)"
        case .active(let day): "\(day)"
        case .complete: "\(overview.workspace.durationDays)"
        }
    }

    private var unit: String {
        switch overview.phase {
        case .unset: ""
        case .beforeStart(let days): days == 1 ? " day until Day 1" : " days until Day 1"
        case .active: " of \(overview.workspace.durationDays)"
        case .complete: " days done"
        }
    }

    private var showsBar: Bool { overview.phase != .unset }

    private var footer: String? {
        switch overview.phase {
        case .unset: "Choose a start date to anchor Day 1, the routine calendar and the checkpoints."
        default: overview.sprintSpan.map { "\($0) · \(overview.workspace.durationDays) days" }
        }
    }

    private var spoken: String {
        let lead: String
        switch overview.phase {
        case .unset: lead = "Not set, choose a start date"
        case .beforeStart(let days): lead = "Starts in \(HubFormat.count(days, "day")), on \(HubFormat.weekdayDate(overview.workspace.startDate))"
        case .active(let day): lead = "Day \(day) of \(overview.workspace.durationDays)"
        case .complete: lead = "Complete, \(overview.workspace.durationDays) days"
        }
        return ["Sprint", lead, overview.sprintSpan].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var figure: some View {
        if let numeral {
            // One Text, so a large numeral and its unit wrap together at big text sizes.
            Text("\(Text(numeral).font(.system(size: min(numeralSize, 112), weight: .bold, design: .rounded)).monospacedDigit())\(Text(unit).font(HubType.unit).foregroundStyle(HubTheme.secondaryText))")
                .contentTransition(reduceMotion ? .identity : .numericText())
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(HubMetricValue.notSet)
                .font(HubType.value)
                .foregroundStyle(.primary)
        }
    }

    private var bar: some View {
        Capsule()
            .fill(Color(uiColor: .systemGray5))
            .frame(height: barHeight)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule()
                        .fill(area.tint)
                        .frame(width: max(geometry.size.width * overview.sprintFraction, overview.sprintFraction > 0 ? barHeight : 0))
                }
            }
            .accessibilityHidden(true)
    }
}
