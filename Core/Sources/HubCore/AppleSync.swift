import Foundation

/// Keeping the reminders and events Hub has linked in step with the plan, both ways. What is stored is
/// only what a three-way comparison needs: what Hub and Apple's apps last agreed on. Which way a
/// difference goes is decided in LinkedSync.swift.
public struct AppleSync: Codable, Equatable, Sendable {
    /// The switch in Connections; nil, as in every plan saved before it, is on.
    public var automatic: Bool?
    /// One entry per linked reminder or event, keyed by `LinkedKey.raw`.
    public var items: [String: LinkedState]?
    /// The one-time yes to writing without a preview, given on this device after its list of waiting edits
    /// was shown. Nothing Hub did not agree to here counts: see `PlanData.keepingSharing`.
    public var agreed: Bool?

    public var isAutomatic: Bool { automatic ?? true }

    /// What a pass may do: nothing, take changes in and list what it would write, or both.
    public enum Mode: Equatable, Sendable { case off, ask, on }
    public var mode: Mode { !isAutomatic ? .off : agreed == true ? .on : .ask }

    /// What this device keeps of its own when content from outside takes the plan's place: the switch and the
    /// yes are chosen here, so no file or update brings them. `linksStand` for an edit of this same plan, whose
    /// agreed values still say what changed. A file's do not: without them a difference is only shown, never
    /// written or taken in.
    static func kept(_ own: AppleSync?, linksStand: Bool) -> AppleSync? {
        let result = AppleSync(automatic: own?.automatic, agreed: own?.agreed, items: linksStand ? own?.items : nil)
        return result == AppleSync() ? nil : result
    }

    public init(automatic: Bool? = nil, agreed: Bool? = nil, items: [String: LinkedState]? = nil) {
        self.automatic = automatic; self.agreed = agreed; self.items = items
    }

    /// A title typed in another app is data: no control or invisible characters, one line, 200 at most.
    public static func cleanTitle(_ text: String) -> String? {
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
            scalar.properties.generalCategory == .control || scalar.properties.isWhitespace ? " " : scalar
        }.filter { $0.properties.generalCategory != .format || $0 == "\u{200C}" || $0 == "\u{200D}" }))
        let line = visible.split(separator: " ").joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(200))
    }
}

/// What Hub last knew about one linked reminder or event.
public struct LinkedState: Codable, Equatable, Sendable {
    /// The identifier it was seen under. A routine's is its sprint cycle, since a series gets a new
    /// identifier whenever it is split.
    public var link: String?
    /// The sprint a checkpoint's day was counted from. After a new start the whole batch waits for Apply.
    public var base: String?
    /// The date both sides last agreed on: "yyyy-MM-dd HH:mm", "yyyy-MM-dd", or "HH:mm" for a routine.
    public var when: String?
    public var done: Bool?
    public var title: String?
    /// The last date and title taken in from Apple's app.
    public var change: LinkedChange?
    public var retitle: LinkedChange?
    /// Why nothing is being changed: both sides differ and Hub does not choose.
    public var check: String?
    /// The day Hub found it deleted in Apple's app. It is never made again without a tap.
    public var removed: String?
    /// The plan's values after an Undo. While they stand, Hub does not write them out on its own.
    public var held: String?
    /// The instant the reminder or event stood at when last agreed (ISO 8601), so that the phone changing
    /// time zone is not read as the item being moved. nil for a date with no time or a floating one.
    public var at: String?
    /// The identifier of the list or calendar it was last seen in.
    public var place: String?
    /// A money line's status while it was last open, for an untick to put back.
    public var was: String?
    /// A tick taken in from Reminders.
    public var tick: LinkedChange?
    /// Why a date changed in Hub was not written by itself. It holds nothing up: a preview offers the change.
    public var unsent: String?
    /// What Hub's own last write replaced, until a read shows something newer.
    public var last: LinkedWrite?
    /// How many other items its list or calendar returned when it was last seen.
    public var others: Int?

