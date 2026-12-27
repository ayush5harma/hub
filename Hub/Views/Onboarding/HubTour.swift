import SwiftUI
import Observation
import HubCore

/// One part of the tour: Hub basics, then each area in its own tint. Parts run
/// alone (an area page's "How this works", Settings > Help) or one after another (the welcome card).
enum HubTourPart: String, CaseIterable, Identifiable, Hashable, Sendable {
    case basics, home, finance, health

    var id: String { rawValue }

    var title: String {
        switch self {
        case .basics: "Hub basics"
        case .home: "Home"
        case .finance: "Finance"
        case .health: "Health"
        }
    }

    var subtitle: String {
        switch self {
        case .basics: "Today, the tabs, Search, Siri and Settings"
        case .home: "House status, to-dos, papers and move-in shopping"
        case .finance: "Home loan, interest, cards and the money roadmap"
        case .health: "The sprint, checkpoints, the week plan and Apple's apps"
        }
    }

    /// Whether the tour can run on this plan: it rings things an empty plan does not have, so a
    /// person's own blank start is not offered it. The sample is.
    static func applies(to policy: HubSeedPolicy) -> Bool { policy != .blank }

    var area: HubTheme.Area? {
        switch self {
        case .basics: nil
        case .home: .home
        case .finance: .finance
        case .health: .health
        }
    }

    var symbol: String { area?.filledSymbol ?? "map.fill" }

    var tint: Color { area?.tint ?? .accentColor }

    /// The Guide chapter that covers the same ground, whose top offers this part.
    var guideChapter: HubGuideChapter {
        switch self {
        case .basics: .gettingAround
        case .home: .home
        case .finance: .finance
        case .health: .health
        }
    }

    /// The part a Guide chapter offers at its top, if any.
    init?(chapter: HubGuideChapter) {
        guard let part = Self.allCases.first(where: { $0.guideChapter == chapter }) else { return nil }
        self = part
    }

    /// The steps that run: a step into a switched-off area is left out.
    var steps: [HubTourStep] { steps(showing: HubAreas.current) }

    func steps(showing areas: HubAreas) -> [HubTourStep] {
        HubTourSteps.all.filter { $0.part == self && $0.place.isShown(in: areas) }
    }
}

/// Where a step shows. The tour gets there through HubRouter, as a deep link does, and only ever
/// navigates: it opens no sheet, asks for no permission and changes nothing in the plan.
enum HubTourPlace: Hashable, Sendable {
    case today
    case search
    case area(HubSection)
    case category(HubCategory)

    func isShown(in areas: HubAreas) -> Bool {
        switch self {
        case .today, .search: true
        case .area(let section): areas.shows(section.hubArea)
        case .category(let category): areas.shows(category: category.rawValue) && areas.shows(HubSection(category.area).hubArea)
        }
    }

    @MainActor var destination: HubRouter.Destination {
        switch self {
        case .today: .tab(.today, [])
        case .search: .tab(.search, [])
        case .area(let section): .tab(HubTab(section.area), [])
        case .category(let category): .tab(HubTab(category.area), [.category(category)])
        }
    }
}

/// One step: a title, at most two sentences, the place it shows and, when there is one, the
/// element it rings and the Guide topic that says more.
struct HubTourStep: Identifiable, Hashable, Sendable {
    let id: String
    let part: HubTourPart
    let title: String
    let text: String
    let symbol: String
    let place: HubTourPlace
    var anchor: String?
    var guideTopic: String?

    /// The identifier UI tests find the step by.
    var identifier: String { "onboarding.step.\(id)" }
}

/// The running tour. Steps change only through Next, Back, Skip Tour and More in the Guide, so
/// the tour can never lose its place; every step navigates to its page through HubRouter.
@MainActor @Observable final class HubTour {
    static let shared = HubTour()

    private(set) var steps: [HubTourStep] = []
    private(set) var index = 0

    /// Where each anchored element is on screen while a tour runs, in global coordinates.
    private(set) var anchorFrames: [String: CGRect] = [:]
    /// Every anchor's latest frame, kept outside observation so scrolling with no tour running
    /// redraws nothing; copied into `anchorFrames` when a tour starts.
    @ObservationIgnored private var latestFrames: [String: CGRect] = [:]

    var isRunning: Bool { !steps.isEmpty }

