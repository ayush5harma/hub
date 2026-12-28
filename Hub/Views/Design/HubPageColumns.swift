import SwiftUI

/// Pages laid out for the width they get (owner, 29 Nov 2026: "hub does not look optimised for
/// ipad"). Apple Health on iPadOS 27, captured on the owner's iPad, keeps one centred column in
/// portrait and, in landscape, sets its cards in two top-aligned columns of about 45% of the
/// screen each.
///
/// `header` spans both columns (an iPad category page's title); `primary` is the left column and
/// is read first; `secondary` is the right column. At compact width (every iPhone in portrait)
/// and at accessibility text sizes the page is HubPageColumn of all three, the very view every
/// page was before, so the iPhone draws exactly as it did: a layout that only imitated it put a
/// detail page's cards a third of a point to the right of the old column on the iPhone 18 Pro
/// (measured pixel by pixel, 29 Nov 2026). At regular width the layout below decides from the
/// width it is given, so the iPad's portrait stays one 720 pt column.
struct HubPageColumns<Header: View, Primary: View, Secondary: View>: View {
    private let header: Header
    private let primary: Primary
    private let secondary: Secondary
    private let split: Bool
    private var onlyOnPad = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(@ViewBuilder header: () -> Header, @ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.header = header()
        self.primary = primary()
        self.secondary = secondary()
        split = true
    }

    fileprivate init(wide content: Primary) where Header == EmptyView, Secondary == EmptyView {
        header = EmptyView()
        primary = content
        secondary = EmptyView()
        split = false
    }

    /// For a page that was one column until iPad got two (28 Dec 2026): an iPhone keeps that one
    /// view at every size, so turning a large one to landscape does not rebuild the page and lose
    /// what was open in it.
    func columnsOnPadOnly() -> Self {
        var copy = self
        copy.onlyOnPad = true
        return copy
    }

    /// At accessibility sizes a 580 pt column holds a handful of words a line, so the page stays
    /// one column there, as Health's does.
    private var mayWiden: Bool {
        let regular = onlyOnPad ? HubIPad.isWide(sizeClass) : sizeClass == .regular
        return regular && !dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        if mayWiden {
            HubPageColumnsLayout(split: split) {
                column(header).accessibilitySortPriority(3)
                column(primary).accessibilitySortPriority(2)
                column(secondary).accessibilitySortPriority(1)
            }
            .padding(.bottom, HubTheme.Space.section)
        } else {
            HubPageColumn {
                header
                primary
                secondary
            }
        }
    }

    /// Each column is its own accessibility container, so VoiceOver reads the left column to its
    /// end before the right one instead of zigzagging between cards that share a row.
    private func column(_ content: some View) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) { content }
            // Leading: a header holding only the page's title would otherwise sit centred.
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
    }
}

extension HubPageColumns where Header == EmptyView {
    init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.init(header: { EmptyView() }, primary: primary, secondary: secondary)
    }
}

/// One column that widens with the page: the 720 pt reading column below the two-column width,
/// and the full 1180 pt page above it, for content that is a grid rather than a run of cards
/// (Browse's category tiles).
struct HubWidePageColumn<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        // Search's tiles are its one use, and were a plain column on the iPhone before.
        HubPageColumns(wide: content).columnsOnPadOnly()
    }
}

/// Places the three stacks of a wide page (header, primary, secondary) from the width the scroll
/// view proposes: the header across the page, the two columns under it, top-aligned, the whole
/// capped and centred. Given less than the two-column width (the iPad in portrait, a sheet), it
/// stacks them in one reading column, as HubPageColumn would.
struct HubPageColumnsLayout: Layout {
    /// Two columns once each can be at least as wide as the largest iPhone's page column (408 pt,
    /// a 440 pt screen less its margins), the width every card is drawn for: 2 x 408 + gutter +
    /// margins. Health's rule as captured is "landscape, or about 1000 pt", but Hub's landscape
    /// keeps the system sidebar, which leaves the 11-inch page 929 of its 1210 pt (measured 29 Nov
    /// 2026; `defaultTabBarPlacement(.tabBar)` did not move the tabs back to the top). This rule
    /// keeps the 11-inch portrait (834 pt) one column and gives two to every landscape, with or
    /// without the sidebar, and to the 13-inch portrait (1032 pt).
    static let minimumColumn: CGFloat = 408
    static let minimumWidth: CGFloat = 2 * minimumColumn + columnGap + 2 * HubTheme.Space.margin
    /// The page's cap when wide, centred: two columns of about 580 pt, a little wider than the
    /// largest iPhone, so cards built for the iPhone keep their proportions.
    static let maximumWidth: CGFloat = 1180
    /// Between the two columns: the screen margin, so the gutter reads as the page's own edge.
    static let columnGap: CGFloat = HubTheme.Space.margin

    /// Two columns; false keeps one column that widens to `maximumWidth`.
    var split: Bool

    /// True when a page this wide gets two columns (or the wide single column).
    static func isWide(_ width: CGFloat) -> Bool {
        width >= minimumWidth
    }

    /// For a page that is a run of like groups (months, years, areas): how many lead the left
    /// column. It is the split, in reading order, whose taller column is shortest, so the right
    /// column only ever continues the left one and one column at compact width reads as before.
    /// `weights` are each group's rough height: its rows, plus one for its heading.
    static func leftCount(_ weights: [Int]) -> Int {
        guard weights.count > 1 else { return weights.count }
        let total = weights.reduce(0, +)
        var left = 0
        var best = (count: weights.count, height: total)
        for (index, weight) in weights.enumerated().dropLast() {
            left += weight
            let height = max(left, total - left)
            if height < best.height { best = (index + 1, height) }
        }
        return best.count
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? Self.minimumWidth
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Measured again rather than cached: a card appearing inside a column (an alert, a pin)
        // changes the column's height without changing these three subviews.
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            // No height: each column takes its own, as it was measured. Given the measured height, a
            // column shared it out among its rows, and a row with only a minimum height took the
            // share and drew over the next one (Home loan and Job switch, 28 Dec 2026).
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let margin = HubTheme.Space.margin
        let gap = HubTheme.Space.cardGap
        let wide = Self.isWide(width)
        var content = max(min(width - 2 * margin, wide ? Self.maximumWidth : HubTheme.readableWidth), 0)

        func size(_ subview: LayoutSubview, _ width: CGFloat) -> CGSize {
            subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }

        if wide && split && subviews.count == 3 {
            let column = max((content - Self.columnGap) / 2, 0)
            let primary = size(subviews[1], column)
            let secondary = size(subviews[2], column)
            if primary.height > 0 && secondary.height > 0 {
                let left = (width - content) / 2
                let header = size(subviews[0], content)
                let top = header.height > 0 ? header.height + gap : 0
                let frames = [
                    CGRect(x: left, y: 0, width: content, height: header.height),
                    CGRect(x: left, y: top, width: column, height: primary.height),
                    CGRect(x: left + column + Self.columnGap, y: top, width: column, height: secondary.height),
                ]
                return (frames, top + max(primary.height, secondary.height))
            }
            // Nothing for one side (a list with one group, a part that is not there yet): half a
            // page left blank reads worse than the reading column.
            content = min(content, HubTheme.readableWidth)
        }

        // One column: the stacks follow each other with the card gap between those that show
        // anything, as one VStack of all their cards would space them.
        let left = (width - content) / 2
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for subview in subviews {
            let measured = size(subview, content)
            if measured.height > 0 && y > 0 { y += gap }
            frames.append(CGRect(x: left, y: y, width: content, height: measured.height))
            y += measured.height
        }
        return (frames, y)
    }
}
