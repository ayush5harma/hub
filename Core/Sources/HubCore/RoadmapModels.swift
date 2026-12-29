import Foundation

/// A month-by-month money plan: what comes in, what goes out, and the cash low point.
/// Amounts are INR rupees as Double, the same representation as PaymentMilestone.grossAmount,
/// and are never negative: the direction says whether money enters or leaves.
/// Every enum decodes unknown strings to a safe fallback so a newer plan never fails to load.
public struct FinanceRoadmap: Codable, Equatable, Sendable {
    public var asOf: String
    public var title: String
    public var openingBalance: RoadmapBalance?
    public var reserveFloor: Double?
    public var reserveNote: String?
    public var assumptions: [RoadmapAssumption]
    public var events: [RoadmapEvent] { didSet { forgetReturnedDeletions() } }
    /// Ids of lines deleted on a phone, so their reminders can be completed (`retiredReminder`). Kept
    /// because the Reminders app would otherwise keep a deleted line's alert going, and "no such line here"
    /// cannot tell it from a line only another device on the same list has.
    public var deletedEventIDs: [String]?

    public init(asOf: String = "", title: String = "Money roadmap", openingBalance: RoadmapBalance? = nil,
                reserveFloor: Double? = nil, reserveNote: String? = nil,
                assumptions: [RoadmapAssumption] = [], events: [RoadmapEvent] = [], deletedEventIDs: [String]? = nil) {
        self.asOf = asOf; self.title = title; self.openingBalance = openingBalance
        self.reserveFloor = reserveFloor; self.reserveNote = reserveNote
        self.assumptions = assumptions; self.events = events; self.deletedEventIDs = deletedEventIDs
        forgetReturnedDeletions()
    }

    /// A line that is here again, put back by a plan update or an import, is no longer a deleted one.
    private mutating func forgetReturnedDeletions() {
        guard let deleted = deletedEventIDs else { return }
        let here = Set(events.map(\.id))
        let gone = deleted.filter { !here.contains($0) }
        if gone.count != deleted.count { deletedEventIDs = gone.isEmpty ? nil : gone }
    }

    private enum CodingKeys: String, CodingKey {
        case asOf, title, openingBalance, reserveFloor, reserveNote, assumptions, events, deletedEventIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        asOf = try c.decodeIfPresent(String.self, forKey: .asOf) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Money roadmap"
        openingBalance = try c.decodeIfPresent(RoadmapBalance.self, forKey: .openingBalance)
        reserveFloor = try c.decodeIfPresent(Double.self, forKey: .reserveFloor)
        reserveNote = try c.decodeIfPresent(String.self, forKey: .reserveNote)
        assumptions = try c.decodeIfPresent([RoadmapAssumption].self, forKey: .assumptions) ?? []
        events = try c.decodeIfPresent([RoadmapEvent].self, forKey: .events) ?? []
        deletedEventIDs = try c.decodeIfPresent([String].self, forKey: .deletedEventIDs)
        forgetReturnedDeletions()
    }
}

public struct RoadmapBalance: Codable, Equatable, Sendable {
    public var amount: Double
    public var asOf: String
    public var source: String
    public init(amount: Double, asOf: String, source: String = "") {
        self.amount = amount; self.asOf = asOf; self.source = source
    }
}

public enum RoadmapAssumptionStatus: String, Codable, Equatable, Sendable {
    case confirmed, toConfirm
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .toConfirm
    }
}

public struct RoadmapAssumption: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var status: RoadmapAssumptionStatus
    public var source: String?
    /// A few words for the collapsed list; without one the text's opening stands in.
    public var title: String?
    public init(id: String, text: String, status: RoadmapAssumptionStatus = .toConfirm, source: String? = nil, title: String? = nil) {
        self.id = id; self.text = text; self.status = status; self.source = source; self.title = title
    }
}

public enum RoadmapKind: String, Codable, Equatable, CaseIterable, Sendable {
    case salary, emi, construction, tax, insurance, investment, bill, transfer, milestone, deadline, review
    /// Extra money paid against the home loan's principal; the loan payoff (LoanPlan) reads these.
    case prepayment
    /// Fallback for a kind this build does not know.
    case other
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .other
    }
}

public enum RoadmapDirection: String, Codable, Equatable, Sendable {
    case inflow, outflow, neutral
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .neutral
    }
}

public enum RoadmapStatus: String, Codable, Equatable, Sendable {
    case planned, toConfirm, done, skipped
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .toConfirm
    }
    /// Still ahead of the owner: not done and not dropped.
    public var isOpen: Bool { self == .planned || self == .toConfirm }
}

/// What makes an event something the owner has to do. An event without one is only a money line.
public struct RoadmapAction: Codable, Equatable, Sendable {
    /// What it saves or protects, in a sentence or two.
    public var why: String
    /// How to do it, in order.
    public var steps: [String]
    /// An https page or a hub:// screen.
    public var link: String?

