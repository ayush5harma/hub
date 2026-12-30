import Foundation
import XCTest
@testable import Hub

/// "How to use Hub", per-page help and What's new: what each holds, where it is reachable, and
/// that the one-time sheet neither repeats nor blocks UI tests.
@MainActor final class HubGuideTests: XCTestCase {
    func testEveryPageHasTwoToFourLinesOfHelp() {
        for category in HubCategory.allCases {
            let lines = HubPageHelp.lines(for: category)
            XCTAssertTrue((2...4).contains(lines.count), "\(category) has \(lines.count) help lines")
        }
        for area in HubTheme.Area.allCases {
            XCTAssertTrue((2...4).contains(HubPageHelp.lines(for: area).count), "\(area) overview help")
        }
    }

    func testEveryChapterHasTopicsWithUniqueIDsAndEveryPageIsCovered() {
        for chapter in HubGuideChapter.allCases {
            XCTAssertFalse(chapter.topics.isEmpty, "\(chapter) is empty")
        }
        let ids = HubGuide.topics.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "topic ids must be unique so search can scroll to one")
        let opened = Set(HubGuide.topics.compactMap(\.opens))
        for category in HubCategory.allCases {
            XCTAssertTrue(opened.contains(.category(category)), "the Guide has no topic for \(category.title)")
        }
        for section in [HubSection.home, .finance, .health] {
            XCTAssertTrue(opened.contains(.area(section)), "the Guide has no overview topic for \(section)")
        }
    }

    func testTopicLinksNameRealTools() {
        for topic in HubGuide.topics {
            guard case .tool(let id) = topic.opens else { continue }
            XCTAssertNotNil(HubToolCatalog.item(id), "\(topic.id) links to unknown tool \(id)")
        }
    }

    func testSearchFindsTheGuideAndItsTopicsByKeyword() {
        XCTAssertTrue(HubGuide.matches("help"))
        XCTAssertTrue(HubGuide.matches("what's new"))
        XCTAssertFalse(HubGuide.matches("mortgage"))
        let emi = HubGuide.topics.filter { $0.matches("EMI") }.map(\.id)
        XCTAssertTrue(emi.contains("category-home-loan"))
        let paper = HubGuide.topics.filter { $0.matches("payslip") }.map(\.id)
        XCTAssertEqual(paper, ["add-a-paper", "category-tax"], "the Tax page is where a payslip lands")
        XCTAssertTrue(HubGuide.topics.filter { $0.matches("zzzz") }.isEmpty)
    }

    func testGuideLinkLandsInSearch() {
        XCTAssertEqual(HubRouter.destination(for: URL(string: "hub://guide")!), .tab(.search, [.guide]))
        let router = HubRouter()
        router.showingWhatsNew = true
        router.openGuide()
        XCTAssertFalse(router.showingWhatsNew, "What's new closes when it opens the Guide")
        XCTAssertEqual(router.tab, .search)
        XCTAssertEqual(router.searchPath, [.guide])
    }

    func testSettingsWaitsForWhatsNewToGo() {
        let router = HubRouter()
        router.showingWhatsNew = true
        router.go(.settings([]))
        XCTAssertFalse(router.showingWhatsNew)
        XCTAssertFalse(router.showingSettings, "two root sheets must not present in one update")
        router.sheetDismissed()
        XCTAssertTrue(router.showingSettings)
    }

    func testWhatsNewIsNamedAfterTheVersionThatShipsIt() {
        // 28 Dec 2026: 3.6 on an iPad opened on "What's New in Hub 3.2", the name kept for the tour's key.
        XCTAssertEqual(HubWhatsNew.shown, "3.11")
        XCTAssertTrue(HubWhatsNew.edition.hasPrefix(HubWhatsNew.shown + "-"))
        if let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, Bundle.main.bundleIdentifier != nil,
           Bundle.main.bundlePath.hasSuffix(".app") {
            XCTAssertEqual(HubWhatsNew.shown, running, "the list's edition moves with the version in generate_project.py")
        }
    }

    func testWhatsNewShowsOnceAndUITestsCanSkipOrForceIt() {
        // Nine with the walkthrough and the land-record check; the sheet stays a short list, not a changelog.
        XCTAssertTrue((5...9).contains(HubWhatsNew.items.count))
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Reminders and Calendar, both ways" }, "3.11 says the sync exists and waits for a yes")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Update check" }, "3.3 says that Hub now asks GitHub for a newer version")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Made for iPad" }, "3.7 says the iPad layout changed")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Insurance, side by side" }, "3.10 says covers and quotes are kept and compared")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Take your data with you" }, "3.9 says the profile folder can be exported")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Share figures with assistants" }, "3.5 says the snapshot exists and is off until switched on")
        XCTAssertTrue(HubWhatsNew.items.contains { $0.title == "Your plan wins" }, "3.4 says a planned roadmap line stands in for the record's to-do")
        XCTAssertTrue(HubWhatsNew.shouldShow(seenVersion: "", arguments: []))
        XCTAssertTrue(HubWhatsNew.shouldShow(seenVersion: "2.4", arguments: []))
        XCTAssertTrue(HubWhatsNew.shouldShow(seenVersion: "3.0", arguments: []), "someone who saw an older list sees the new one once")
        XCTAssertFalse(HubWhatsNew.shouldShow(seenVersion: HubWhatsNew.edition, arguments: []))
        XCTAssertTrue(HubWhatsNew.shouldShow(seenVersion: "3.2", arguments: []), "the list changed in builds 45 and 46, so it shows once more")
        XCTAssertFalse(HubWhatsNew.shouldShow(seenVersion: "", arguments: ["-HubSkipWhatsNew"]))
        XCTAssertTrue(HubWhatsNew.shouldShow(seenVersion: HubWhatsNew.edition,
                                             arguments: ["-HubSkipWhatsNew", "-HubShowWhatsNew"]))
    }

    func testRouteTitlesForGuidePages() {
        XCTAssertEqual(HubRoute.guide.pageTitle, HubGuide.title)
        XCTAssertEqual(HubRoute.guideChapter(.health, topic: nil).pageTitle, "Health")
    }

    /// The help is generic: no amounts or years from anyone's plan (Hub's own day counts and
    /// version number are the only figures it may name).
    func testHelpCarriesNoFiguresBeyondHubsOwnWindows() {
        let allowed: Set<String> = ["7", "14", "30", HubWhatsNew.version, HubWhatsNew.shown]
        let text = HubGuide.topics.flatMap(\.lines) + HubWhatsNew.items.map(\.detail)
        for line in text {
            let figures = line.split { !($0.isNumber || $0 == ".") }.map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter { $0.contains(where: \.isNumber) }
            for figure in figures {
                XCTAssertTrue(allowed.contains(figure), "unexpected figure \(figure) in: \(line)")
            }
        }
    }
}
