import Foundation
import Security
#if !HUB_WIDGET
import HubCore
#endif

/// A small display-only projection. Never include account identifiers, credentials,
/// transactions, health samples or other raw records in this shared payload.
public struct HubSnapshot: Codable, Sendable {
    public static let currentVersion = 1
    public let version: Int
    public let generatedAt: Date
    public let home: Section
    public let finance: Section
    public let health: Section

    public init(generatedAt: Date = Date(), home: Section, finance: Section, health: Section) {
        version = Self.currentVersion
        self.generatedAt = generatedAt
        self.home = home
        self.finance = finance
        self.health = health
    }

    public struct Section: Codable, Sendable {
        public let headline: String
        public let detail: String
        /// A genuine measured completion fraction, or nil when unmeasured.
        public let progress: Double?
        public let progressLabel: String?
        public let metrics: [Metric]
        /// A human-readable date from the source; not the publication date above.
        public let sourceDate: String?
        public let evidence: String
        /// The next open money-roadmap event; set on the Finance section only. Absent in older snapshots.
        public let nextEvent: NextEvent?
        /// The next credit card payment due date (title is the card's nickname); Finance only. Optional,
        /// so a snapshot written by an older app still decodes and an older widget ignores it.
        public let cardDue: NextEvent?

        public init(headline: String, detail: String, progress: Double? = nil,
                    progressLabel: String? = nil, metrics: [Metric] = [],
                    sourceDate: String? = nil, evidence: String = "Unknown", nextEvent: NextEvent? = nil,
                    cardDue: NextEvent? = nil) {
            self.nextEvent = nextEvent
            self.cardDue = cardDue
            self.headline = headline
            self.detail = detail
            self.progress = progress
            self.progressLabel = progressLabel
            self.metrics = metrics
            self.sourceDate = sourceDate
            self.evidence = evidence
        }
    }

    public struct NextEvent: Codable, Sendable {
        public let title: String
        /// YYYY-MM-DD.
        public let date: String
        /// Rupees; nil when the plan has no amount, which the widget shows as no figure, never zero.
        public let amount: Double?
        /// "inflow", "outflow" or "neutral".
        public let direction: String
        /// True when the date is an estimate (a card's due date from its usual days, not a statement);
        /// nil in snapshots written before it existed.
        public let estimated: Bool?
        public init(title: String, date: String, amount: Double?, direction: String, estimated: Bool? = nil) {
            self.title = title; self.date = date; self.amount = amount; self.direction = direction; self.estimated = estimated
        }
    }

    public struct Metric: Codable, Sendable {
        public let label: String
        public let value: String
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    /// Daily check-ins follow the same calendar as the app. Republishing a
    /// summary never allows yesterday's "today" values to survive past midnight.
    public var expiresAt: Date {
        let calendar = HubCalendar.days
        let maximumAge = generatedAt.addingTimeInterval(86_400)
        let nextMidnight = calendar.date(byAdding: .day, value: 1,
                                         to: calendar.startOfDay(for: generatedAt)) ?? maximumAge
        return min(maximumAge, nextMidnight)
    }

    public func isStale(at date: Date = Date()) -> Bool {
        // A clock change must never make an invalid future snapshot appear fresh.
        generatedAt > date.addingTimeInterval(300) || date >= expiresAt
    }

    /// Strip daily values after expiry; only the app can publish a new day.
    public func healthForWidget(at date: Date) -> Section {
        guard isStale(at: date) else { return health }
        return Section(headline: "Open Hub to refresh today",
                       detail: "Today's check-ins need a new saved summary.",
                       progressLabel: "Previous snapshot",
                       sourceDate: health.sourceDate,
                       evidence: "Expired summary")
    }

    fileprivate func validate() throws {
        guard version == Self.currentVersion, generatedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw HubSnapshotError.invalidSnapshot
        }
        for section in [home, finance, health] {
            guard section.headline.count <= 160, section.detail.count <= 400,
                  section.metrics.count <= 4, section.evidence.count <= 100,
                  (section.sourceDate?.count ?? 0) <= 100,
                  (section.progressLabel?.count ?? 0) <= 100,
                  [section.nextEvent, section.cardDue].allSatisfy({ event in
                      event.map { $0.title.count <= 100 && $0.date.count <= 10 && $0.direction.count <= 10 && ($0.amount?.isFinite ?? true) } ?? true
                  }),
                  section.metrics.allSatisfy({ $0.label.count <= 80 && $0.value.count <= 100 }),
                  section.progress.map({ $0.isFinite && (0...1).contains($0) }) ?? true else {
                throw HubSnapshotError.invalidSnapshot
            }
        }
    }
}

public enum HubSnapshotError: LocalizedError {
    case keychain(OSStatus)
    case invalidSnapshot
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            "Widget sharing is unavailable (keychain \(status)). Open Hub to try again."
        case .invalidSnapshot: "The widget snapshot could not be read. Open Hub to refresh it."
        case .tooLarge: "The widget summary is too large to share."
        }
    }
}

/// Both targets must carry the same keychain-access-groups entitlement.
/// The app writes; the extension only calls read(). Sharing uses no App Group.
public enum HubSnapshotStore {
    private static var service: String { HubBuildConfig.keychainService("widget-snapshot") }
    private static let account = "dashboard"
    private static let maximumBytes = 32_768

    /// nil in a build with no shared group: there is then no widget, and nothing to share with it. Naming
    /// no group would file the summary in the app's own.
    private static var query: [String: Any]? {
        guard let group = HubBuildConfig.sharedKeychainGroup else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: group,
                kSecAttrSynchronizable as String: false]
    }

    public static func write(_ snapshot: HubSnapshot) throws {
        try snapshot.validate()
        let bytes = try JSONEncoder().encode(snapshot)
        guard bytes.count <= maximumBytes else { throw HubSnapshotError.tooLarge }
        guard let query else { return }
        let attributes: [String: Any] = [kSecValueData as String: bytes,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw HubSnapshotError.keychain(updated) }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw HubSnapshotError.keychain(added) }
    }

    public static func read() throws -> HubSnapshot? {
        guard var lookup = query else { return nil }
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw HubSnapshotError.keychain(status) }
        guard let bytes = result as? Data, bytes.count <= maximumBytes else {
            throw HubSnapshotError.invalidSnapshot
        }
        let snapshot = try JSONDecoder().decode(HubSnapshot.self, from: bytes)
        try snapshot.validate()
        return snapshot
    }
}