    public init(link: String? = nil, base: String? = nil, when: String? = nil, done: Bool? = nil, title: String? = nil,
                change: LinkedChange? = nil, retitle: LinkedChange? = nil, check: String? = nil, removed: String? = nil,
                held: String? = nil, at: String? = nil, place: String? = nil, was: String? = nil,
                tick: LinkedChange? = nil, unsent: String? = nil, last: LinkedWrite? = nil, others: Int? = nil) {
        self.link = link; self.base = base; self.when = when; self.done = done; self.title = title
        self.change = change; self.retitle = retitle; self.check = check; self.removed = removed; self.held = held
        self.at = at; self.place = place; self.was = was; self.tick = tick
        self.unsent = unsent; self.last = last; self.others = others
    }
}

/// The values one reminder or event had before Hub wrote to it. A read that still shows one of them may simply
/// not have caught up with the write, so it is not believed without proof that the item changed afterwards.
public struct LinkedWrite: Codable, Equatable, Sendable {
    /// The instant Hub wrote (ISO 8601).
    public var at: String?
    public var when: String?
    public var done: Bool?
    public var title: String?
    public init(at: String? = nil, when: String? = nil, done: Bool? = nil, title: String? = nil) {
        self.at = at; self.when = when; self.done = done; self.title = title
    }
}

/// A date or a title Hub took from Reminders or Calendar, and what the plan held before.
public struct LinkedChange: Codable, Equatable, Sendable {
    /// The day it was taken in.
    public var on: String
    /// The values as they are shown: two dates, or two titles.
    public var from: String
    public var to: String
    /// The plan's stored values before, for Undo.
    public var previousDate: String?
    public var previousTime: String?
    public var seen: Bool?

    public init(on: String, from: String, to: String, previousDate: String? = nil, previousTime: String? = nil,
                seen: Bool? = nil) {
        self.on = on; self.from = from; self.to = to
        self.previousDate = previousDate; self.previousTime = previousTime; self.seen = seen
    }

    /// A key missing from a file must not stop the whole plan loading.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        on = try values.decodeIfPresent(String.self, forKey: .on) ?? ""
        from = try values.decodeIfPresent(String.self, forKey: .from) ?? ""
        to = try values.decodeIfPresent(String.self, forKey: .to) ?? ""
        previousDate = try values.decodeIfPresent(String.self, forKey: .previousDate)
        previousTime = try values.decodeIfPresent(String.self, forKey: .previousTime)
        seen = try values.decodeIfPresent(Bool.self, forKey: .seen)
    }

    private enum CodingKeys: String, CodingKey { case on, from, to, previousDate, previousTime, seen }
}

public enum LinkedApp: String, Sendable, CaseIterable {
    case reminders = "reminder", calendar
    public var name: String { self == .reminders ? "Reminders" : "Calendar" }
}

public enum LinkedKind: String, Sendable { case checkpoint, routine, roadmap, todo }

/// A thing in the plan that can have a reminder or an event.
public struct LinkedItem: Hashable, Sendable {
    public var kind: LinkedKind
    public var id: String
    public init(_ kind: LinkedKind, _ id: String) { self.kind = kind; self.id = id }
}

public struct LinkedKey: Hashable, Sendable {
    public var app: LinkedApp
    public var item: LinkedItem
    public init(_ app: LinkedApp, _ item: LinkedItem) { self.app = app; self.item = item }
    public init(_ app: LinkedApp, _ kind: LinkedKind, _ id: String) { self.init(app, LinkedItem(kind, id)) }
    public var raw: String { "\(app.rawValue)/\(item.kind.rawValue)/\(item.id)" }
    public init?(raw: String) {
        let parts = raw.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let app = LinkedApp(rawValue: parts[0]), let kind = LinkedKind(rawValue: parts[1]),
              !parts[2].isEmpty else { return nil }
        self.init(app, kind, parts[2])
    }
}

