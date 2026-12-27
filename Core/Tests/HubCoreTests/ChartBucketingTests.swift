import Foundation
import Testing
@testable import HubCore

@Suite("Chart range bucketing")
struct ChartBucketingTests {
    private let calendar = ChartBucketing.calendar

    private func day(_ iso: String) -> Date {
        guard let date = ChartBucketing.date(iso) else { fatalError("bad test date \(iso)") }
        return date
    }

    private func iso(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func points(_ pairs: [(String, Double?)]) -> [ChartPoint] {
        pairs.compactMap { ChartPoint(isoDate: $0.0, value: $0.1) }
    }

    @Test("A week of history is the seven days ending today, one bucket per day")
    func weekWindowEndsOnTheAnchor() throws {
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16")))
        #expect(iso(window.start) == "2026-11-10")
        #expect(iso(window.end) == "2026-11-16")
        let buckets = ChartBucketing.buckets([], in: window, aggregation: .sum)
        #expect(buckets.count == 7)
        #expect(buckets.map { iso($0.start) }.first == "2026-11-10")
    }

    @Test("Days without data stay unknown, never zero")
    func emptyDaysAreNil() throws {
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16")))
        let buckets = ChartBucketing.buckets(points([("2026-11-12", 8_000), ("2026-11-16", 6_214)]), in: window, aggregation: .sum)
        #expect(buckets.map(\.value) == [nil, nil, 8_000, nil, nil, nil, 6_214])
        #expect(buckets.allSatisfy { $0.value != 0 })
    }

    @Test("An unknown amount is counted but not added; a mixed bucket is partial")
    func unknownAmountsAreCountedNotAdded() throws {
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16")))
        let buckets = ChartBucketing.buckets(
            points([("2026-11-14", nil), ("2026-11-15", 52_000), ("2026-11-15", nil)]), in: window, aggregation: .sum)
        let onlyUnknown = buckets[4], mixed = buckets[5]
        #expect(onlyUnknown.value == nil)
        #expect(onlyUnknown.unknownCount == 1)
        #expect(!onlyUnknown.isPartial)
        #expect(mixed.value == 52_000)
        #expect(mixed.isPartial)
        #expect(ChartPoint(date: day("2026-11-15"), value: .nan).value == nil)
    }

    @Test("A month of history runs from the day after one month back through today")
    func monthWindowIsDayPrecise() throws {
        let window = try #require(ChartWindow.make(.month, anchor: day("2026-03-31")))
        #expect(iso(window.start) == "2026-03-01")
        #expect(ChartBucketing.buckets([], in: window, aggregation: .sum).count == 31)
        let ahead = try #require(ChartWindow.make(.month, anchor: day("2026-11-16"), direction: .future))
        #expect(iso(ahead.start) == "2026-11-16")
        #expect(iso(ahead.end) == "2026-12-15")
    }

    @Test("Six months bucket by week from the window's start, the last week clamped")
    func sixMonthsInWeeks() throws {
        let window = try #require(ChartWindow.make(.sixMonths, anchor: day("2026-11-16")))
        #expect(window.unit == .week)
        #expect(iso(window.start) == "2026-05-17")
        let buckets = ChartBucketing.buckets([], in: window, aggregation: .average)
        #expect(buckets.count == 27)
        #expect(iso(buckets[1].start) == "2026-05-24")
        #expect(iso(buckets.last?.end ?? window.start) == "2026-11-16")
    }

    @Test("Month buckets snap the window to whole calendar months")
    func yearInCalendarMonths() throws {
        let past = try #require(ChartWindow.make(.year, anchor: day("2026-11-16")))
        #expect(iso(past.start) == "2025-12-01")
        #expect(iso(past.end) == "2026-11-30")
        let buckets = ChartBucketing.buckets([], in: past, aggregation: .last)
        #expect(buckets.count == 12)
        #expect(iso(buckets[2].start) == "2026-02-01")
        #expect(iso(buckets[2].end) == "2026-02-28")

        let cash = try #require(ChartWindow.make(.sixMonths, anchor: day("2026-11-16"), direction: .future, unit: .month))
        #expect(iso(cash.start) == "2026-11-01")
        #expect(iso(cash.end) == "2027-04-30")
        #expect(ChartBucketing.buckets([], in: cash, aggregation: .last).count == 6)
    }

    @Test("A running balance keeps the latest known value of each month")
    func lastAggregationIsTheLatestKnownValue() throws {
        let window = try #require(ChartWindow.make(.year, anchor: day("2026-11-16"), direction: .future))
        let buckets = ChartBucketing.buckets(
            points([("2026-11-03", 588_000), ("2026-11-27", 716_000), ("2026-11-10", 536_000), ("2026-12-10", nil)]),
            in: window, aggregation: .last)
        #expect(buckets[0].value == 716_000)
        #expect(buckets[1].value == nil)
        #expect(buckets[1].unknownCount == 1)
    }

    @Test("Six years ahead is seventy-two months from the first of this month")
    func sixYearsAhead() throws {
        let window = try #require(ChartWindow.make(.sixYears, anchor: day("2026-12-10"), direction: .future))
        #expect(iso(window.start) == "2026-12-01")
        #expect(iso(window.end) == "2032-11-30")
        #expect(ChartBucketing.buckets([], in: window, aggregation: .last).count == 72)
    }

    @Test("Sprint and full term take their bounds from the data")
    func spanRanges() throws {
        #expect(ChartWindow.make(.sprint, anchor: day("2026-11-16")) == nil)
        let sprint = try #require(ChartWindow.make(.sprint, anchor: day("2026-11-16"),
                                                   span: day("2026-10-21")...day("2027-01-28")))
        #expect(ChartBucketing.buckets([], in: sprint, aggregation: .average).count == 100)

