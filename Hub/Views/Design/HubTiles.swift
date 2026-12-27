import SwiftUI

/// A category in a grid of pages: the glyph alone at the top left, as Health's
/// Browse draws it, with no tile or circle behind it: hierarchical, so two-part symbols read in two
/// tones, over a gradient of the category's hue (the area's when no hue is given). The name sits
/// at the bottom left; the whole tile is one button. Optional subtitle for a count or a date.
struct HubCategoryTile: View {
    private let title: String
    private let symbol: String
    private let area: HubTheme.Area
    private let hue: HubTheme.Hue?
    private let subtitle: String?
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap

    @ScaledMetric(relativeTo: .title) private var symbolSize = HubTheme.Size.tileSymbol
    @ScaledMetric(relativeTo: .title) private var minimumHeight = HubTheme.Size.tileMinimumHeight

    init(_ title: String, symbol: String, area: HubTheme.Area, hue: HubTheme.Hue? = nil, subtitle: String? = nil,
         hint: String? = nil, identifier: String? = nil, tap: HubTap) {
        self.title = title
        self.symbol = symbol
        self.area = area
        self.hue = hue
        self.subtitle = subtitle
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
    }

    var body: some View {
        tap.control {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(area.glyph(hue).gradient)
                    .frame(height: symbolSize, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(HubType.cardTitle)
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: minimumHeight - HubTheme.Space.cardPadding * 2, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .hubCardSurface()
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(Text([title, subtitle].compactMap { $0 }.joined(separator: ", ")))
        .hubHint(hint)
        .hubIdentifier(identifier)
    }
}

/// Two equal columns of tiles, one column at accessibility text sizes. A Layout rather
/// than a LazyVGrid: changing a grid's column count rebuilt every tile, and the accessibility
/// audit then reported each tile's text as not following Dynamic Type (gallery run, 16 Nov).
/// On a page wider than the reading column (Browse on a wide iPad) it takes three or four.
struct HubGrid<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HubColumnsLayout(columns: dynamicTypeSize.isAccessibilitySize ? 1 : 2, spacing: HubTheme.Space.cardGap,
                         maximumColumns: dynamicTypeSize.isAccessibilitySize ? nil : 4) {
            content
        }
    }
}

/// Equal-width columns; each row as tall as its tallest child, and every child in a row
/// stretched to that height so tiles line up.
struct HubColumnsLayout: Layout {
    var columns: Int
    var spacing: CGFloat
    /// Wider than the reading column, as many columns of `minimumWideColumn` as fit, up to this.
    /// Two tiles stretched over a 1180 pt page were each wider than an iPhone.
    var maximumColumns: Int? = nil

    /// A tile at least as wide as the iPhone's two-column tile (about 180 pt) with room for a
    /// longer title on one line: 897 pt (11-inch landscape beside the sidebar) takes three, 1000
    /// pt (13-inch portrait) and wider four.
    static let minimumWideColumn: CGFloat = 240

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 360
        let heights = rowHeights(width: width, subviews: subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    /// The column count at this width: `columns` within the reading column, so the iPhone and
    /// the iPad's portrait column keep their two.
    func count(_ width: CGFloat) -> Int {
        guard let maximumColumns, width > HubTheme.readableWidth else { return max(columns, 1) }
        let fit = Int((width + spacing) / (Self.minimumWideColumn + spacing))
        return min(maximumColumns, max(columns, fit, 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(bounds.width)
        let heights = rowHeights(width: bounds.width, subviews: subviews)
        let columns = count(bounds.width)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for index in 0..<columns {
                let item = row * columns + index
                guard item < subviews.count else { break }
                let x = bounds.minX + CGFloat(index) * (column + spacing)
                subviews[item].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: column, height: height))
            }
            y += height + spacing
        }
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        let columnCount = CGFloat(count(width))
        return max((width - spacing * (columnCount - 1)) / columnCount, 0)
    }

    private func rowHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let column = columnWidth(width)
        let columnCount = count(width)
        return stride(from: 0, to: subviews.count, by: columnCount).map { start in
            subviews[start..<min(start + columnCount, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
                .max() ?? 0
        }
    }
}
