import Foundation
import Observation
import UIKit
import HubCore

/// The check for a newer release and what it found. Shared, so the banner on Today and the rows in
/// Settings show the same thing. The rules are in HubCore (AppUpdate.swift); the settings keys are
/// classified in BackupInventory.
///
/// "Later" is held here in memory on purpose: this object lives as long as the process, so going to the
/// background and coming back does not bring the banner back. Only a cold start does.
@MainActor @Observable
final class AppUpdateModel {
    static let shared = AppUpdateModel(source: .current)

    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)

    /// Everything the check asks of the world; tests replace every part.
    struct Source {
        var repository: AppUpdateRepository?
        /// The version this copy is.
        var running: String
        var defaults: UserDefaults
        var fetch: Fetch
        /// Opens a link and says whether anything took it.
        var open: @MainActor (URL) async -> Bool
        /// False in a test launch, where nothing may be asked by itself.
        var automaticAllowed = true
        /// Whether "Update" may hand over to Eider. False in a build that carries its owner's own plan:
        /// that copy was made on their Mac under their own bundle id, so the published source would
        /// install a second, empty Hub beside it. They rebuild instead, and are shown the release page.
        var installsFromSource = true

        @MainActor static var current: Source {
            var source = Source(
                repository: HubBuildConfig.updateRepository.flatMap { AppUpdateRepository($0) },
                running: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
                defaults: .standard, fetch: AppUpdateModel.network,
                open: { await UIApplication.shared.open($0) },
                installsFromSource: Bundle.main.url(forResource: "PersonalPlan", withExtension: "json") == nil)
            #if DEBUG
            AppUpdateStub.apply(to: &source)
            #endif
            return source
        }
    }

    enum Status: Equatable {
        case notChecked, checking, upToDate
        case available(String)
        case skipped(String)
        case failed(String)
    }

    private struct Refused: LocalizedError {
        let status: Int
        var errorDescription: String? { "GitHub answered \(status). Try again later." }
    }

    @ObservationIgnored private let source: Source
    private(set) var automatic = true
    /// The newest release found, shown or not.
    private(set) var offer: AppUpdateOffer?
    private var skipped: String?
    private var putOff: String?
    private var askedByPerson = false
    private var answered = false
    private var checking = false
    /// Why the last check by hand failed. An automatic check never sets it.
    private var failure: String?
    @ObservationIgnored private var checkingByItself = false
    /// Answers a person has had, so an automatic check that returns late does not overwrite one.
    @ObservationIgnored private var answersByHand = 0

    init(source: Source) {
        self.source = source
        offer = source.defaults.data(forKey: AppUpdateKeys.offer)
            .flatMap { try? JSONDecoder().decode(AppUpdateOffer.self, from: $0) }?
            .stillNewer(than: source.running)
        answered = source.defaults.object(forKey: AppUpdateKeys.lastAnswer) != nil
        reload()
    }

    /// The switch and the skipped version, again: a restored backup writes them under this object.
    func reload() {
        automatic = source.defaults.object(forKey: AppUpdateKeys.automatic) as? Bool ?? true
        skipped = source.defaults.string(forKey: AppUpdateKeys.skippedVersion)
    }

    var isEnabled: Bool { source.repository != nil }
    var runningVersion: String { source.running }

    /// The offer for the top of Today.
    var banner: AppUpdateOffer? { isEnabled ? shown(later: putOff) : nil }
    /// The offer for Settings, which "Later" does not hide: it is about the banner.
    var listed: AppUpdateOffer? { isEnabled ? shown(later: nil) : nil }

    private func shown(later: String?) -> AppUpdateOffer? {
        guard let offer, offer.shows(running: source.running, skipped: skipped, later: later,
                                     askedByPerson: askedByPerson) else { return nil }
        return offer
    }

    var status: Status {
        if checking { return .checking }
        if let failure { return .failed(failure) }
        if let offer { return listed == nil ? .skipped(offer.version) : .available(offer.version) }
        return answered ? .upToDate : .notChecked
    }

    func setAutomatic(_ on: Bool) {
        automatic = on
        source.defaults.set(on, forKey: AppUpdateKeys.automatic)
    }

    func later() { putOff = offer?.version }

    /// Skips the version the person was looking at: a check may have found a newer one since the sheet
    /// opened, and that one they have not seen.
    func skip(_ version: String) {
        skipped = version
        source.defaults.set(version, forKey: AppUpdateKeys.skippedVersion)
        askedByPerson = false
    }

    /// The check a person asks for: it says what it found, or why it could not, and it never moves the
    /// automatic check's times.
    func check() async {
        guard let repository = source.repository, !checking else { return }
        checking = true
        failure = nil
        defer { checking = false }
        do {
            keep(try await ask(repository))
            answersByHand += 1
            askedByPerson = true
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The automatic check, when the app opens or comes to the front: only when one is due, and silent
    /// when it fails.
    func checkIfDue(now: Date = Date()) async {
        let defaults = source.defaults
        guard let repository = source.repository, source.automaticAllowed, !checking, !checkingByItself,
              AppVersion(source.running) != nil,
              AppUpdateSchedule.isDue(automatic: automatic,
                                      lastAnswer: defaults.object(forKey: AppUpdateKeys.lastAnswer) as? Date,
                                      lastFailure: defaults.object(forKey: AppUpdateKeys.lastFailure) as? Date,
                                      now: now) else { return }
        checkingByItself = true
        defer { checkingByItself = false }
        let before = answersByHand
        do {
            let found = try await ask(repository)
            defaults.set(now, forKey: AppUpdateKeys.lastAnswer)
            defaults.removeObject(forKey: AppUpdateKeys.lastFailure)
            guard before == answersByHand else { return }
            keep(found)
            failure = nil
        } catch {
            defaults.set(now, forKey: AppUpdateKeys.lastFailure)
        }
    }

    private func ask(_ repository: AppUpdateRepository) async throws -> AppUpdateOffer? {
        let (data, status) = try await source.fetch(repository.releasesRequest)
        guard status == 200 else { throw Refused(status: status) }
        return try AppUpdateFeed.offer(data, running: source.running)
    }

    private func keep(_ found: AppUpdateOffer?) {
        offer = found
        answered = true
        if let found, let data = try? JSONEncoder().encode(found) {
            source.defaults.set(data, forKey: AppUpdateKeys.offer)
        } else {
            source.defaults.removeObject(forKey: AppUpdateKeys.offer)
        }
    }

    /// "Update". An iPhone app cannot install itself, so: Eider where it takes the link, else the
    /// release's page. Tried rather than asked first, since canOpenURL is deprecated in iOS 27.
    func update() async {
        if source.installsFromSource, let link = source.repository?.eiderLink, await source.open(link) { return }
        if let page = offer?.releasePage { _ = await source.open(page) }
    }

    /// One request, on a session that keeps no cookies and no cache.
    private static let network: Fetch = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