        let term = try #require(ChartWindow.make(.fullTerm, anchor: day("2026-11-16"),
                                                 span: day("2026-12-30")...day("2046-11-30")))
        let years = ChartBucketing.buckets(points([("2027-06-30", 7_300_000), ("2027-12-30", 7_100_000)]),
                                           in: term, aggregation: .last)
        #expect(years.count == 21)
        #expect(iso(years[0].start) == "2026-12-30")
        #expect(iso(years[0].end) == "2026-12-31")
        #expect(years[1].value == 7_100_000)
        #expect(iso(years.last?.end ?? term.start) == "2046-11-30")
        #expect(ChartWindow.make(.fullTerm, anchor: day("2026-11-16"), span: day("2027-01-01")...day("2027-01-01")) != nil)
    }

    @Test("Points outside the window are ignored")
    func outsidePointsIgnored() throws {
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16")))
        let buckets = ChartBucketing.buckets(points([("2026-11-09", 1), ("2026-11-17", 1)]), in: window, aggregation: .sum)
        #expect(buckets.allSatisfy { $0.value == nil && $0.knownCount == 0 && $0.unknownCount == 0 })
    }

    @Test("Average, minimum and maximum aggregate the known values only")
    func otherAggregations() throws {
        // One weekly bucket: the seven days ending on the anchor.
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16"), unit: .week))
        let weights = points([("2026-11-10", 84.5), ("2026-11-12", 84.0), ("2026-11-14", nil)])
        #expect(ChartBucketing.buckets(weights, in: window, aggregation: .average).last?.value == 84.25)
        #expect(ChartBucketing.buckets(weights, in: window, aggregation: .minimum).last?.value == 84.0)
        #expect(ChartBucketing.buckets(weights, in: window, aggregation: .maximum).last?.value == 84.5)
    }

    @Test("The summary skips buckets with no known value")
    func summaryIgnoresUnknownBuckets() throws {
        let window = try #require(ChartWindow.make(.week, anchor: day("2026-11-16")))
        let buckets = ChartBucketing.buckets(points([("2026-11-10", 4_000), ("2026-11-16", 8_000)]), in: window, aggregation: .sum)
        let summary = ChartBucketing.summary(buckets)
        #expect(summary.average == 6_000)
        #expect(summary.total == 12_000)
        #expect(summary.minimum == 4_000)
        #expect(summary.maximum == 8_000)
        #expect(summary.latest == 8_000)
        #expect(summary.knownBuckets == 2)
        #expect(ChartBucketing.summary([]).average == nil)
    }

    @Test("Stored dates parse as midnight in Hub's zone and invalid ones are rejected")
    func isoDates() {
        #expect(ChartBucketing.date("2026-02-30") == nil)
        #expect(ChartBucketing.date("2026-11") == nil)
        #expect(ChartPoint(isoDate: "not a date", value: 1) == nil)
        let midnight = ISO8601DateFormatter().date(from: "2026-11-15T18:30:00Z")
        HubCalendar.$pinnedTimeZone.withValue(TimeZone(identifier: "Asia/Kolkata")) {
            #expect(ChartBucketing.date("2026-11-16") == midnight)
        }
    }

    @Test("Every range has a segment label and a spoken label")
    func labels() {
        #expect(ChartRange.allCases.map(\.label) == ["W", "M", "6M", "Y", "Sprint", "6 yr", "Full term", "All"])
        #expect(ChartRange.sixMonths.spokenLabel == "Six months")
    }
}
