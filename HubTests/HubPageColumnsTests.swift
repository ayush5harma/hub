import XCTest
@testable import Hub

/// When a page goes to two columns and how many tiles a Browse row holds, at the widths measured
/// on the simulators on 29 Nov 2026: iPhone 18 Pro 402 pt, the largest iPhone 440 pt, the 11-inch
/// iPad 834 pt in portrait and 1210 pt in landscape (929 pt beside the sidebar), the 13-inch iPad
/// 1032 pt in portrait and 1376 pt in landscape.
final class HubPageColumnsTests: XCTestCase {
    func testPhonesAndTheElevenInchPortraitKeepOneColumn() {
        for width: CGFloat in [402, 440, 834] {
            XCTAssertFalse(HubPageColumnsLayout.isWide(width), "\(width) pt")
        }
    }

    func testLandscapeAndTheThirteenInchPortraitTakeTwoColumns() {
        // 970 and 1408 pt: the owner's 11-inch iPad as it draws, portrait and landscape (28 Dec 2026).
        for width: CGFloat in [929, 970, 1032, 1094, 1210, 1376, 1408] {
            XCTAssertTrue(HubPageColumnsLayout.isWide(width), "\(width) pt")
        }
    }

    func testEachColumnIsAtLeastTheLargestIPhonesColumn() {
        let width = HubPageColumnsLayout.minimumWidth
        let column = (width - 2 * HubTheme.Space.margin - HubPageColumnsLayout.columnGap) / 2
        XCTAssertGreaterThanOrEqual(column, 440 - 2 * HubTheme.Space.margin)
    }

    func testARunOfGroupsIsSplitWhereTheTallerColumnIsShortest() {
        XCTAssertEqual(HubPageColumnsLayout.leftCount([]), 0)
        XCTAssertEqual(HubPageColumnsLayout.leftCount([7]), 1)
        XCTAssertEqual(HubPageColumnsLayout.leftCount([3, 3]), 1)
        XCTAssertEqual(HubPageColumnsLayout.leftCount([2, 2, 2, 2]), 2)
        XCTAssertEqual(HubPageColumnsLayout.leftCount([10, 2, 2, 2]), 1)
        XCTAssertEqual(HubPageColumnsLayout.leftCount([1, 1, 10]), 2)
        // Twenty years of a schedule after its summary: about half on each side.
        XCTAssertEqual(HubPageColumnsLayout.leftCount([10] + Array(repeating: 13, count: 20)), 11)
    }

    func testBrowseGridKeepsTwoColumnsWithinTheReadingColumn() {
        let grid = HubColumnsLayout(columns: 2, spacing: HubTheme.Space.cardGap, maximumColumns: 4)
        for width: CGFloat in [370, 408, 688, HubTheme.readableWidth] {
            XCTAssertEqual(grid.count(width), 2, "\(width) pt")
        }
    }

    func testBrowseGridTakesThreeOrFourColumnsOnAWidePage() {
        let grid = HubColumnsLayout(columns: 2, spacing: HubTheme.Space.cardGap, maximumColumns: 4)
        // The page's content width: the page less its margins, capped at 1180 pt.
        XCTAssertEqual(grid.count(929 - 32), 3)
        XCTAssertEqual(grid.count(1032 - 32), 4)
        XCTAssertEqual(grid.count(1178), 4)
        XCTAssertEqual(grid.count(HubPageColumnsLayout.maximumWidth), 4)
    }

    func testGridWithoutAWideLimitKeepsItsColumns() {
        XCTAssertEqual(HubColumnsLayout(columns: 1, spacing: 12).count(1180), 1)
        XCTAssertEqual(HubColumnsLayout(columns: 2, spacing: 12).count(1180), 2)
    }
}
