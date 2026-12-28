import XCTest
import UIKit
@testable import Hub

/// The area hues are measured here rather than trusted: text in an area's hue must reach 4.5:1 (WCAG
/// small text) on the card fill in every appearance, contrast setting and elevation (cards in a
/// sheet sit on the elevated fill).
@MainActor
final class HubThemeContrastTests: XCTestCase {
    private let minimum = 4.5

    func testAreaTextTintsReachSmallTextContrastOnCards() {
        for area in HubTheme.Area.allCases {
            for traits in Self.traitCombinations {
                let text = area.textUIColor.resolvedColor(with: traits)
                let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
                let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
                let onCard = Self.contrast(text, card), onPage = Self.contrast(text, page)
                XCTAssertGreaterThanOrEqual(onCard, minimum, "\(area) text on a card, \(Self.describe(traits)): \(onCard)")
                XCTAssertGreaterThanOrEqual(onPage, minimum, "\(area) text on the page, \(Self.describe(traits)): \(onPage)")
            }
        }
    }

    func testSecondaryAndActionTextReachSmallTextContrast() {
        for (name, color) in [("secondary text", HubTheme.secondaryTextUIColor), ("action text", HubTheme.actionTextUIColor)] {
            for traits in Self.traitCombinations {
                let text = color.resolvedColor(with: traits)
                for (surface, fill) in [("card", UIColor.secondarySystemGroupedBackground), ("page", UIColor.systemGroupedBackground)] {
                    let ratio = Self.contrast(text, fill.resolvedColor(with: traits))
                    XCTAssertGreaterThanOrEqual(ratio, minimum, "\(name) on the \(surface), \(Self.describe(traits)): \(ratio)")
                }
            }
        }
    }

    func testFilledButtonLabelsReachSmallTextContrast() {
        for traits in Self.traitCombinations {
            let ratio = Self.contrast(.white, HubTheme.prominentFillUIColor.resolvedColor(with: traits))
            XCTAssertGreaterThanOrEqual(ratio, minimum, "white on the filled button, \(Self.describe(traits)): \(ratio)")
        }
    }

    /// Text in any category hue (a card title on a category page) reaches 4.5:1 on
    /// the card and the page in light, dark and Increase Contrast, base and elevated, measured here
    /// independently of HubTheme's own contrast function.
    func testEveryCategoryHueTextShadeReachesSmallTextContrast() {
        for hue in HubTheme.Hue.allCases {
            for traits in Self.traitCombinations {
                let text = hue.textUIColor.resolvedColor(with: traits)
                for (surface, fill) in [("card", UIColor.secondarySystemGroupedBackground), ("page", UIColor.systemGroupedBackground)] {
                    let ratio = Self.contrast(text, fill.resolvedColor(with: traits))
                    XCTAssertGreaterThanOrEqual(ratio, minimum, "\(hue) text on the \(surface), \(Self.describe(traits)): \(ratio)")
                }
            }
        }
    }

