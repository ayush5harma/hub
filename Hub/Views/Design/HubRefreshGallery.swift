#if DEBUG
import SwiftUI
import HubCore

/// The refresh's shared components in each of their states, at the top of the design gallery.
/// Every name and figure is fictional, and "today" is fixed so screenshots compare across days.
/// The identifiers are the list HubRefreshGalleryTests checks.
struct HubRefreshGallery: View {
    nonisolated static let today = "2026-11-16"

    @State private var ticked = false
    @State private var range: ChartRange = .sixMonths
    @State private var selection: Date?

    var body: some View {
        areas
        headers
        heroes
        tiles
        todos
        rows
        insights
        charts
        buttons
        emptyPage
        pages
    }

    private var areas: some View {
        HubPageSection("One colour per area") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                ForEach(HubAreaStyle.table, id: \.area) { style in
                    Label {
                        Text(style.area.title).foregroundStyle(style.textTint)
                    } icon: {
                        Image(systemName: style.filledSymbol).foregroundStyle(style.tint)
                    }
                    .font(HubType.cardTitle)
                }
            }
            .hubCardSurface()
            .hubContainerIdentifier("gallery.areas")
        }
    }

    private var headers: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            Text("1 action overdue, 3 more this week")
                .font(HubType.pageHeadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("gallery.pageHeadline")
            HubSectionHeader("To do", showAll: .action {}, identifier: "gallery.header.showAll")
            HubSectionHeader("Your money", showAll: nil)
                .hubContainerIdentifier("gallery.header.plain")
        }
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }

    @ViewBuilder private var heroes: some View {
        HubPageSection("Hero") {
            HubHeroCard("In the bank", value: .rupees(650_000), freshness: "As of 12 Nov",
                        verdict: "Lowest it gets: −₹4.65 L on 5 Jan 2029.", identifier: "gallery.hero.normal",
                        tap: .action {}) {
                HubMiniChart.trend(GallerySamples.trend, floor: 300_000, today: Self.today, area: .finance)
            } rows: {
                HubListRow("Lowest: −₹4.65 L on 5 Jan 2029", subtitle: "Below your ₹3 L floor", symbol: "arrow.down.to.line",
                           warns: true, identifier: "gallery.hero.normal.row", tap: .action {})
                HubListRow("Goal Dec 2035", subtitle: "₹20,500 more a month closes the gap", symbol: "flag", area: .finance,
                           tap: .action {})
            }
            HubHeroCard("Tax to pay now", value: .rupees(27_986), freshness: "Worked out from papers to 30 Sep",
                        verdict: "It was due 15 Sep.", tone: .overdue, identifier: "gallery.hero.late")
            HubHeroCard("Held for others", value: .rupees(200_000), verdict: "One statement month is missing.",
                        tone: .caution, identifier: "gallery.hero.caution")
            HubHeroCard("In the bank", value: .rupees(nil), addTitle: "Add your bank balance", add: .action {},
                        identifier: "gallery.hero.empty")
            HubHeroCard("In the bank", value: .rupees(nil), isLoading: true, identifier: "gallery.hero.loading")
        }
    }

    private var tiles: some View {
        HubPageSection("Summary tiles") {
            HubMetricCard("Home", area: .home, status: "As of 9 Nov", metric: .sentence("Construction"),
                          detail: "Stage 3 of 5", identifier: "gallery.tile.home", tap: .action {}) {
                HubMiniChart.track(steps: 5, completed: [0, 1], current: 2, area: .home)
            }
            HubMetricCard("Finance", area: .finance, symbol: HubAreaStyle.of(.finance).filledSymbol,
                          metric: .value(.rupees(650_000)),
                          detail: "in the bank, 12 Nov. Lowest: −₹4.65 L on 5 Jan 2029", identifier: "gallery.tile.finance",
                          tap: .action {}) {
                HubMiniChart.trend(GallerySamples.trend, floor: 300_000, today: Self.today, area: .finance, captions: false)
            }
            HubMetricCard("Health", area: .health, metric: .value(HubMetricValue(value: "Day 27")),
                          detail: "of 100. Next: Morning walk, 7:15 am", identifier: "gallery.tile.health", tap: .action {}) {
                HubMiniChart.progress(0.27, area: .health)
            }
            HubMetricCard("Investments", area: .finance, metric: .value(.rupees(nil)),
                          detail: "Add a holding to see the total.", identifier: "gallery.tile.unknown", tap: .action {})
            HubMetricCard("Loan drawn", area: .home, metric: .loading, identifier: "gallery.tile.loading", tap: .action {})
            HubRowGroup {
                HubListRow("Set up Health", symbol: "heart", area: .health, identifier: "gallery.tile.setup", tap: .action {})
            }
        }
    }

    private func due(_ day: String?, estimated: Bool = false, done: Bool = false) -> DueLine {
        DueLine(day: day, today: Self.today, estimated: estimated, done: done)
    }

    private var todos: some View {
        HubPageSection("To-do rows") {
            HubRowGroup {
                HubTodoRow("Pay the example insurance premium", due: due("2026-11-03"), amount: "₹12,000", area: .finance,
                           leading: .tick(done: false) {}, identifier: "gallery.todo.late", tap: .action {})
                HubTodoRow("Sign the example agreement", due: due("2026-11-17"), area: .home, showsArea: true,
                           leading: .tick(done: false) {}, identifier: "gallery.todo.tomorrow", tap: .action {})
                HubTodoRow("Blood test", due: due("2026-11-20"), area: .health, showsArea: true,
                           leading: .tick(done: ticked) { ticked.toggle() }, identifier: "gallery.todo.upcoming", tap: .action {})
                HubTodoRow("Book the example inspection", due: due("2026-11-10", done: true), area: .home,
                           leading: .tick(done: true) {}, identifier: "gallery.todo.done", tap: .action {})
                HubTodoRow("Example Rewards card bill", due: due("2027-01-04", estimated: true), amount: "₹24,310",
                           area: .finance, showsArea: true, leading: .symbol("creditcard"), identifier: "gallery.todo.card",
                           tap: .action {})
                HubTodoRow("Advance tax, a long title that runs to a second line on a phone", due: due("2026-11-15"),
                           amount: "₹1,10,00,000", area: .finance, leading: .symbol("percent"),
                           identifier: "gallery.todo.long", tap: .action {})
                HubUndoRow("Pay the example water bill", identifier: "gallery.todo.undo") {}
            }
            HubRowGroup {
                HubListRow("Add a to-do", symbol: "plus", area: .home, identifier: "gallery.todo.empty", tap: .action {})
            }
        }
    }

    private var rows: some View {
        HubPageSection("Rows") {
            HubRowGroup {
                HubListRow("Investments", symbol: "chart.pie", area: .finance, value: "₹21.1 L",
                           identifier: "gallery.rows.value", tap: .action {})
                HubListRow("January 2027", subtitle: "In ₹1.8 L, out ₹6.54 L. Below your floor", symbol: "arrow.down.to.line",
                           value: "₹37,200", warns: true, identifier: "gallery.rows.warning", tap: .action {})
                HubListRow("February 2027", subtitle: "In ₹1.8 L, out ₹60,000", value: "₹1,57,200",
                           identifier: "gallery.rows.plain", tap: .action {})
                HubValueRow(title: "Paid so far", subtitle: "From the example statement", trailing: "−₹4,64,800")
                    .accessibilityIdentifier("gallery.rows.info")
                HubListRow("Add held money", symbol: "plus", identifier: "gallery.rows.add", tap: .action {})
            }
        }
    }

    private var insights: some View {
        HubPageSection("Highlight") {
            HubInsightCard("Home loan", sentence: "₹20,500 more a month pays the loan off by Dec 2035.", symbol: "building.columns",
                           area: .finance, actionTitle: "Try it", identifier: "gallery.insight", tap: .action {}) {
                HubMiniChart.trend(GallerySamples.trend, floor: 300_000, today: Self.today, area: .finance)
            }
            HubInsightCard("Cards", sentence: "The example card credited ₹140 less than expected.", symbol: "creditcard",
                           area: .finance, identifier: "gallery.insight.plain", onDismiss: {})
        }
    }

    @ViewBuilder private var charts: some View {
        HubPageSection("Chart cards") {
            HubChartCard(ranges: [.sixMonths, .year], range: $range, rangeIdentifier: "gallery.chart.range",
                         identifier: "gallery.chart.card") {
                HubChartHeader(caption: "Lowest", value: .rupees(240_000), span: "Oct 2026 – Mar 2027")
            } chart: {
                HubChart(series: [HubChartSeries(id: "cash", name: "Cash", mark: .area, stepped: true, points: .latest,
                                                 values: GallerySamples.cash)],
                         rules: [HubChartRule(label: "Floor", value: 300_000)], area: .finance, unit: .month, format: .rupees,
                         title: "Month-end cash", summary: "Lowest ₹2.4 L in December, under the ₹3 L floor.",
                         selection: $selection, today: ChartBucketing.date(Self.today), labelsLowest: true)
            }
            HubChartCard(isLoading: true, identifier: "gallery.chart.loading") { EmptyView() }
            HubChartCard(emptyText: "No readings yet. The first one starts the chart.", identifier: "gallery.chart.empty") {
                EmptyView()
            }
            VStack(alignment: .leading, spacing: 12) {
                HubMiniChart.trend(GallerySamples.trend, floor: 300_000, today: Self.today, area: .finance)
                    .frame(height: 72)
                HubMiniChart.progress(0.27, area: .health).frame(height: 12)
                HubMiniChart.track(steps: 5, completed: [0, 1], current: 2, area: .home).frame(height: 24)
            }
            .hubCardSurface()
            .hubContainerIdentifier("gallery.mini")
        }
    }

    private var buttons: some View {
        HubPageSection("Buttons") {
            VStack(spacing: HubTheme.Space.cardGap) {
                Button {} label: { Text("Mark done").frame(maxWidth: .infinity) }
                    .hubPrimary()
                    .accessibilityIdentifier("gallery.button.primary")
                Button {} label: { Text("Skip this one").frame(maxWidth: .infinity) }
                    .hubSecondary()
                    .accessibilityIdentifier("gallery.button.secondary")
            }
            .hubCardSurface()
        }
    }

    private var emptyPage: some View {
        HubPageSection("Empty page") {
            ContentUnavailableView {
                Label("No statements yet", systemImage: "doc")
            } description: {
                Text("Import one to see what the card earned.")
            } actions: {
                Button("Import a statement") {}.hubPrimary()
            }
            .hubContainerIdentifier("gallery.empty.page")
        }
    }

    private var pages: some View {
        HubPageSection("Page shapes") {
            HubRowGroup {
                HubListRow("Detail scaffold", subtitle: "Hero, chart card, rows", identifier: "gallery.detail",
                           tap: .push { GalleryScaffoldPage() })
                HubListRow("Inner page", subtitle: "Inline title, no wash", identifier: "gallery.inner",
                           tap: .push { GalleryInnerPage() })
                HubListRow("Today wash", subtitle: "Headline, to-dos, tiles", identifier: "gallery.todayPage",
                           tap: .push { GalleryTodayPage() })
            }
        }
    }
}

