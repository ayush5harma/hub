import Foundation

/// Which calendars and lists Hub uses, as the plan sets it (`HubConnections`). Until 30 Dec 2026 three
/// names were written into the app, which made it one person's. Pure, so it is tested without EventKit.
public struct HubCalendarRules: Equatable, Sendable {
    /// Hub never writes to a calendar of one of these names.
    public let leftAlone: [String]
    /// The iCloud calendar new events go to; empty for the chosen calendar, else the device's default.
    public let eventCalendarName: String
    /// With no list chosen, a list is looked for by name ("Master Plan", then "Hub Health").
    public let reminderListByName: Bool

    public init(leftAlone: [String], eventCalendarName: String, reminderListByName: Bool) {
        self.leftAlone = leftAlone
        self.eventCalendarName = eventCalendarName
        self.reminderListByName = reminderListByName
    }

    /// What the app did before these were settings; a plan saved without them keeps doing it.
    public static let beforeSettings = HubCalendarRules(leftAlone: ["Family"], eventCalendarName: "Calendar",
                                                        reminderListByName: true)
    /// A new plan.
    public static let generic = HubCalendarRules(leftAlone: [], eventCalendarName: "", reminderListByName: false)

    /// The list Hub makes when it has none to use.
    public static let ownListTitle = "Hub Health"

    /// A calendar reduced to what the rules read.
    public struct Candidate: Equatable, Sendable {
        public let id: String
        public let title: String
        public let isICloud: Bool
        public let writable: Bool
        public init(id: String, title: String, isICloud: Bool, writable: Bool) {
            self.id = id; self.title = title; self.isICloud = isICloud; self.writable = writable
        }
    }

    /// A writable reminder list.
    public struct List: Equatable, Sendable {
        public let id: String
        public let title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    public struct Refusal: LocalizedError, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    // MARK: Calendars

    /// Titles are matched with outer spaces trimmed and case ignored; an empty name matches nothing.
    public static func sameName(_ title: String, _ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty
            && title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame
    }

    public func isLeftAlone(_ title: String) -> Bool { leftAlone.contains { Self.sameName(title, $0) } }

    /// What a picker lists and Hub may write to.
    public func destinations(_ calendars: [Candidate]) -> [Candidate] {
        calendars.filter { $0.writable && !isLeftAlone($0.title) }
    }

    /// Where Health blocks go. A chosen calendar is honoured while Hub may write to it (else an error says to
    /// choose again). With none chosen: the one iCloud calendar of the plan's name, or without a name the
    /// device's default. nil means the person has to choose; no other calendar stands in.
    public func destination(_ calendars: [Candidate], savedID: String, defaultID: String?) throws -> Candidate? {
        let allowed = destinations(calendars)
        if !savedID.isEmpty {
            if let saved = allowed.first(where: { $0.id == savedID }) { return saved }
            if let left = calendars.first(where: { $0.id == savedID && isLeftAlone($0.title) }) {
                let title = left.title.trimmingCharacters(in: .whitespacesAndNewlines)
                throw Refusal("Hub never writes to the \(title) calendar. Choose Automatic or another calendar.")
            }
            throw Refusal("The selected destination is missing or read only. Choose an available list or calendar before previewing.")
        }
        guard !eventCalendarName.isEmpty else { return allowed.first { $0.id == defaultID } }
        let named = named(allowed)
        if named.count > 1 {
            throw Refusal("Several iCloud calendars are named \(eventCalendarName). Choose the intended one in Connections.")
        }
        return named.first
    }

