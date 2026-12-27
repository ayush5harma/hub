import XCTest

extension XCUIApplication {
    /// Hub with the one-time What's new sheet (the tour's welcome card since 3.2) held back, so it
    /// never covers the screens a test drives; the What's new and onboarding tests ask for it with
    /// `-HubShowWhatsNew` or `-HubShowOnboarding` instead. The update check is off unless a test names
    /// one of its fixtures, so no UI test asks GitHub anything.
    @MainActor static func hub(updateFixture: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-HubSkipWhatsNew", "-HubSkipOnboarding"]
        app.launchArguments += updateFixture.map { ["-HubUpdateFixture", $0] } ?? ["-HubUpdateOff"]
        return app
    }

    /// The root tab titled `name` (Today, Home, Finance, Health or Search) on either idiom. The iPhone draws a
    /// tab bar of buttons, found by title. The iPad (iOS 27) draws its items as buttons in a bar at
    /// the top, or as cells in a sidebar in landscape, neither under `tabBars`, so
    /// `tabBars.buttons[name]` failed every iPad test that switched tabs; there each item carries
    /// its tab's `hub.tab.<name>` identifier (RootView), and the first match is the outer of the
    /// two nested buttons, the one that carries `isSelected`. The iPhone's tab bar buttons get that
    /// identifier only after the first tab switch (29 Nov 2026), so the iPhone keeps the title.
    @MainActor func hubTab(_ name: String) -> XCUIElement {
        guard Self.isPad else { return tabBars.buttons[name] }
        return descendants(matching: .any).matching(identifier: "hub.tab." + name.lowercased()).firstMatch
    }

    /// How many root tabs are drawn; on the iPad counted by distinct identifier because of its
    /// nested buttons.
    @MainActor var hubTabCount: Int {
        guard Self.isPad else { return tabBars.buttons.count }
        let items = descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hub.tab."))
        return Set(items.allElementsBoundByIndex.map(\.identifier)).count
    }

    /// The test runner runs on the device under test, so its idiom is the app's.
    @MainActor static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Opens an area's overview the way a person does: its tab, then Back to the tab's root.
    @MainActor func openArea(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        openTab(name, file: file, line: line)
        for _ in 0..<8 where !navigationBars[name].exists {
            let back = navigationBars.buttons.element(boundBy: 0)
            guard back.exists else { break }
            back.tap()
        }
        XCTAssertTrue(navigationBars[name].waitForExistence(timeout: 10), "Missing \(name) overview", file: file, line: line)
    }

    /// Taps a root tab, scrolling back first if something lies over it.
    @MainActor func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = hubTab(name)
        XCTAssertTrue(tab.waitForExistence(timeout: 15), "Missing the \(name) tab", file: file, line: line)
        for _ in 0..<3 where !tab.isHittable { swipeDown() }
        tab.tap()
    }

    /// Scrolls until the element can be tapped: down the page first, then back up.
    @MainActor @discardableResult func reveal(_ element: XCUIElement, attempts: Int = 12) -> Bool {
        for _ in 0..<attempts where !(element.exists && element.isHittable) { swipeUp() }
        for _ in 0..<attempts where !(element.exists && element.isHittable) { swipeDown() }
        return element.exists && element.isHittable
    }

    /// Drags the page until the element lies wholly in the band the bars leave free: below the
    /// navigation bar and anything pinned under it (`pinned`, such as a chip strip), and above the
    /// iPhone's floating tab bar (the iPad's sits in the top bar). isHittable stays true for an
    /// element under any of them, and a tap there lands on the bar or a chip instead. The drag is
    /// slow and holds before lifting, so the page stops where it is put rather than flinging on.
    @MainActor func bringClear(_ element: XCUIElement, below pinned: [XCUIElement] = []) {
        let margin: CGFloat = 24
        for _ in 0..<4 {
            guard element.exists else { return }
            let frame = element.frame, window = windows.firstMatch.frame
            let top = ([navigationBars.firstMatch] + pinned).filter(\.exists).map(\.frame.maxY).max() ?? window.minY
            let tabBar = tabBars.firstMatch
            let bottom = tabBar.exists ? tabBar.frame.minY : window.maxY
            let shift: CGFloat
            if frame.minY < top + 1 {
                shift = top - frame.minY + margin
            } else if frame.maxY > bottom - 1 {
                shift = bottom - frame.maxY - margin
            } else {
                return
            }
            let limit = window.height * 0.4
            let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: max(-limit, min(limit, shift)))),
                        withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.3)
        }
    }
}
