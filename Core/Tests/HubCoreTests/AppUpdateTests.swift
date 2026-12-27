import Foundation
import Testing
@testable import HubCore

// Looking for a newer public release: which tags count, when GitHub may be asked, what is offered and
// what the notes hold. Every release here is invented.

private func release(_ tag: String, body: String = "", draft: Bool = false, prerelease: Bool = false,
                     assets: [String] = ["Hub.ipa"], page: String? = nil, date: String = "2026-12-01T10:00:00Z") -> [String: Any] {
    ["tag_name": tag, "html_url": page ?? "https://github.com/example/hub/releases/tag/\(tag)", "draft": draft,
     "prerelease": prerelease, "body": body, "published_at": date, "assets": assets.map { ["name": $0] }]
}

private func list(_ releases: [[String: Any]]) -> Data {
    try! JSONSerialization.data(withJSONObject: releases)
}

@Suite("Release versions")
struct AppVersionTests {
    @Test func twoAndThreePartsAreComparedAsNumbers() throws {
        #expect(AppVersion("3.2") == AppVersion("3.2.0"))
        #expect(try #require(AppVersion("3.10")) > (try #require(AppVersion("3.9"))))
        #expect(try #require(AppVersion("3.2.1")) > (try #require(AppVersion("3.2"))))
        #expect(try #require(AppVersion("10.0")) > (try #require(AppVersion("9.99.99"))))
        #expect(AppVersion("3.2.0")?.description == "3.2")
        #expect(AppVersion("3.2.1")?.description == "3.2.1")
    }

    @Test(arguments: ["", "3", "3.2.1.0", "3.", ".2", "3..2", "v3.2", "3.2-beta", "3.2 ", "3.x", "+3.2", "3.-2", "١.٢", "3.1234567"])
    func junkIsNotAVersion(_ text: String) {
        #expect(AppVersion(text) == nil)
    }
}