    /// Where a new event from Ask Hub or Siri goes. A plan with a calendar name uses that calendar whatever is
    /// chosen for Health blocks, as those plans always did; otherwise it is `destination`.
    public func newEventCalendar(_ calendars: [Candidate], savedID: String, defaultID: String?) throws -> Candidate {
        guard !eventCalendarName.isEmpty else {
            guard let found = try destination(calendars, savedID: savedID, defaultID: defaultID) else {
                throw Refusal("There is no default calendar Hub can write to. Choose a calendar for new events in Connections.")
            }
            return found
        }
        if isLeftAlone(eventCalendarName) {
            throw Refusal("“\(eventCalendarName)” is a calendar Hub was told to leave alone. Choose a calendar for new events in Connections.")
        }
        let named = named(destinations(calendars))
        switch named.count {
        case 1: return named[0]
        case 0: throw Refusal("Hub adds events only to your iCloud calendar named “\(eventCalendarName)”, and it was not found. Check Settings > Apps > Calendar > Accounts.")
        default: throw Refusal("Several iCloud calendars are named “\(eventCalendarName)”. Rename the extra one so Hub knows which to use.")
        }
    }

    private func named(_ calendars: [Candidate]) -> [Candidate] {
        calendars.filter { $0.isICloud && Self.sameName($0.title, eventCalendarName) }
    }

    // MARK: Reminder lists

    /// The list Hub uses, or nil when the caller has to fall back (Ask Hub to the default list, a preview to a
    /// new list of Hub's own). A chosen list is never replaced by another.
    public func reminderList(_ lists: [List], savedID: String, defaultID: String?) throws -> String? {
        if !savedID.isEmpty {
            guard lists.contains(where: { $0.id == savedID }) else {
                throw Refusal("The selected destination is missing or read only. Choose an available list or calendar before previewing.")
            }
            return savedID
        }
        if reminderListByName {
            let master = lists.filter { $0.title.localizedCaseInsensitiveContains("master plan") }
            if master.count == 1 { return master[0].id }
            if master.count > 1 { throw Refusal("Several Master Plan lists exist. Choose the intended list.") }
        } else if let usual = lists.first(where: { $0.id == defaultID }) {
            return usual.id
        }
        let owned = lists.filter { $0.title == Self.ownListTitle }
        if owned.count > 1 { throw Refusal("Several Hub Health destinations exist. Choose the intended one.") }
        return owned.first?.id
    }
}

extension HubConnections {
    /// A new plan's: every name setting written, so it is told apart from a plan saved before them.
    public static var forNewPlan: HubConnections {
        var connections = HubConnections()
        connections.calendarsLeftAlone = HubCalendarRules.generic.leftAlone
        connections.eventCalendarName = HubCalendarRules.generic.eventCalendarName
        connections.reminderListByName = HubCalendarRules.generic.reminderListByName
        return connections
    }

    /// An absent setting means the plan is from before it.
    public var calendarRules: HubCalendarRules {
        let before = HubCalendarRules.beforeSettings
        let follows = eventsFollowPick == true && !eventCalendarID.isEmpty
        return HubCalendarRules(leftAlone: calendarsLeftAlone ?? before.leftAlone,
                                eventCalendarName: follows ? "" : automaticEventCalendarName,
                                reminderListByName: reminderListByName ?? before.reminderListByName)
    }

