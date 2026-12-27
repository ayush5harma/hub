import XCTest
import UIKit
@testable import Hub

/// No splash (29 Nov 2026): the launch screen is one colour with no image, and
/// that colour is Summary's first frame, so a cold launch shows no door, ground or mark before Hub.
@MainActor
final class HubLaunchScreenTests: XCTestCase {
    private var launchScreen: [String: Any]? {
        Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any]
    }

    func testLaunchScreenIsOneColourWithNoImage() throws {
        let screen = try XCTUnwrap(launchScreen, "iOS requires a launch screen")
        XCTAssertNil(screen["UIImageName"], "an image on the launch screen is a splash")
        XCTAssertEqual(screen["UIColorName"] as? String, "LaunchBackground")
        XCTAssertEqual(Set(screen.keys), ["UIColorName"], "bars or an image would not match the first screen")
    }

    /// Light, dark and Increase Contrast at the base level a launch uses: the launch colour must equal the page
    /// Summary draws first, or the switch from launch screen to app is a visible flash.
    func testLaunchColourMatchesTheGroupedBackgroundInEveryAppearance() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection { traits in
                    traits.userInterfaceStyle = style
                    traits.accessibilityContrast = contrast
                }
                // A catalog colour is dynamic: it must be resolved, or it reads as the current appearance.
                let launch = try XCTUnwrap(UIColor(named: "LaunchBackground", in: .main, compatibleWith: traits))
                    .resolvedColor(with: traits)
                let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
                XCTAssertEqual(Self.rgb(launch), Self.rgb(page),
                               "\(style == .dark ? "dark" : "light"), contrast \(contrast == .high ? "high" : "normal")")
            }
        }
    }

    func testTheDoorAssetsAreGone() {
        XCTAssertNil(UIImage(named: "LaunchDoor"))
        XCTAssertNil(UIColor(named: "LaunchDoorBackground"))
    }

    /// 0-255 per channel, so a rounding difference in the catalog's hex does not read as a mismatch.
    private static func rgb(_ color: UIColor) -> [Int] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map { Int(($0 * 255).rounded()) }
    }
}