@Suite("What counts as a release")
struct AppUpdateFeedTests {
    @Test func theNewestStableReleaseWithAnIpaIsOffered() throws {
        let offer = try #require(try AppUpdateFeed.offer(list([
            release("v3.3"), release("v3.10"), release("v3.2"), release("v3.4"),
        ]), running: "3.2"))
        #expect(offer.version == "3.10")
        #expect(offer.releasePage?.absoluteString == "https://github.com/example/hub/releases/tag/v3.10")
        #expect(offer.notes.releases.map(\.version) == ["3.10", "3.4", "3.3"])
    }

    @Test func draftsPrereleasesMissingIpaAndOtherTagsAreSkipped() throws {
        let data = list([
            release("v4.0", draft: true), release("v4.1", prerelease: true), release("v4.2", assets: []),
            release("v4.3", assets: ["Hub.ipa.sha256", "Hub.zip"]), release("4.4"), release("v4.5-beta"),
            release("v5"), release("nightly"), release("V4.6"),
        ])
        #expect(try AppUpdateFeed.offer(data, running: "3.2") == nil)
    }

    @Test func aReleaseThatDoesNotSayItIsStableIsNotOne() throws {
        var unsaid = release("v4.0")
        unsaid["draft"] = nil
        #expect(try AppUpdateFeed.offer(list([unsaid]), running: "3.2") == nil)
    }

    @Test func theRunningVersionAndOlderAreNotOffered() throws {
        #expect(try AppUpdateFeed.offer(list([release("v3.2"), release("v3.2.0"), release("v3.1")]), running: "3.2") == nil)
        #expect(try AppUpdateFeed.offer(list([]), running: "3.2") == nil)
    }

    @Test func aListThatCannotBeReadOrAVersionThatCannotBeComparedSaysSo() {
        #expect(throws: AppUpdateFeedError.unreadableList) { try AppUpdateFeed.offer(Data(#"{"message":"rate limit"}"#.utf8), running: "3.2") }
        #expect(throws: AppUpdateFeedError.noVersion("?")) { try AppUpdateFeed.offer(list([]), running: "?") }
    }

    @Test(arguments: ["http://github.com/example/hub", "https://example.com/release", "https://github.com.example.com/x",
                      "eider://install/https://example.com/a.ipa", "file:///etc/hosts"])
    func onlyAnHttpsGitHubPageIsOpened(_ page: String) throws {
        let offer = try #require(try AppUpdateFeed.offer(list([release("v4.0", page: page)]), running: "3.2"))
        #expect(offer.releasePage == nil)
    }

    @Test func notesOfTwoNewerReleasesAreNewestFirstWithTheirDates() throws {
        let offer = try #require(try AppUpdateFeed.offer(list([
            release("v3.3", body: "older", date: "2026-11-02T08:00:00Z"),
            release("v3.4", body: "newer", date: "2026-12-03T08:00:00Z"),
            release("v3.2", body: "installed already"),
        ]), running: "3.2"))
        #expect(offer.notes.releases.map(\.body) == ["newer", "older"])
        #expect(offer.notes.releases.first?.date == ISO8601DateFormatter().date(from: "2026-12-03T08:00:00Z"))
        #expect(!offer.notes.wasCut)
    }

    @Test func oneVersionListedTwiceHasOneSetOfNotes() throws {
        let offer = try #require(try AppUpdateFeed.offer(list([release("v3.3"), release("v3.3.0")]), running: "3.2"))
        #expect(offer.notes.releases.map(\.version) == ["3.3"])
    }

    @Test func theNotesAreCutAtTheLimitInScalarsWithoutSplittingOne() throws {
        // One character of two scalars (e and a combining accent) straddles the limit.
        let body = String(repeating: "a", count: AppReleaseNotes.limit - 1) + "e\u{301}tail"
        let offer = try #require(try AppUpdateFeed.offer(list([release("v3.4", body: body), release("v3.3", body: "lost")]), running: "3.2"))
        #expect(offer.notes.wasCut)
        #expect(offer.notes.releases.map(\.version) == ["3.4"])
        #expect(offer.notes.releases[0].body.unicodeScalars.count == AppReleaseNotes.limit)
        #expect(offer.notes.releases[0].body.unicodeScalars.last == "e")

        // Scalars outside the basic plane are two UTF-16 units each and must stay whole.
        let wide = String(repeating: "\u{1F600}", count: AppReleaseNotes.limit + 5)
        let cut = try #require(try AppUpdateFeed.offer(list([release("v3.3", body: wide)]), running: "3.2"))
        #expect(cut.notes.releases[0].body == String(repeating: "\u{1F600}", count: AppReleaseNotes.limit))
    }

    @Test func notesExactlyAtTheLimitAreNotCalledCut() throws {
        let body = String(repeating: "a", count: AppReleaseNotes.limit)
        let offer = try #require(try AppUpdateFeed.offer(list([release("v3.4", body: body), release("v3.3")]), running: "3.2"))
        #expect(!offer.notes.wasCut)
        #expect(offer.notes.releases.map(\.version) == ["3.4", "3.3"])
    }
}

@Suite("When GitHub may be asked")
struct AppUpdateScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

    private func due(automatic: Bool = true, answer: Date? = nil, failure: Date? = nil) -> Bool {
        AppUpdateSchedule.isDue(automatic: automatic, lastAnswer: answer, lastFailure: failure, now: now)
    }

    @Test func aFirstCheckIsDue() { #expect(due()) }

    @Test func anAnsweredCheckWaitsMoreThanADay() {
        #expect(!due(answer: ago(1)))
        #expect(!due(answer: ago(24)))
        #expect(due(answer: now.addingTimeInterval(-24 * 3600 - 1)))
    }

    @Test func aFailedCheckWaitsAnHour() {
        #expect(!due(failure: ago(0.5)))
        #expect(due(failure: ago(1)))
        #expect(!due(answer: ago(48), failure: ago(0.5)))
        #expect(due(answer: ago(48), failure: ago(2)))
        #expect(!due(answer: ago(2), failure: ago(2)), "an hour after a failure does not shorten the day after an answer")
    }

    @Test func aClockSetBackCountsAsDue() {
        #expect(due(answer: ago(-24 * 30)))
        #expect(due(failure: ago(-24 * 30)))
    }

    @Test func nothingIsDueWithTheSwitchOff() {
        #expect(!due(automatic: false))
        #expect(!due(automatic: false, answer: ago(1000)))
    }
}

