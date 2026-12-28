import SwiftUI
import HubCore

/// Standard section titles, so every category and detail page names its parts the same way.
enum HubSectionTitle {
    static let now = "Now"
    static let comingUp = "Coming up"
    static let notSetUp = "Not set up"
    static let tools = "Tools"
    static let highlights = "Highlights"
    static let about = "About"
    static let options = "Options"
}

/// Two depths and one rule. Landing: the four tabs and the pages opened from a tab's rows, with a
/// large title and the wash. Inner: anything deeper, and every form, with an inline title and no wash.
enum HubPageLevel: Sendable { case landing, inner }

/// The category page: the area's colour wash behind the large title, then sections in
/// order of recency (Now, Coming up, Not set up), tool rows and About. Callers compose it from
/// HubPageSection, HubRowGroup, HubListRow and HubAboutSection; a section with nothing to show is
/// simply left out rather than drawn as an empty card. Opened as a category (HubDestinations sets
/// `hubCategory`), the wash is the category's own hue, as Health's Movement page is orange
/// throughout; the area overviews and pages within a category keep the area's.
///
/// A page whose groups split cleanly passes a `secondary` column (HubPageColumns): what is
/// happening now on the left, reference and tools on the right, side by side on a wide iPad. A
/// page that reads as one list passes none and keeps the single reading column at every width.
struct HubCategoryPage<Content: View, Secondary: View>: View {
    private let title: String
    private let area: HubTheme.Area
    private let level: HubPageLevel
    private let content: Content
    private let secondary: Secondary
    private var onlyOnPad = false

    @Environment(\.hubCategory) private var category
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(_ title: String, area: HubTheme.Area, level: HubPageLevel = .landing, @ViewBuilder content: () -> Content,
         @ViewBuilder secondary: () -> Secondary) {
        self.title = title
        self.area = area
        self.level = level
        self.content = content()
        self.secondary = secondary()
    }

    private var titleInColumn: Bool { sizeClass == .regular && level == .landing }

    /// HubPageColumns.columnsOnPadOnly, for a page built on this one.
    func columnsOnPadOnly() -> Self {
        var copy = self
        copy.onlyOnPad = true
        return copy
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                columns
                    .background(alignment: .top) {
                        // Scrolls with the content, reaching up behind the large title: strongest
                        // there and gone about 200 pt below it.
                        if level == .landing {
                            HubWash(gradient: area.hue(given: nil, page: category)?.wash ?? area.wash)
                        }
                    }
            }
            // A tour step that rings something on this page (such as "How this works" at its
            // end) brings it on screen first.
            .hubTourScrollTarget(proxy)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .hubColumnTitle(title, inColumn: titleInColumn, otherwise: level == .inner ? .inline : .large)
    }

    @ViewBuilder private var columns: some View {
        if Secondary.self == EmptyView.self {
            HubPageColumn {
                pageTitle
                content
            }
        } else if onlyOnPad {
            twoColumns.columnsOnPadOnly()
        } else {
            twoColumns
        }
    }

    private var twoColumns: HubPageColumns<some View, Content, Secondary> {
        HubPageColumns {
            pageTitle
        } primary: {
            content
        } secondary: {
            secondary
        }
    }

    @ViewBuilder private var pageTitle: some View {
        if titleInColumn { HubColumnTitle(title) }
    }
}

/// iPad (regular width): the system puts a large title at the screen's leading edge while the page
/// sits in a centred column, so the two did not line up (seen on the owner's iPad, 29 Nov 2026, and
/// again on Today, 28 Dec 2026). There the title is the column's first line instead
/// (HubColumnTitle), and the bar's small title fades in once it scrolls away, as a large title
/// would. Elsewhere the system title stays.
struct HubColumnTitle: View {
    private let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.largeTitle.bold())
            .accessibilityAddTraits(.isHeader)
            .padding(.top, HubTheme.Space.inner)
    }
}