private struct GalleryScaffoldPage: View {
    @State private var range: ChartRange = .sixMonths
    @State private var selection: Date?

    var body: some View {
        HubDetailPage("Example loan") {
            HubHeroCard("Debt-free on your plan by", value: HubMetricValue(value: "Aug 2040"),
                        verdict: "3 yr 1 mo sooner than the EMI alone.", identifier: "gallery.detail.hero")
        } chart: {
            HubChartCard(ranges: [.sixMonths, .year], range: $range, identifier: "gallery.detail.chart") {
                HubChartHeader(caption: "Cash", value: .rupees(240_000), span: "Oct 2026 – Mar 2027")
            } chart: {
                HubChart(series: [HubChartSeries(id: "cash", name: "Cash", mark: .line, values: GallerySamples.cash)],
                         area: .finance, unit: .month, format: .rupees, title: "Month-end cash",
                         summary: "Lowest ₹2.4 L in December.", selection: $selection,
                         today: ChartBucketing.date(HubRefreshGallery.today))
            }
        } content: {
            HubRowGroup {
                HubValueRow(title: "Outstanding", subtitle: "Example statement of 12 Nov", trailing: "₹40,28,536.99")
                HubValueRow(title: "EMI", trailing: "₹61,250")
            }
            .hubContainerIdentifier("gallery.detail.rows")
            HubAboutSection(paragraphs: ["Every figure here is fictional."])
        }
    }
}

