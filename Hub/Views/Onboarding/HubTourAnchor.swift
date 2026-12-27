import SwiftUI

extension View {
    /// Marks this view as something a tour step can ring (`HubTourStep.anchor`). The frame goes to
    /// HubTour through the geometry, not a preference: preferences do not cross the tab and
    /// navigation containers between a page and the overlay at the root. The id also lets the
    /// page's ScrollViewReader bring the element on screen for its step.
    func hubTourAnchor(_ id: String) -> some View {
        modifier(HubTourAnchorModifier(anchor: id))
    }
}

private struct HubTourAnchorModifier: ViewModifier {
    let anchor: String

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                HubTour.shared.record(anchor, frame: frame)
            }
            .onDisappear { HubTour.shared.record(anchor, frame: nil) }
    }
}

extension View {
    /// On a scrolling page: when a tour step names an anchor inside it, scroll just far enough to
    /// show it (no-op when the anchor is elsewhere). With Reduce Motion the page jumps instead.
    func hubTourScrollTarget(_ proxy: ScrollViewProxy) -> some View {
        modifier(HubTourScrollModifier(proxy: proxy))
    }
}

private struct HubTourScrollModifier: ViewModifier {
    let proxy: ScrollViewProxy
    @State private var tour = HubTour.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onChange(of: tour.current?.id, initial: true) { _, _ in
                guard let anchor = tour.current?.anchor else { return }
                Task { @MainActor in
                    // After the push that brought the page settles, or the scroll has no layout to act on.
                    try? await Task.sleep(for: .milliseconds(450))
                    guard tour.current?.anchor == anchor else { return }
                    if reduceMotion {
                        proxy.scrollTo(anchor, anchor: .center)
                    } else {
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(anchor, anchor: .center) }
                    }
                }
            }
    }
}