@Suite("Whether an offer is put in front of the person")
struct AppUpdateOfferTests {
    private func offer(_ version: String) -> AppUpdateOffer {
        AppUpdateOffer(version: version, page: nil, notes: AppReleaseNotes(releases: [
            AppReleaseNote(version: version, date: nil, body: "new"), AppReleaseNote(version: "3.3", date: nil, body: "older"),
        ], wasCut: false))
    }

    private func shows(_ version: String, skipped: String? = nil, later: String? = nil, asked: Bool = false) -> Bool {
        offer(version).shows(running: "3.2", skipped: skipped, later: later, askedByPerson: asked)
    }

    @Test func skipHidesUntilANewerVersionAndAManualCheckStillShowsIt() {
        #expect(shows("3.4"))
        #expect(!shows("3.4", skipped: "3.4"))
        #expect(!shows("3.4", skipped: "3.4.0"))
        #expect(shows("3.5", skipped: "3.4"))
        #expect(shows("3.4", skipped: "3.4", asked: true))
    }

    @Test func laterHidesUntilANewerVersion() {
        #expect(!shows("3.4", later: "3.4"))
        #expect(!shows("3.4", later: "3.4", asked: true))
        #expect(shows("3.5", later: "3.4"))
    }

    @Test func aRememberedOfferGoesOnceTheAppHasCaughtUpAndLosesInstalledNotes() {
        #expect(offer("3.4").stillNewer(than: "3.4") == nil)
        #expect(offer("3.4").stillNewer(than: "3.5") == nil)
        #expect(offer("3.4").stillNewer(than: "?") == nil)
        #expect(offer("3.4").stillNewer(than: "3.3")?.notes.releases.map(\.version) == ["3.4"])
    }
}

@Suite("What is asked of GitHub and what Update opens")
struct AppUpdateRepositoryTests {
    @Test func theRequestCarriesNothingAboutThePerson() throws {
        let request = try #require(AppUpdateRepository("example/hub")).releasesRequest
        #expect(request.url?.absoluteString == "https://api.github.com/repos/example/hub/releases")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Hub")
        // Set so URLSession does not add the phone's own list of languages.
        #expect(request.value(forHTTPHeaderField: "Accept-Language") == "en")
        #expect(Set((request.allHTTPHeaderFields ?? [:]).keys) == ["User-Agent", "Accept-Language", "Accept"])
        #expect(!request.httpShouldHandleCookies)
        #expect(request.httpBody == nil)
    }

    @Test func eiderIsGivenThePublishedSource() throws {
        let repository = try #require(AppUpdateRepository("ayush5harma/hub"))
        #expect(repository.sourceURL.absoluteString == "https://ayush5harma.github.io/hub/apps.json")
        #expect(repository.eiderLink.absoluteString == "eider://source/https://ayush5harma.github.io/hub/apps.json")
        #expect(repository.eiderLink.scheme == AppUpdateRepository.eiderScheme)
    }

    @Test(arguments: ["", "hub", "a/b/c", "a/", "/b", "a b/c", "a/..", "../b", "a/b?x=1", "a/b#c", "a%2F/b"])
    func anythingButOwnerAndRepositoryIsRefused(_ text: String) {
        #expect(AppUpdateRepository(text) == nil)
    }

    @Test func theSwitchAndTheSkippedVersionAreBackedUpAndTheRestIsNot() {
        #expect(BackupInventory.classify(settingsKey: AppUpdateKeys.automatic) == .backedUp)
        #expect(BackupInventory.classify(settingsKey: AppUpdateKeys.skippedVersion) == .backedUp)
        for key in [AppUpdateKeys.lastAnswer, AppUpdateKeys.lastFailure, AppUpdateKeys.offer] {
            guard case .derived = BackupInventory.classify(settingsKey: key) else {
                Issue.record("\(key) must stay out of a backup on purpose")
                continue
            }
        }
        #expect(AppUpdateKeys.all.allSatisfy { $0.hasPrefix("hub.update.") })
    }
}
