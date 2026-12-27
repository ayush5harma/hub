import Foundation
import XCTest
import HubCore
@testable import Hub

/// The update check's model against a stand-in for GitHub: what is asked and when, what the banner
/// shows, and what Later and Skip do. No test here contacts anyone.
@MainActor final class AppUpdateModelTests: XCTestCase {
    private actor GitHub {
        private(set) var requests: [URLRequest] = []
        private var status = 200
        private var body = Data("[]".utf8)
        private var offline = false

        func serve(_ tags: [String]) {
            (status, offline) = (200, false)
            body = Data(("[" + tags.map { tag in
                #"{"tag_name":"\#(tag)","html_url":"https://github.com/example/hub/releases/tag/\#(tag)","draft":false,"prerelease":false,"body":"Notes for \#(tag)","assets":[{"name":"Hub.ipa"}]}"#
            }.joined(separator: ",") + "]").utf8)
        }
        func refuse(_ code: Int) { (status, offline) = (code, false) }
        func goOffline() { offline = true }
        func answer(_ request: URLRequest) throws -> (Data, Int) {
            requests.append(request)
            if offline { throw URLError(.notConnectedToInternet) }
            return (body, status)
        }
    }

    private let github = GitHub()
    private let suite = "hub.update.tests." + UUID().uuidString
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func later(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// What "Update" tried to open, and whether the stand-in phone has Eider.
    private var opened: [String] = []
    private var hasEider = false

    /// A model as a cold start builds it: the same settings, nothing carried in memory.
    private func model(running: String = "3.2", repository: String = "example/hub",
                       installsFromSource: Bool = true) throws -> AppUpdateModel {
        let github = github
        return AppUpdateModel(source: .init(
            repository: AppUpdateRepository(repository), running: running,
            defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
            fetch: { try await github.answer($0) },
            open: { [unowned self] url in
                opened.append(url.absoluteString)
                return url.scheme != "eider" || hasEider
            }, installsFromSource: installsFromSource))
    }

    private var requests: Int { get async { await github.requests.count } }

    func testADueCheckOffersTheReleaseAndARestartShowsItWithoutAskingAgain() async throws {
        await github.serve(["v3.4", "v3.3", "v3.2"])
        let first = try model()
        XCTAssertNil(first.banner)
        XCTAssertEqual(first.status, .notChecked)
        await first.checkIfDue(now: start)
        XCTAssertEqual(first.banner?.version, "3.4")
        XCTAssertEqual(first.banner?.notes.releases.map(\.version), ["3.4", "3.3"])
        XCTAssertEqual(first.status, .available("3.4"))

        let restarted = try model()
        XCTAssertEqual(restarted.banner?.version, "3.4")
        await restarted.checkIfDue(now: later(23))
        let asked = await requests
        XCTAssertEqual(asked, 1, "within a day the kept offer is enough")
        await restarted.checkIfDue(now: later(25))
        let again = await requests
        XCTAssertEqual(again, 2)
    }

    func testAKeptOfferGoesOnceTheAppHasCaughtUp() async throws {
        await github.serve(["v3.4"])
        await (try model()).checkIfDue(now: start)
        XCTAssertNil(try model(running: "3.4").banner)
        XCTAssertEqual(try model(running: "3.3").banner?.version, "3.4")
    }

    func testAnAnswerThatNothingIsNewerClearsTheKeptOffer() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        await github.serve([])
        await subject.check()
        XCTAssertNil(subject.banner)
        XCTAssertEqual(subject.status, .upToDate)
        XCTAssertNil(try model().banner)
    }

    func testLaterHidesUntilTheNextColdStartOrANewerVersion() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        subject.later()
        XCTAssertNil(subject.banner)
        await subject.checkIfDue(now: later(25))
        XCTAssertNil(subject.banner, "coming back to the front is not a new start")
        XCTAssertEqual(try model().banner?.version, "3.4")

