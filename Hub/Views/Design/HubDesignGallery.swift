#if DEBUG
import SwiftUI
import HubCore

/// Every redesign component in its states (value, several values, sentence, "Not set", unknown,
/// long text, alert), for screenshots in light, dark and Accessibility XL and for the
/// accessibility audit UI test. Reached only by launching a DEBUG build with -HubDesignGallery.
/// All names and figures are fictional; dates are fixed so screenshots compare across days. The
/// refresh's components (HubRefreshGallery) come first; what follows them are the earlier ones.
struct HubDesignGallery: View {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-HubDesignGallery") }

    @State private var dismissedAlert = false
    @State private var dismissedSuggestion = false
    @State private var payoffSelection: Date?
    /// Preselected so the screenshots show the selection style (other bars dimmed, a rule).
    @State private var routineSelection: Date? = GalleryData.day(-5)
    @State private var cashSelection: Date?

    var body: some View {
        NavigationStack {
            ScrollView {
                HubPageColumn {
                    HubRefreshGallery()
                    HubSectionHeader("Needs you", action: "Show All", identifier: "gallery.showAll", tap: .action {})
                    if !dismissedAlert {
                        HubAlertCard("Cash dips below the reserve floor",
                                     message: "Lowest ₹2.4 L on 20 Dec, ₹60,000 under the floor. Fictional example.",
                                     actionTitle: "Review the roadmap", hint: "Opens the money roadmap",
                                     identifier: "gallery.alert", tap: .action {}) { dismissedAlert = true }
                    }
                    metricCards
                    if !dismissedSuggestion {
                        HubSuggestionCard("Add the loan principal",
                                          message: "The payoff chart and the debt-free date need it. Nothing is drawn until then.",
                                          symbol: "building.columns.fill", area: .finance, actionTitle: "Add principal",
                                          identifier: "gallery.suggestion", tap: .action {}) { dismissedSuggestion = true }
                    }
                    // Every category in its own colour, and a subtitle to show the tile with one.
                    ForEach(HubTheme.Area.allCases, id: \.self) { area in
                        HubPageSection(area.title) {
                            HubGrid {
                                ForEach(HubCategory.categories(in: area)) { category in
                                    HubCategoryTile(category.title, symbol: category.symbol, area: area, hue: category.hue,
                                                    subtitle: category == .todos ? "3 open" : nil, tap: .action {})
                                }
                            }
                        }
                    }
                    categoryTitles
                    charts
                    HubPageSection("Pages") {
                        HubRowGroup {
                            HubListRow("Category page", subtitle: "Money roadmap, fictional", symbol: "rectangle.stack.fill",
                                       area: .finance, identifier: "gallery.categoryPage",
                                       tap: .push { GalleryCategoryPage().hubCategoryStyle(.roadmap) })
                            HubListRow("Detail page", subtitle: "Weight, fictional", symbol: "chart.xyaxis.line",
                                       area: .health, identifier: "gallery.detailPage", tap: .push { GalleryDetailPage() })
                            HubListRow("Statement for October", subtitle: "Not set up: import a statement to see it here",
                                       symbol: "doc.badge.plus", trailing: "Not set", tap: .action {})
                        }
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Design gallery")
            .accessibilityIdentifier("gallery.scroll")
            .toolbar {
                HubPageToolbar(updateIdentifier: "gallery.update") {
                    Button("Update with AI", systemImage: "sparkles") {}
                } ask: {
                    Button("Ask Hub", systemImage: "bubble.left.and.text.bubble.right") {}
                        .accessibilityIdentifier("gallery.ask")
                }
            }
        }
    }

    @ViewBuilder private var metricCards: some View {
        HubMetricCard("Cash low point", area: .finance, status: "As of 1 Nov",
                      metric: .value(.rupees(240_000, caption: "Lowest")), hint: "Opens the money roadmap",
                      identifier: "gallery.card.cash", tap: .action {}) {
            HubMiniChart([6.1, 5.4, 4.9, nil, 3.2, 2.4], area: .finance)
        }
        HubMetricCard("Purchase journey", area: .home, status: "Stage 3 of 8",
                      metric: .sentence("Sign the agreement with the refund clause"), tap: .action {}) {
            HubMiniChart.track(steps: 8, completed: [0, 1], current: 2, area: .home)
        }
        HubMetricCard("Sprint", area: .health, symbol: "figure.walk", status: "Today",
                      metric: .values([HubMetricValue(caption: "Day", value: "27", unit: "of 100"),
                                       HubMetricValue(caption: "Routines", value: "3", unit: "of 9")]),
                      tap: .action {})
        HubMetricCard("Weight", area: .health, symbol: "scalemass.fill", status: "14 Nov",
                      metric: .value(HubMetricValue(caption: "Latest", value: "83.8", unit: "kg")), tap: .action {}) {
            HubMiniChart([86.4, 86.1, 85.9, nil, 85.0, 84.7, 84.3, 83.8], style: .line, area: .health)
        }
        HubMetricCard("Loan payoff", area: .finance, symbol: "building.columns.fill", status: "Not set",
                      metric: .notSet("Add the loan principal to see the payoff date."), tap: .action {})
        HubMetricCard("Usable cash after every reserve", area: .finance, symbol: "indianrupeesign.circle.fill",
                      status: "Estimated", metric: .value(.rupees(nil, caption: "After reserves")), tap: .action {})
        HubMetricCard("Funding readiness before the registration and possession date", area: .home,
                      symbol: "checkmark.shield.fill", status: "Scenario · from fictional quotes that are not yet sanctioned",
                      metric: .values([.rupees(13_400_000, caption: "Purchase"), .rupees(8_000_000, caption: "Loan"),
                                       .rupees(nil, caption: "Gap")]), tap: .action {})
    }

    /// Each category's card title in its computed text shade, the way its own page shows it, so
    /// the owner can judge the shades and the audit sees every one.
    private var categoryTitles: some View {
        HubPageSection("Category titles") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                ForEach(HubCategory.allCases) { category in
                    HubCardHeader(title: category.title, area: category.area, hue: category.hue, symbol: category.symbol,
                                  status: category.hue.rawValue.capitalized, showsChevron: false)
                }
            }
            .hubCardSurface()
        }
    }

    @ViewBuilder private var charts: some View {
        HubPageSection("Charts") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Routines done", area: .health, symbol: "checklist", status: "Past 7 days", showsChevron: false)
                HubChart(series: [HubChartSeries(id: "done", name: "Done", mark: .bar, values: GalleryData.routines)],
                         rules: [HubChartRule(label: "Planned", value: 9)], area: .health, unit: .day,
                         format: .number(unit: "routines", fractionDigits: 0), domain: GalleryData.weekDomain,
                         title: "Routines done per day", summary: "Between 3 and 9 routines a day; Thursday not recorded.",
                         selection: $routineSelection)
            }
            .hubCardSurface()
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Loan payoff", area: .finance, symbol: "building.columns.fill", status: "Scenario", showsChevron: false)
                HubChart(series: GalleryData.payoff, rules: [HubChartRule(label: "Debt-free goal", date: GalleryData.goal)], area: .finance,
                         unit: .year, format: .rupees, title: "Loan balance by plan",
                         summary: "The current plan clears the fictional loan in 2033, the EMI-only plan in 2046.",
                         selection: $payoffSelection)
            }
            .hubCardSurface()
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                HubCardHeader(title: "Cash", area: .finance, symbol: "indianrupeesign.circle.fill", status: "As of 1 Nov", showsChevron: false)
                HubChart(series: [HubChartSeries(id: "cash", name: "Cash", mark: .area, stepped: true, points: .latest,
                                                 values: GalleryData.cash)],
                         rules: [HubChartRule(label: "Reserve floor", value: 300_000)], area: .finance, unit: .month,
                         format: .rupees, title: "Month-end cash",
                         summary: "Lowest ₹2.4 L in December, under the ₹3 L floor; March has an unset amount.",
                         selection: $cashSelection, today: GalleryData.anchor)
            }
            .hubCardSurface()
        }
    }
}

