import XCTest
import SwiftUI
import UIKit
import HubCore
@testable import Hub

/// The logic behind the refresh's shared components (27 Dec 2026): the date wording, the one colour
/// per area, the minus sign, and what the charts decide before they draw.
@MainActor final class HubDesignRefreshTests: XCTestCase {
    // MARK: Dates

    func testADayInAnotherYearCarriesItsYearInBothShortStyles() {
        XCTAssertEqual(HubFormat.shortDate("2029-01-05", today: "2026-12-27"), "5 Jan 2029")
        XCTAssertEqual(HubFormat.weekdayDate("2029-01-05", today: "2026-12-27"), "5 Jan 2029", "never \"Fri, 5 Jan\"")
        XCTAssertEqual(HubFormat.shortDate("2027-01-05", today: "2026-12-27"), "5 Jan 2027", "nine days off, still another year")
        XCTAssertEqual(HubFormat.shortDate("2026-12-12", today: "2026-12-27"), "12 Dec")
        XCTAssertEqual(HubFormat.weekdayDate("2026-12-12", today: "2026-12-27"), "Sat, 12 Dec")
        XCTAssertEqual(HubFormat.shortDate("not a date", today: "2026-12-27"), "not a date")
    }

    func testTheWordingWithoutATodayTakesTheClocksDay() {
        HubFormat.$todayOverride.withValue("2026-12-27") {
            XCTAssertEqual(HubFormat.shortDate("2029-01-05"), "5 Jan 2029")
            XCTAssertEqual(HubFormat.weekdayDate("2029-01-05"), "5 Jan 2029")
            XCTAssertEqual(HubFormat.shortDate("2026-01-05"), "5 Jan")
        }
    }

    /// The widget compiles HubFormat without Core, so the year rule is written twice.
    func testTheAppAndCoreAgreeOnWhichDaysCarryTheYear() {
        let today = "2026-12-27"
        for day in ["2025-12-31", "2026-01-01", "2026-12-31", "2027-01-01", "2029-01-05"] {
            XCTAssertEqual(HubFormat.shortDate(day, today: today).count > 6, DayWording.needsYear(day, today: today), day)
        }
    }

    // MARK: Amounts

    func testNegativeAmountsTakeTheMinusSignAsCoreWritesIt() {
        XCTAssertEqual(HubFormat.fullRupees(-464_800), "\u{2212}₹4,64,800")
        XCTAssertEqual(HubFormat.exactRupees(-2_300.5), "\u{2212}₹2,300.50")
        XCTAssertEqual(HubFormat.compactRupees(-465_000), "\u{2212}₹4.65 L")
        XCTAssertEqual(HubFormat.fullRupees(-0.2), "₹0")
        for value in [-464_800.0, -2_300.5, -0.001, 0, 20_000] {
            XCTAssertEqual(HubFormat.exactRupees(value), Rupees.text(value))
        }
    }

    func testLakhAndCroreAreNotGreyedAsUnitsButDaysAre() {
        XCTAssertTrue(HubMetricValueView.isScale("L"))
        XCTAssertTrue(HubMetricValueView.isScale("Cr"))
        XCTAssertFalse(HubMetricValueView.isScale("days"))
        XCTAssertFalse(HubMetricValueView.isScale("kg"))
    }

    // MARK: Colour

    func testEveryAreaHasOneStyleAndEveryCategoryTakesItsAreas() {
        XCTAssertEqual(HubAreaStyle.table.map(\.area), HubTheme.Area.allCases)
        XCTAssertEqual(HubAreaStyle.of(.home).hue, .teal)
        XCTAssertEqual(HubAreaStyle.of(.finance).hue, .indigo)
        XCTAssertEqual(HubAreaStyle.of(.health).hue, .pink)
        XCTAssertEqual(HubAreaStyle.of(.finance).filledSymbol, "banknote.fill")
        for category in HubCategory.allCases {
            XCTAssertEqual(HubAreaStyle.of(category).hue, HubAreaStyle.of(category.area).hue, "\(category)")
        }
        // The category table itself is untouched: a to-do page is still red until the owner decides.
        XCTAssertEqual(HubCategory.todos.hue, .red)
        for style in HubAreaStyle.table {
            for traits in Self.appearances {
                XCTAssertEqual(style.hue.textUIColor.resolvedColor(with: traits), style.area.textUIColor.resolvedColor(with: traits))
                XCTAssertEqual(style.hue.uiColor.resolvedColor(with: traits), style.area.baseUIColor.resolvedColor(with: traits))
            }
        }
    }

