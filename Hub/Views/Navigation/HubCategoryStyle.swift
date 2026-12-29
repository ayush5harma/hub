import SwiftUI

/// Each category's own colour (the table of 29 Nov 2026): one hue per
/// category, as Health's Browse gives Movement orange and Sleep indigo. Each area's anchor keeps
/// the area hue (House status teal, Money roadmap indigo, Checkpoints pink); no hue repeats inside
/// an area; orange, blue, cyan and brown repeat across areas, never in one grid.
/// Charts keep the area tint: the colour says which page, not which series.
extension HubCategory {
    var hue: HubTheme.Hue {
        switch self {
        case .status: .teal
        case .ownership: .blue
        case .loanDraws: .cyan
        case .construction: .brown
        case .todos: .red
        case .handover: .yellow
        case .moveIn: .green
        // Gray reads as "archive", which Purchase record is.
        case .history: .gray
        // Health has pink, orange and blue of its own, Home every hue but these: both borrow ones shared already (29 Dec 2026).
        case .termCover: .orange
        case .roadmap: .indigo
        case .homeLoan: .purple
        case .cards: .orange
        case .holdings: .mint
        // Finance has more pages than hues of its own, so these three borrow Home's (25 Dec 2026).
        case .tax: .blue
        case .heldMoney: .cyan
        case .jobSwitch: .brown
        case .today: .orange
        case .checkpoints: .pink
        case .planApps: .blue
        case .healthCover: .cyan
        }
    }
}

extension HubToolItem {
    /// A tool takes its category's hue; tools that live in Settings have none and keep the area's.
    var hue: HubTheme.Hue? { category?.hue }
}

extension EnvironmentValues {
    /// The category whose page is on screen, set once per category page by HubDestinations, so
    /// the page files themselves need no colour code: HubCategoryPage takes its wash from it and
    /// cards and rows of the same area take its hue.
    @Entry var hubCategory: HubCategory? = nil
}

extension View {
    func hubCategoryStyle(_ category: HubCategory) -> some View {
        environment(\.hubCategory, category)
    }
}

extension HubTheme.Area {
    /// The hue a card, row or tile of this area is drawn in: the one it was given, else that of the
    /// category page it sits on when that page belongs to the same area (a Finance card shown on a
    /// Home page keeps Finance's colour), else none, meaning the area's own tint.
    func hue(given: HubTheme.Hue?, page: HubCategory?) -> HubTheme.Hue? {
        if let given { return given }
        guard let page, page.area == self else { return nil }
        return page.hue
    }

    /// Glyph colour for `hue`, or the area tint.
    func glyph(_ hue: HubTheme.Hue?) -> Color { hue?.color ?? tint }

    /// Text colour for `hue`, or the area's text tint.
    func text(_ hue: HubTheme.Hue?) -> Color { hue?.textColor ?? textTint }
}

extension HubTap {
    /// Pushes a category's page in the category's colour, so a page looks the same whether it was
    /// reached from search or an area overview's card.
    static func category(_ category: HubCategory) -> HubTap {
        .push { HubDestinations.category(category) }
    }
}

extension HomeCategory {
    /// The catalogue's category for the same page: both enums use the contract ids as raw values.
    var hubCategory: HubCategory? { HubCategory(rawValue: rawValue) }
}