    /// With Increase Contrast the computed shades go to 7:1, as the hand-made area shades do in
    /// light mode, so turning the setting on visibly darkens (or lightens) every category title.
    func testComputedShadesReachSevenToOneWithIncreaseContrast() {
        let anchors: Set<HubTheme.Hue> = [.teal, .indigo, .pink]
        for hue in HubTheme.Hue.allCases where !anchors.contains(hue) {
            for traits in Self.traitCombinations where traits.accessibilityContrast == .high {
                let text = hue.textUIColor.resolvedColor(with: traits)
                let ratio = Self.contrast(text, UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits))
                XCTAssertGreaterThanOrEqual(ratio, HubTheme.increasedTextContrast, "\(hue), \(Self.describe(traits)): \(ratio)")
            }
        }
    }

    /// The shade only moves a hue as far as contrast needs: a system colour that already passes
    /// (indigo in light mode) is used as it is, and one that fails is changed.
    func testTheShadeLeavesPassingColoursAlone() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let indigo = UIColor.systemIndigo.resolvedColor(with: light)
        XCTAssertEqual(HubTheme.textShade(of: .systemIndigo).resolvedColor(with: light), indigo)
        let yellow = UIColor.systemYellow.resolvedColor(with: light)
        XCTAssertNotEqual(HubTheme.Hue.yellow.textUIColor.resolvedColor(with: light), yellow)
    }

    /// The owner's table: one hue per category, none repeated inside an area, each area's anchor
    /// in the area's own hue, and only the listed hues shared across areas.
    func testCategoryColoursAreUniquePerAreaAndAnchorsKeepTheAreaHue() {
        for area in HubTheme.Area.allCases {
            let hues = HubCategory.categories(in: area).map(\.hue)
            XCTAssertEqual(hues.count, Set(hues).count, "\(area) repeats a hue: \(hues)")
        }
        XCTAssertEqual(HubCategory.status.hue, .teal)
        XCTAssertEqual(HubCategory.roadmap.hue, .indigo)
        XCTAssertEqual(HubCategory.checkpoints.hue, .pink)
        let byHue = Dictionary(grouping: HubCategory.allCases, by: \.hue)
        let shared = Set(byHue.filter { Set($0.value.map(\.area)).count > 1 }.keys)
        XCTAssertEqual(shared, [.orange, .blue, .cyan, .brown])
    }

    /// A card keeps its own area's colour on another area's page, and takes the page's hue only
    /// on a page of its own area.
    func testCardsTakeThePageHueOnlyInTheirOwnArea() {
        XCTAssertEqual(HubTheme.Area.home.hue(given: nil, page: .todos), .red)
        XCTAssertNil(HubTheme.Area.finance.hue(given: nil, page: .todos))
        XCTAssertNil(HubTheme.Area.home.hue(given: nil, page: nil))
        XCTAssertEqual(HubTheme.Area.home.hue(given: .gray, page: .todos), .gray)
    }

    /// Words on a bordered button: its fill is the area's hue at about a fifth over the card, which
    /// left system teal at 1.85:1 (28 Dec 2026).
    func testWordsOnABorderedButtonsFillReachSmallTextContrast() {
        for area in HubTheme.Area.allCases {
            for traits in Self.traitCombinations {
                let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
                let fill = Self.mix(area.baseUIColor.resolvedColor(with: traits), over: card, at: HubTheme.borderedFillOpacity)
                let ratio = Self.contrast(area.textOnFillUIColor.resolvedColor(with: traits), fill)
                XCTAssertGreaterThanOrEqual(ratio, minimum, "\(area) on its fill, \(Self.describe(traits)): \(ratio)")
            }
        }
    }

    private static func mix(_ color: UIColor, over base: UIColor, at opacity: CGFloat) -> UIColor {
        var top: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0), under = top
        color.getRed(&top.0, green: &top.1, blue: &top.2, alpha: &top.3)
        base.getRed(&under.0, green: &under.1, blue: &under.2, alpha: &under.3)
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a * opacity + b * (1 - opacity) }
        return UIColor(red: blend(top.0, under.0), green: blend(top.1, under.1), blue: blend(top.2, under.2), alpha: 1)
    }

    /// The audit's finding, kept as a guard: system teal must not come back as a text colour.
    func testSystemTealIsBelowSmallTextContrastInLightMode() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let teal = UIColor.systemTeal.resolvedColor(with: light)
        let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: light)
        XCTAssertLessThan(Self.contrast(teal, card), minimum)
    }

    private static var traitCombinations: [UITraitCollection] {
        var result: [UITraitCollection] = []
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                for level in [UIUserInterfaceLevel.base, .elevated] {
                    result.append(UITraitCollection { traits in
                        traits.userInterfaceStyle = style
                        traits.accessibilityContrast = contrast
                        traits.userInterfaceLevel = level
                    })
                }
            }
        }
        return result
    }

    private static func describe(_ traits: UITraitCollection) -> String {
        "\(traits.userInterfaceStyle == .dark ? "dark" : "light"), contrast \(traits.accessibilityContrast == .high ? "high" : "normal"), level \(traits.userInterfaceLevel == .elevated ? "elevated" : "base")"
    }

    static func contrast(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// WCAG 2 relative luminance of an sRGB colour.
    static func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(min(max(channel, 0), 1))
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
