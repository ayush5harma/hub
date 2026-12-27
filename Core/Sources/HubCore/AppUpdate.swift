import Foundation

// 2026-12-27: Hub looks for a newer public release when it is opened and offers it on Today. What is
// decided there lives here, with no network and no view. The rules are the ones the same author's Mac
// app follows, so the two behave alike.

/// A release version, "3.2" or "3.2.1", compared as numbers; a missing patch is 0.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 6, part.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        (major, minor, patch) = (numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0)
    }

    public var description: String { patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)" }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// One release's notes, as GitHub serves them: remote text, in Markdown.
public struct AppReleaseNote: Codable, Equatable, Sendable, Identifiable {
    public var version: String
    public var date: Date?
    public var body: String
    public var id: String { version }

    public init(version: String, date: Date?, body: String) {
        (self.version, self.date, self.body) = (version, date, body)
    }
}

/// The notes of every release newer than the running one, newest first, so someone who jumps two
/// versions reads both.
public struct AppReleaseNotes: Codable, Equatable, Sendable {
    /// Unicode scalars, not characters: stacked combining marks make one character of any length.
    public static let limit = 20_000
    public var releases: [AppReleaseNote]
    public var wasCut: Bool

    public init(releases: [AppReleaseNote], wasCut: Bool) {
        (self.releases, self.wasCut) = (releases, wasCut)
    }
}

/// A newer release as the last check found it, kept so the banner returns after a restart without a
/// new request.
public struct AppUpdateOffer: Codable, Equatable, Sendable, Identifiable {
    public var version: String
    /// The release's page as GitHub gave it. Open `releasePage`, never this.
    public var page: URL?
    public var notes: AppReleaseNotes
    public var id: String { version }

    public init(version: String, page: URL?, notes: AppReleaseNotes) {
        (self.version, self.page, self.notes) = (version, page, notes)
    }

    /// The page only when it is https on github.com. Checked where it is used, since the offer is also
    /// read back from settings.
    public var releasePage: URL? {
        guard let page, page.scheme?.lowercased() == "https", page.host()?.lowercased() == "github.com" else { return nil }
        return page
    }

    /// Whether to put the offer in front of the person. "Skip This Version" gives way to a newer version
    /// or to their own check; "Later" gives way only to a newer version or a cold start.
    public func shows(running: String, skipped: String?, later: String?, askedByPerson: Bool) -> Bool {
        guard let version = AppVersion(version), let running = AppVersion(running), version > running else { return false }
        if let later = later.flatMap({ AppVersion($0) }), version <= later { return false }
        if !askedByPerson, let skipped = skipped.flatMap({ AppVersion($0) }), version <= skipped { return false }
        return true
    }

    /// A remembered offer as it stands for the version now running: nil once that has caught up, and
    /// without the notes already installed.
    public func stillNewer(than running: String) -> AppUpdateOffer? {
        guard let running = AppVersion(running), let version = AppVersion(version), version > running else { return nil }
        var offer = self
        offer.notes.releases.removeAll { (AppVersion($0.version) ?? running) <= running }
        return offer
    }
}

public enum AppUpdateFeedError: LocalizedError, Equatable {
    case noVersion(String)
    case unreadableList

    public var errorDescription: String? {
        switch self {
        case .noVersion(let found): "This copy has no release version (\(found))."
        case .unreadableList: "GitHub's list of releases could not be read."
        }
    }
}

