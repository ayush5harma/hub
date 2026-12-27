import XCTest

/// Ways into the Home pages from any screen: the area page, a category, and Purchase record, which
/// sits under Ownership.
enum HomeNavigation {
    /// The Home area page, the Home tab's root.
    @MainActor static func openHomeRoot(in app: XCUIApplication) {
        app.openArea("Home")
    }

    /// Home > a category page, by its `home.category.<id>` identifier.
    @MainActor @discardableResult static func openCategory(_ id: String, title: String, in app: XCUIApplication) -> Bool {
        openHomeRoot(in: app)
        let row = app.buttons["home.category.\(id)"]
        guard reveal(row, in: app) else {
            XCTFail("Home category \(id) not reachable")
            return false
        }
        row.tap()
        return app.navigationBars[title].waitForExistence(timeout: 10)
    }

    /// Home > Ownership > Purchase record.
    @MainActor @discardableResult static func openPurchaseRecord(in app: XCUIApplication) -> Bool {
        guard openCategory("ownership", title: "Ownership", in: app) else { return false }
        let row = app.buttons["home.purchaseRecord"]
        guard reveal(row, in: app) else {
            XCTFail("Purchase record not reachable from Ownership")
            return false
        }
        row.tap()
        return app.navigationBars["Purchase record"].waitForExistence(timeout: 10)
    }

    /// Scrolls down, then up, until the element is hittable.
    @MainActor @discardableResult static func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<12 {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
        }
        for _ in 0..<12 {
            if element.exists && element.isHittable { return true }
            app.swipeDown()
        }
        return element.exists && element.isHittable
    }
}
