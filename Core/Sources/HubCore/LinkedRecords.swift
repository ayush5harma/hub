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
        /// The item's own time zone; nil where it has none, as an all-day or floating one.
        public var zone: String?
        /// Its list's or calendar's identifier.
        public var place: String
        /// When Apple's app says it was last changed; some accounts do not say.
        public var modified: Date?
        public init(id: String, externalID: String = "", url: String = "", title: String = "", moment: LinkedMoment? = nil,
                    done: Bool? = nil, doneByHub: Bool = false, repeats: Bool = false, detached: Bool = false,
                    started: Bool = false, zone: String? = nil, place: String = "", modified: Date? = nil) {
            self.id = id; self.externalID = externalID; self.url = url; self.title = title; self.moment = moment
            self.done = done; self.doneByHub = doneByHub; self.repeats = repeats; self.detached = detached; self.started = started
            self.zone = zone; self.place = place; self.modified = modified
        }
        var link: String { externalID.isEmpty ? id : externalID }
        /// The day and time as the item has them, in its own zone, and the instant where it has one.
        var placed: (moment: LinkedMoment?, at: String?) {
            guard let written = moment, written.time != nil, let identifier = zone,
                  let zone = TimeZone(identifier: identifier),
                  let instant = LinkedSync.date(of: written, in: zone) else { return (moment, nil) }
            return (written, instant.formatted(.iso8601))
        }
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
        public enum Kind: Equatable, Sendable { case removed, unseen, check, changed }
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
            // A repeating one and the copies it leaves behind share the link: it is the one that counts.
            let repeating = marked.first(where: \.repeats)
            guard repeating != nil || marked.count <= 1 else { continue }
            let found = (repeating ?? marked.first).map { record in
                Self.found(record, .reminders, among: reminders,
                           done: record.doneByHub && event.status != .done ? nil : record.done,
                           title: ownTitle(record.title, suffix: event.amount.map { " · " + amount($0) }, own: event.title))
            }
            result.append(Observation(key: key, found: found))
        }
        for task in plan.tasks where !task.isRetired && !(task.reminderID ?? "").isEmpty {
            let known = reminders.filter { $0.isKnown(as: task.reminderID) }
            let match = known.first(where: \.repeats) ?? known.first { $0.externalID == task.reminderID } ?? known.first
            result.append(Observation(key: LinkedKey(.reminders, .todo, task.id), found: match.map { record in
                // A to-do has a date and no time, so an instant says nothing about it.
                var found = Self.found(record, .reminders, among: reminders, done: record.done,
                                       title: AppleSync.cleanTitle(record.title))
                found.at = nil
                return found
            }))
        }
        return result
    }

    private static func found(_ record: Record, _ app: LinkedApp, among records: [Record], done: Bool?, title: String?,
                              writable: Bool = true) -> Observation.Found {
        let placed = record.placed
        var found = Observation.Found(link: record.link, moment: placed.moment, done: done, title: title,
                                      writable: writable, at: placed.at, place: record.place,
                                      repeats: record.repeats || record.detached)
        found.modified = record.modified
        found.foreign = foreign(record, app)
        found.others = others(record, among: records)
        return found
    }

    private static func others(_ record: Record, among records: [Record]) -> Int {
        records.filter { $0.place == record.place && $0.id != record.id }.count
    }

    /// Why a date Hub changed may not be written to this item by itself: Hub writes a time in this device's zone,
    /// and never moves an item out of its own. A date with no time has none to move.
    private static func foreign(_ record: Record, _ app: LinkedApp) -> String? {
        guard let moment = record.moment, moment.time != nil else { return nil }
        let item = app == .reminders ? "The reminder" : "The event"
        let rest = ", so Hub does not move it by itself. A preview in Connections does."
        guard let identifier = record.zone, let zone = TimeZone(identifier: identifier) else {
            return "\(item) has no time zone of its own\(rest)"
        }
        // One zone under an older name has the same offsets then and half a year on.
        let device = HealthEngine.calendar.timeZone, instant = date(of: moment, in: zone) ?? Date()
        let same = [instant, instant.addingTimeInterval(182 * 86_400)]
            .allSatisfy { zone.secondsFromGMT(for: $0) == device.secondsFromGMT(for: $0) }
        return same ? nil : "\(item) is in another time zone (\(zone.identifier))\(rest)"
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
                    Self.found($0, app, among: (app == .reminders ? reminders : events) ?? [],
                               done: app == .reminders ? $0.done : nil, title: title,
                               writable: writable && !milestone.requiresClinicalConfirmation)
                })
            }
            if let reminders {
                let current = HubLink.health("milestone", milestone.id, cycle: counted ? cycle : nil).absoluteString
                let candidates = reminders.filter {
                    $0.url == current || ($0.isKnown(as: milestone.reminderID) && ($0.url.isEmpty || $0.url == plain))
                }
                if let record = candidates.first(where: \.repeats) ?? (candidates.count == 1 ? candidates[0] : nil) {
                    result.append(observation(.reminders, record, title: AppleSync.cleanTitle(record.title) ?? "", writable: true))
                } else if candidates.isEmpty && !milestone.completed
                            && !reminders.contains(where: { $0.isKnown(as: milestone.reminderID) }) {
                    result.append(observation(.reminders, nil, title: "", writable: true))
                }
            }
            if let events, !milestone.completed {
                var candidates = events.filter { $0.isKnown(as: milestone.calendarEventID) && ($0.url.isEmpty || $0.url == plain) }
                // A passed block of an earlier sprint carries the same link, so only a coming one is taken by it.
                if candidates.isEmpty { candidates = events.filter { $0.url == plain && !$0.started } }
                // A block made to repeat is read as its occurrences, all under one identifier.
                let repeating = Set(candidates.map(\.id)).count == 1 ? candidates.first { $0.repeats || $0.detached } : nil
                if let record = repeating ?? (candidates.count == 1 ? candidates[0] : nil) {
                    result.append(observation(.calendar, record, title: stripped(record.title, prefix: blockPrefix),
                                              writable: !record.started))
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
                record.moment.map { (moment: $0, title: record.title, place: record.place, record: record) }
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
            var found = Observation.Found(
                link: cycle, moment: mixed == nil ? LinkedMoment(day: "", time: first.moment.time) : nil,
                title: stripped(first.title, prefix: routinePrefix), writable: false, mixed: mixed, place: first.place)
            found.others = others(first.record, among: events)
            return Observation(key: key, base: cycle, found: found)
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

    /// What is said on a row that stays Preview's own, as before there was syncing: with keeping in step off what
    /// differs, and why a date was not written by itself.
    public static func note(_ plan: PlanData, _ key: LinkedKey) -> String? {
        guard let state = plan.linkedState(key.app, key.item) else { return nil }
        var parts: [String] = []
        if !(plan.hubConnections?.sync?.isAutomatic ?? true), let check = state.check, check != repeatNote(key.app) {
            parts.append(check)
        }
        if let unsent = state.unsent { parts.append(unsent) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    public static func override(_ plan: PlanData, _ key: LinkedKey) -> Override? {
        guard let state = plan.linkedState(key.app, key.item) else { return nil }
        let automatic = plan.hubConnections?.sync?.isAutomatic ?? true
        if automatic, let removed = state.removed {
            return Override(action: "Removed", detail: "Removed in \(key.app.name) on \(words(day: removed)).")
        }
        guard let check = state.check, automatic || check == repeatNote(key.app) else { return nil }
        // Preview writes a checkpoint's and a money line's own values once nothing holds its row up.
        let writable = key.item.kind == .checkpoint || key.item.kind == .roadmap
        let differs = check != repeatNote(key.app) && check != unseenNote
        let way = writable && differs ? " To use Hub’s, turn off Keep in step automatically and apply the preview." : ""
        return Override(action: "Check", detail: check + way)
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
        // A date not written by itself waits for Apply as well.
        if held.date || state.unsent != nil, let moment = plan.linkedMoment(key.item),
           state.when.flatMap(LinkedMoment.init(text:))?.matches(moment) == false { write.moment = moment }
        if held.title, let title = plan.linkedTitle(key.item), let synced = state.title, synced != title { write.title = title }
        if held.done, let done = plan.linkedDone(key.item), let synced = state.done, synced != done { write.done = done }
        return write.moment == nil && write.title == nil && write.done == nil ? nil : write
    }

    /// The notice's heading, naming only the apps something came from.
    public static func headline(_ notices: [LinkedNotice]) -> String {
        let apps = LinkedApp.allCases.filter { app in notices.contains { $0.key.app == app } }.map(\.name)
        if notices.allSatisfy({ $0.kind == .done }) { return "\(notices.count) marked done in \(apps.joined(separator: " and "))" }
        let noun = notices.allSatisfy({ $0.kind == .date }) ? "date" : "change"
        let count = "\(notices.count) \(noun)\(notices.count == 1 ? "" : "s")"
        return count + (noun == "date" ? " changed in " : " in ") + apps.joined(separator: " and ")
    }

    public static func line(_ notice: LinkedNotice) -> String {
        if notice.kind == .title { return "Renamed: \(notice.change.from) → \(notice.change.to)" }
        if notice.kind == .done {
            return "Marked done in \(notice.key.app.name): \(notice.title)"
                + (notice.key.item.kind == .roadmap ? ". No payment is recorded." : "")
        }
        func shown(_ text: String) -> String { LinkedMoment(text: text).map(words) ?? text }
        return "\(notice.title): \(shown(notice.change.from)) → \(shown(notice.change.to))"
    }

    public static func lines(_ plan: PlanData, _ item: LinkedItem) -> [Line] {
        let automatic = plan.hubConnections?.sync?.isAutomatic ?? true
        var lines: [Line] = []
        for app in LinkedApp.allCases {
            guard let state = plan.linkedState(app, item) else { continue }
            if automatic, let removed = state.removed {
                lines.append(Line(kind: .removed, app: app, text: "Removed in \(app.name) on \(words(day: removed))"))
            } else if let check = state.check {
                lines.append(Line(kind: check == unseenNote ? .unseen : .check, app: app, text: check))
            }
            if let unsent = state.unsent { lines.append(Line(kind: .check, app: app, text: unsent)) }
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
    /// How many items each list and calendar returned in a read.
    public static func held(_ reminders: [Record]?, _ events: [Record]?) -> [String: Int] {
        ((reminders ?? []) + (events ?? [])).reduce(into: [:]) { $0[$1.place, default: 0] += 1 }
    }

    /// How long apart the two looks that call an item removed are, at least.
    public static let removalGap: TimeInterval = 30

    /// Absent from what was read is not yet deleted: it may be in a list Hub does not read, or still on its way
    /// from iCloud. Only one that is nowhere, on two looks `removalGap` apart at which its list or calendar answered,
    /// is reported gone. A list that returns nothing where it held other items is still loading, or cannot be seen.
    /// `suspected` is when each was first missed; the result's is what to look for again.
    public static func confirmGone(_ observed: [Observation], plan: PlanData, places: Set<String>, held: [String: Int],
                                   stillThere: (LinkedKey) -> Bool, placeOf: (LinkedKey) -> String? = { _ in nil },
                                   suspected: [LinkedKey: Date], now: Date)
        -> (observed: [Observation], suspected: [LinkedKey: Date]) {
        var kept: [Observation] = [], missing: [LinkedKey: Date] = [:]
        for var observation in observed {
            guard observation.found == nil else { kept.append(observation); continue }
            if stillThere(observation.key) {
                observation.presence = .elsewhere
                observation.elsewherePlace = placeOf(observation.key)
                kept.append(observation)
                continue
            }
            // With its list or calendar out of sight, as with an account switched off, nothing says it was deleted.
            let state = plan.linkedState(observation.key.app, observation.key.item)
            if let state, state.link != nil {
                let answers = state.place.map { places.contains($0) && ((state.others ?? 0) == 0 || (held[$0] ?? 0) > 0) }
                if answers != true {
                    observation.presence = .unseen
                    kept.append(observation)
                    continue
                }
            }
            let first = suspected[observation.key] ?? now
            missing[observation.key] = first
            if now.timeIntervalSince(first) >= removalGap { kept.append(observation) }
        }
        return (kept, missing)
    }

    /// What became of the ticks an Undo took back, once the next pass has written what it could. One not written
    /// is held, so it is not written later behind what was said.
    public static func afterUndo(_ plan: PlanData, _ keys: [LinkedKey]) -> (plan: PlanData, lines: [String]) {
        var next = plan
        var lines: [String] = []
        for key in keys {
            guard let title = plan.linkedTitle(key.item), var state = next.linkedState(key.app, key.item) else { continue }
            if state.done == false {
                lines.append("“\(title)” is open again in \(key.app.name) too.")
                continue
            }
            var parts = state.held.map(heldParts) ?? [released, released, released]
            parts[1] = "open"
            state.held = heldValue(parts)
            next.hubConnections?.sync?.items?[key.raw] = state
            lines.append("“\(title)” is open in Hub. \(key.app.name) still shows it done.")
        }
        return (next, lines)
    }

    /// What the notice says Undo will do.
    public static func undoHint(_ notices: [LinkedNotice], _ mode: AppleSync.Mode) -> String {
        let ticks = notices.contains { $0.kind == .done }
        guard ticks, mode == .on else {
            return "Undo changes Hub only. Reminders and Calendar keep theirs until you apply a preview in Connections."
        }
        let rest = notices.contains { $0.kind != .done }
            ? " Dates and names stay as they are there until you apply a preview in Connections." : ""
        return "Undo also unticks in Reminders what was marked done there, where Hub may write it." + rest
    }

    /// What "make a new one" says before it is done, and whether there is anywhere to make it.
    public static func makeAgain(_ kind: LinkedKind, _ app: LinkedApp, destination: String?)
        -> (message: String, canMake: Bool) {
        let place = app == .reminders ? "reminder list" : "calendar"
        guard let destination else { return ("Choose a \(place) in Connections first, then try again.", false) }
        let only = " Only if the \(place) it was in was deleted: if that comes back, there will be two."
        return ((kind == .routine
            ? "Hub forgets the old series, and the Calendar preview in Connections then offers it in “\(destination)”."
            : "Hub will make it in “\(destination)”.") + only, true)
    }

    public enum Again: Equatable, Sendable { case backAlready, cannotCheck, make }

    /// What "Add it again" does, after looking once more: a second one is made only where the first can be seen
    /// to be gone, or where the person says the list or calendar it was in is gone for good (`listIsGone`).
    public static func addAgain(_ plan: PlanData, _ key: LinkedKey, stillThere: Bool, places: Set<String>, listIsGone: Bool = false) -> Again {
        guard let state = plan.linkedState(key.app, key.item), !stillThere,
              state.removed != nil || state.check == unseenNote else { return .backAlready }
        return listIsGone || state.place.map(places.contains) == true ? .make : .cannotCheck
    }

    public static func relinked(_ plan: PlanData, _ key: LinkedKey, place: String? = nil) -> PlanData {
        var next = plan
        next.hubConnections?.sync?.items?[key.raw]?.removed = nil
        next.hubConnections?.sync?.items?[key.raw]?.check = nil
        if let place { next.hubConnections?.sync?.items?[key.raw]?.place = place }
        return next
    }

    /// How an item not among those read is looked for. A routine's state holds its sprint's name, which is no
    /// identifier: its series is found by its link.
    public static func lookups(_ plan: PlanData, _ key: LinkedKey) -> (identifiers: [String], url: String?) {
        let link = plan.linkedState(key.app, key.item)?.link
        var identifiers: [String?] = [link]
        switch key.item.kind {
        case .routine:
            return ([], link.map { HubLink.health("routine", key.item.id, cycle: $0).absoluteString })
        case .checkpoint:
            let milestone = plan.healthWorkspace?.milestones.first { $0.id == key.item.id }
            identifiers.append(key.app == .reminders ? milestone?.reminderID : milestone?.calendarEventID)
        case .todo: identifiers.append(plan.tasks.first { $0.id == key.item.id }?.reminderID)
        case .roadmap: break
        }
        var unique: [String] = []
        for identifier in identifiers.compactMap({ $0 }) where !identifier.isEmpty && !unique.contains(identifier) {
            unique.append(identifier)
        }
        return (unique, nil)
    }

    /// Whether the preview leaves a reminder alone: its date is the one it gave, and it still says what Hub
    /// would write, so no old amount is left in it.
    public static func keepsOutsideDate(_ plan: PlanData, _ key: LinkedKey, holds: String?, wanted: String) -> Bool {
        cameFromOutside(plan, key) && holds == wanted
    }

    /// Each automatic write saves what it replaced; this many of those files are kept.
    public static let keptSyncBackups = 20

    public static func prunable(_ backups: [(name: String, made: Date)]) -> [String] {
        backups.filter { $0.name.hasPrefix("sync-") }.sorted { $0.made > $1.made }.dropFirst(keptSyncBackups).map(\.name)
    }

    private static func fields(day: String, time: String?) -> DateComponents? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let clock = (time ?? "").split(separator: ":").compactMap { Int($0) }
        return DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: clock.count == 2 ? clock[0] : nil,
                              minute: clock.count == 2 ? clock[1] : nil)
    }

    static func date(of moment: LinkedMoment, in zone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return fields(day: moment.day, time: moment.time).flatMap(calendar.date(from:))
    }

    /// A reminder's due date as Apply writes one: the plan's time of day in this device's zone. One with no time
    /// stays a date.
    public static func dueComponents(_ moment: LinkedMoment, replacing old: DateComponents?) -> DateComponents? {
        guard let wanted = fields(day: moment.day, time: moment.time) else { return nil }
        var due = old ?? DateComponents()
        due.year = wanted.year; due.month = wanted.month; due.day = wanted.day
        due.weekday = nil; due.weekOfYear = nil; due.yearForWeekOfYear = nil
        if wanted.hour != nil, old == nil || old?.hour != nil {
            due.hour = wanted.hour; due.minute = wanted.minute; due.second = 0
            // An item keeps the zone it has; only a new date is put in this device's.
            if old == nil { due.calendar = HealthEngine.calendar; due.timeZone = HealthEngine.calendar.timeZone }
        }
        return due
    }

    /// The zone a reminder's date is in: its own, else its calendar's. The one place that says so, for what the
    /// preview compares and for what is read back.
    public static func zone(of parts: DateComponents?) -> TimeZone? { parts?.timeZone ?? parts?.calendar?.timeZone }

    /// The instant of a reminder's date, in its own zone or else this device's.
    public static func instant(_ components: DateComponents) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone(of: components) ?? HealthEngine.calendar.timeZone
        return calendar.date(from: DateComponents(year: components.year, month: components.month, day: components.day,
                                                  hour: components.hour, minute: components.minute))
    }

    /// Where an event starts that is moved to this moment.
    public static func eventStart(_ moment: LinkedMoment, allDay: Bool, zone: TimeZone? = nil) -> Date? {
        guard allDay || moment.time != nil else { return nil }
        return date(of: LinkedMoment(day: moment.day, time: allDay ? nil : moment.time),
                    in: (allDay ? nil : zone) ?? HealthEngine.calendar.timeZone)
    }

    /// The days of calendar to read: from ninety before the first date a block or series of the plan can be on
    /// to ninety after the last, and never more than the four years EventKit answers for. One moved further
    /// than that is found by its identifier and left as it is. nil where the plan has none to look for.
    public static func eventWindow(_ plan: PlanData, today: Date) -> (from: Date, through: Date)? {
        guard let workspace = plan.healthWorkspace else { return nil }
        var days: [String] = []
        for milestone in workspace.milestones where !milestone.completed {
            let item = LinkedItem(.checkpoint, milestone.id)
            days += [plan.linkedMoment(item)?.day,
                     plan.linkedState(.calendar, item)?.when.flatMap(LinkedMoment.init(text:))?.day].compactMap { $0 }
        }
        if workspace.habits.contains(where: { $0.enabled && $0.appleCoverage == nil }),
           let end = HealthEngine.endDate(in: workspace) {
            days += [HealthEngine.dateString(today), end]
        }
        let dates = days.compactMap(HealthEngine.date)
        guard let first = dates.min(), let last = dates.max(),
              let from = HealthEngine.calendar.date(byAdding: .day, value: -90, to: first),
              let after = HealthEngine.calendar.date(byAdding: .day, value: 91, to: last),
              let limit = HealthEngine.calendar.date(byAdding: .day, value: 4 * 365, to: from) else { return nil }
        return (from, min(after.addingTimeInterval(-1), limit))
    }

    /// One line of the list shown before the yes.
    public static func describe(_ write: Write, _ plan: PlanData) -> String {
        var changes: [String] = []
        if let moment = write.moment { changes.append(words(moment)) }
        if let done = write.done { changes.append(done ? "ticked" : "opened again") }
        if let title = write.title { changes.append("named “\(title)”") }
        return "\(plan.linkedTitle(write.key.item) ?? "") (\(write.key.app.name)): \(changes.joined(separator: ", "))"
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