/// The bar that goes with HubColumnTitle; applied to the page's scroll view.
private struct HubColumnTitleBar: ViewModifier {
    let title: String
    let inColumn: Bool
    let otherwise: NavigationBarItem.TitleDisplayMode
    /// The in-page title has scrolled under the bar, so the bar shows the small title.
    @State private var scrolledAway = false

    /// On iPad the tab bar has the middle of the bar, so anything set there, even the system title
    /// unseen, takes a second row under it and put the large title 57 pt lower than on a tab without
    /// one (measured 28 Dec 2026). There the system title is taken out until the in-page one has
    /// scrolled away. The iPhone's bar is one row either way and keeps its own item in place.
    private var onPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 48 } action: { _, away in
                scrolledAway = away
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(inColumn ? .inline : otherwise)
            .toolbar(removing: inColumn && onPad && !scrolledAway ? .title : nil)
            .toolbar {
                if inColumn && !onPad {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline)
                            .opacity(scrolledAway ? 1 : 0)
                            .accessibilityHidden(!scrolledAway)
                    }
                }
            }
    }
}

extension View {
    func hubColumnTitle(_ title: String, inColumn: Bool,
                        otherwise: NavigationBarItem.TitleDisplayMode = .automatic) -> some View {
        modifier(HubColumnTitleBar(title: title, inColumn: inColumn, otherwise: otherwise))
    }
}

/// The iPad's own arrangements. Regular width alone is not enough for the ones added on 28 Dec
/// 2026: the largest iPhones are regular in landscape, and their pages were to stay as they were.
@MainActor enum HubIPad {
    static func isWide(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        UIDevice.current.userInterfaceIdiom == .pad && sizeClass == .regular
    }

    /// A page `width` wide on an iPad that has room for two columns: the rule of HubPageColumns, for
    /// a page that has to know which it got.
    static func twoColumns(_ sizeClass: UserInterfaceSizeClass?, _ typeSize: DynamicTypeSize, width: CGFloat) -> Bool {
        twoColumns(pad: UIDevice.current.userInterfaceIdiom == .pad, regular: sizeClass == .regular,
                   accessibilitySize: typeSize.isAccessibilitySize, width: width)
    }

    static func twoColumns(pad: Bool, regular: Bool, accessibilitySize: Bool, width: CGFloat) -> Bool {
        pad && regular && !accessibilitySize && HubPageColumnsLayout.isWide(width)
    }
}

extension HubCategoryPage where Secondary == EmptyView {
    init(_ title: String, area: HubTheme.Area, level: HubPageLevel = .landing, @ViewBuilder content: () -> Content) {
        self.init(title, area: area, level: level, content: content, secondary: { EmptyView() })
    }
}

/// The detail page: range picker, header figure, chart, "Show More ... Data", then the
/// caller's sections (Highlights, context cards, About, Options). Inline title, as Health's
/// detail pages use, so the chart starts high on the screen.
///
/// The refresh's order is a hero (HubHeroCard), one chart card (HubChartCard, which holds its own
/// range picker) and plain rows: use `init(_:hero:chart:content:)`.
///
/// With a `secondary` column, a wide iPad draws the chart across the whole page and sets the
/// sections in two columns under it: the chart is the one thing on the page that gains from the
/// width, and a paragraph 1150 pt wide would not.
struct HubDetailPage<Header: View, ChartContent: View, Content: View, Secondary: View>: View {
    private let title: String
    private let ranges: [ChartRange]
    @Binding private var range: ChartRange
    private let rangeIdentifier: String?
    private let showMoreTitle: String?
    private let showMore: HubTap?
    private let header: Header
    private let chart: ChartContent
    private let content: Content
    private let secondary: Secondary

