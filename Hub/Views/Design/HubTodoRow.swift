import SwiftUI
import HubCore

/// The one to-do row: a tick, the title, the amount, and a date line whose words come from Core's
/// `DueLine`, so a late item looks and reads the same on every page. Put rows in a HubRowGroup.
struct HubTodoRow: View {
    enum Leading {
        /// Hub can record it: a drawn tick.
        case tick(done: Bool, action: @MainActor () -> Void)
        /// Hub cannot (a card bill, a tax instalment): the item's symbol, and a chevron at the end,
        /// so nothing that is not a checkbox sits in the checkbox column looking like one.
        case symbol(String)
    }

    private let title: String
    private let due: DueLine
    private let amount: String?
    private let notes: [String]
    private let area: HubTheme.Area
    private let showsArea: Bool
    private let leading: Leading
    private let hint: String
    private let identifier: String
    private let tickIdentifier: String
    private let tickLabel: String?
    private let selected: Bool
    private let tap: HubTap

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// - Parameters:
    ///   - amount: full rupees ("₹12,000"), or words such as "Amount not set"; nil when no money moves.
    ///   - notes: quiet lines under the date, such as what a live check last read.
    ///   - showsArea: Today only, where the areas are mixed: the area's symbol leads the date line.
    ///   - tickIdentifier: the tick's own; `identifier` with ".tick" when nil.
    ///   - tickLabel: what VoiceOver says of a circle that opens the item instead of ticking it (a
    ///     date or a payment has to be recorded there).
    ///   - selected: the list's second column is showing this row.
    ///   - tap: what the words open.
    init(_ title: String, due: DueLine, amount: String? = nil, notes: [String] = [], area: HubTheme.Area, showsArea: Bool = false,
         leading: Leading, hint: String = "Opens the item", identifier: String, tickIdentifier: String? = nil,
         tickLabel: String? = nil, selected: Bool = false, tap: HubTap) {
        self.title = title
        self.due = due
        self.amount = amount
        self.notes = notes
        self.area = area
        self.showsArea = showsArea
        self.leading = leading
        self.hint = hint
        self.identifier = identifier
        self.tickIdentifier = tickIdentifier ?? identifier + ".tick"
        self.tickLabel = tickLabel
        self.selected = selected
        self.tap = tap
    }

    /// The tick's column: the row's leading padding, the 44 pt target and the gap, so a hairline
    /// starts under the title.
    private static let leadingPadding: CGFloat = 6
    private static let gap: CGFloat = 6
    static let textInset = leadingPadding + HubTheme.Size.minimumTarget + gap

    private var stacked: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            mark
            tap.control { words }
                .buttonStyle(HubCardPressStyle())
                .accessibilityLabel(Text(spoken))
                .accessibilityHint(hint)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier)
        }
        .padding(.leading, Self.leadingPadding)
        .padding(.trailing, HubTheme.Space.cardPadding)
        .padding(.vertical, 2)
        // The page's own fill: every text shade here is measured to read on it. Inset, because edge to
        // edge the first row of a group looked cut out of its card (11-inch iPad, 28 Dec 2026).
        .background {
            if selected {
                RoundedRectangle(cornerRadius: HubTheme.Radius.card - 4, style: .continuous)
                    .fill(Color(uiColor: .systemGroupedBackground))
                    .padding(4)
            }
        }
        .containerValue(\.hubDividerInset, Self.textInset)
    }

    private var spoken: String {
        ([title, showsArea ? area.title : nil, due.text, amount].compactMap { $0 } + notes).joined(separator: ", ")
    }

    @ViewBuilder private var mark: some View {
        switch leading {
        case .tick(let done, let action):
            Button(action: action) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(done ? AnyShapeStyle(area.tint) : AnyShapeStyle(HubTheme.secondaryText))
                    .modifier(MarkFrame())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(tickLabel ?? (done ? "Not done: \(title)" : "Mark done: \(title)"))
            .accessibilityIdentifier(tickIdentifier)
            .sensoryFeedback(.selection, trigger: done)
        case .symbol(let name):
            Image(systemName: name)
                .font(.body.weight(.semibold))
                .foregroundStyle(HubTheme.secondaryText)
                .modifier(MarkFrame())
                .accessibilityHidden(true)
        }
    }

    private var words: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !stacked { figure }
                }
                dateLine
                ForEach(notes, id: \.self) { note in
                    Text(note)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .lineLimit(stacked ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if stacked { figure }
            }
            if case .symbol = leading {
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// At the largest sizes the date takes a line of its own under the symbols: beside them it wrapped a
    /// word a line. Symbols inside the text read as clipped text to the accessibility audit.
    private var dateLine: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
        return layout {
            if showsArea || due.isLate {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if showsArea {
                        Image(systemName: HubAreaStyle.of(area).filledSymbol)
                            .font(.caption)
                            .foregroundStyle(area.tint)
                    }
                    if due.isLate { Image(systemName: "exclamationmark.circle.fill") }
                }
            }
            Text(due.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(HubType.supporting.weight(due.isLate ? .semibold : .regular))
        .foregroundStyle(due.isLate ? HubTheme.overdueText : HubTheme.secondaryText)
    }

    @ViewBuilder private var figure: some View {
        if let amount {
            // One line, shrunk if it must: digits broken over two lines read as two figures.
            Text(amount)
                .font(HubType.rowValue)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .layoutPriority(1)
        }
    }

    /// The mark stops growing at the first accessibility size, where it already fills its target.
    private struct MarkFrame: ViewModifier {
        func body(content: Content) -> some View {
            content
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                .contentShape(Rectangle())
        }
    }
}

/// The last tick, kept on the list with its way back. It sits where the ticked row was.
struct HubUndoRow: View {
    private let title: String
    private let identifier: String
    private let undo: @MainActor () -> Void

    init(_ title: String, identifier: String, undo: @escaping @MainActor () -> Void) {
        self.title = title
        self.identifier = identifier
        self.undo = undo
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("Done: \(title)")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: undo) {
                Text("Undo")
                    .font(HubType.sectionAction)
                    .foregroundStyle(HubTheme.actionText)
                    .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Undo: \(title)")
            .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 2)
        .containerValue(\.hubDividerInset, HubTheme.Space.cardPadding)
    }
}
