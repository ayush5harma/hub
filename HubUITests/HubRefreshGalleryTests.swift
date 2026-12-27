import XCTest

/// Every shared component of the refresh is in the design gallery, and each is photographed in
/// light, in dark and at the largest text size. The pictures are attached to the result, and also
/// written to HUB_SCREENSHOT_DIR when the runner receives it
/// (TEST_RUNNER_HUB_SCREENSHOT_DIR=/path). JPEG, since a PNG of every screen ran to hundreds of MB.
final class HubRefreshGalleryTests: XCTestCase {
    private static let identifiers = [
        "gallery.areas", "gallery.pageHeadline", "gallery.header.showAll", "gallery.header.plain",
        "gallery.hero.normal", "gallery.hero.normal.row", "gallery.hero.late", "gallery.hero.caution",
        "gallery.hero.empty", "gallery.hero.empty.add", "gallery.hero.loading",
        "gallery.tile.home", "gallery.tile.finance", "gallery.tile.health", "gallery.tile.unknown",
        "gallery.tile.loading", "gallery.tile.setup",
        "gallery.todo.late", "gallery.todo.late.tick", "gallery.todo.tomorrow", "gallery.todo.upcoming",
        "gallery.todo.done", "gallery.todo.card", "gallery.todo.long", "gallery.todo.undo", "gallery.todo.empty",
        "gallery.rows.value", "gallery.rows.warning", "gallery.rows.plain", "gallery.rows.info", "gallery.rows.add",
        "gallery.insight", "gallery.insight.action", "gallery.insight.plain",
        "gallery.chart.card", "gallery.chart.range", "gallery.chart.loading", "gallery.chart.empty", "gallery.mini",
        "gallery.button.primary", "gallery.button.secondary", "gallery.empty.page",
        "gallery.detail", "gallery.inner", "gallery.todayPage", "gallery.update", "gallery.ask",
    ]

    /// Controls among them that must be at least 44 points each way.
    private static let controls = [
        "gallery.header.showAll", "gallery.hero.normal", "gallery.hero.normal.row", "gallery.hero.empty.add",
        "gallery.tile.finance", "gallery.todo.late", "gallery.todo.late.tick", "gallery.todo.undo",
        "gallery.rows.value", "gallery.insight.action", "gallery.button.primary", "gallery.button.secondary",
    ]

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor override func tearDown() async throws {
        XCUIDevice.shared.appearance = .light
    }

    @MainActor func testEveryComponentInLight() {
        record("light", check: true)
    }

    @MainActor func testEveryComponentInDark() {
        record("dark", appearance: .dark)
    }

    @MainActor func testEveryComponentAtTheLargestTextSize() {
        record("largest", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"],
               check: true)
    }

    @MainActor private func record(_ name: String, appearance: XCUIDevice.Appearance = .light,
                                   arguments: [String] = [], check: Bool = false) {
        XCUIDevice.shared.appearance = appearance
        let app = XCUIApplication.hub()
        app.launchArguments += ["-HubDesignGallery"] + arguments
        app.launch()
        XCTAssertTrue(app.navigationBars["Design gallery"].waitForExistence(timeout: 60))
        assertDrawn(appearance)
        if check {
            for identifier in Self.identifiers {
                XCTAssertTrue(element(app, identifier).waitForExistence(timeout: 5), "no \(identifier)")
            }
        }

        // Down to the last refresh component; the earlier components below it have their own tour.
        let last = element(app, "gallery.todayPage")
        var screen = 1
        var measured = Set<String>()
        while screen < 60 {
            shot(String(format: "%@-%02d", name, screen), app)
            if check { measure(app, &measured) }
            if last.isHittable { break }
            scroll(app)
            screen += 1
        }
        XCTAssertTrue(last.isHittable, "the gallery's end never came on screen")
        if check {
            XCTAssertEqual(Set(Self.controls).subtracting(measured), [], "controls never seen whole on screen")
        }

        for (link, title, mark) in [("gallery.detail", "Example loan", "gallery.detail.hero"),
                                    ("gallery.inner", "Card rules", "gallery.inner.row"),
                                    ("gallery.todayPage", "Today sample", "gallery.today.headline")] {
            var tries = 0
            while !element(app, link).isHittable && tries < 6 {
                scroll(app)
                tries += 1
            }
            element(app, link).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15), "\(link) opened nothing")
            XCTAssertTrue(element(app, mark).waitForExistence(timeout: 10), "no \(mark)")
            shot("\(name)-page-\(link.split(separator: ".").last!)", app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Design gallery"].waitForExistence(timeout: 15))
        }
    }

    /// The pictures are only worth keeping when they show what their name says: the dark set came out light
    /// while the test passed. A page's ground is near black in dark and near white in light. A newly created
    /// iOS 27.0 simulator kept drawing light, its own Settings too, until it was rebooted once (27 Dec 2026).
    @MainActor private func assertDrawn(_ appearance: XCUIDevice.Appearance) {
        sleep(2)
        let brightness = XCUIScreen.main.screenshot().image.meanBrightness
        if appearance == .dark {
            XCTAssertLessThan(brightness, 0.4, "asked for dark, drawn light: reboot the simulator and run again")
        } else {
            XCTAssertGreaterThan(brightness, 0.6, "asked for light, drawn dark")
        }
    }

    @MainActor private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor private func measure(_ app: XCUIApplication, _ measured: inout Set<String>) {
        for identifier in Self.controls where !measured.contains(identifier) {
            let control = element(app, identifier)
            guard control.exists, control.isHittable else { continue }
            // A frame already past 44 points each way passes however much of it shows; a smaller one counts
            // only when whole. The Finance tile at the largest text is taller than the gap between two
            // stops of the walk, so it was never whole on screen (27 Dec 2026).
            let frame = control.frame
            guard app.windows.firstMatch.frame.contains(frame) || (frame.width >= 43.5 && frame.height >= 43.5) else { continue }
            XCTAssertGreaterThanOrEqual(control.frame.height, 43.5, "\(identifier) is \(control.frame.size)")
            XCTAssertGreaterThanOrEqual(control.frame.width, 43.5, "\(identifier) is \(control.frame.size)")
            XCTAssertFalse(control.label.isEmpty, "\(identifier) has no label")
            measured.insert(identifier)
        }
    }

    /// A drag with a hold, so the page stops where it is put instead of flinging a varying distance.
    @MainActor private func scroll(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.78))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.24))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.2)
    }

    @MainActor private func shot(_ name: String, _ app: XCUIApplication) {
        let picture = XCUIScreen.main.screenshot().image
        guard let bytes = picture.jpegData(compressionQuality: 0.7) else { return }
        let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.jpeg")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["HUB_SCREENSHOT_DIR"], !path.isEmpty {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? bytes.write(to: directory.appendingPathComponent(name + ".jpg"), options: .atomic)
        }
    }
}

extension UIImage {
    /// 0 black to 1 white, over the whole picture drawn small.
    var meanBrightness: CGFloat {
        guard let cgImage else { return 0 }
        var pixels = [UInt8](repeating: 0, count: 32 * 64)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 32, height: 64, bitsPerComponent: 8, bytesPerRow: 32,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: 32, height: 64))
        }
        return CGFloat(pixels.reduce(0) { $0 + Int($1) }) / CGFloat(pixels.count * 255)
    }
}
