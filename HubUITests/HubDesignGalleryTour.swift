import XCTest

/// Screenshots of the component gallery (opt-in, see ScreenshotTourCase): the whole scroll and
/// both page scaffolds. The gallery preselects one chart, since a scrub's selection clears when
/// the finger lifts and a screenshot after a drag would show none.
final class HubDesignGalleryTour: ScreenshotTourCase {
    @MainActor func testRecordDesignGallery() throws {
        let app = launchApp(["-HubDesignGallery"])
        _ = app.navigationBars["Design gallery"].waitForExistence(timeout: 30)
        let pages = app.buttons["gallery.categoryPage"]
        var index = 1
        repeat {
            shot(String(format: "g%02d-gallery", index), app)
            index += 1
            scrollDown(app)
        } while !(pages.exists && pages.isHittable) && index < 80
        shot(String(format: "g%02d-gallery", index), app)

        pages.tap()
        settle(app.navigationBars["Money roadmap"])
        shot("g50-category-page", app)
        scrollDown(app)
        shot("g51-category-page-scrolled", app)
        scrollDown(app)
        shot("g52-category-page-bottom", app)
        back(app)

        let detail = app.buttons["gallery.detailPage"]
        if detail.waitForExistence(timeout: 5) {
            detail.tap()
            settle(app.navigationBars["Weight"])
            shot("g60-detail-page", app)
            scrollDown(app)
            shot("g62-detail-page-scrolled", app)
            scrollDown(app)
            shot("g63-detail-page-bottom", app)
        }
    }
}
