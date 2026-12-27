import SwiftUI

/// One colour per area, at every depth (the refresh's rules, 27 Dec 2026): card titles take
/// `textTint`, glyphs and chart marks `tint`, a landing page the wash. New components ask here and
/// nowhere else. `HubCategory.hue`, the colour per category, is untouched: moving pages off it is the
/// owner's decision.
struct HubAreaStyle: Sendable {
    let area: HubTheme.Area
    let hue: HubTheme.Hue
    /// Rows and inline marks.
    let symbol: String
    /// Tiles, hero headers and a to-do's area mark. Finance takes the banknote because the line chart
    /// has no filled form and looked lighter than the house and the heart.
    let filledSymbol: String

    var tint: Color { area.tint }
    var textTint: Color { area.textTint }
    var wash: LinearGradient { area.wash }

    static let table: [HubAreaStyle] = [
        HubAreaStyle(area: .home, hue: .teal, symbol: "house", filledSymbol: "house.fill"),
        HubAreaStyle(area: .finance, hue: .indigo, symbol: "banknote", filledSymbol: "banknote.fill"),
        HubAreaStyle(area: .health, hue: .pink, symbol: "heart", filledSymbol: "heart.fill"),
    ]

    static func of(_ area: HubTheme.Area) -> HubAreaStyle {
        // The table lists every area (HubDesignRefreshTests holds it to that).
        table.first { $0.area == area } ?? table[0]
    }

    /// A category takes its area's colour, whatever its own hue says.
    static func of(_ category: HubCategory) -> HubAreaStyle { of(category.area) }

    /// Today's wash: the accent at about half an area's strength, so the tab belongs to the family
    /// without claiming an area.
    static var todayWash: LinearGradient {
        LinearGradient(colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.06), Color.accentColor.opacity(0)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The soft colour behind a large title, scrolling with the content. Put it in the background of a
/// scroll view's content, aligned to the top. Left out under Reduce Transparency.
struct HubWash: View {
    let gradient: LinearGradient

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency {
            gradient
                .frame(height: 480)
                .padding(.horizontal, -HubTheme.Space.margin)
                .offset(y: -240)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Today's wash behind a scroll view's content column.
    func hubTodayWash() -> some View {
        background(alignment: .top) { HubWash(gradient: HubAreaStyle.todayWash) }
    }
}
