import SwiftUI

extension View {
    /// The one filled button of a screen: a large capsule in the shade whose white label reads at
    /// 4.5:1. Never glass in scrolling content.
    func hubPrimary() -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(HubTheme.prominentFill)
    }

    /// Every other button: the same size and shape, bordered.
    func hubSecondary() -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
    }

    /// For the label of a bordered button filled with an area's hue: the hue itself was 1.85:1 on
    /// its own fill (the move-in item page, 28 Dec 2026). A disabled button keeps the system's grey.
    func hubTextOnFill(_ area: HubTheme.Area) -> some View {
        modifier(HubTextOnFill(area: area))
    }

    /// An identifier for a component made of several elements. Without the container, SwiftUI gives
    /// the identifier to every element inside and the ones they have are lost.
    @ViewBuilder func hubContainerIdentifier(_ identifier: String?) -> some View {
        if let identifier {
            accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
        } else {
            self
        }
    }
}

/// A page's trailing controls: "Update" as a text menu, then Ask Hub in a capsule of its own, so two
/// different features do not read as one button. The bar's glass is the system's.
///
///     .toolbar {
///         HubPageToolbar(updateIdentifier: "finance.menu") {
///             Button("Update with AI", systemImage: "sparkles") { ... }
///         } ask: {
///             AskHubButton(section: .finance)
///         }
///     }
struct HubPageToolbar<Items: View, Ask: View>: ToolbarContent {
    private let updateIdentifier: String
    private let items: Items
    private let ask: Ask

    init(updateIdentifier: String, @ViewBuilder update items: () -> Items, @ViewBuilder ask: () -> Ask) {
        self.updateIdentifier = updateIdentifier
        self.items = items()
        self.ask = ask()
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Update") { items }
                .accessibilityIdentifier(updateIdentifier)
        }
        if Ask.self != EmptyView.self {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { ask }
        }
    }
}

extension HubPageToolbar where Ask == EmptyView {
    init(updateIdentifier: String, @ViewBuilder update items: () -> Items) {
        self.init(updateIdentifier: updateIdentifier, update: items) { EmptyView() }
    }
}

private struct HubTextOnFill: ViewModifier {
    let area: HubTheme.Area
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        if enabled {
            content.foregroundStyle(Color(uiColor: area.textOnFillUIColor))
        } else {
            content
        }
    }
}