    init(_ title: String, ranges: [ChartRange], range: Binding<ChartRange>, rangeIdentifier: String? = nil,
         showMoreTitle: String? = nil, showMore: HubTap? = nil,
         @ViewBuilder header: () -> Header, @ViewBuilder chart: () -> ChartContent,
         @ViewBuilder content: () -> Content, @ViewBuilder secondary: () -> Secondary) {
        self.title = title
        self.ranges = ranges
        _range = range
        self.rangeIdentifier = rangeIdentifier
        self.showMoreTitle = showMoreTitle
        self.showMore = showMore
        self.header = header()
        self.chart = chart()
        self.content = content()
        self.secondary = secondary()
    }

    var body: some View {
        ScrollView {
            if Secondary.self == EmptyView.self {
                HubPageColumn {
                    top
                    content
                }
            } else {
                HubPageColumns {
                    top
                } primary: {
                    content
                } secondary: {
                    secondary
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Range, figure, chart and Show More: the part a wide page draws across both columns.
    @ViewBuilder private var top: some View {
        if ranges.count > 1 {
            HubRangePicker(ranges: ranges, range: $range, identifier: rangeIdentifier)
                .padding(.top, HubTheme.Space.inner)
        }
        header
        chart
        if let showMoreTitle, let showMore {
            showMore.control {
                Text(showMoreTitle)
                    .font(HubType.sectionAction)
                    .foregroundStyle(HubTheme.actionText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }
}

extension HubDetailPage where Secondary == EmptyView {
    init(_ title: String, ranges: [ChartRange], range: Binding<ChartRange>, rangeIdentifier: String? = nil,
         showMoreTitle: String? = nil, showMore: HubTap? = nil,
         @ViewBuilder header: () -> Header, @ViewBuilder chart: () -> ChartContent,
         @ViewBuilder content: () -> Content) {
        self.init(title, ranges: ranges, range: range, rangeIdentifier: rangeIdentifier, showMoreTitle: showMoreTitle,
                  showMore: showMore, header: header, chart: chart, content: content, secondary: { EmptyView() })
    }

    /// A hero, a chart card and rows, in that order.
    init(_ title: String, @ViewBuilder hero: () -> Header, @ViewBuilder chart: () -> ChartContent,
         @ViewBuilder content: () -> Content) {
        self.init(title, ranges: [], range: .constant(.month), header: hero, chart: chart, content: content)
    }
}

/// The scrolling column every page uses: screen margin, card gap, readable width on iPad.
struct HubPageColumn<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) { content }
            .frame(maxWidth: HubTheme.readableWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, HubTheme.Space.margin)
            .padding(.bottom, HubTheme.Space.section)
    }
}

/// A titled group of cards or rows on a page, 28 pt below the previous group.
struct HubPageSection<Content: View>: View {
    private let header: HubSectionHeader
    private let content: Content

    init(_ title: String, action: String? = nil, hint: String? = nil, identifier: String? = nil,
         tap: HubTap? = nil, @ViewBuilder content: () -> Content) {
        header = HubSectionHeader(title, action: action, hint: hint, identifier: identifier, tap: tap)
        self.content = content()
    }

    /// `showAll` is nil when everything is already on the page: the action then is not drawn.
    init(_ title: String, showAll: HubTap?, identifier: String? = nil, @ViewBuilder content: () -> Content) {
        header = HubSectionHeader(title, showAll: showAll, identifier: identifier)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            header
            content
        }
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }
}

extension ContainerValues {
    /// Where the hairline above a row starts, so it lines up with that row's text. A row that says
    /// nothing is taken to lead with a symbol.
    @Entry var hubDividerInset: CGFloat? = nil
}

/// Rows with a hairline between each pair, inset as the row under the line asks.
struct HubDividedRows<Content: View>: View {
    var limit: Int? = nil
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    var body: some View {
        Group(subviews: content) { rows in
            ForEach(Array(rows.prefix(limit ?? rows.count).enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().padding(.leading, row.containerValues.hubDividerInset
                                      ?? HubTheme.Space.cardPadding + symbolWidth + 12)
                }
                row
            }
        }
    }
}

/// Rows in one card with hairlines between them: compact lists instead of a card per item, so
/// an empty state is a row, not a card inside a card (audit item 22).
struct HubRowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubDividedRows { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
        .clipShape(HubTheme.cardShape)
    }
}

/// One navigable row: a tool, a record, or a "Not set up" item. The symbol is in the area's
/// hue for tools and grey for things not set up; the whole row is one button. A row naming a
/// category (a search result, Up Next) passes its hue, and a row on a category page takes that
/// page's hue. `value` is a figure to scan down the right edge, `trailing` a grey note; both move
/// under the title at accessibility sizes. A symbol must tell rows apart: a list where every symbol
/// would be the same passes none.
struct HubListRow: View {
    private let title: String
    private let subtitle: String?
    private let symbol: String?
    private let area: HubTheme.Area?
    private let hue: HubTheme.Hue?
    private let value: String?
    private let trailing: String?
    private let warns: Bool
    private let hint: String?
    private let identifier: String?
    private let tap: HubTap

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.hubCategory) private var pageCategory
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    /// `warns` draws the symbol in the caution colour: wrong but not late. Say what is wrong in words.
    init(_ title: String, subtitle: String? = nil, symbol: String? = nil, area: HubTheme.Area? = nil, hue: HubTheme.Hue? = nil,
         value: String? = nil, trailing: String? = nil, warns: Bool = false, hint: String? = nil, identifier: String? = nil,
         tap: HubTap) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.area = area
        self.hue = hue
        self.value = value
        self.trailing = trailing
        self.warns = warns
        self.hint = hint
        self.identifier = identifier
        self.tap = tap
    }

