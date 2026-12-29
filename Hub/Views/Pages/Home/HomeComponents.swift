import SwiftUI
import HubCore

/// The five-phase step track of the Home hero: done steps filled with a check, the current one a
/// larger ring in the area hue, the ones ahead outlined in grey, joined by a line that is solid as
/// far as the work has gone. Position reads by shape as well as colour; no rings.
struct HomePhaseTrack: View {
    let phases: [HomePhase]
    let area: HubTheme.Area = .home

    @ScaledMetric(relativeTo: .body) private var node: CGFloat = 22

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(phases.enumerated()), id: \.element.id) { index, phase in
                if index > 0 {
                    Rectangle()
                        .fill(phase.status == .upcoming ? Color(uiColor: .systemGray4) : area.tint)
                        .frame(height: 3)
                        .frame(maxWidth: .infinity)
                }
                mark(phase.status)
                    .frame(width: node, height: node)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func mark(_ status: HomePhaseStatus) -> some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, area.tint)
        case .current:
            ZStack {
                Circle().strokeBorder(area.tint, lineWidth: 3)
                Circle().fill(area.tint).padding(node * 0.27)
            }
        case .upcoming:
            Circle().strokeBorder(Color(uiColor: .systemGray3), lineWidth: 2)
                .padding(node * 0.12)
        }
    }

    /// "Phase 3 of 5, Construction, in progress. Done: Purchase, Loan. Ahead: Handover, Repayment."
    static func spoken(_ phases: [HomePhase]) -> String {
        guard let current = phases.firstIndex(where: { $0.status != .done }) else {
            return phases.isEmpty ? "No phases recorded" : "All \(phases.count) phases done"
        }
        var parts = ["Phase \(current + 1) of \(phases.count), \(phases[current].title), \(phases[current].status.rawValue.lowercased())"]
        let done = phases.filter { $0.status == .done }.map(\.title)
        let ahead = phases[(current + 1)...].map(\.title)
        if !done.isEmpty { parts.append("Done: " + done.joined(separator: ", ")) }
        if !ahead.isEmpty { parts.append("Ahead: " + ahead.joined(separator: ", ")) }
        return parts.joined(separator: ". ")
    }
}

/// A label and its value in a row group, not a control: the shape of Settings' LabeledContent,
/// with an optional line under the value. The value moves under the label at accessibility sizes.
struct HomeInfoRow: View {
    let label: String
    let value: String
    var detail: String? = nil
    var symbol: String? = nil
    /// Label above value, for values that are sentences rather than figures.
    var stacked = false
    /// The value is money: it stays on one line and shrinks to fit, so it never breaks inside its digits.
    var isAmount = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if stacked { stackedBody } else { rowBody }
    }

    private var stackedBody: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
            Text(value)
                .font(.body)
                .foregroundStyle(value == HubMetricValue.notSet ? HubTheme.secondaryText : .primary)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var rowBody: some View {
        // A short rupee value is money whether or not the caller said so.
        let isAmount = isAmount || (value.hasPrefix("₹") && value.count <= 18)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(label)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let symbol {
                        Image(systemName: symbol).accessibilityHidden(true)
                    }
                    Text(value)
                        .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                        .lineLimit(isAmount ? 1 : nil)
                        .minimumScaleFactor(isAmount ? 0.5 : 1)
                }
                .layoutPriority(isAmount ? 1 : 0)
                .font(.body)
                .foregroundStyle(value == HubMetricValue.notSet ? HubTheme.secondaryText : .primary)
            }
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A row that opens what sits under it in the same group, closed until tapped.
struct HomeDisclosureRow: View {
    let title: String
    var subtitle: String? = nil
    let identifier: String
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            withAnimation { isOpen.toggle() }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(HubTheme.actionText)
                    if let subtitle {
                        Text(subtitle).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(HubTheme.actionText)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 8)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Shown" : "Hidden")
        .accessibilityIdentifier(identifier)
    }
}

/// A row group's empty state: one quiet sentence, never a card inside a card (audit item 22).
struct HomeEmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
    }
}