        await github.serve(["v3.5", "v3.4"])
        await subject.checkIfDue(now: later(50))
        XCTAssertEqual(subject.banner?.version, "3.5")
    }

    func testACheckByHandAfterLaterLeavesTheBannerAwayAndSettingsStillOffers() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.check()
        subject.later()
        await subject.check()
        XCTAssertNil(subject.banner, "only a cold start resets Later")
        XCTAssertEqual(subject.listed?.version, "3.4")
    }

    func testSkipActsOnTheVersionThatWasShownNotOneFoundSince() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        await github.serve(["v3.5", "v3.4"])
        await subject.checkIfDue(now: later(25))
        subject.skip("3.4")
        XCTAssertEqual(subject.banner?.version, "3.5")
    }

    func testSkipHidesTheVersionForGoodAndACheckByHandStillShowsIt() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        subject.skip("3.4")
        XCTAssertNil(subject.banner)
        XCTAssertNil(subject.listed)
        XCTAssertEqual(subject.status, .skipped("3.4"))
        XCTAssertNil(try model().banner, "skip outlasts a restart")

        await subject.check()
        XCTAssertEqual(subject.banner?.version, "3.4")
        XCTAssertEqual(subject.status, .available("3.4"))

        await github.serve(["v3.5", "v3.4"])
        let restarted = try model()
        await restarted.checkIfDue(now: later(25))
        XCTAssertEqual(restarted.banner?.version, "3.5", "a newer version is offered again")
    }

    func testAFailedAutomaticCheckShowsNothingAndWaitsAnHour() async throws {
        await github.goOffline()
        let subject = try model()
        await subject.checkIfDue(now: start)
        XCTAssertEqual(subject.status, .notChecked)
        XCTAssertNil(subject.banner)
        await subject.checkIfDue(now: later(0.5))
        var asked = await requests
        XCTAssertEqual(asked, 1)

        await github.refuse(403)
        await subject.checkIfDue(now: later(1))
        XCTAssertEqual(subject.status, .notChecked, "a refusal is as silent as no network")
        asked = await requests
        XCTAssertEqual(asked, 2)

        await github.serve(["v3.4"])
        await subject.checkIfDue(now: later(2))
        XCTAssertEqual(subject.banner?.version, "3.4")
    }

    func testACheckByHandSaysWhyItFailedAndNeverMovesTheAutomaticTimer() async throws {
        await github.refuse(403)
        let subject = try model()
        await subject.check()
        XCTAssertEqual(subject.status, .failed("GitHub answered 403. Try again later."))

        await github.serve(["v3.4"])
        await subject.check()
        XCTAssertEqual(subject.status, .available("3.4"))
        await subject.checkIfDue(now: Date())
        let asked = await requests
        XCTAssertEqual(asked, 3, "the automatic check is still due after checks by hand")
    }

    func testWithTheSwitchOffOnlyTheButtonAsks() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        XCTAssertTrue(subject.automatic, "on unless switched off")
        subject.setAutomatic(false)
        await subject.checkIfDue(now: start)
        await (try model()).checkIfDue(now: later(100))
        var asked = await requests
        XCTAssertEqual(asked, 0)
        await subject.check()
        asked = await requests
        XCTAssertEqual(asked, 1)
        XCTAssertFalse(try model().automatic)
    }

    func testNoRepositoryOrNoReadableVersionMeansNoRequest() async throws {
        let without = try model(repository: "")
        XCTAssertFalse(without.isEnabled)
        await without.checkIfDue(now: start)
        await without.check()
        await (try model(running: "?")).checkIfDue(now: start)
        let asked = await requests
        XCTAssertEqual(asked, 0)
    }

    func testARestoredSwitchAndSkipAreReadAgain() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: AppUpdateKeys.automatic)
        defaults.set("3.4", forKey: AppUpdateKeys.skippedVersion)
        subject.reload()
        XCTAssertFalse(subject.automatic)
        XCTAssertNil(subject.banner)
    }

    func testUpdateOpensEiderWhereItCanAndTheReleasePageElsewhere() async throws {
        await github.serve(["v3.4"])
        let subject = try model()
        await subject.checkIfDue(now: start)
        hasEider = true
        await subject.update()
        XCTAssertEqual(opened, ["eider://source/https://example.github.io/hub/apps.json"])
        hasEider = false
        opened = []
        await subject.update()
        XCTAssertEqual(opened, ["eider://source/https://example.github.io/hub/apps.json",
                                "https://github.com/example/hub/releases/tag/v3.4"])
    }

    func testABuildCarryingItsOwnersPlanGoesToTheReleasePageNotToEider() async throws {
        await github.serve(["v3.4"])
        let subject = try model(installsFromSource: false)
        await subject.checkIfDue(now: start)
        hasEider = true
        await subject.update()
        XCTAssertEqual(opened, ["https://github.com/example/hub/releases/tag/v3.4"])
    }

    /// The app this test runs in was launched by the test runner, so its own model must be unable to
    /// reach GitHub, as must a UI test's.
    func testATestLaunchCannotReachGitHub() async throws {
        XCTAssertFalse(AppUpdateModel.Source.current.automaticAllowed, "XCTest was not seen in the hosted app")
        for arguments in [[], ["-HubUpdateOff"], ["-HubDemoRich"], ["-HubUpdateOff", "-HubUpdateFixture", "newer"]] {
            var source = AppUpdateModel.Source.current
            source.fetch = { _ in XCTFail("the launch kept the live fetch"); return (Data(), 200) }
            AppUpdateStub.apply(to: &source, arguments: arguments, underTest: arguments.isEmpty)
            XCTAssertFalse(source.automaticAllowed, "\(arguments)")
            do {
                _ = try await source.fetch(URLRequest(url: URL(string: "https://example.com")!))
                XCTFail("\(arguments) answered")
            } catch {}
        }
        var fixture = AppUpdateModel.Source.current
        AppUpdateStub.apply(to: &fixture, arguments: ["-HubUpdateFixture", "newer"], underTest: false)
        let subject = AppUpdateModel(source: fixture)
        await subject.checkIfDue(now: start)
        XCTAssertEqual(subject.banner?.version, "99.0")
    }

    func testTheBuildNamesItsRepository() {
        XCTAssertEqual(HubBuildConfig.updateRepository, "ayush5harma/hub")
        XCTAssertEqual(HubBuildConfig.updateRepository(plist: nil), "ayush5harma/hub")
        XCTAssertEqual(HubBuildConfig.updateRepository(plist: "$(HUB_UPDATE_REPOSITORY)"), "ayush5harma/hub")
        XCTAssertEqual(HubBuildConfig.updateRepository(plist: "someone/fork"), "someone/fork")
        XCTAssertNil(HubBuildConfig.updateRepository(plist: ""), "an empty value turns the check off")
    }
}
