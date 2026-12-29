import Foundation

/// The links Hub writes on a reminder or an event, by which it knows its own.
public enum HubLink {
    public static func health(_ kind: String, _ id: String, cycle: String? = nil) -> URL {
        var result = URL(string: "hub://health")!.appendingPathComponent(kind).appendingPathComponent(id)
        if let cycle { result.appendPathComponent(cycle) }
        return result
    }
    public static func roadmap(_ eventID: String) -> URL {
        URL(string: "hub://finance/roadmap")!.appendingPathComponent(eventID)
    }
}

/// Which reminder or event is which item of the plan. Only Hub's link or an identifier the plan saved says
/// so; a title and notes never do. Where that is not certain nothing is observed, so nothing is changed.
extension LinkedSync {
    /// A reminder, or an event, as far as syncing reads it.
    public struct Record: Equatable, Sendable {
        /// `calendarItemIdentifier` of a reminder, `eventIdentifier` of an event.
        public var id: String
        public var externalID: String
        public var url: String
        public var title: String
        /// A reminder's due date or an event's start, in the plan's time zone.
        public var moment: LinkedMoment?
        public var done: Bool?
        /// A reminder Hub ticked off itself when its money line was skipped or its alert turned off.
        public var doneByHub: Bool
        public var repeats: Bool
        public var detached: Bool
        /// An event whose start has passed.
        public var started: Bool
        public init(id: String, externalID: String = "", url: String = "", title: String = "", moment: LinkedMoment? = nil,
                    done: Bool? = nil, doneByHub: Bool = false, repeats: Bool = false, detached: Bool = false,
                    started: Bool = false) {
            self.id = id; self.externalID = externalID; self.url = url; self.title = title; self.moment = moment
            self.done = done; self.doneByHub = doneByHub; self.repeats = repeats; self.detached = detached; self.started = started
        }
        var link: String { externalID.isEmpty ? id : externalID }
        func isKnown(as identifier: String?) -> Bool {
            guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !identifier.isEmpty else { return false }
            return id == identifier || externalID == identifier
        }
    }

    /// What the preview shows instead of its own row for a linked item.
    public struct Override: Equatable, Sendable {
        public var action: String
        public var detail: String
    }

