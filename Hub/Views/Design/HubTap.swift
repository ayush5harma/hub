import SwiftUI

/// What a tappable component does. Every card, tile and row of the redesign is exactly one
/// control, so VoiceOver reads it as one button with one label and a hint, and the
/// caller chooses the behaviour without the component knowing about navigation.
@MainActor
struct HubTap {
    private let make: @MainActor (AnyView) -> AnyView

    private init(_ make: @escaping @MainActor (AnyView) -> AnyView) { self.make = make }

    /// Runs an action: open a sheet, log, toggle.
    static func action(_ perform: @escaping @MainActor () -> Void) -> HubTap {
        HubTap { label in AnyView(Button(action: perform) { label }) }
    }

    /// Pushes a view on the enclosing NavigationStack.
    static func push<Destination: View>(@ViewBuilder _ destination: @escaping @MainActor () -> Destination) -> HubTap {
        HubTap { label in AnyView(NavigationLink { destination() } label: { label }) }
    }

    /// Pushes a value that the enclosing NavigationStack resolves with navigationDestination(for:).
    static func value<Value: Hashable & Sendable>(_ value: Value) -> HubTap {
        HubTap { label in AnyView(NavigationLink(value: value) { label }) }
    }

    /// Opens the system share sheet with a text.
    static func share(_ text: String) -> HubTap {
        HubTap { label in AnyView(ShareLink(item: text) { label }) }
    }

    /// Wraps `label` in the control.
    func control<Label: View>(@ViewBuilder _ label: () -> Label) -> AnyView {
        make(AnyView(label()))
    }
}

/// Press feedback for whole cards and tiles: a dim and, unless Reduce Motion is on, a slight scale.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension HubTheme {
    /// The card shape. A concentric shape with a 24 pt minimum was tried first; in the gallery
    /// run a concentric card grew to about 34 pt whenever it scrolled near the screen's corners
    /// (concentric with the display), so radii changed while scrolling. A fixed 24 pt keeps every
    /// card the same, as Health's are.
    static var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.card, style: .continuous) }
}

extension View {
    /// The opaque card surface of the content layer. Never glass: Liquid Glass is for the system
    /// navigation layer only.
    func hubCardSurface() -> some View {
        padding(HubTheme.Space.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
            .contentShape(HubTheme.cardShape)
    }

    /// Applies an accessibility identifier only when there is one, so components can take an
    /// optional identifier and the 149 existing ones can move onto them unchanged.
    @ViewBuilder func hubIdentifier(_ identifier: String?) -> some View {
        if let identifier { accessibilityIdentifier(identifier) } else { self }
    }

    /// A VoiceOver hint naming where a control leads, when the caller gives one.
    @ViewBuilder func hubHint(_ hint: String?) -> some View {
        if let hint, !hint.isEmpty { accessibilityHint(hint) } else { self }
    }
}