private struct GalleryInnerPage: View {
    var body: some View {
        HubCategoryPage("Card rules", area: .finance, level: .inner) {
            HubRowGroup {
                HubListRow("Example Rewards", subtitle: "Checked 1 Nov", identifier: "gallery.inner.row", tap: .action {})
                HubListRow("Example Travel", subtitle: "Never checked", identifier: nil, tap: .action {})
            }
            .padding(.top, HubTheme.Space.inner)
        }
    }
}

private struct GalleryTodayPage: View {
    var body: some View {
        ScrollView {
            HubPageColumn {
                Text("2 overdue, 1 more this week")
                    .font(HubType.pageHeadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("gallery.today.headline")
                HubPageSection("To do", showAll: .action {}) {
                    HubRowGroup {
                        HubTodoRow("Pay the example insurance premium",
                                   due: DueLine(day: "2026-11-03", today: HubRefreshGallery.today), amount: "₹12,000",
                                   area: .finance, showsArea: true, leading: .tick(done: false) {},
                                   identifier: "gallery.today.todo", tap: .action {})
                    }
                }
                HubPageSection("Your areas") {
                    HubMetricCard("Finance", area: .finance, metric: .value(.rupees(650_000)), detail: "in the bank, 12 Nov",
                                  tap: .action {})
                }
            }
            .hubTodayWash()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Today sample")
    }
}

private enum GallerySamples {
    static let trend: [HubTrendPoint] = [
        HubTrendPoint(date: HubRefreshGallery.today, value: 650_000), HubTrendPoint(date: "2027-04-01", value: 480_000),
        HubTrendPoint(date: "2027-10-01", value: 520_000), HubTrendPoint(date: "2028-03-01", value: 120_000),
        HubTrendPoint(date: "2028-09-01", value: 260_000), HubTrendPoint(date: "2029-01-05", value: -465_000),
    ]

    static var cash: [HubChartPoint] {
        ["2026-10-01", "2026-11-01", "2026-12-01", "2027-01-01", "2027-02-01", "2027-03-01"]
            .compactMap { ChartBucketing.date($0) }
            .enumerated()
            .map { index, month in HubChartPoint(date: month, value: [610_000, 480_000, 240_000, 420_000, 390_000, 520_000][index]) }
    }
}
#endif
