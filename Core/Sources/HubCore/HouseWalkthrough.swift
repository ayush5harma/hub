import Foundation

// The phone walkthrough video of the house, with room chapters and what it shows. The video file
// itself is never part of the plan: only its plain name is, looked up on the device (the app's own
// Media folder first, then the app bundle). Everything here is optional so a plan saved before it
// existed decodes unchanged and re-encodes without the keys.

/// One chapter of the walkthrough: where a room starts and what the video shows in it.
public struct WalkthroughRoom: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// Seconds into the video where the room begins.
    public var startSeconds: Int
    /// Things seen in the room.
    public var present: [String]
    /// Things looked for and not seen.
    public var missing: [String]
    /// Move-in items that belong to this room. An id with no item (deleted since) is allowed;
    /// readers skip it.
    public var itemIDs: [String]

    public init(id: String, name: String, startSeconds: Int, present: [String] = [], missing: [String] = [],
                itemIDs: [String] = []) {
        self.id = id; self.name = name; self.startSeconds = startSeconds
        self.present = present; self.missing = missing; self.itemIDs = itemIDs
    }

    private enum CodingKeys: String, CodingKey { case id, name, startSeconds, present, missing, itemIDs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.value(.name, or: "")
        startSeconds = try c.value(.startSeconds, or: 0)
        present = try c.value(.present, or: [])
        missing = try c.value(.missing, or: [])
        itemIDs = try c.value(.itemIDs, or: [])
    }
}

public struct HouseWalkthrough: Codable, Equatable, Sendable {
    public static let maxRooms = 40
    public static let maxListEntries = 30
    public static let entryLimit = 160
    public static let nameLimit = 120
    public static let noteLimit = 600
    public static let fileLimit = 120
    public static let videoExtensions = ["mp4", "mov", "m4v"]

    /// A plain file name, as found under Application Support/Hub/Media or in the app bundle.
    public var file: String
    /// The day it was recorded, YYYY-MM-DD.
    public var recordedOn: String
    public var note: String?
    public var rooms: [WalkthroughRoom]

    public init(file: String, recordedOn: String, note: String? = nil, rooms: [WalkthroughRoom] = []) {
        self.file = file; self.recordedOn = recordedOn; self.note = note; self.rooms = rooms
    }

    private enum CodingKeys: String, CodingKey { case file, recordedOn, note, rooms }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        file = try c.value(.file, or: "")
        recordedOn = try c.value(.recordedOn, or: "")
        note = try c.decodeIfPresent(String.self, forKey: .note)
        rooms = try c.value(.rooms, or: [])
    }

    /// True for a name the app may look up: one path component, not hidden, ending .mp4, .mov or
    /// .m4v, at most `fileLimit` characters. A name with a slash could reach outside the folders.
    public static func isValidFile(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == name, !name.isEmpty, name.count <= fileLimit, !name.contains("/"), !name.contains("\\"),
              !name.hasPrefix(".") else { return false }
        let lower = name.lowercased()
        return videoExtensions.contains { lower.hasSuffix("." + $0) }
    }

    /// The room being shown at `seconds`: the last one that has started. nil before the first.
    public func room(at seconds: Int) -> WalkthroughRoom? {
        rooms.last { $0.startSeconds <= seconds }
    }

    public func room(_ id: String) -> WalkthroughRoom? { rooms.first { $0.id == id } }

    // MARK: Time

    /// "m:ss", minutes not capped ("75:03"); a negative time reads 0:00.
    public static func clock(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        return "\(total / 60):" + (total % 60 < 10 ? "0" : "") + "\(total % 60)"
    }

    /// The same time as VoiceOver should say it: "1 minute 12 seconds". "1:12" is read as a ratio.
    public static func spokenClock(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let minutes = total / 60, rest = total % 60
        func part(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
        if minutes == 0 { return part(rest, "second") }
        return rest == 0 ? part(minutes, "minute") : part(minutes, "minute") + " " + part(rest, "second")
    }
}

extension MoveInPlan {
    /// The rooms an item belongs to, in video order.
    public func rooms(forItem itemID: String) -> [WalkthroughRoom] {
        walkthrough?.rooms.filter { $0.itemIDs.contains(itemID) } ?? []
    }

    /// The room's items, in the room's own order. An id with no item is skipped.
    public func items(inRoom roomID: String) -> [MoveInItem] {
        guard let room = walkthrough?.room(roomID) else { return [] }
        return room.itemIDs.compactMap { item($0) }
    }

    /// Points the walkthrough at another video, keeping its rooms and notes. With none yet, one is
    /// made with no rooms, recorded on `recordedOn`. A name `isValidFile` refuses changes nothing.
    public func replacingWalkthroughFile(_ file: String, recordedOn: String) -> MoveInPlan {
        guard HouseWalkthrough.isValidFile(file) else { return self }
        var copy = self
        if var current = copy.walkthrough {
            current.file = file
            current.recordedOn = recordedOn
            copy.walkthrough = current
        } else {
            copy.walkthrough = HouseWalkthrough(file: file, recordedOn: recordedOn)
        }
        return copy
    }
}
