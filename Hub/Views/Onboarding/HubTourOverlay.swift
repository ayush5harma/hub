import SwiftUI

/// The running tour over the real screens: the page dimmed around a soft ring on
/// the step's element when one is on screen, and a callout card above the tab bar with the step
/// count, a glyph in the part's tint, the title, at most two sentences, Back, Next and Skip Tour.
/// Touches outside the callout are held, so the tour never loses its page under it; it opens no
/// sheet and asks for no permission.
struct HubTourOverlay: View {
    @State private var tour = HubTour.shared
    /// Measured, so the callout can go where it leaves the ringed element uncovered.
    @State private var calloutHeight: CGFloat = 260
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if let step = tour.current {
            // The insets are read outside the view that ignores them: inside it they are zero, which
            // put a callout at the top under the status bar (walk of 27 Dec 2026).
            GeometryReader { safe in
                let insets = safe.safeAreaInsets
                GeometryReader { proxy in
                    let screen = proxy.frame(in: .global)
                    let hole = ringFrame(for: step, in: screen)
                    let onTop = calloutOnTop(hole: hole, height: proxy.size.height, insets: insets)
                    ZStack(alignment: onTop ? .top : .bottom) {
                        HubTourDim(hole: hole, reduceMotion: reduceMotion)
                        HubTourCallout(step: step, wordsMaxHeight: wordsMaxHeight(height: proxy.size.height, insets: insets))
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { calloutHeight = $0 }
                            .padding(.horizontal, HubTheme.Space.margin)
                            .padding(onTop ? .top : .bottom, onTop ? insets.top + 8 : tabBarClearance(insets))
                            .frame(maxWidth: HubTheme.readableWidth)
                            .id(step.id)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: onTop ? .top : .bottom)))
                    }
                    .frame(width: screen.width, height: screen.height)
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4), value: step.id)
                }
                .ignoresSafeArea()
            }
            .transition(.opacity)
        }
    }

    /// Above the tab bar unless that would cover the ring and the top has room for the callout.
    /// A ring too tall for either keeps the callout at the bottom, where it covers the element's
    /// end rather than its title.
    private func calloutOnTop(hole: CGRect?, height: CGFloat, insets: EdgeInsets) -> Bool {
        guard let hole else { return false }
        let needed = calloutHeight + 16
        let below = height - tabBarClearance(insets) - hole.maxY
        let above = hole.minY - insets.top
        return below < needed && above >= needed
    }

    /// The anchored element's frame in this view's coordinates, when it is on screen.
    private func ringFrame(for step: HubTourStep, in screen: CGRect) -> CGRect? {
        guard let anchor = step.anchor, let frame = tour.anchorFrames[anchor] else { return nil }
        let local = frame.offsetBy(dx: -screen.minX, dy: -screen.minY)
        let visible = CGRect(origin: .zero, size: screen.size)
        guard local.width > 0, local.height > 0, visible.intersects(local) else { return nil }
        return local.intersection(visible)
    }

    /// The most the step's words may take: about a quarter of the screen, so the page and its ring
    /// stay in view (owner, 29 Nov 2026: a card the height of the screen hid everything), and never
    /// more than what leaves room for the buttons above the tab bar (landscape, large sizes).
    private func wordsMaxHeight(height: CGFloat, insets: EdgeInsets) -> CGFloat {
        let buttons: CGFloat = dynamicTypeSize.isAccessibilitySize ? 220 : 100
        let room = height - insets.top - 8 - tabBarClearance(insets) - buttons
        return max(72, min(room, height * 0.26))
    }

    /// Room for the floating tab bar under the callout: its height, about 62 pt on iOS 27, plus
    /// the home indicator's inset.
    private func tabBarClearance(_ insets: EdgeInsets) -> CGFloat {
        insets.bottom + 70
    }
}

/// The dimmed page with a rounded cut-out and a soft ring around the step's element. The dim holds
/// touches so the page cannot be scrolled away from the step; the cut-out lets them through, so
/// the ringed element can be tried. Hidden from VoiceOver, which reads only the callout.
private struct HubTourDim: View {
    let hole: CGRect?
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    private static let spread: CGFloat = 8