/// A day and a time as the plan writes them. A routine has a time and no day; an all-day reminder and a
/// to-do have a day and no time.
public struct LinkedMoment: Equatable, Sendable {
    public var day: String
    public var time: String?
    public init(day: String, time: String?) { self.day = day; self.time = time }
    public var text: String { [day, time ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
    public init?(text: String) {
        func isTime(_ value: String) -> Bool { value.wholeMatch(of: /([01]\d|2[0-3]):[0-5]\d/) != nil }
        let parts = text.split(separator: " ").map(String.init)
        switch parts.count {
        case 1 where isTime(parts[0]): self.init(day: "", time: parts[0])
        case 1 where HealthEngine.date(parts[0]) != nil: self.init(day: parts[0], time: nil)
        case 2 where HealthEngine.date(parts[0]) != nil && isTime(parts[1]): self.init(day: parts[0], time: parts[1])
        default: return nil
        }
    }
    /// The same moment as far as both say: a side with no time agrees with any time on that day.
    public func matches(_ other: LinkedMoment) -> Bool {
        day == other.day && (time == nil || other.time == nil || time == other.time)
    }
}

extension PlanData {
    private var checkpoints: [HealthMilestone] { healthWorkspace?.milestones ?? [] }
    private func milestone(_ id: String) -> HealthMilestone? { checkpoints.first { $0.id == id } }
    private func habit(_ id: String) -> HealthHabit? { healthWorkspace?.habits.first { $0.id == id } }
    private func roadmapEvent(_ id: String) -> RoadmapEvent? { financeWorkspace?.roadmap?.events.first { $0.id == id } }
    private func task(_ id: String) -> JourneyTask? { tasks.first { $0.id == id } }

    /// The date Hub writes for an item; nil when it has none.
    public func linkedMoment(_ item: LinkedItem) -> LinkedMoment? {
        switch item.kind {
        case .checkpoint:
            guard let workspace = healthWorkspace, let milestone = milestone(item.id),
                  let day = HealthEngine.scheduledDate(for: milestone, in: workspace) else { return nil }
            return LinkedMoment(day: day, time: milestone.time.isEmpty ? "09:00" : milestone.time)
        case .routine:
            guard let habit = habit(item.id), !habit.time.isEmpty else { return nil }
            return LinkedMoment(day: "", time: habit.time)
        case .roadmap:
            guard let event = roadmapEvent(item.id), HealthEngine.date(event.date) != nil else { return nil }
            return LinkedMoment(day: event.date, time: event.time.flatMap { $0.isEmpty ? nil : $0 } ?? "09:00")
        case .todo:
            guard let task = task(item.id), HealthEngine.date(task.dueDate) != nil else { return nil }
            return LinkedMoment(day: task.dueDate, time: nil)
        }
    }

    func isTickedInHub(_ item: LinkedItem) -> Bool {
        item.kind == .todo && tasks.first { $0.id == item.id }?.tickedInHub == true
    }

    mutating func setTickedInHub(_ ticked: Bool, _ item: LinkedItem) {
        guard let index = tasks.firstIndex(where: { $0.id == item.id }) else { return }
        tasks[index].tickedInHub = ticked ? true : nil
    }

    public func linkedDone(_ item: LinkedItem) -> Bool? {
        switch item.kind {
        case .checkpoint: milestone(item.id)?.completed
        case .routine: nil
        // A skipped line is neither done nor open: ending its reminder stays behind a preview.
        case .roadmap: roadmapEvent(item.id).flatMap { $0.status == .skipped ? nil : $0.status == .done }
        case .todo: task(item.id)?.complete
        }
    }

    /// The person's own title of a to-do or a money line; Hub's wording of a checkpoint or a routine.
    public func linkedTitle(_ item: LinkedItem) -> String? {
        switch item.kind {
        case .checkpoint: milestone(item.id)?.title
        case .routine: habit(item.id)?.title
        case .roadmap: roadmapEvent(item.id)?.title
        case .todo: task(item.id)?.title
        }
    }

    /// The stored date and time, as they stand, for Undo.
    public func linkedRaw(_ item: LinkedItem) -> (date: String?, time: String?) {
        switch item.kind {
        case .checkpoint:
            let milestone = milestone(item.id)
            let fixed = milestone?.fixedDate ?? ""
            return (fixed.isEmpty ? milestone?.movedDate : fixed, milestone?.time)
        case .routine: return (nil, habit(item.id)?.time)
        case .roadmap: return (roadmapEvent(item.id)?.date, roadmapEvent(item.id)?.time)
        case .todo: return (task(item.id)?.dueDate, nil)
        }
    }

    private mutating func editMilestone(_ id: String, _ edit: (inout HealthMilestone) -> Void) {
        guard let index = healthWorkspace?.milestones.firstIndex(where: { $0.id == id }) else { return }
        edit(&healthWorkspace!.milestones[index])
    }
    private mutating func editHabit(_ id: String, _ edit: (inout HealthHabit) -> Void) {
        guard let index = healthWorkspace?.habits.firstIndex(where: { $0.id == id }) else { return }
        edit(&healthWorkspace!.habits[index])
    }
    private mutating func editRoadmapEvent(_ id: String, _ edit: (inout RoadmapEvent) -> Void) {
        guard let index = financeWorkspace?.roadmap?.events.firstIndex(where: { $0.id == id }) else { return }
        edit(&financeWorkspace!.roadmap!.events[index])
    }
    private mutating func editTask(_ id: String, _ edit: (inout JourneyTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        edit(&tasks[index])
    }

    /// Takes a date in. A checkpoint counted from the sprint start keeps its count and gets a day of its
    /// own, so neither the sprint nor another checkpoint moves. A time the plan never set stays unset.
    public mutating func setLinkedMoment(_ moment: LinkedMoment, _ item: LinkedItem) {
        let time = moment.time.flatMap { $0 == linkedMoment(item)?.time ? nil : $0 }
        switch item.kind {
        case .checkpoint:
            let start = healthWorkspace?.startDate ?? ""
            editMilestone(item.id) { milestone in
                if !(milestone.fixedDate ?? "").isEmpty {
                    milestone.fixedDate = moment.day
                } else {
                    var counted = HealthWorkspace(); counted.startDate = start
                    var unmoved = milestone; unmoved.movedDate = nil
                    milestone.movedDate = HealthEngine.scheduledDate(for: unmoved, in: counted) == moment.day ? nil : moment.day
                }
                if let time { milestone.time = time }
            }
        case .routine:
            if let time { editHabit(item.id) { $0.time = time } }
        case .roadmap:
            editRoadmapEvent(item.id) { $0.date = moment.day; if let time { $0.time = time } }
        case .todo:
            editTask(item.id) { $0.dueDate = moment.day }
        }
    }

    /// `was`: a money line's status before it was last ticked, so that an untick gives it back.
    public mutating func setLinkedDone(_ done: Bool, _ item: LinkedItem, was: String? = nil) {
        switch item.kind {
        case .checkpoint: editMilestone(item.id) { $0.completed = done }
        case .routine: break
        case .roadmap:
            let open = was.flatMap(RoadmapStatus.init(rawValue:)).flatMap { $0 == .done ? nil : $0 } ?? .planned
            editRoadmapEvent(item.id) { $0.status = done ? .done : open }
        case .todo: editTask(item.id) { $0.complete = done }
        }
    }

    /// Only a to-do and a money line take a title from outside.
    public mutating func setLinkedTitle(_ title: String, _ item: LinkedItem) {
        switch item.kind {
        case .checkpoint, .routine: break
        case .roadmap: editRoadmapEvent(item.id) { $0.title = title }
        case .todo: editTask(item.id) { $0.title = title }
        }
    }

    public func linkedStatus(_ item: LinkedItem) -> String? {
        item.kind == .roadmap ? roadmapEvent(item.id)?.status.rawValue : nil
    }

    public func linkedState(_ app: LinkedApp, _ item: LinkedItem) -> LinkedState? {
        hubConnections?.sync?.items?[LinkedKey(app, item).raw]
    }

    /// What an Undo holds back from being written while the plan still says it.
    public func linkedHoldValue(_ item: LinkedItem) -> String {
        "\(linkedMoment(item)?.text ?? "")|\(linkedDone(item) == true ? "done" : "open")|\(linkedTitle(item) ?? "")"
    }

    /// The changes not yet shown on Today, in a steady order.
    public func linkedNotices() -> [LinkedNotice] {
        (hubConnections?.sync?.items ?? [:]).sorted { $0.key < $1.key }.flatMap { raw, state -> [LinkedNotice] in
            guard let key = LinkedKey(raw: raw) else { return [] }
            let changes: [(LinkedChange?, LinkedNotice.Kind)] = [(state.change, .date), (state.retitle, .title), (state.tick, .done)]
            return changes.compactMap { change, kind in
                guard let change, change.seen != true else { return nil }
                return LinkedNotice(key: key, title: linkedTitle(key.item) ?? "", change: change, kind: kind)
            }
        }
    }

    /// Where the item's date came from, while it is still the one that came.
    public func linkedDateNote(_ item: LinkedItem) -> (app: LinkedApp, change: LinkedChange)? {
        guard let moment = linkedMoment(item) else { return nil }
        for app in LinkedApp.allCases {
            if let change = linkedState(app, item)?.change, LinkedMoment(text: change.to)?.matches(moment) == true {
                return (app, change)
            }
        }
        return nil
    }

    private mutating func editStates(_ edit: (LinkedKey, inout LinkedState) -> Void) {
        guard let items = hubConnections?.sync?.items else { return }
        var next = items
        for (raw, state) in items {
            guard let key = LinkedKey(raw: raw) else { continue }
            var copy = state
            edit(key, &copy)
            next[raw] = copy
        }
        if next != items { hubConnections?.sync?.items = next }
    }

    public mutating func markLinkedNoticesSeen() {
        editStates { _, state in
            state.change?.seen = true
            state.retitle?.seen = true
            state.tick?.seen = true
        }
    }

    /// Puts back what the plan held before the changes on the notice. Dates and names are held, so they wait in
    /// the preview. A tick is taken off the reminder too where this device has said yes (`LinkedSync.afterUndo`).
    public mutating func undoLinkedChanges() {
        var restored: [LinkedItem: Set<Int>] = [:]
        for notice in linkedNotices() {
            let item = notice.key.item, change = notice.change
            // Something chosen since it came in is the newer word, and stays.
            let stands = switch notice.kind {
            case .title: linkedTitle(item) == change.to
            case .date: linkedMoment(item).map { LinkedMoment(text: change.to)?.matches($0) == true } == true
            case .done: linkedDone(item) == true
            }
            guard stands else { continue }
            // The held value's parts are the date, the tick and the title.
            restored[item, default: []].insert(notice.kind == .date ? 0 : notice.kind == .done ? 1 : 2)
            if notice.kind == .title { setLinkedTitle(change.from, item) }
            if notice.kind == .done { setLinkedDone(false, item, was: change.from) }
            guard notice.kind == .date else { continue }
            switch item.kind {
            case .checkpoint:
                editMilestone(item.id) { milestone in
                    if (milestone.fixedDate ?? "").isEmpty { milestone.movedDate = change.previousDate }
                    else if let date = change.previousDate { milestone.fixedDate = date }
                    if let time = change.previousTime { milestone.time = time }
                }
            case .routine: if let time = change.previousTime { editHabit(item.id) { $0.time = time } }
            case .roadmap:
                editRoadmapEvent(item.id) { event in
                    if let date = change.previousDate { event.date = date }
                    event.time = change.previousTime
                }
            case .todo: editTask(item.id) { $0.dueDate = change.previousDate ?? "" }
            }
        }
        let writes = hubConnections?.sync?.mode == .on
        let held = Dictionary(uniqueKeysWithValues: restored.map { item, kinds in
            var parts = LinkedSync.heldParts(linkedHoldValue(item))
            for part in parts.indices where !kinds.contains(part) || (part == 1 && writes) {
                parts[part] = LinkedSync.released
            }
            return (item, LinkedSync.heldValue(parts))
        })
        editStates { key, state in
            guard let value = held[key.item] else { return }
            state.held = value
            state.change = nil
            state.retitle = nil
            state.tick = nil
        }
        markLinkedNoticesSeen()
    }
}

public struct LinkedNotice: Equatable, Sendable {
    public var key: LinkedKey
    public var title: String
    public var change: LinkedChange
    public var kind: Kind
    public enum Kind: Equatable, Sendable { case date, title, done }
    public var isTitle: Bool { kind == .title }

    public init(key: LinkedKey, title: String, change: LinkedChange, kind: Kind = .date) {
        self.key = key; self.title = title; self.change = change; self.kind = kind
    }
}