/// A caution beside the content: orange warning symbol next to primary text, never
/// orange text, on a plain card.
struct HomeCautionCard: View {
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(HubTheme.cautionText)
                .font(HubType.cardTitle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(HubType.cardTitle)
                Text(message)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Caution. \(title). \(message)")
    }
}

/// A to-do on the Home pages: the shared row, with what a live check and the linked reminder say under
/// the date. The circle ticks it; the words open the task editor.
struct HomeTaskRow: View {
    @Environment(PlanStore.self) private var store
    let task: JourneyTask
    let model: HomeAreaModel
    /// For a list that moves a ticked row out of sight: the way back.
    var ticked: ((HubDoneTick) -> Void)? = nil
    @State private var problem: String?

    var body: some View {
        HubTodoRow(task.title, due: due, notes: notes, area: .home,
                   leading: .tick(done: task.complete, action: toggle), hint: "Opens the to-do to edit its date and notes",
                   identifier: "home.todo.\(task.id)", tickIdentifier: "home.todo.\(task.id).toggle",
                   tap: .push { HomeTaskDetail(taskID: task.id) })
    }

    var due: DueLine {
        task.isRetired ? .noLongerApplies : DueLine(day: task.dueDate, today: model.today, done: task.complete)
    }

    var notes: [String] {
        let linked = model.linked[task.id]
        let kind = [task.required || task.isRetired ? nil : "Optional",
                    linked?.isLive == true ? "Reminders" : nil].compactMap { $0 }.joined(separator: " · ")
        return [problem, kind, TaskLiveCheckText.rowLine(task), task.complete ? nil : linked?.notesPreview, linked?.note]
            .compactMap { $0 }.filter { !$0.isEmpty }
    }

    /// `task` carries the live tick, so this flips what the row shows; a live reminder is ticked too.
    private func toggle() {
        let complete = !task.complete
        do { try store.setTaskComplete(task.id, complete); problem = nil }
        catch { problem = error.localizedDescription; return }
        guard complete, let ticked else { return }
        let store = store, id = task.id
        ticked(HubDoneTick(title: task.title, area: .home) { _ = try? store.setTaskComplete(id, false) })
    }
}

/// A to-do's own detail, the one destination from wherever a to-do is listed.
struct HomeTaskDetail: View {
    @Environment(PlanStore.self) private var store
    let taskID: String

    var body: some View {
        if let task = store.data.tasks.first(where: { $0.id == taskID }) {
            // By id, not position: the editor can delete its own to-do, and a binding by position
            // would then read past the end or the next to-do.
            JourneyTaskEditor(task: Binding(
                get: { store.data.tasks.first { $0.id == taskID } ?? task },
                set: { edited in
                    if let index = store.data.tasks.firstIndex(where: { $0.id == taskID }) { store.data.tasks[index] = edited }
                }))
        } else {
            ContentUnavailableView("To-do not found", systemImage: "checklist", description: Text("It is no longer in the plan."))
        }
    }
}

/// Running totals for a "paid against the whole" chart: one point per dated amount, summed in
/// date order. Amounts with an unreadable date are left out rather than placed on a guessed day.
enum HomeChartData {
    static func cumulative(_ entries: [(day: String, amount: Double)], from start: String? = nil,
                           planned: Bool = false) -> [HubChartPoint] {
        var total = 0.0
        let points = entries
            .compactMap { entry in ChartBucketing.date(entry.day).map { (date: $0, amount: entry.amount) } }
            .sorted { $0.date < $1.date }
            .map { entry in
                total += entry.amount
                return HubChartPoint(date: entry.date, value: total, planned: planned)
            }
        guard let first = points.first, let origin = start.flatMap({ ChartBucketing.date($0) }), origin < first.date else { return points }
        return [HubChartPoint(date: origin, value: 0, planned: planned)] + points
    }

    /// From the first point to a month past the last, so the final step is visible.
    static func domain(_ series: [HubChartSeries]) -> ClosedRange<Date>? {
        let dates = series.flatMap { $0.values.map(\.date) }
        guard let first = dates.min(), let last = dates.max(),
              let start = ChartBucketing.calendar.date(byAdding: .month, value: -1, to: first),
              let end = ChartBucketing.calendar.date(byAdding: .month, value: 1, to: last) else { return nil }
        return start...end
    }
}