    func testOverdueAndCautionTextReadOnCardsAndPages() {
        for (name, color) in [("overdue", HubTheme.overdueTextUIColor), ("caution", HubTheme.cautionTextUIColor)] {
            for traits in Self.appearances {
                for fill in [UIColor.secondarySystemGroupedBackground, .systemGroupedBackground] {
                    let ratio = HubThemeContrastTests.contrast(color.resolvedColor(with: traits), fill.resolvedColor(with: traits))
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name), \(traits.userInterfaceStyle.rawValue): \(ratio)")
                }
            }
        }
    }

    /// Plain orange on 14% orange was not readable: the pill's text is shaded against its own fill.
    func testPillTextReadsOnItsOwnTintedFill() {
        for base in [UIColor.systemOrange, .systemGreen, .systemTeal, .systemIndigo, .systemPink, .systemRed, .systemYellow] {
            for traits in Self.appearances {
                let text = HubPill.textColor(of: base).resolvedColor(with: traits)
                let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
                let fill = Self.blend(base.resolvedColor(with: traits), HubPill.fillOpacity, over: card)
                XCTAssertGreaterThanOrEqual(HubThemeContrastTests.contrast(text, fill), 4.5,
                                            "\(base), style \(traits.userInterfaceStyle.rawValue)")
            }
        }
    }

    func testTheAccentColourSetHoldsTheActionTextShades() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor"), "no AccentColor in the asset catalog")
        for traits in Self.appearances {
            Self.assertSame(accent.resolvedColor(with: traits), HubTheme.actionTextUIColor.resolvedColor(with: traits), traits)
        }
    }

    // MARK: Charts

    func testTheEmphasisedSeriesIsDrawnLast() {
        let series = [HubChartSeries(id: "drawn", name: "Drawn", mark: .line, values: []),
                      HubChartSeries(id: "schedule", name: "Schedule", mark: .line, emphasized: false, values: []),
                      HubChartSeries(id: "other", name: "Other", mark: .line, emphasized: false, values: [])]
        XCTAssertEqual(HubChart.drawOrder(series).map(\.id), ["schedule", "other", "drawn"])
    }

    func testARuleWritesItsAmountOnce() {
        XCTAssertEqual(HubChart.ruleText("Floor", "₹3 L"), "Floor ₹3 L")
        XCTAssertEqual(HubChart.ruleText("Floor ₹3 L", "₹3 L"), "Floor ₹3 L")
    }

    func testTheTodayRuleIsOnlyForAChartWithBothSides() throws {
        let day = { (iso: String) in try XCTUnwrap(ChartBucketing.date(iso)) }
        let today = try day("2026-12-27")
        XCTAssertTrue(HubChart.crosses(today, dates: [try day("2026-11-01"), try day("2027-02-01")]))
        XCTAssertFalse(HubChart.crosses(today, dates: [today, try day("2027-02-01")]), "all of it is ahead")
        XCTAssertFalse(HubChart.crosses(today, dates: [try day("2026-11-01"), today]), "all of it has happened")
        XCTAssertFalse(HubChart.crosses(today, dates: []))
    }

    func testAxisLabelsOfAnotherYearCarryTheYear() throws {
        let day = { (iso: String) in try XCTUnwrap(ChartBucketing.date(iso)) }
        let today = try day("2026-12-27")
        let thisYear = try day("2026-01-01")...(try day("2026-12-01"))
        XCTAssertEqual(HubChart.axisText(try day("2026-03-01"), unit: .month, span: thisYear, today: today), "Mar")
        let intoNext = try day("2026-12-01")...(try day("2027-05-01"))
        XCTAssertEqual(HubChart.axisText(try day("2027-03-01"), unit: .month, span: intoNext, today: today), "Mar\n2027")
        XCTAssertEqual(HubChart.axisText(try day("2027-01-05"), unit: .week, span: intoNext, today: today), "5 Jan\n2027")
        XCTAssertEqual(HubChart.axisText(try day("2029-01-01"), unit: .year, span: nil, today: today), "2029")
    }

    func testTheTrendRunsToTheLowAndDatesItWithTheYear() throws {
        let points = [HubTrendPoint(date: "2026-12-27", value: 650_000), HubTrendPoint(date: "2027-06-01", value: nil),
                      HubTrendPoint(date: "2028-01-01", value: 300_000), HubTrendPoint(date: "2029-01-05", value: -465_000),
                      HubTrendPoint(date: "2029-06-01", value: 200_000)]
        let trend = try XCTUnwrap(HubTrend(points, floor: 300_000, today: "2026-12-27"))
        XCTAssertEqual(trend.readings.map(\.value), [650_000, 300_000, -465_000], "nothing after the low, no gap filled")
        XCTAssertNotEqual(trend.readings[0].run, trend.readings[1].run, "the unknown month breaks the line")
        XCTAssertEqual(trend.firstCaption, "Today")
        XCTAssertEqual(trend.lastCaption, "5 Jan 2029")
        XCTAssertLessThan(trend.domain.lowerBound, -465_000)
        XCTAssertGreaterThan(trend.domain.upperBound, 650_000)
    }

    func testOneReadingOrALowTodayHasNoTrend() {
        XCTAssertNil(HubTrend([HubTrendPoint(date: "2026-12-27", value: 1)], floor: nil, today: "2026-12-27"))
        XCTAssertNil(HubTrend([HubTrendPoint(date: "2026-12-27", value: 1), HubTrendPoint(date: "2027-01-27", value: 2)],
                              floor: nil, today: "2026-12-27"))
    }

    // MARK: Helpers

    private static var appearances: [UITraitCollection] {
        [UIUserInterfaceStyle.light, .dark].flatMap { style in
            [UIAccessibilityContrast.normal, .high].map { contrast in
                UITraitCollection { traits in
                    traits.userInterfaceStyle = style
                    traits.accessibilityContrast = contrast
                }
            }
        }
    }

    private static func channels(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue]
    }

    private static func blend(_ top: UIColor, _ amount: CGFloat, over bottom: UIColor) -> UIColor {
        let mixed = zip(channels(top), channels(bottom)).map { $0 * amount + $1 * (1 - amount) }
        return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
    }

    private static func assertSame(_ first: UIColor, _ second: UIColor, _ traits: UITraitCollection) {
        for (a, b) in zip(channels(first), channels(second)) {
            XCTAssertEqual(a, b, accuracy: 0.005,
                           "style \(traits.userInterfaceStyle.rawValue), contrast \(traits.accessibilityContrast.rawValue)")
        }
    }
}