    public init(why: String = "", steps: [String] = [], link: String? = nil) {
        self.why = why; self.steps = steps; self.link = link
    }

    private enum CodingKeys: String, CodingKey { case why, steps, link }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        link = try c.decodeIfPresent(String.self, forKey: .link)
    }

    /// The link when Hub will open it. Anything else stays text in the plan, so a mistyped link never
    /// makes a plan unreadable.
    public var url: URL? {
        guard let link = link?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: link),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "hub", url.host != nil else { return nil }
        return url
    }
}

/// A record's to-do that a roadmap line stands for (RoadmapEvent.covers): a TodoRef as a saved plan spells it.
/// `kind` stays the written word rather than OverdueKind, which has no fallback case: a kind a newer build
/// writes, or a typo in a hand-written profile, must match nothing, not make the plan unreadable or be
/// rewritten on the next save.
public struct RoadmapCover: Codable, Equatable, Sendable {
    /// An OverdueKind's raw value.
    public var kind: String
    public var sourceID: String

    public init(kind: String, sourceID: String) {
        self.kind = kind; self.sourceID = sourceID
    }

    public init(kind: OverdueKind, sourceID: String) {
        self.init(kind: kind.rawValue, sourceID: sourceID)
    }

    private enum CodingKeys: String, CodingKey { case kind, sourceID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID) ?? ""
    }
}

public struct RoadmapEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var date: String
    public var time: String?
    public var title: String
    public var kind: RoadmapKind
    public var direction: RoadmapDirection
    public var amount: Double?
    public var status: RoadmapStatus
    public var source: String?
    public var note: String?
    public var remind: Bool
    public var action: RoadmapAction?
    /// The to-dos this line is the owner's plan for. While it is open they are not listed on their own.
    public var covers: [RoadmapCover]?

    public init(id: String, date: String, time: String? = nil, title: String, kind: RoadmapKind = .other,
                direction: RoadmapDirection = .neutral, amount: Double? = nil, status: RoadmapStatus = .planned,
                source: String? = nil, note: String? = nil, remind: Bool = false, action: RoadmapAction? = nil,
                covers: [RoadmapCover]? = nil) {
        self.id = id; self.date = date; self.time = time; self.title = title; self.kind = kind
        self.direction = direction; self.amount = amount; self.status = status
        self.source = source; self.note = note; self.remind = remind; self.action = action
        self.covers = covers
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, time, title, kind, direction, amount, status, source, note, remind, action, covers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        date = try c.decode(String.self, forKey: .date)
        time = try c.decodeIfPresent(String.self, forKey: .time)
        title = try c.decode(String.self, forKey: .title)
        kind = try c.decodeIfPresent(RoadmapKind.self, forKey: .kind) ?? .other
        // No direction reads as no money movement, for every kind, as it always has: reading a part
        // payment as money out here lowered the bank forecast of a plan that never said so.
        direction = try c.decodeIfPresent(RoadmapDirection.self, forKey: .direction) ?? .neutral
        amount = try c.decodeIfPresent(Double.self, forKey: .amount)
        status = try c.decodeIfPresent(RoadmapStatus.self, forKey: .status) ?? .toConfirm
        source = try c.decodeIfPresent(String.self, forKey: .source)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        remind = try c.decodeIfPresent(Bool.self, forKey: .remind) ?? false
        action = try c.decodeIfPresent(RoadmapAction.self, forKey: .action)
        covers = try c.decodeIfPresent([RoadmapCover].self, forKey: .covers)
    }
}

/// A patch group from the bundled seed, applied once to the plan saved on the phone.
public struct PlanPatchGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var summary: String
    public var ops: [PlanPatchOp]
    public init(id: String, summary: String, ops: [PlanPatchOp]) {
        self.id = id; self.summary = summary; self.ops = ops
    }
}

/// One RFC 6902 operation. Only test, replace, add and remove are understood.
public struct PlanPatchOp: Codable, Equatable, Sendable {
    public var op: String
    public var path: String
    public var value: JSONValue?
    public init(op: String, path: String, value: JSONValue? = nil) {
        self.op = op; self.path = path; self.value = value
    }

    private enum CodingKeys: String, CodingKey { case op, path, value }

    /// An explicit `"value": null` is kept as `.null`; only an absent key is nil (RFC 6902).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        op = try c.decode(String.self, forKey: .op)
        path = try c.decode(String.self, forKey: .path)
        value = c.contains(.value) ? try c.decode(JSONValue.self, forKey: .value) : nil
    }
}

public enum PatchResult: String, Codable, Equatable, Sendable {
    case applied, skipped
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .skipped
    }
}

/// The phone's record that a group has been decided, so it never runs again.
public struct AppliedPatch: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var result: PatchResult
    public var date: String
    public init(id: String, result: PatchResult, date: String) {
        self.id = id; self.result = result; self.date = date
    }
}

/// A JSON tree, so patch values and pointers can be handled without knowing the plan's types.
public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}