/// Reads GitHub's release list. Only stable releases count: the tag is exactly v<major>.<minor> or
/// v<major>.<minor>.<patch>, it says it is neither a draft nor a prerelease, and it carries an .ipa.
public enum AppUpdateFeed {
    private struct Release: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let html_url: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?
        let body: String?
        let published_at: String?
    }

    /// The newest release newer than `running`, with the notes of all of those, or nil when up to date.
    public static func offer(_ list: Data, running: String) throws -> AppUpdateOffer? {
        guard let current = AppVersion(running) else { throw AppUpdateFeedError.noVersion(running) }
        guard let releases = try? JSONDecoder().decode([Release].self, from: list) else { throw AppUpdateFeedError.unreadableList }
        var seen: Set<AppVersion> = []
        let newer = releases.compactMap { release -> (version: AppVersion, release: Release)? in
            guard release.draft == false, release.prerelease == false, release.tag_name.hasPrefix("v"),
                  let version = AppVersion(String(release.tag_name.dropFirst())), version > current,
                  release.assets?.contains(where: { $0.name.hasSuffix(".ipa") }) == true,
                  seen.insert(version).inserted else { return nil }
            return (version, release)
        }.sorted { $0.version > $1.version }
        guard let newest = newer.first else { return nil }
        return AppUpdateOffer(version: newest.version.description, page: newest.release.html_url.flatMap { URL(string: $0) },
                              notes: notes(newer))
    }

    private static func notes(_ newer: [(version: AppVersion, release: Release)]) -> AppReleaseNotes {
        var notes = AppReleaseNotes(releases: [], wasCut: false)
        var room = AppReleaseNotes.limit
        for (version, release) in newer {
            let body = (release.body ?? "").unicodeScalars
            guard room > 0 || body.isEmpty else {
                notes.wasCut = true
                break
            }
            if body.count > room { notes.wasCut = true }
            let kept = String(String.UnicodeScalarView(body.prefix(room)))
            room -= kept.unicodeScalars.count
            let date = release.published_at.flatMap { try? Date($0, strategy: .iso8601) }
            notes.releases.append(AppReleaseNote(version: version.description, date: date, body: kept))
        }
        return notes
    }
}

/// When Hub may ask GitHub by itself. Unauthenticated requests are limited to 60 an hour per address,
/// shared with everything else behind it, so: a day after an answer, an hour after a failure.
public enum AppUpdateSchedule {
    public static let interval: TimeInterval = 24 * 60 * 60
    public static let retryAfterFailure: TimeInterval = 60 * 60

    /// A time later than now means the clock was set back since; waiting for it to catch up could stop
    /// checks for months, so it counts as due.
    public static func isDue(automatic: Bool, lastAnswer: Date?, lastFailure: Date?, now: Date) -> Bool {
        guard automatic else { return false }
        let answered = lastAnswer.map { now.timeIntervalSince($0) }.map { $0 < 0 || $0 > interval } ?? true
        let failed = lastFailure.map { now.timeIntervalSince($0) }.map { $0 < 0 || $0 >= retryAfterFailure } ?? true
        return answered && failed
    }
}

/// The GitHub repository whose releases are offered, and everything that is made from its name.
public struct AppUpdateRepository: Equatable, Sendable {
    /// Declared in LSApplicationQueriesSchemes, or canOpenURL answers false for it.
    public static let eiderScheme = "eider"

    public let owner: String
    public let name: String

    public init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard parts.count == 2, parts.allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." && part.unicodeScalars.allSatisfy(allowed.contains)
        }) else { return nil }
        (owner, name) = (parts[0], parts[1])
    }

    /// The one request a check makes. Nothing in it identifies the person or the phone: a fixed
    /// User-Agent, no cookies, and a fixed language, since URLSession otherwise sends the phone's own.
    public var releasesRequest: URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/\(name)/releases")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Hub", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    /// The AltStore source this repository's Pages publishes (.github/workflows/pages.yml).
    public var sourceURL: URL { URL(string: "https://\(owner.lowercased()).github.io/\(name)/apps.json")! }

    /// Eider's link for adding a source (its DeepLink.parse, read 2026-12-27): it asks first, and a
    /// source already added is refreshed, after which its Updates page offers the new version.
    public var eiderLink: URL { URL(string: "\(Self.eiderScheme)://source/\(sourceURL.absoluteString)")! }
}

/// The settings keys of the update check; each is classified in BackupInventory.
public enum AppUpdateKeys {
    public static let automatic = "hub.update.automatic"
    public static let skippedVersion = "hub.update.skippedVersion"
    public static let lastAnswer = "hub.update.lastAnswer"
    public static let lastFailure = "hub.update.lastFailure"
    public static let offer = "hub.update.offer"
    public static let all = [automatic, skippedVersion, lastAnswer, lastFailure, offer]
}