/// The category page scaffold with fictional Finance content.
private struct GalleryCategoryPage: View {
    var body: some View {
        HubCategoryPage("Money roadmap", area: .finance) {
            HubPageSection(HubSectionTitle.now) {
                HubMetricCard("Cash low point", area: .finance, status: "As of 1 Nov",
                              metric: .value(.rupees(240_000, caption: "Lowest")), tap: .action {}) {
                    HubMiniChart([6.1, 5.4, 4.9, 3.6, 3.2, 2.4], area: .finance)
                }
                HubMetricCard("Next card due", area: .finance, symbol: "creditcard.fill", status: "In 9 days",
                              metric: .values([.rupees(24_000, caption: "Example Rewards"), .rupees(14_000, caption: "Example Travel")]),
                              tap: .action {})
            }
            HubPageSection(HubSectionTitle.comingUp) {
                HubRowGroup {
                    HubListRow("Example loan EMI", subtitle: "Planned", symbol: "calendar", area: .finance, trailing: "10 Dec", tap: .action {})
                    HubListRow("Example advance tax", subtitle: "Amount not set", symbol: "calendar", area: .finance, trailing: "15 Dec", tap: .action {})
                }
            }
            HubPageSection(HubSectionTitle.notSetUp) {
                HubRowGroup {
                    HubListRow("Debt-free goal", subtitle: "Add a month to compare plans against", symbol: "flag", tap: .action {})
                }
            }
            HubPageSection(HubSectionTitle.tools) {
                HubRowGroup {
                    HubListRow("Purchase cash flow & bank products", symbol: "banknote.fill", area: .finance, tap: .action {})
                    HubListRow("Balances & cards", symbol: "creditcard.fill", area: .finance, tap: .action {})
                }
            }
            HubAboutSection(paragraphs: ["Every figure here is fictional. Unknown amounts stay unknown: they are counted but never added as zero."],
                            sources: ["Fictional example account, 1 Nov"])
        }
    }
}

/// The detail page scaffold with a fictional weight series.
private struct GalleryDetailPage: View {
    @State private var range: ChartRange = .sprint
    @State private var selection: Date?
    @State private var pinned = true