    /// Where new events go with the picker on Automatic: the plan's name, empty for the default calendar.
    public var automaticEventCalendarName: String {
        (eventCalendarName ?? HubCalendarRules.beforeSettings.eventCalendarName).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The person's pick in Connections. A picked calendar takes every new event; "Automatic" ("") takes
    /// that back.
    public mutating func chooseEventCalendar(_ id: String) {
        eventCalendarID = id
        eventsFollowPick = id.isEmpty ? nil : true
    }

    public mutating func sendNewEventsToTheChosenCalendar() {
        if !eventCalendarID.isEmpty { eventsFollowPick = true }
    }

    /// Whether Ask Hub and Siri still add to the plan's named calendar while another is chosen for Health
    /// blocks. `chosenTitle` is nil until the calendars have been read.
    public func sendsNewEventsElsewhere(chosenTitle: String?) -> Bool {
        let name = calendarRules.eventCalendarName
        guard !name.isEmpty, !eventCalendarID.isEmpty, let chosenTitle else { return false }
        return !HubCalendarRules.sameName(chosenTitle, name)
    }

    public mutating func leaveAlone(_ name: String, _ leave: Bool) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var names = calendarRules.leftAlone
        if !leave { names.removeAll { HubCalendarRules.sameName($0, name) } }
        else if !names.contains(where: { HubCalendarRules.sameName($0, name) }) { names.append(name) }
        calendarsLeftAlone = names
    }
}

// MARK: - what an outside writer may not change

extension HubConnections {
    /// These records as they may take the place of `own` on a device. Where events and reminders go is chosen
    /// there: a restore, an imported profile or a reset must not redirect them, and can only add to what is left
    /// alone. `update`: an update to the device's own plan, which changes none of the settings; the calendar and
    /// list identifiers stay writable, as the 3.1 patch that cleared one needs.
    public func keepingDestinations(of own: HubConnections, update: Bool = false) -> HubConnections {
        var next = self
        next.eventCalendarName = own.eventCalendarName
        next.reminderListByName = own.reminderListByName
        next.eventsFollowPick = own.eventsFollowPick
        next.calendarsLeftAlone = own.calendarsLeftAlone
        guard !update else { return next }
        next.reminderListID = own.reminderListID
        next.eventCalendarID = own.eventCalendarID
        var left = own.calendarRules.leftAlone
        for name in calendarRules.leftAlone where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !left.contains(where: { HubCalendarRules.sameName($0, name) }) {
            left.append(name)
        }
        // Only a list the file added to is written, so an old plan stays one saved without the setting.
        if left != own.calendarRules.leftAlone { next.calendarsLeftAlone = left }
        return next
    }

    func sameDestinations(as other: HubConnections) -> Bool {
        reminderListID == other.reminderListID && eventCalendarID == other.eventCalendarID
            && calendarsLeftAlone == other.calendarsLeftAlone && eventCalendarName == other.eventCalendarName
            && reminderListByName == other.reminderListByName && eventsFollowPick == other.eventsFollowPick
    }

    /// The records in a saved plan's bytes, readable or not as a whole. What cannot be read counts as a plan
    /// from before the settings: it is somebody's plan, and the old rules leave more alone.
    public static func saved(in plan: Data) -> HubConnections {
        struct Saved: Decodable { var hubConnections: HubConnections? }
        return (try? JSONDecoder().decode(Saved.self, from: plan))?.hubConnections ?? HubConnections()
    }

    /// `keepingDestinations` on the raw records a restore works with, so what this build does not know in them
    /// survives. nil when nothing changes.
    static func keepingDestinations(of own: Any?, in records: [String: Any]) -> [String: Any]? {
        func read(_ value: Any) -> HubConnections? {
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? JSONDecoder().decode(HubConnections.self, from: data)
        }
        // Records that do not decode leave the plan unreadable, and an unreadable plan writes nothing.
        guard let theirs = read(records) else { return nil }
        let kept = theirs.keepingDestinations(of: own.flatMap(read) ?? HubConnections())
        guard !kept.sameDestinations(as: theirs) else { return nil }
        var next = records
        next["reminderListID"] = kept.reminderListID
        next["eventCalendarID"] = kept.eventCalendarID
        next["calendarsLeftAlone"] = kept.calendarsLeftAlone.map { $0 as Any }
        next["eventCalendarName"] = kept.eventCalendarName.map { $0 as Any }
        next["reminderListByName"] = kept.reminderListByName.map { $0 as Any }
        next["eventsFollowPick"] = kept.eventsFollowPick.map { $0 as Any }
        return next
    }

    /// In words, for the preview on a device with no choice of its own, which takes a file's.
    public var destinationSentences: [String] {
        let rules = calendarRules
        var lines: [String] = []
        if !rules.eventCalendarName.isEmpty { lines.append("New events go to the calendar named \(rules.eventCalendarName).") }
        if rules.reminderListByName { lines.append("Reminders go to the list found by name.") }
        return lines
    }
}

extension PlanData {
    /// A plan with no connections at all is one saved before the settings: Ask Hub added events without them.
    public var calendarRules: HubCalendarRules { (hubConnections ?? HubConnections()).calendarRules }
}