    /// A line an item's own page shows about its reminder or event.
    public struct Line: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case removed, check, changed }
        public var kind: Kind
        public var app: LinkedApp
        public var text: String
    }

    static let blockPrefix = "Health checkpoint · "
    static let routinePrefix = "Health · "

    private static func stripped(_ title: String, prefix: String) -> String {
        AppleSync.cleanTitle(title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title) ?? ""
    }

    /// `nil` records mean that app may not be read, so nothing is said about it.
    public static func observe(_ plan: PlanData, reminders: [Record]?, events: [Record]?, today: String,
                               amount: (Double) -> String) -> [Observation] {
        var result: [Observation] = []
        if let workspace = plan.healthWorkspace {
            result += checkpoints(plan, workspace, reminders: reminders, events: events)
            if let events { result += routines(workspace, events: events, today: today) }
        }
        guard let reminders else { return result }
        for event in plan.financeWorkspace?.roadmap?.events ?? [] where event.status != .skipped && event.remind {
            let key = LinkedKey(.reminders, .roadmap, event.id)
            let marked = reminders.filter { $0.url == HubLink.roadmap(event.id).absoluteString }
            guard marked.count <= 1 else { continue }
            let found = marked.first.map { record in
                Observation.Found(link: record.link, moment: record.moment,
                                  done: record.doneByHub && event.status != .done ? nil : record.done,
                                  title: ownTitle(record.title, suffix: event.amount.map { " · " + amount($0) }, own: event.title),
                                  writable: true)
            }
            result.append(Observation(key: key, found: found))
        }
        for task in plan.tasks where !task.isRetired && !(task.reminderID ?? "").isEmpty {
            let known = reminders.filter { $0.isKnown(as: task.reminderID) }
            let match = known.first { $0.externalID == task.reminderID } ?? known.first
            if match?.repeats == true { continue }
            result.append(Observation(key: LinkedKey(.reminders, .todo, task.id), found: match.map {
                Observation.Found(link: $0.link, moment: $0.moment, done: $0.done, title: AppleSync.cleanTitle($0.title))
            }))
        }
        return result
    }

    private static func checkpoints(_ plan: PlanData, _ workspace: HealthWorkspace, reminders: [Record]?,
                                    events: [Record]?) -> [Observation] {
        var result: [Observation] = []
        let cycle = workspace.cycleID ?? workspace.startDate
        for milestone in workspace.milestones {
            let counted = milestone.dayOffset != nil && (milestone.fixedDate ?? "").isEmpty
            let base = counted ? "\(cycle)|\(workspace.startDate)" : nil
            let item = LinkedItem(.checkpoint, milestone.id)
            let plain = HubLink.health("milestone", milestone.id).absoluteString
            func observation(_ app: LinkedApp, _ record: Record?, title: String, writable: Bool) -> Observation {
                Observation(key: LinkedKey(app, item), base: base, found: record.map {
                    Observation.Found(link: $0.link, moment: $0.moment, done: app == .reminders ? $0.done : nil,
                                      title: title, writable: writable && !milestone.requiresClinicalConfirmation)
                })
            }
            if let reminders {
                let current = HubLink.health("milestone", milestone.id, cycle: counted ? cycle : nil).absoluteString
                let candidates = reminders.filter {
                    $0.url == current || ($0.isKnown(as: milestone.reminderID) && ($0.url.isEmpty || $0.url == plain))
                }
                if candidates.count == 1 {
                    let record = candidates[0]
                    if !record.repeats {
                        result.append(observation(.reminders, record, title: AppleSync.cleanTitle(record.title) ?? "", writable: true))
                    }
                } else if candidates.isEmpty && !milestone.completed
                            && !reminders.contains(where: { $0.isKnown(as: milestone.reminderID) }) {
                    result.append(observation(.reminders, nil, title: "", writable: true))
                }
            }
            if let events, !milestone.completed {
                var candidates = events.filter { $0.isKnown(as: milestone.calendarEventID) && ($0.url.isEmpty || $0.url == plain) }
                // A passed block of an earlier sprint carries the same link, so only a coming one is taken by it.
                if candidates.isEmpty { candidates = events.filter { $0.url == plain && !$0.started } }
                if candidates.count == 1 {
                    let record = candidates[0]
                    if !record.repeats && !record.detached {
                        result.append(observation(.calendar, record, title: stripped(record.title, prefix: blockPrefix),
                                                  writable: !record.started))
                    }
                } else if candidates.isEmpty {
                    result.append(observation(.calendar, nil, title: "", writable: true))
                }
            }
        }
        return result
    }

    private static func routines(_ workspace: HealthWorkspace, events: [Record], today: String) -> [Observation] {
        guard let end = HealthEngine.endDate(in: workspace), today < end else { return [] }
        let cycle = workspace.cycleID ?? workspace.startDate
        return workspace.habits.filter { $0.enabled && $0.appleCoverage == nil }.compactMap { habit -> Observation? in
            let link = HubLink.health("routine", habit.id, cycle: cycle).absoluteString
            let series = events.filter { $0.url == link }
            // A day moved on its own is the person's exception, not the routine's time.
            let coming = series.filter { !$0.started && !$0.detached }.compactMap { record in
                record.moment.map { (moment: $0, title: record.title) }
            }.sorted { $0.moment.text < $1.moment.text }
            let key = LinkedKey(.calendar, .routine, habit.id)
            guard let first = coming.first else {
                // Near the sprint's end there may be no day left for it, which is not a removal.
                return series.allSatisfy(\.started) && hasDayAhead(habit, after: today, until: end)
                    ? Observation(key: key, base: cycle, found: nil) : nil
            }
            var runs: [(time: String, last: String)] = []
            for occurrence in coming {
                let time = occurrence.moment.time ?? ""
                if runs.last?.time == time { runs[runs.count - 1].last = occurrence.moment.day }
                else { runs.append((time, occurrence.moment.day)) }
            }
            var mixed: String?
            if runs.count == 2 && runs[0].time != runs[1].time {
                mixed = "\(runs[0].time) until \(words(day: runs[0].last)), then \(runs[1].time)"
            } else if runs.count > 1 {
                mixed = Set(runs.map(\.time)).sorted().joined(separator: " and ") + " on different days"
            }
            return Observation(key: key, base: cycle, found: Observation.Found(
                link: cycle, moment: mixed == nil ? LinkedMoment(day: "", time: first.moment.time) : nil,
                title: stripped(first.title, prefix: routinePrefix), writable: false, mixed: mixed))
        }
    }

    private static func hasDayAhead(_ habit: HealthHabit, after today: String, until end: String) -> Bool {
        guard let from = HealthEngine.date(today) else { return false }
        return (1...7).contains { step in
            guard let day = HealthEngine.calendar.date(byAdding: .day, value: step, to: from),
                  HealthEngine.dateString(day) <= end else { return false }
            return habit.weekdays.isEmpty || habit.weekdays.contains(HealthEngine.calendar.component(.weekday, from: day))
        }
    }

    public static func override(_ plan: PlanData, _ key: LinkedKey) -> Override? {
        guard plan.hubConnections?.sync?.isAutomatic ?? true, let state = plan.linkedState(key.app, key.item) else { return nil }
        if let removed = state.removed {
            return Override(action: "Removed", detail: "Removed in \(key.app.name) on \(words(day: removed)).")
        }
        return state.check.map { Override(action: "Check", detail: $0) }
    }

    /// Whether the plan's date is the one the reminder or event gave it, so a preview has nothing to put right
    /// even where the alert it left behind differs from Hub's.
    public static func cameFromOutside(_ plan: PlanData, _ key: LinkedKey) -> Bool {
        guard let state = plan.linkedState(key.app, key.item), let moment = plan.linkedMoment(key.item),
              state.check == nil, state.removed == nil,
              state.when.flatMap(LinkedMoment.init(text:))?.matches(moment) == true else { return false }
        // The change is recorded on one side only, and the other was written to follow it.
        return plan.linkedDateNote(key.item)?.app == key.app
    }

    /// Whether a routine's series needs no replacing: its notes are what Hub would write, or differ only in the
    /// time the person moved the whole series to and the routine has since taken.
    public static func seriesIsCurrent(notes: String?, signature: String, time: String?, habitTime: String) -> Bool {
        guard let notes else { return false }
        if notes == signature { return true }
        func untimed(_ text: String) -> String {
            text.replacing(/Schedule: \d\d:\d\d\|/, with: "Schedule: |")
        }
        return time == habitTime && untimed(notes) == untimed(signature)
    }

    /// A to-do's values an Undo held back, for the preview to offer: Hub does not write them on its own, and a
    /// to-do has no preview row otherwise.
    public static func waiting(_ plan: PlanData, _ key: LinkedKey) -> Write? {
        guard let state = plan.linkedState(key.app, key.item) else { return nil }
        let held = holds(state, plan, key.item)
        var write = Write(key: key)
        if held.date, let moment = plan.linkedMoment(key.item),
           state.when.flatMap(LinkedMoment.init(text:))?.matches(moment) == false { write.moment = moment }
        if held.title, let title = plan.linkedTitle(key.item), let synced = state.title, synced != title { write.title = title }
        return write.moment == nil && write.title == nil ? nil : write
    }

    /// The notice's heading, naming only the apps something came from.
    public static func headline(_ notices: [LinkedNotice]) -> String {
        let apps = LinkedApp.allCases.filter { app in notices.contains { $0.key.app == app } }.map(\.name)
        let noun = notices.contains(where: \.isTitle) ? "change" : "date"
        let count = "\(notices.count) \(noun)\(notices.count == 1 ? "" : "s")"
        return count + (noun == "date" ? " changed in " : " in ") + apps.joined(separator: " and ")
    }

    public static func line(_ notice: LinkedNotice) -> String {
        if notice.isTitle { return "Renamed: \(notice.change.from) → \(notice.change.to)" }
        func shown(_ text: String) -> String { LinkedMoment(text: text).map(words) ?? text }
        return "\(notice.title): \(shown(notice.change.from)) → \(shown(notice.change.to))"
    }

    public static func lines(_ plan: PlanData, _ item: LinkedItem) -> [Line] {
        let automatic = plan.hubConnections?.sync?.isAutomatic ?? true
        var lines: [Line] = []
        for app in LinkedApp.allCases {
            guard let state = plan.linkedState(app, item) else { continue }
            if let removed = state.removed {
                lines.append(Line(kind: .removed, app: app, text: "Removed in \(app.name) on \(words(day: removed))"))
            } else if automatic, let check = state.check {
                lines.append(Line(kind: .check, app: app, text: check))
            }
        }
        if let note = plan.linkedDateNote(item) {
            lines.append(Line(kind: .changed, app: note.app, text: "Date changed in \(note.app.name) on \(words(day: note.change.on))"))
        }
        return lines
    }

    /// Whether a launch may sync with the real Reminders and Calendar. A demo or throwaway plan on a device
    /// must not reach the person's own unless the launch is confined to a test's list and calendar.
    public static func maySync(underTest: Bool, stubbedSchedule: Bool, standInPlan: Bool, confined: Bool, simulator: Bool) -> Bool {
        !underTest && !stubbedSchedule && (!standInPlan || confined || simulator)
    }

    /// A card date comes from the bank's statement, so a reminder the person moved is neither taken in nor
    /// written back.
    public static func cardCheck(outside: LinkedMoment?, planned: LinkedMoment) -> String? {
        guard let outside, !outside.matches(planned) else { return nil }
        return "Moved in Reminders. The date is the bank's, so Hub leaves both as they are."
    }

    /// Absent from what was read is not yet deleted: it may be in a list Hub does not read, or still on its way
    /// from iCloud. Only one that is nowhere, on two passes running, is reported gone. `suspected` is what the
    /// last pass could not find; the result's is what to look for again.
    public static func confirmGone(_ observed: [Observation], stillThere: (LinkedKey) -> Bool,
                                   suspected: Set<LinkedKey>) -> (observed: [Observation], suspected: Set<LinkedKey>) {
        var kept: [Observation] = [], missing: Set<LinkedKey> = []
        for observation in observed {
            guard observation.found == nil else { kept.append(observation); continue }
            guard !stillThere(observation.key) else { continue }
            missing.insert(observation.key)
            if suspected.contains(observation.key) { kept.append(observation) }
        }
        return (kept, missing)
    }

    /// The item whose reminder or event carried this link, to forget what was agreed when Hub itself removes it.
    public static func key(removed url: URL?, in app: LinkedApp) -> LinkedKey? {
        guard let url, url.scheme == "hub", url.host == "health" else { return nil }
        let parts = url.pathComponents
        guard parts.count >= 3 else { return nil }
        switch parts[1] {
        case "milestone": return LinkedKey(app, .checkpoint, parts[2])
        case "routine": return LinkedKey(app, .routine, parts[2])
        default: return nil
        }
    }

    /// Routines whose time in the plan is no longer the one their series was last seen at, as after an Undo.
    /// The series' notes can match again then, so the preview cannot tell from them.
    public static func routinesToReplace(_ plan: PlanData) -> Set<String> {
        Set((plan.healthWorkspace?.habits ?? []).filter { habit in
            guard let state = plan.linkedState(.calendar, LinkedItem(.routine, habit.id)),
                  state.check == nil, state.removed == nil, let when = state.when else { return false }
            return when != habit.time
        }.map(\.id))
    }

    /// What to save from an editor that was open while a change arrived: what was edited in it, and the current
    /// value of everything it was not used to change.
    public static func merged(_ edited: HealthMilestone, opened: HealthMilestone, current: HealthMilestone) -> HealthMilestone {
        var result = edited
        func keep<T: Equatable>(_ path: WritableKeyPath<HealthMilestone, T>) {
            if edited[keyPath: path] == opened[keyPath: path] { result[keyPath: path] = current[keyPath: path] }
        }
        keep(\.title); keep(\.time); keep(\.dayOffset); keep(\.fixedDate); keep(\.movedDate); keep(\.completed)
        keep(\.reminderID); keep(\.calendarEventID)
        return result
    }

    public static func merged(_ edited: HealthHabit, opened: HealthHabit, current: HealthHabit) -> HealthHabit {
        var result = edited
        if edited.time == opened.time { result.time = current.time }
        if edited.title == opened.title { result.title = current.title }
        return result
    }

    public static func merged(_ edited: RoadmapEvent, opened: RoadmapEvent, current: RoadmapEvent) -> RoadmapEvent {
        var result = edited
        func keep<T: Equatable>(_ path: WritableKeyPath<RoadmapEvent, T>) {
            if edited[keyPath: path] == opened[keyPath: path] { result[keyPath: path] = current[keyPath: path] }
        }
        keep(\.title); keep(\.date); keep(\.time); keep(\.status)
        return result
    }

    /// Before "Add it again": the removed one is forgotten, so the next preview offers to make it.
    public static func forgetting(_ plan: PlanData, _ key: LinkedKey) -> PlanData {
        var next = plan
        next.hubConnections?.sync?.items?[key.raw] = nil
        switch key.item.kind {
        case .checkpoint:
            if let index = next.healthWorkspace?.milestones.firstIndex(where: { $0.id == key.item.id }) {
                if key.app == .reminders { next.healthWorkspace?.milestones[index].reminderID = nil }
                else { next.healthWorkspace?.milestones[index].calendarEventID = nil }
            }
        case .todo:
            if let index = next.tasks.firstIndex(where: { $0.id == key.item.id }) { next.tasks[index].reminderID = nil }
        case .routine, .roadmap: break
        }
        return next
    }
}
