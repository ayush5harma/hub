import XCTest
import Accessibility
import HubCore
@testable import Hub

/// The text a metric card shows and speaks: compact rupees split into value and unit on screen,
/// exact rupees spoken, and an unknown always "Not set", never zero (AGENTS.md).
final class HubDesignComponentTests: XCTestCase {
    func testRupeesSplitIntoValueAndUnitAndSpeakTheExactAmount() {
        let lakhs = HubMetricValue.rupees(104_000, caption: "Lowest")
        XCTAssertEqual(lakhs.value, "₹1.04")
        XCTAssertEqual(lakhs.unit, "L")
        XCTAssertEqual(lakhs.spokenValue, "₹1,04,000")
        let crores = HubMetricValue.rupees(13_400_000)
        XCTAssertEqual(crores.value, "₹1.34")
        XCTAssertEqual(crores.unit, "Cr")
        let small = HubMetricValue.rupees(61_250)
        XCTAssertEqual(small.value, "₹61,250")
        XCTAssertNil(small.unit)
    }

    func testUnknownAmountsReadNotSetNotZero() {
        let unknown = HubMetricValue.rupees(nil, caption: "Usable cash")
        XCTAssertFalse(unknown.isKnown)
        XCTAssertEqual(unknown.spokenValue, "Not set")
        XCTAssertEqual(HubMetricValue.rupees(.nan).spokenValue, "Not set")
        XCTAssertEqual(HubMetricBody.value(unknown).spoken, "Usable cash Not set")
        XCTAssertEqual(HubMetricBody.notSet("Add the loan principal").spoken, "Not set, Add the loan principal")
    }

    func testMultiValueBodiesSpeakEveryCaptionAndValue() {
        let body = HubMetricBody.values([
            HubMetricValue(caption: "Day", value: "27", unit: "of 100"),
            HubMetricValue(caption: "Weight", value: "83.8", unit: "kg"),
        ])
        XCTAssertEqual(body.spoken, "Day 27 of 100, Weight 83.8 kg")
    }

    func testChartPointsKeepUnknownBucketsOutAndPartialSumsAsMinimums() throws {
        let anchor = try XCTUnwrap(ChartBucketing.date("2026-11-16"))
        let window = try XCTUnwrap(ChartWindow.make(.week, anchor: anchor))
        let points = [ChartPoint(isoDate: "2026-11-14", value: nil), ChartPoint(isoDate: "2026-11-15", value: 52_000),
                      ChartPoint(isoDate: "2026-11-15", value: nil), ChartPoint(isoDate: "2026-11-16", value: 9_000)].compactMap { $0 }
        let plotted = HubChartPoint.from(ChartBucketing.buckets(points, in: window, aggregation: .sum))
        XCTAssertEqual(plotted.count, 3, "days with no points at all are left out, so lines join across them")
        XCTAssertNil(plotted[0].value, "an unknown amount is not plotted")
        XCTAssertNil(plotted[0].lowerBound)
        XCTAssertNil(plotted[1].value, "a sum with an unknown part is not a known total")
        XCTAssertEqual(plotted[1].lowerBound, 52_000)
        XCTAssertEqual(plotted[2].value, 9_000)
        XCTAssertFalse(plotted.contains { $0.value == 0 })
    }

    @MainActor func testTheAudioGraphListsOnlyKnownValuesWithSpokenUnits() throws {
        let start = try XCTUnwrap(ChartBucketing.date("2026-11-14"))
        let next = try XCTUnwrap(ChartBucketing.date("2026-11-15"))
        let series = HubChartSeries(id: "w", name: "Weight", mark: .line,
                                    values: [HubChartPoint(date: start, value: nil), HubChartPoint(date: next, value: 84.3)])
        let descriptor = HubChartDescriptor(series: [series], rules: [HubChartRule(label: "Start", value: 86.4)],
                                            format: .number(unit: "kg", fractionDigits: 1), unit: .day,
                                            title: "Weight", summary: "Down 2.1 kg since day 1").makeChartDescriptor()
        XCTAssertEqual(descriptor.series.first?.dataPoints.count, 1)
        XCTAssertEqual((descriptor.xAxis as? AXCategoricalDataAxisDescriptor)?.categoryOrder, ["Sunday, 15 November 2026"])
        XCTAssertEqual(descriptor.yAxis?.valueDescriptionProvider(84.3), "84.3 kg")
        XCTAssertEqual(HubChartValueFormat.rupees.spoken(104_000), "₹1,04,000")
    }
}