    var current: HubTourStep? { steps.indices.contains(index) ? steps[index] : nil }

    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == steps.count - 1 }

    /// "Home · 2 of 5": the count restarts with each part, so the whole tour never reads "2 of 19".
    var progress: String? {
        guard let current else { return nil }
        let inPart = steps.filter { $0.part == current.part }
        guard let position = inPart.firstIndex(of: current) else { return nil }
        return "\(current.part.title) · \(position + 1) of \(inPart.count)"
    }

    var spokenProgress: String? {
        guard let current else { return nil }
        let inPart = steps.filter { $0.part == current.part }
        guard let position = inPart.firstIndex(of: current) else { return nil }
        return "\(current.part.title) tour, step \(position + 1) of \(inPart.count)"
    }

    /// A no-op while a tour runs: the cut-out passes taps to the ringed element, and the last step
    /// of each area rings its own "How this works" row, whose tap would restart the tour there.
    func start(_ parts: [HubTourPart] = HubTourPart.allCases) {
        let list = parts.flatMap(\.steps)
        guard !isRunning, !list.isEmpty else { return }
        steps = list
        index = 0
        anchorFrames = latestFrames
        show()
    }

    func next() {
        guard isRunning else { return }
        if isLast { finish() } else { index += 1; show() }
    }

    func back() {
        guard isRunning, index > 0 else { return }
        index -= 1
        show()
    }

    /// Skip Tour and Done: the tour ends where it stands. Nothing to undo, since it changed nothing.
    func finish() {
        steps = []
        index = 0
        anchorFrames = [:]
    }

    /// Ends the tour and opens the Guide at the step's topic.
    func openGuide() {
        guard let step = current, let id = step.guideTopic, let topic = HubGuide.topic(id) else { return }
        finish()
        HubRouter.shared.go(.tab(.search, [.guideChapter(topic.chapter, topic: topic.id)]))
    }

    func record(_ id: String, frame: CGRect?) {
        latestFrames[id] = frame
        guard isRunning, anchorFrames[id] != frame else { return }
        anchorFrames[id] = frame
    }

    private func show() {
        guard let step = current else { return }
        HubRouter.shared.go(step.place.destination)
    }
}

/// When the tour and its welcome card appear, and the DEBUG launch arguments that
/// drive them under test.
enum HubOnboarding {
    /// The release whose What's New is also the tour's welcome card.
    static let tourVersion = "3.2"
    /// Set when the welcome card has been shown; it never shows by itself again (HIG Onboarding:
    /// once skipped, do not present it again).
    static let seenKey = "hub.onboarding.seenVersion"

    /// What's New offers the tour in the version that introduced it.
    static var offersTour: Bool { HubWhatsNew.version == tourVersion }

    /// A tour to start straight after launch: `-HubForceTour` for the whole tour, or
    /// `-HubOnboardingPart home|finance|health|basics` for one part. Release builds never do.
    static func launchParts(arguments: [String] = ProcessInfo.processInfo.arguments) -> [HubTourPart]? {
        #if DEBUG
        if let flag = arguments.firstIndex(of: "-HubOnboardingPart"), arguments.indices.contains(flag + 1),
           let part = HubTourPart(rawValue: arguments[flag + 1]) {
            return [part]
        }
        if arguments.contains("-HubForceTour") { return HubTourPart.allCases }
        #endif
        return nil
    }

    /// The welcome card is What's New, so it shows when What's New would, or when the tour has
    /// not been offered yet in the version that offers it. Under UI tests it would cover the
    /// screens they drive (`-HubSkipOnboarding`, the default there, as `-HubSkipWhatsNew` is);
    /// `-HubShowOnboarding` brings it back however often it was seen.
    static func shouldWelcome(seenVersion: String, whatsNewSeen: String,
                              arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
        if arguments.contains("-HubShowOnboarding") { return true }
        if arguments.contains("-HubSkipOnboarding") || arguments.contains("-HubSkipWhatsNew")
            || arguments.contains("-HubDesignGallery") {
            return HubWhatsNew.shouldShow(seenVersion: whatsNewSeen, arguments: arguments)
        }
        #endif
        return HubWhatsNew.shouldShow(seenVersion: whatsNewSeen, arguments: arguments)
            || (offersTour && seenVersion != tourVersion)
    }
}
