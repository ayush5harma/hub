import Foundation

// What the Investments page works out from the holdings, apart from its views so it is tested with
// `swift test`: the groups by how soon money can be had, their subtotals, how old the figures are, and
// changes made by hand.

/// How soon a holding can become cash, as the owner said. There is no "unknown" case: that is nil.
public enum HoldingAccess: String, Codable, CaseIterable, Sendable {
    case anytime, locked
}

public enum HoldingGroup: String, CaseIterable, Sendable {
    case anytime, locked, unsorted

    public var title: String {
        switch self {
        case .anytime: "Can sell any time"
        case .locked: "Locked or long term"
        case .unsorted: "Not sorted yet"
        }
    }
}

extension HoldingSnapshot {
    /// The source written when the owner types a figure.
    public static let ownerSource = "Entered by you"
    static let staleDays = 45

    public var group: HoldingGroup {
        switch access {
        case .anytime: .anytime
        case .locked: .locked
        case nil: .unsorted
        }
    }

    /// In two or three words: a paper, the owner, or an estimate.
    public var origin: String {
        if source == Self.ownerSource { return "entered by you" }
        return switch status {
        case .documentVerified, .providerSnapshot: "from a statement"
        case .reported: "as reported"
        case .scenario: "a rough figure"
        case .pending: "not confirmed"
        }
    }

    /// Older than 45 days, or with no date to tell.
    public func isStale(today: String) -> Bool {
        guard let now = HeldDay.number(today), let then = HeldDay.number(asOf) else { return true }
        return now - then > Self.staleDays
    }
}

public struct HoldingSection: Identifiable, Sendable {
    public let group: HoldingGroup
    /// Largest first.
    public let holdings: [HoldingSnapshot]
    public let total: Double
    public var id: String { group.rawValue }
}

public struct HoldingsSummary: Sendable {
    /// Only the groups that hold something, in the order they are shown.
    public let sections: [HoldingSection]
    /// Nil when there are no holdings.
    public let total: Double?
    /// The date of the oldest value counted; nil when none has a date.
    public let oldestAsOf: String?
    public let undatedCount: Int
    /// Dated and older than 45 days.
    public let oldCount: Int
    public let unsortedCount: Int

    public init(_ holdings: [HoldingSnapshot], today: String) {
        sections = HoldingGroup.allCases.compactMap { group in
            let members = holdings.filter { $0.group == group }.sorted { ($1.value, $0.name) < ($0.value, $1.name) }
            return members.isEmpty ? nil : HoldingSection(group: group, holdings: members, total: members.reduce(0) { $0 + $1.value })
        }
        total = holdings.isEmpty ? nil : holdings.reduce(0) { $0 + $1.value }
        let dated = holdings.filter { HeldDay.number($0.asOf) != nil }
        oldestAsOf = dated.map(\.asOf).min()
        undatedCount = holdings.count - dated.count
        oldCount = dated.filter { $0.isStale(today: today) }.count
        unsortedCount = holdings.filter { $0.access == nil }.count
    }
}

/// A holding in its sheet. A value the owner changes becomes his figure; sorting alone leaves its source.
public struct HoldingDraft: Equatable, Identifiable, Sendable {
    /// Nil for a new holding.
    public let holdingID: String?
    public var name: String
    public private(set) var value: Double?
    public private(set) var asOf: String
    public var access: HoldingAccess?
    public var availableOn: String
    public var plannedUse: String
    /// What was paid; nil is not known, which is not the same as nothing.
    public var invested: Double?
    public var note: String
    public private(set) var status: EvidenceStatus
    public private(set) var source: String
    private let originalValue: Double?
    private let originalAsOf: String
    private let originalStatus: EvidenceStatus
    private let originalSource: String
    private var dateChosen = false
    private var statusChosen = false
    private var sourceChosen = false

    public var id: String { holdingID ?? "new" }
    public var isNew: Bool { holdingID == nil }

    public init(today: String) {
        holdingID = nil; name = ""; value = nil; asOf = today; access = nil; availableOn = ""; plannedUse = ""
        invested = nil; note = ""; status = .reported; source = HoldingSnapshot.ownerSource
        originalValue = nil; originalAsOf = today; originalStatus = .reported; originalSource = HoldingSnapshot.ownerSource
    }

    public init(_ holding: HoldingSnapshot) {
        holdingID = holding.id; name = holding.name; value = holding.value; asOf = holding.asOf
        access = holding.access; availableOn = holding.availableOn ?? ""; plannedUse = holding.plannedUse ?? ""
        invested = holding.invested; note = holding.note; status = holding.status; source = holding.source
        originalValue = holding.value; originalAsOf = holding.asOf
        originalStatus = holding.status; originalSource = holding.source
    }

    /// A new figure is today's unless the owner picked its date: the old date would misdate it. The change
    /// shows in the sheet's date field before Save.
    public mutating func setValue(_ new: Double?, today: String) {
        value = new
        if !dateChosen { asOf = new == originalValue ? originalAsOf : today }
        refreshEvidence()
    }

    public mutating func setDate(_ day: String) {
        guard day != asOf else { return }
        asOf = day
        dateChosen = true
        refreshEvidence()
    }

    public mutating func setStatus(_ new: EvidenceStatus) {
        guard new != status else { return }
        status = new
        statusChosen = true
    }

    public mutating func setSource(_ new: String) {
        guard new != source else { return }
        source = new
        sourceChosen = true
    }

    /// A changed figure is the owner's word unless they say otherwise, and the sheet shows that before Save.
    private mutating func refreshEvidence() {
        if !statusChosen { status = figureChanged ? .reported : originalStatus }
        if !sourceChosen { source = figureChanged ? HoldingSnapshot.ownerSource : originalSource }
    }

    private var figureChanged: Bool { value != originalValue || asOf != originalAsOf }

    /// Why Save is off; nil once it can be saved.
    public var problem: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a name." }
        guard let value, value.isFinite, value >= 0, value <= 1e12 else { return "Enter the value." }
        if let invested, !(invested.isFinite && invested >= 0 && invested <= 1e12) { return "That invested amount is too large." }
        if figureChanged || isNew, HeldDay.number(asOf) == nil { return "Pick the date the value is from." }
        return nil
    }

    public func applied(to holdings: [HoldingSnapshot], newID: String = UUID().uuidString) -> [HoldingSnapshot] {
        guard problem == nil, let value else { return holdings }
        let use = plannedUse.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = holdings
        let index = holdingID.flatMap { id in holdings.firstIndex { $0.id == id } }
        var holding = index.map { holdings[$0] } ?? HoldingSnapshot(
            id: newID, name: name.trimmingCharacters(in: .whitespacesAndNewlines), value: value, asOf: asOf,
            status: status, source: source)
        // A holding removed while its sheet was open stays removed.
        if index == nil, !isNew { return holdings }
        holding.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if figureChanged {
            holding.value = value
            holding.asOf = asOf
        }
        holding.status = status
        holding.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        holding.invested = invested
        holding.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        holding.access = access
        holding.availableOn = access == .locked && !availableOn.isEmpty ? availableOn : nil
        holding.plannedUse = use.isEmpty ? nil : use
        if let index { next[index] = holding } else { next.append(holding) }
        return next
    }
}
