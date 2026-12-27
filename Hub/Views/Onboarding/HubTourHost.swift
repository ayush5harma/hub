import SwiftUI

extension View {
    /// The one hook at the root: the tour's overlay, and the welcome card, which
    /// for 3.2 is What's New with Take the Tour / Not Now, shown once after the update.
    func hubOnboarding() -> some View {
        modifier(HubOnboardingHost())
    }
}

/// Shows the welcome card only while the scene is active and nothing else is presented, so it
/// never lands over a system permission alert (which makes the scene inactive) or another sheet.
/// Recorded as seen when shown, not when dismissed, so a quit mid-sheet does not bring it back.
private struct HubOnboardingHost: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PlanStore.self) private var store
    @AppStorage(HubWhatsNew.seenKey) private var whatsNewSeen = ""
    @AppStorage(HubOnboarding.seenKey) private var onboardingSeen = ""
    @State private var router = HubRouter.shared
    @State private var tour = HubTour.shared
    /// A launch-argument tour starts once per launch, not on every return to the foreground.
    @State private var launchTourHandled = false

    func body(content: Content) -> some View {
        content
            .overlay { HubTourOverlay() }
            .task(id: scenePhase) { welcomeIfDue() }
    }

    private func welcomeIfDue() {
        guard scenePhase == .active, !tour.isRunning else { return }
        guard !router.showingSettings, !router.addingPaper, !router.showingWhatsNew else { return }
        if !launchTourHandled {
            launchTourHandled = true
            if let parts = HubOnboarding.launchParts() {
                tour.start(parts)
                return
            }
        }
        // The sample is a look around before anything is set up: there is nothing new to announce.
        guard !store.isSample else { return }
        guard HubOnboarding.shouldWelcome(seenVersion: onboardingSeen, whatsNewSeen: whatsNewSeen) else { return }
        whatsNewSeen = HubWhatsNew.edition
        if HubOnboarding.offersTour { onboardingSeen = HubOnboarding.tourVersion }
        router.showingWhatsNew = true
    }
}

/// Settings > Help > Take the Tour: the whole tour or one part. Starting one closes Settings,
/// since every step drives the tabs behind it.
struct HubTourPartsView: View {
    var body: some View {
        List {
            Section {
                row("The whole tour", subtitle: "Hub basics, then Home, Finance and Health", symbol: "play.circle.fill",
                    identifier: "tour.all", parts: HubTourPart.allCases)
            } footer: {
                Text("The tour moves between pages on your own plan and changes nothing. Skip Tour stops it at any step.")
            }
            Section("One part") {
                ForEach(HubTourPart.allCases.filter { !$0.steps.isEmpty }) { part in
                    row(part.title, subtitle: part.subtitle, symbol: part.symbol, tint: part.tint,
                        identifier: "tour.part.\(part.rawValue)", parts: [part])
                }
            }
        }
        .navigationTitle("Take the Tour")
        .accessibilityIdentifier("hub.tourParts")
    }

    private func row(_ title: String, subtitle: String, symbol: String, tint: Color = .accentColor,
                     identifier: String, parts: [HubTourPart]) -> some View {
        Button { HubTour.shared.start(parts) } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.subheadline).foregroundStyle(HubTheme.secondaryText)
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
        .accessibilityHint("Closes Settings and starts the tour")
        .accessibilityIdentifier(identifier)
    }
}

extension HubTourPart {
    init(area: HubTheme.Area) {
        switch area {
        case .home: self = .home
        case .finance: self = .finance
        case .health: self = .health
        }
    }
}

/// "How this works" at the end of an area page (the owner asked for it on Finance, Health and the
/// house): plays that area's part of the tour alone, on the owner's own plan.
struct HubTourReplayRow: View {
    let area: HubTheme.Area
    @Environment(PlanStore.self) private var store

    var body: some View {
        if HubTourPart.applies(to: store.policy) { row }
    }

    private var row: some View {
        let part = HubTourPart(area: area)
        return HubRowGroup {
            HubListRow("How this works", subtitle: "A short tour of the \(area.title) pages", symbol: "play.circle.fill",
                       area: area, trailing: HubFormat.count(part.steps.count, "step"),
                       hint: "Starts the \(area.title) part of the tour", identifier: "\(area.rawValue).howThisWorks",
                       tap: .action { HubTour.shared.start([part]) })
        }
        .hubTourAnchor(HubTourAnchorID.howThisWorks(area))
        .padding(.top, HubTheme.Space.section - HubTheme.Space.cardGap)
    }
}
