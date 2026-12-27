import XCTest
@testable import Hub

/// The tour: every step resolves (its Guide topic, its anchor, its place), the
/// words follow the Guide's rules, the welcome card shows once, and the tour only navigates.
@MainActor final class HubTourTests: XCTestCase {
    /// The tour and the router are app-wide; leave both as a launch finds them.
    override func tearDown() async throws {
        await MainActor.run {
            HubTour.shared.finish()
            HubRouter.shared.go(.tab(.today, []))
        }
        try await super.tearDown()
    }

    func testStepIDsAreUniqueAndEveryPartHasSteps() {
        let ids = HubTourSteps.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        for part in HubTourPart.allCases {
            XCTAssertTrue((4...7).contains(part.steps.count), "\(part) runs \(part.steps.count) steps")
            XCTAssertTrue(part.steps.allSatisfy { $0.id.hasPrefix(part.rawValue + ".") }, "\(part) ids carry the part")
        }
    }

    func testEveryGuideTopicResolves() {
        for step in HubTourSteps.all {
            guard let id = step.guideTopic else { continue }
            XCTAssertNotNil(HubGuide.topic(id), "\(step.id) names unknown Guide topic \(id)")
        }
    }

    /// Every step rings an anchor some view places; the basics open on Today.
    func testEveryAnchorResolvesAndBasicsFollowTheTabs() {
        for step in HubTourSteps.all {
            guard let anchor = step.anchor else { continue }
            XCTAssertTrue(HubTourAnchorID.placed.contains(anchor), "\(step.id) rings \(anchor), which no view places")
        }
        XCTAssertEqual(HubTourPart.basics.steps.map(\.id).prefix(3), ["basics.tabs", "basics.todo", "basics.search"])
    }

    /// The floating rate has its own stop on Loan & draws, straight after the interest it drives.
    func testFinanceShowsTheLoanRateAfterTheInterest() throws {
        let steps = HubTourPart.finance.steps
        let interest = try XCTUnwrap(steps.firstIndex { $0.id == "finance.interest" })
        XCTAssertEqual(steps[interest + 1].id, "finance.loanRate")
        XCTAssertEqual(steps[interest + 1].title, "Loan rate")
        XCTAssertEqual(steps[interest + 1].place, .category(.loanDraws))
    }

    /// Callouts are one or two sentences, with no figure from anyone's plan (as HubGuideTests asks
    /// of the Guide), so the tour reads the same on any plan.
    func testWordsAreShortAndCarryNoFigures() {
        for step in HubTourSteps.all {
            let sentences = step.text.split(whereSeparator: { ".!?".contains($0) })
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            XCTAssertTrue((1...2).contains(sentences.count), "\(step.id): \(sentences.count) sentences")
            XCTAssertFalse((step.title + step.text).contains(where: \.isNumber), "\(step.id) names a figure")
        }
    }

    func testAreaPartsStayInTheirAreaAndEndOnTheirReplayRow() {
        for part in HubTourPart.allCases {
            guard let area = part.area, let last = part.steps.last else { continue }
            XCTAssertEqual(last.anchor, HubTourAnchorID.howThisWorks(area), "\(part) ends where it can be replayed")
            XCTAssertEqual(last.place, .area(HubSection(area)))
        }
        XCTAssertEqual(HubTourPart(chapter: .gettingAround), .basics)
        XCTAssertEqual(HubTourPart(chapter: .finance), .finance)
        XCTAssertNil(HubTourPart(chapter: .privacy))
    }

    /// The tour only navigates: each step lands on its place through the router, and Skip Tour
    /// leaves the app where it stands.
    func testTheTourDrivesTheRouterAndSkipEndsIt() throws {
        let tour = HubTour.shared
        tour.start([.home])
        XCTAssertTrue(tour.isRunning)
        XCTAssertEqual(tour.current?.id, "home.status")
        XCTAssertEqual(tour.progress, "Home · 1 of \(HubTourPart.home.steps.count)")
        XCTAssertEqual(HubRouter.shared.tab, .home)
        XCTAssertEqual(HubRouter.shared.homePath, [])
        tour.back()
        XCTAssertEqual(tour.current?.id, "home.status", "Back on the first step stays there")
        tour.next()
        XCTAssertEqual(tour.current?.id, "home.todos")
        XCTAssertEqual(HubRouter.shared.homePath, [.category(.todos)])
        tour.back()
        XCTAssertEqual(HubRouter.shared.homePath, [])
        tour.finish()
        XCTAssertFalse(tour.isRunning)
        XCTAssertNil(tour.current)
        XCTAssertEqual(HubRouter.shared.homePath, [], "skipping leaves the page as it is")
    }

    func testNextOnTheLastStepEndsTheTour() {
        let tour = HubTour.shared
        tour.start([.health])
        for _ in 1..<HubTourPart.health.steps.count { tour.next() }
        XCTAssertTrue(tour.isLast)
        tour.next()
        XCTAssertFalse(tour.isRunning)
    }

    func testStartingFromSettingsClosesIt() {
        HubRouter.shared.go(.settings([]))
        XCTAssertTrue(HubRouter.shared.showingSettings)
        HubTour.shared.start([.finance])
        XCTAssertFalse(HubRouter.shared.showingSettings)
    }

    func testWelcomeShowsOnceAndTestsCanSkipOrForceIt() {
        let version = HubOnboarding.tourVersion
        XCTAssertTrue(HubOnboarding.offersTour, "3.2's What's New is the welcome card")
        XCTAssertTrue(HubOnboarding.shouldWelcome(seenVersion: "", whatsNewSeen: "", arguments: []))
        XCTAssertTrue(HubOnboarding.shouldWelcome(seenVersion: "", whatsNewSeen: "3.1", arguments: []))
        XCTAssertFalse(HubOnboarding.shouldWelcome(seenVersion: version, whatsNewSeen: HubWhatsNew.edition, arguments: []),
                       "never again by itself once shown")
        XCTAssertFalse(HubOnboarding.shouldWelcome(seenVersion: "", whatsNewSeen: "", arguments: ["-HubSkipWhatsNew", "-HubSkipOnboarding"]))
        XCTAssertTrue(HubOnboarding.shouldWelcome(seenVersion: version, whatsNewSeen: HubWhatsNew.edition,
                                                  arguments: ["-HubSkipOnboarding", "-HubShowOnboarding"]))
    }

    func testLaunchArgumentsStartAPartOrTheWholeTour() {
        XCTAssertEqual(HubOnboarding.launchParts(arguments: ["-HubOnboardingPart", "finance"]), [.finance])
        XCTAssertEqual(HubOnboarding.launchParts(arguments: ["-HubForceTour"]), HubTourPart.allCases)
        XCTAssertNil(HubOnboarding.launchParts(arguments: ["-HubOnboardingPart", "nowhere"]))
        XCTAssertNil(HubOnboarding.launchParts(arguments: []))
    }
}
