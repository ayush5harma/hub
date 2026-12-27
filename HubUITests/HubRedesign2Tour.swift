import XCTest

/// Screenshots to look over (light, dark, Accessibility XL through
/// scripts/screenshot_tour.sh): category pages in their own hue, the gallery's colour sheet, the
/// app switcher with no cover, and the tour's first steps. Fictional rich seed only.
final class HubRedesign2Tour: ScreenshotTourCase {
    @MainActor func testCategoryPages() {
        let app = launchApp(["-HubDemoRich"])
        for (link, title) in [("home", "Home"), ("finance", "Finance")] {
            app.open(URL(string: "hub://\(link)")!)
            settle(app.navigationBars[title])
            scrollDown(app)
            shot("r2-03-\(link)-categories", app)
        }
        for (area, id, title) in [("home", "todos", "To-dos"), ("finance", "cards", "Cards & rewards"),
                                  ("home", "history", "Purchase record")] {
            app.open(URL(string: "hub://\(area)")!)
            let row = app.buttons[id == "cards" ? "cards.card" : "home.category.\(id)"]
            guard app.reveal(row) else { continue }
            row.tap()
            settle(app.navigationBars[title])
            sleep(1)
            shot("r2-04-category-\(id)", app)
        }
    }

    @MainActor func testGalleryColours() {
        let app = launchApp(["-HubDesignGallery"])
        settle(app.navigationBars["Design gallery"])
        for index in 1...6 {
            shot("r2-10-gallery-\(index)", app)
            scrollDown(app, by: 0.7)
        }
    }

    /// "How this works" at the end of each area page.
    @MainActor func testHowThisWorksRows() {
        let app = launchApp(["-HubDemoRich"])
        for area in ["Home", "Finance", "Health"] {
            app.openArea(area)
            let row = app.buttons["\(area.lowercased()).howThisWorks"]
            _ = app.reveal(row)
            sleep(1)
            shot("r2-20-\(area.lowercased())-how-this-works", app)
        }
    }

    /// The welcome card, then the first two steps of each area's part and the first of Hub basics.
    @MainActor func testTourFirstSteps() {
        let welcome = launchApp(["-HubDemoRich", "-HubShowOnboarding"])
        settle(welcome.buttons["whatsNew.takeTour"])
        shot("r2-30-welcome-card", welcome)
        welcome.buttons["whatsNew.takeTour"].tap()
        settle(welcome.staticTexts["onboarding.step.basics.tabs"])
        sleep(1)
        shot("r2-31-tour-basics-1", welcome)
        welcome.terminate()
        for (index, part) in ["home", "finance", "health"].enumerated() {
            let app = launchApp(["-HubDemoRich", "-HubOnboardingPart", part])
            let next = app.buttons["onboarding.next"]
            settle(next, timeout: 15)
            sleep(2)
            shot("r2-3\(2 + index)-tour-\(part)-1", app)
            next.tap()
            sleep(3)
            shot("r2-3\(2 + index)-tour-\(part)-2", app)
            app.terminate()
        }
    }

    /// No cover in the switcher (owner, 29 Nov 2026): it shows Hub's last screen.
    @MainActor func testAppSwitcherShowsHub() {
        let app = launchApp(["-HubDemoRich"])
        XCTAssertTrue(app.hubTab("Today").waitForExistence(timeout: 30))
        sleep(2)
        // The home-indicator gesture held mid-screen opens the app switcher.
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        bottom.press(forDuration: 0.05, thenDragTo: middle, withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 1.2)
        sleep(2)
        shot("p0-app-switcher", app)
        app.activate()
    }
}