    var body: some View {
        let cutout = hole?.insetBy(dx: -Self.spread, dy: -Self.spread)
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                context.fill(HubTourDimShape(hole: cutout).path(in: CGRect(origin: .zero, size: size)),
                             with: .color(.black.opacity(colorScheme == .dark ? 0.42 : 0.24)), style: FillStyle(eoFill: true))
            }
            if let cutout {
                RoundedRectangle(cornerRadius: HubTourDimShape.corner, style: .continuous)
                    .stroke(.white.opacity(0.9), lineWidth: 3)
                    .shadow(color: .white.opacity(0.6), radius: 8)
                    .frame(width: cutout.width, height: cutout.height)
                    .offset(x: cutout.minX, y: cutout.minY)
                    // Reduce Motion: the ring fades in its new place instead of travelling there.
                    .animation(reduceMotion ? nil : .spring(duration: 0.45), value: cutout)
                    .transition(.opacity)
            }
        }
        .contentShape(HubTourDimShape(hole: cutout), eoFill: true)
        .onTapGesture {}
        .accessibilityHidden(true)
    }
}

/// The whole screen less the rounded hole, filled even-odd.
private struct HubTourDimShape: Shape {
    /// Shared with the ring drawn over the hole's edge.
    static let corner: CGFloat = 18

    let hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if let hole {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: Self.corner, height: Self.corner), style: .continuous)
        }
        return path
    }
}

/// The step itself: a real view in text styles that wraps at every size, as tall as its words up
/// to a cap, past which they scroll; at accessibility sizes its buttons stack. VoiceOver focus moves to it on every step
/// and it is modal, so the page behind is not read.
private struct HubTourCallout: View {
    let step: HubTourStep
    let wordsMaxHeight: CGFloat
    @State private var tour = HubTour.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var focused: Bool
    @ScaledMetric(relativeTo: .title2) private var glyphSize: CGFloat = 28
    /// The words' own height, measured inside the scroll view, so the card hugs short steps.
    @State private var wordsHeight: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A fixed height from the words' measured size, capped: `frame(maxHeight:)` here made the
            // card take the whole cap, which on the iPhone was nearly the full screen (29 Nov 2026).
            ScrollView {
                words.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wordsHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(wordsHeight, wordsMaxHeight))
            buttons
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(HubTheme.Space.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
        .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.callout")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { tour.finish() }
        .onAppear { focused = true }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: step.symbol)
                    .font(.system(size: glyphSize * 0.7, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(step.part.tint.gradient)
                    .frame(width: glyphSize, height: glyphSize)
                    .accessibilityHidden(true)
                Text(tour.progress ?? "")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HubTheme.secondaryText)
                    .accessibilityLabel(tour.spokenProgress ?? "")
                    .accessibilityFocused($focused)
                    .accessibilityIdentifier("onboarding.progress")
                    .accessibilitySortPriority(6)
            }
            Text(step.title)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(step.identifier)
                .accessibilitySortPriority(5)
            Text(step.text)
                .font(.body)
                .accessibilitySortPriority(4)
            if step.guideTopic != nil {
                Button("More in the Guide") { tour.openGuide() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HubTheme.actionText)
                    .buttonStyle(.borderless)
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .accessibilityHint("Ends the tour and opens this part of the guide")
                    .accessibilityIdentifier("onboarding.guide")
                    .accessibilitySortPriority(0)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Skip Tour, then Back and Next at the trailing edge, as iOS pagers place them; stacked with
    /// Next first at accessibility sizes. VoiceOver reads Next, Back, Skip Tour in either layout.
    @ViewBuilder private var buttons: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                nextButton.frame(maxWidth: .infinity)
                backButton.frame(maxWidth: .infinity)
                skipButton
            }
            .controlSize(.large)
        } else {
            HStack(spacing: 8) {
                skipButton
                Spacer(minLength: 0)
                backButton
                nextButton
            }
            .controlSize(.large)
        }
    }

    private var nextButton: some View {
        Button { tour.next() } label: {
            Text(tour.isLast ? "Done" : "Next").frame(minWidth: 56)
        }
        .buttonStyle(.borderedProminent)
        .tint(HubTheme.prominentFill)
        .accessibilityIdentifier("onboarding.next")
        .accessibilitySortPriority(3)
    }

    private var backButton: some View {
        Button("Back") { tour.back() }
            .buttonStyle(.bordered)
            .disabled(tour.isFirst)
            .accessibilityIdentifier("onboarding.back")
            .accessibilitySortPriority(2)
    }

    private var skipButton: some View {
        Button("Skip Tour") { tour.finish() }
            .buttonStyle(.borderless)
            .foregroundStyle(HubTheme.actionText)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .accessibilityHint("Ends the tour. Settings, under Help, starts it again.")
            .accessibilityIdentifier("onboarding.skip")
            .accessibilitySortPriority(1)
    }
}