    var body: some View {
        let window = GalleryData.window(for: range)
        let buckets = window.map { ChartBucketing.buckets(GalleryData.weights, in: $0, aggregation: .average) } ?? []
        let points = HubChartPoint.from(buckets)
        let summary = ChartBucketing.summary(buckets)
        let selected = selection.flatMap { date in points.first { $0.date == date } }
        HubDetailPage("Weight", ranges: [.week, .month, .sprint], range: $range, rangeIdentifier: "gallery.range",
                      showMoreTitle: "Show More Weight Data", showMore: .action {}) {
            HubChartHeader(caption: selected == nil ? "Average" : "Selected",
                           value: HubMetricValue(value: (selected?.value ?? summary.average).map { $0.formatted(.number.precision(.fractionLength(1))) },
                                                 unit: "kg"),
                           span: selected.map { HubFormat.date(GalleryData.iso($0.date)) } ?? GalleryData.span(window),
                           infoHint: "Explains how the average is taken", info: .action {})
        } chart: {
            HubChart(series: [HubChartSeries(id: "weight", name: "Weight", mark: .line, points: .all, values: points)],
                     rules: [HubChartRule(label: "Day 1", value: 86.4)], area: .health, unit: .day,
                     format: .number(unit: "kg", fractionDigits: 1), domain: window.map { $0.start...$0.end },
                     title: "Weight", summary: "Down from 86.4 kg on day 1; no target is set.", selection: $selection)
        } content: {
            HubPageSection(HubSectionTitle.highlights, action: "Show All", tap: .action {}) {
                HubMetricCard("Weight", area: .health, symbol: "scalemass.fill", status: "Past 4 weeks",
                              metric: .sentence("You weighed less each week of the sprint so far."), tap: .action {}) {
                    HubMiniChart([86.1, 85.5, 84.7, 84.0], style: .dots, area: .health)
                }
            }
            HubAboutSection(paragraphs: ["Weight comes from your own check-ins. Hub sets no target and draws no line to one."])
            HubOptionsSection(showAllData: .action {}, sources: .action {}, pinned: $pinned, identifierPrefix: "gallery.options")
        }
    }
}

/// Fictional data, anchored on a fixed day so gallery screenshots match from one run to the next.
private enum GalleryData {
    static let anchor = ChartBucketing.date("2026-11-16") ?? Date(timeIntervalSince1970: 0)

    static func day(_ offset: Int) -> Date {
        ChartBucketing.calendar.date(byAdding: .day, value: offset, to: anchor) ?? anchor
    }

    static func iso(_ date: Date) -> String {
        let parts = ChartBucketing.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static var weekDomain: ClosedRange<Date> { day(-6)...anchor }

    /// A fictional debt-free month, six years out.
    static var goal: Date { ChartBucketing.calendar.date(byAdding: .year, value: 6, to: anchor) ?? anchor }

    static var routines: [HubChartPoint] {
        [7, 9, 5, nil, 8, 6, 3].enumerated().map { index, value in
            HubChartPoint(date: day(index - 6), value: value.map(Double.init))
        }
    }

    static var weights: [ChartPoint] {
        let values: [Double?] = [86.4, 86.1, 85.9, 85.5, nil, 85.0, 84.7, 84.4, 84.3, 83.8]
        return values.enumerated().map { index, value in ChartPoint(date: day(-26 + index * 3 - (index == 9 ? 1 : 0)), value: value) }
    }

    static func window(for range: ChartRange) -> ChartWindow? {
        ChartWindow.make(range, anchor: anchor, span: day(-26)...day(73))
    }

    static func span(_ window: ChartWindow?) -> String {
        guard let window else { return "" }
        return HubFormat.date(iso(window.start)) + " – " + HubFormat.date(iso(window.end))
    }

    static var payoff: [HubChartSeries] {
        func balance(_ years: Int, total: Int) -> [HubChartPoint] {
            (0...total).map { year in
                let left = max(0, 7_500_000 * (1 - Double(year) / Double(years)))
                return HubChartPoint(date: ChartBucketing.calendar.date(byAdding: .year, value: year, to: anchor) ?? anchor,
                                     value: year <= years ? left : nil)
            }
        }
        return [
            HubChartSeries(id: "current", name: "Current plan", mark: .line, values: balance(7, total: 20)),
            HubChartSeries(id: "emi", name: "EMI only", mark: .line, stroke: .dashed, emphasized: false, values: balance(20, total: 20)),
            HubChartSeries(id: "switch", name: "After a job switch", mark: .line, stroke: .dotted, emphasized: false, values: balance(5, total: 20)),
        ]
    }

    static var cash: [HubChartPoint] {
        let values: [Double?] = [610_000, 480_000, 240_000, 420_000, nil, 520_000]
        return values.enumerated().map { index, value in
            let month = ChartBucketing.calendar.date(byAdding: .month, value: index, to: ChartBucketing.date("2026-10-01") ?? anchor) ?? anchor
            return HubChartPoint(date: month, value: value, lowerBound: value == nil ? 380_000 : nil)
        }
    }
}
#endif
