import XCTest

/// The redesign's components must pass Xcode's accessibility audit (clipped text, hit regions,
/// labels, element detection, traits, Dynamic Type) on every screen of the gallery, at the default
/// text size and at Accessibility XL, before any screen is built from them.
///
/// Contrast is measured by HubThemeContrastTests instead: every text colour on every fill, in
/// light and dark, normal and increased contrast, base and elevated. On this runtime (Xcode 27.3,
/// iOS 27.0 simulator, 16 Nov) the audit's contrast check contradicted its own screenshots: grey
/// text measured at 5.4:1 failed while the same style directly below it passed, and black text on
/// a white card failed after the page had scrolled.
final class HubDesignGalleryTests: XCTestCase {
    @MainActor func testGalleryPassesTheAccessibilityAudit() throws {
        try auditGallery(arguments: [])
    }

    @MainActor func testGalleryPassesTheAccessibilityAuditAtAccessibilityXL() throws {
        try auditGallery(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    }

    /// Today, Search and a category page in its own hue (To-dos, red) pass the same audit in the
    /// real app, on the fictional rich seed.
    @MainActor func testTodaySearchAndACategoryPagePassTheAccessibilityAudit() throws {
        try auditTabs(arguments: [])
    }

    @MainActor func testTodaySearchAndACategoryPagePassTheAccessibilityAuditAtAccessibilityXL() throws {
        try auditTabs(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
    }

    @MainActor private func auditTabs(arguments: [String]) throws {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDemoRich", "-HubPlanEphemeral", "audit-" + UUID().uuidString.prefix(8)] + arguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 30))
        sleep(2)
        let health = app.buttons["today.area.health"]
        var screens = 0
        repeat {
            try audit(app, scrolled: screens > 0)
            screens += 1
            app.swipeUp()
            sleep(2)
        } while !(health.exists && health.isHittable) && screens < 12
        try audit(app, scrolled: true)

        app.open(URL(string: "hub://search")!)
        XCTAssertTrue(app.buttons["search.addPaper"].waitForExistence(timeout: 10))
        sleep(2)
        try audit(app, scrolled: false)

        app.open(URL(string: "hub://home")!)
        let todos = app.buttons["home.category.todos"]
        XCTAssertTrue(app.reveal(todos))
        todos.tap()
        XCTAssertTrue(app.navigationBars["To-dos"].waitForExistence(timeout: 10))
        sleep(2)
        try auditScrolling(app, screens: 3)
    }

    @MainActor private func auditGallery(arguments: [String]) throws {
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDesignGallery"] + arguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Design gallery"].waitForExistence(timeout: 30))

        // The audit only sees what is on screen, so it runs on every scroll position.
        let pages = app.buttons["gallery.categoryPage"]
        var screens = 0
        repeat {
            try audit(app, scrolled: screens > 0)
            screens += 1
            app.swipeUp()
            sleep(2)
        } while !(pages.exists && pages.isHittable) && screens < 80
        try audit(app, scrolled: true)

        pages.tap()
        XCTAssertTrue(app.navigationBars["Money roadmap"].waitForExistence(timeout: 10))
        sleep(2)
        try auditScrolling(app, screens: 4)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(2)

        let detail = app.buttons["gallery.detailPage"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        detail.tap()
        XCTAssertTrue(app.navigationBars["Weight"].waitForExistence(timeout: 10))
        sleep(2)
        try auditScrolling(app, screens: 4)
    }

    @MainActor private func auditScrolling(_ app: XCUIApplication, screens: Int) throws {
        for screen in 0..<screens {
            try audit(app, scrolled: screen > 0)
            app.swipeUp()
            sleep(2)
        }
    }

    /// Every check but contrast, on everything fully on screen. The audit also inspects content
    /// scrolled under the navigation bar, which the scroll edge effect fades on purpose, and rows
    /// cut off at the bottom edge; those are skipped by frame. Once a page has scrolled, its
    /// text-recognition pass also reads the blurred text under the bar and reports it as
    /// "Potentially inaccessible text" with no element (screenshots of both cases, 16 Nov), so
    /// element-less detection findings count only at the top of a page, where nothing is under
    /// the bar. Swift Charts exposes each mark as an element as tall as the plot; their hit
    /// regions belong to the framework (VoiceOver reaches them by swiping through the chart), so
    /// hit-region findings inside a chart are skipped too.
    ///
    /// Two element-less findings are the iPad's own (iOS 27.0 simulator, 29 Nov 2026), so they are
    /// let through there only, and the iPhone keeps the strict check on the same screens:
    /// - Its top tab bar draws the tab titles as UILabels that keep their size. Every portrait pass
    ///   reported one "Dynamic Type font sizes are partially unsupported" per tab ("this UILabel",
    ///   no element), none in landscape where the bar becomes a sidebar, none on the iPhone and
    ///   none in the gallery, which has no tab bar. The bar is the system's, so up to one finding
    ///   per tab is let through and any more fail.
    /// - On the wider plot the text recognition reads the x-axis labels that lie past the last
    ///   mark's element (the Weight chart's window runs to day 100 with data to mid-November) and
    ///   reports each as "Potentially inaccessible text": five on the Weight page, none with the
    ///   x axis hidden. Swift Charts draws axis labels without elements; VoiceOver reads the axes
    ///   from the chart's Audio Graph descriptor. So with a chart on screen, element-less text
    ///   findings are let through on the iPad.
    @MainActor private func audit(_ app: XCUIApplication, scrolled: Bool) throws {
        let bar = app.navigationBars.firstMatch.frame
        let window = app.windows.firstMatch.frame
        let visible = CGRect(x: window.minX, y: bar.maxY, width: window.width, height: window.maxY - bar.maxY)
        let charts = app.descendants(matching: .any).matching(identifier: "hub.chart").allElementsBoundByIndex.map(\.frame)
        let iPad = XCUIApplication.isPad
        let tab = app.hubTab("Today")
        let allowance = IPadAllowance(
            tabTitles: iPad && tab.exists && tab.elementType == .button ? app.hubTabCount : 0,
            chartAxisText: iPad && charts.contains { visible.intersects($0) })
        try retryingTimeout {
            try performAudit(app, visible: visible, charts: charts, scrolled: scrolled, allowance: allowance)
        }
    }

    /// What the iPad's own findings (see `audit`) may account for in one pass.
    private struct IPadAllowance {
        /// Element-less Dynamic Type findings: one per title in the top tab bar, 0 elsewhere.
        var tabTitles: Int
        /// Element-less text findings while a chart is on screen.
        var chartAxisText: Bool
    }

    /// At Accessibility XL one audit pass exceeded XCTest's own audit deadline (XCTFuture 1000,
    /// 21 Nov, iOS 27.0 simulator while a second simulator was building). A timeout says nothing
    /// about the screen, so the pass runs once more; a second timeout still fails the test.
    @MainActor private func retryingTimeout(_ body: () throws -> Void) throws {
        do {
            try body()
        } catch let error as NSError where error.domain == "com.apple.dt.XCTest.XCTFuture" && error.code == 1000 {
            sleep(2)
            try body()
        }
    }

    @MainActor private func performAudit(_ app: XCUIApplication, visible: CGRect, charts: [CGRect], scrolled: Bool,
                                         allowance: IPadAllowance) throws {
        var unscaledTabTitles = allowance.tabTitles
        try app.performAccessibilityAudit(for: XCUIAccessibilityAuditType.all.subtracting(.contrast)) { issue in
            guard let element = issue.element else {
                if issue.auditType == .elementDetection, scrolled || allowance.chartAxisText { return true }
                if issue.auditType == .dynamicType, unscaledTabTitles > 0 {
                    unscaledTabTitles -= 1
                    return true
                }
                print("Audit issue: \(issue.compactDescription), no element: \(issue.detailedDescription)")
                return false
            }
            let frame = element.frame
            if !frame.isEmpty && !visible.contains(frame) { return true }
            if issue.auditType == .hitRegion, charts.contains(where: { $0.contains(frame) }) { return true }
            // The failure message names the check, not the element; the log carries which one.
            print("Audit issue: \(issue.compactDescription), \(element.label), \(frame)")
            return false
        }
    }
}