    private var symbolStyle: AnyShapeStyle {
        if warns { return AnyShapeStyle(HubTheme.cautionText) }
        return area.map { AnyShapeStyle($0.glyph($0.hue(given: hue, page: pageCategory))) }
            ?? AnyShapeStyle(HubTheme.secondaryText)
    }

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        tap.control {
            HStack(alignment: .center, spacing: 12) {
                // The symbol and the chevron stop growing where they reach the 44 pt column: past that
                // they took the width the title needs, and it wrapped a word a line.
                if let symbol {
                    Image(systemName: symbol)
                        .font(.body.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(symbolStyle)
                        .frame(width: min(symbolWidth, HubTheme.Size.minimumTarget))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    if stacked {
                        figure(leading: true)
                        note(leading: true)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !stacked {
                    note(leading: false)
                    figure(leading: false)
                }
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(Text([title, subtitle, value, trailing].compactMap { $0 }.joined(separator: ", ")))
        .hubHint(hint)
        .hubIdentifier(identifier)
        .containerValue(\.hubDividerInset, symbol == nil ? HubTheme.Space.cardPadding
                        : HubTheme.Space.cardPadding + min(symbolWidth, HubTheme.Size.minimumTarget) + 12)
    }

    @ViewBuilder private func figure(leading: Bool) -> some View {
        if let value {
            // One line, shrunk if it must: digits broken over two lines read as two figures.
            Text(value)
                .font(HubType.rowValue)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .layoutPriority(leading ? 0 : 1)
        }
    }

    @ViewBuilder private func note(leading: Bool) -> some View {
        if let trailing {
            Text(trailing)
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .multilineTextAlignment(leading ? .leading : .trailing)
        }
    }
}

/// A read-only row: title and subtitle, a value trailing. The value moves under the text at
/// accessibility sizes. One VoiceOver element. (FinanceInfoRow, moved here for every area.)
struct HubValueRow: View {
    let title: String
    var subtitle: String?
    var trailing: String?
    var trailingSpoken: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: stacked ? nil : .infinity, alignment: .leading)
            if let trailing {
                // An amount stays on one line, shrunk if it must; broken digits read as two figures.
                let amount = trailing.hasPrefix("₹") || trailing.hasPrefix("\u{2212}₹")
                Text(trailing)
                    .font(HubType.rowValue)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .lineLimit(amount ? 1 : nil)
                    .minimumScaleFactor(amount ? 0.5 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(amount ? 1 : 0)
            }
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([title, subtitle, trailingSpoken ?? trailing].compactMap { $0 }.joined(separator: ", ")))
        .containerValue(\.hubDividerInset, HubTheme.Space.cardPadding)
    }
}

/// About: where a figure comes from and every caveat in full, so cards can keep a short status
/// (long caveats move into each page's About). A page's "How to use this page" lines
/// (HubPageHelp) come first, under their own heading, so the help is where About already is.
struct HubAboutSection: View {
    private let title: String
    private let howTo: [String]
    private let paragraphs: [String]
    private let sources: [String]

    init(_ title: String = HubSectionTitle.about, howTo: [String] = [], paragraphs: [String], sources: [String] = []) {
        self.title = title
        self.howTo = howTo
        self.paragraphs = paragraphs
        self.sources = sources
    }

    var body: some View {
        HubPageSection(title) {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                if !howTo.isEmpty {
                    HubHowTo(lines: howTo)
                    if !paragraphs.isEmpty || !sources.isEmpty { Divider() }
                }
                ForEach(paragraphs, id: \.self) { paragraph in
                    Text(paragraph).font(.body)
                }
                ForEach(sources, id: \.self) { source in
                    Label(source, systemImage: "doc.text")
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .hubCardSurface()
        }
    }
}

/// A page's how-to lines behind their heading. Closed until asked for, since someone who has read
/// them once does not need a screenful of them again; each page remembers its own choice.
private struct HubHowTo: View {
    let lines: [String]
    @AppStorage private var isOpen: Bool

    init(lines: [String]) {
        self.lines = lines
        // Keyed by the first line's letters: stable across launches, and free of the dots that stop
        // a default being observed.
        _isOpen = AppStorage(wrappedValue: false, "howToOpen-" + String((lines.first ?? "").filter(\.isLetter).prefix(48)))
    }

    var body: some View {
        Button {
            withAnimation { isOpen.toggle() }
        } label: {
            HStack {
                Text(HubPageHelp.heading)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(HubTheme.secondaryText)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Shown" : "Hidden")
        .accessibilityIdentifier("page.howTo")
        if isOpen {
            ForEach(lines, id: \.self) { line in
                Text(line).font(.body)
            }
        }
    }
}

/// Options at the foot of a detail page: Show All Data, Sources, Pin to Summary.
struct HubOptionsSection: View {
    private let showAllData: HubTap?
    private let sources: HubTap?
    @Binding private var pinned: Bool
    private let canPin: Bool
    private let identifierPrefix: String?
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    init(showAllData: HubTap? = nil, sources: HubTap? = nil, pinned: Binding<Bool>? = nil, identifierPrefix: String? = nil) {
        self.showAllData = showAllData
        self.sources = sources
        _pinned = pinned ?? .constant(false)
        canPin = pinned != nil
        self.identifierPrefix = identifierPrefix
    }

    var body: some View {
        HubPageSection(HubSectionTitle.options) {
            HubRowGroup {
                if let showAllData {
                    HubListRow("Show All Data", symbol: "list.bullet", identifier: identifierPrefix.map { $0 + ".allData" }, tap: showAllData)
                }
                if let sources {
                    HubListRow("Sources", symbol: "doc.text.magnifyingglass", identifier: identifierPrefix.map { $0 + ".sources" }, tap: sources)
                }
                if canPin {
                    Toggle(isOn: $pinned) {
                        HStack(spacing: 12) {
                            Image(systemName: "pin")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(HubTheme.secondaryText)
                                .frame(width: symbolWidth)
                                .accessibilityHidden(true)
                            Text("Pin to Summary")
                        }
                    }
                    .padding(.horizontal, HubTheme.Space.cardPadding)
                    .padding(.vertical, 8)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .hubIdentifier(identifierPrefix.map { $0 + ".pin" })
                }
            }
        }
    }
}

/// The figure above a detail chart: caption ("AVERAGE"), value and unit, date span, and an info
/// button. Callers feed it the selected point while the chart is being scrubbed. VoiceOver reads
/// the exact value, not the compact one.
struct HubChartHeader: View {
    private let caption: String
    private let value: HubMetricValue
    private let span: String
    private let infoHint: String?
    private let info: HubTap?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hubInChartCard) private var inChartCard

    init(caption: String, value: HubMetricValue, span: String, infoHint: String? = nil, info: HubTap? = nil) {
        self.caption = caption
        self.value = value
        self.span = span
        self.infoHint = infoHint
        self.info = info
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption.uppercased())
                    .font(HubType.headerCaption)
                    .foregroundStyle(HubTheme.secondaryText)
                // Under a hero, a chart's own figure is the tile size: one large figure to a page.
                HubMetricValueView(value: HubMetricValue(value: value.value, unit: value.unit), prominent: !inChartCard,
                                   reduceMotion: reduceMotion)
                Text(span)
                    .font(HubType.supporting.weight(.semibold))
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(caption)
            .accessibilityValue("\(value.spokenValue), \(span)")
            if let info {
                info.control {
                    Image(systemName: "info.circle")
                        .font(.title3)
                        .foregroundStyle(HubTheme.actionText)
                        .frame(width: HubTheme.Size.minimumTarget, height: HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("About \(caption.lowercased())")
                .hubHint(infoHint)
            }
        }
    }
}

extension View {
    /// At least a 44 by 44 point target (HubTheme.Size.minimumTarget) around a control drawn smaller:
    /// the rate sheet's and Ask Hub's buttons measured 34 to 36 points tall on an iPhone (Dec 2026).
    /// The control keeps its own size and look; the frame around it is one accessibility element with
    /// the control's name and action, and a tap in the margin does what the control does (a tap on the
    /// control itself is the control's: a child's gesture wins over its parent's). Put `.disabled`
    /// after this so the margin is disabled with the control. The width is held at the control's own:
    /// a navigation bar proposed less to the frame alone and squeezed Cancel to 44 points under its
    /// word (measured, Dec 2026).
    func hubMinimumTarget(perform action: @escaping () -> Void) -> some View {
        frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityElement(children: .combine)
    }
}

/// HubScreen for a tool page that is a run of like cards: a wide iPad sets them on the shared page
/// grid, in two columns. Elsewhere it is HubScreen, the three parts in that order.
struct HubColumnScreen<Header: View, Primary: View, Secondary: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let primary: Primary
    @ViewBuilder let secondary: Secondary

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if HubIPad.isWide(sizeClass) {
            ScrollView {
                HubPageColumns { header } primary: { primary } secondary: { secondary }
                    .padding(.top, HubTheme.Space.inner)
            }
            .background(Color(uiColor: .systemGroupedBackground))
        } else {
            HubScreen {
                header
                primary
                secondary
            }
        }
    }
}

/// A List or Form pushed as a page. Across a wide iPad its rows ran the whole width, the label a
/// screen from its value, so there it keeps the reading column, its background still to the edges.
/// The room is added to the safe area: `contentMargins` measures from the screen's edge, under the
/// landscape sidebar, and set the column off centre (28 Dec 2026).
private struct HubReadableList: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Nothing added in a sheet, a narrow split or on an iPhone.
            .safeAreaPadding(.horizontal, HubIPad.isWide(sizeClass) && inset > HubTheme.Space.margin ? inset : 0)
            // Measured outside the padding, so the padding cannot feed back into it.
            .onGeometryChange(for: CGFloat.self) { max(($0.size.width - HubTheme.readableWidth) / 2, 0) } action: { inset = $0 }
    }
}

extension View {
    func hubReadableList() -> some View { modifier(HubReadableList()) }
}
