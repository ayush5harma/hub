import Foundation

/// Which way a difference goes between the plan and a reminder or event Hub has linked. Plain values in and
/// out, so each row runs in a test without EventKit (29 Dec 2026). Nothing here creates or removes anything:
/// removals stay with Hub/HealthRecordRules.swift, and both they and creations wait for Apply.
public enum LinkedSync {
    public enum SyncVerdict: Equatable {
        /// Nothing differs.
        case same
        /// Both sides agree on something not yet recorded: remember it.
        case record
        /// Changed in Apple's app only: the plan takes it.
        case adopt
        /// Changed in Hub only: it goes to the reminder or event.
        case write
        /// Both differ, or nothing was recorded to tell which changed: change nothing, show both.
        case check
    }

    public static func verdict<T>(plan: T, outside: T, synced: T?, matches: (T, T) -> Bool) -> SyncVerdict {
        if matches(outside, plan) {
            guard let synced else { return .record }
            return matches(synced, outside) && matches(synced, plan) ? .same : .record
        }
        guard let synced else { return .check }
        if matches(plan, synced) { return .adopt }
        return matches(outside, synced) ? .write : .check
    }

    /// One reminder or event as it was found, or that it was looked for and is not there.
    public struct Observation: Equatable, Sendable {
        public struct Found: Equatable, Sendable {
            public var link: String
            public var moment: LinkedMoment?
            /// A reminder's tick; an event has none.
            public var done: Bool?
            /// The title without the words Hub puts around it.
            public var title: String?
            /// False where Hub may read but not write on its own: a block already past, a checkpoint that
            /// needs a clinician's word.
            public var writable = true
            /// A routine whose coming days are not all at one time, in words.
            public var mixed: String?
            /// The instant of `moment`, where the item has a time zone of its own.
            public var at: String?
            public var place: String?
            /// A reminder or event the person made repeat: never written and never taken in.
            public var repeats = false
            public var modified: Date?
            /// Why a date changed in Hub may not be written here by itself.
            public var foreign: String?
            public var others: Int?
            public init(link: String, moment: LinkedMoment? = nil, done: Bool? = nil, title: String? = nil,
                        writable: Bool = true, mixed: String? = nil, at: String? = nil, place: String? = nil,
                        repeats: Bool = false) {
                self.link = link; self.moment = moment; self.done = done; self.title = title
                self.writable = writable; self.mixed = mixed; self.at = at
                self.place = place; self.repeats = repeats
            }
        }
        public var key: LinkedKey
        /// The sprint a checkpoint or routine is counted from now.
        public var base: String?
        public var found: Found?
        /// What "not found" means: looked for and not there, there but not read, or its list cannot be seen.
        public var presence = Presence.missing
        public enum Presence: Equatable, Sendable { case missing, elsewhere, unseen }
        /// Where one that is elsewhere was found.
        public var elsewherePlace: String?

        public init(key: LinkedKey, base: String? = nil, found: Found? = nil, presence: Presence = .missing) {
            self.key = key; self.base = base; self.found = found; self.presence = presence
        }
    }

    /// What to write to one reminder or event; a nil field is left as it is.
    public struct Write: Equatable, Sendable {
        public var key: LinkedKey
        public var moment: LinkedMoment?
        public var done: Bool?
        public var title: String?

        public init(key: LinkedKey, moment: LinkedMoment? = nil, done: Bool? = nil, title: String? = nil) {
            self.key = key; self.moment = moment; self.done = done; self.title = title
        }
    }

    public struct Result {
        public var plan: PlanData
        /// Empty unless the mode is on. Recorded as agreed only once written (`wrote`).
        public var writes: [Write]
        /// What would be written once the person says yes.
        public var pending: [Write] = []
        /// What would be taken in once the person says yes.
        public var incoming: [Write] = []
    }

    /// Takes in what was changed outside and says what to write. `mode` is the plan's own unless given: off
    /// takes nothing in and writes nothing, only remembering what agrees and saying what differs; asking moves
    /// nothing either way, and lists what it would write (`pending`) and take in (`incoming`).
    public static func reconcile(_ plan: PlanData, observed: [Observation], today: String,
                                 mode: AppleSync.Mode? = nil, now: Date = Date()) -> Result {
        var next = plan
        let before = plan.hubConnections?.sync ?? AppleSync()
        var sync = before
        let mode = mode ?? sync.mode
        var items = sync.items ?? [:]
        var writes: [Write] = [], incoming: [Write] = []
        let stopped = Set((plan.healthWorkspace?.habits ?? []).filter { !$0.enabled || $0.appleCoverage != nil }.map(\.id))
        for raw in items.keys {
            guard let key = LinkedKey(raw: raw), plan.linkedTitle(key.item) != nil,
                  !(key.item.kind == .routine && stopped.contains(key.item.id)) else { items[raw] = nil; continue }
            // A doubt is worked out afresh each pass; one left from an item no longer seen blocked its preview.
            items[raw]?.check = nil
            items[raw]?.unsent = nil
        }
        var order: [LinkedItem] = []
        var groups: [LinkedItem: [Observation]] = [:]
        for observation in observed where next.linkedTitle(observation.key.item) != nil {
            if groups[observation.key.item] == nil { order.append(observation.key.item) }
            groups[observation.key.item, default: []].append(observation)
        }
        for item in order {
            settle(item, groups[item] ?? [], plan: &next, items: &items, writes: &writes, incoming: &incoming,
                   today: today, mode: mode, now: now)
        }
        sync.items = items.isEmpty ? nil : items
        if sync != before { store(sync, in: &next) }
        return Result(plan: next, writes: mode == .on ? writes : [], pending: mode == .ask ? writes : [], incoming: incoming)
    }

    /// Records what was just written as agreed by both sides.
    public static func wrote(_ plan: PlanData, _ writes: [Write], today: String, at: Date = Date()) -> PlanData {
        guard !writes.isEmpty else { return plan }
        var next = plan
        var sync = plan.hubConnections?.sync ?? AppleSync()
        for write in writes {
            guard var state = sync.items?[write.key.raw] else { continue }
            // What it replaces is kept until a read shows otherwise: the next one may not have caught up.
            var replaced = state.last ?? LinkedWrite()
            replaced.at = at.formatted(.iso8601)
            // Where it stands now is read on the next pass; until then its fields say it.
            if let moment = write.moment { replaced.when = state.when; state.when = moment.text; state.at = nil }
            if let done = write.done { replaced.done = state.done; state.done = done }
            if let title = write.title { replaced.title = state.title; state.title = title }
            state.last = replaced.when == nil && replaced.done == nil && replaced.title == nil ? nil : replaced
            release(&state, write)
            state.check = nil
            sync.items?[write.key.raw] = state
        }
        store(sync, in: &next)
        return next
    }

    /// The person's own words in a title Hub wrote more into, such as a money line's amount.
    public static func ownTitle(_ found: String, suffix: String?) -> String {
        var text = found
        if let suffix, !suffix.isEmpty, text.hasSuffix(suffix), text.count > suffix.count { text.removeLast(suffix.count) }
        return AppleSync.cleanTitle(text) ?? ""
    }

    /// The same, for a title the plan holds as `own`: an amount Hub appended earlier is not the person's words
    /// either, or changing it in Hub read as a rename and doubled it (29 Dec 2026).
    public static func ownTitle(_ found: String, suffix: String?, own: String) -> String {
        if let clean = AppleSync.cleanTitle(found), clean == AppleSync.cleanTitle(own) { return clean }
        let text = ownTitle(found, suffix: suffix)
        guard text == AppleSync.cleanTitle(found) else { return text }
        return text.replacing(/[ ]· -?₹[0-9,]+(\.[0-9]+)?$/, with: "")
    }

    /// Which of the values an Undo put back still stand. The date and the title are held apart, so renaming
    /// afterwards does not send the undone date out.
    static func holds(_ state: LinkedState, _ plan: PlanData, _ item: LinkedItem) -> (date: Bool, done: Bool, title: Bool) {
        guard let held = state.held else { return (false, false, false) }
        let then = heldParts(held), now = heldParts(plan.linkedHoldValue(item))
        return (then[0] == now[0], then[1] == now[1], then[2] == now[2])
    }

    /// The date, the tick and the title of a held value.
    static func heldParts(_ value: String) -> [String] {
        let split = value.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        return split + Array(repeating: "", count: max(0, 3 - split.count))
    }

    /// What was just written is the plan's newer word, so only that is no longer held. Releasing all of it sent an
    /// undone date out with the next rename (29 Dec 2026).
    private static func release(_ state: inout LinkedState, _ write: Write) {
        guard let held = state.held else { return }
        var parts = heldParts(held)
        if write.moment != nil { parts[0] = released }
        if write.done != nil { parts[1] = released }
        if write.title != nil { parts[2] = released }
        state.held = heldValue(parts)
    }

    /// A character no date, tick or title carries, so a part so marked matches nothing the plan says.
    static let released = "\u{1}"

    static func heldValue(_ parts: [String]) -> String? {
        parts.allSatisfy { $0 == released } ? nil : parts.joined(separator: "|")
    }

    private static func store(_ sync: AppleSync, in plan: inout PlanData) {
        var connections = plan.hubConnections ?? HubConnections()
        connections.sync = sync
        plan.hubConnections = connections
    }

    private struct Side {
        let observation: Observation
        let found: Observation.Found
        var state: LinkedState
        /// The sprint moved since this was agreed, so its new day waits for the preview's batch.
        let sprintMoved: Bool
        var checks: [String] = []
        var write = Write(key: LinkedKey(.reminders, .todo, ""))
        /// What the yes would take in from this side.
        var take = Write(key: LinkedKey(.reminders, .todo, ""))
        var app: LinkedApp { observation.key.app }
    }

    private static func settle(_ item: LinkedItem, _ observed: [Observation], plan: inout PlanData,
                               items: inout [String: LinkedState], writes: inout [Write],
                               incoming: inout [Write], today: String, mode: AppleSync.Mode, now: Date) {
        var sides: [Side] = []
        for observation in observed {
            let raw = observation.key.raw
            var state = items[raw] ?? LinkedState()
            var moved = state.base != nil && observation.base != nil && state.base != observation.base
            guard var found = observation.found else {
                // Never seen here is not deleted, and one left behind by a new sprint is the preview's.
                guard state.link != nil else { continue }
                if moved || (item.kind == .routine && state.link != observation.base) { items[raw] = nil; continue }
                switch observation.presence {
                case .elsewhere:
                    state.removed = nil
                    state.place = observation.elsewherePlace ?? state.place
                case .unseen where mode != .off && state.removed == nil:
                    state.check = unseenNote
                case .missing where mode != .off:
                    state.removed = state.removed ?? today
                    state.held = nil
                default: break
                }
                items[raw] = state
                continue
            }
            if state.link != nil && state.link != found.link {
                state = LinkedState(change: state.change, retitle: state.retitle, tick: state.tick)
            }
            state.link = found.link
            state.place = found.place ?? state.place
            state.others = found.others ?? state.others
            state.removed = nil
            state.check = nil
            if found.repeats {
                // Hub shows its own tick while it repeats, so it is remembered as Hub's for when it stops.
                if item.kind == .todo, let done = found.done, let mine = plan.linkedDone(item) {
                    plan.setTickedInHub(mine && !done, item)
                }
                // Nothing agreed is kept, so that once it stops repeating a difference is asked about.
                var kept = LinkedState(link: found.link, change: state.change, retitle: state.retitle,
                                       place: state.place, tick: state.tick, others: state.others)
                kept.check = repeatNote(observation.key.app)
                items[raw] = kept
                continue
            }
            if state.when == nil, observation.base != nil, let outside = found.moment,
               let earlier = earlierSprint(of: item, on: outside, in: plan) {
                // A new sprint saved before anything was recorded: this is the day it has not been moved from
                // yet, which the preview's batch does.
                state.when = outside.text
                state.base = earlier
                moved = true
            }
            let behind = withoutStale(&found, &state, now: now)
            var side = Side(observation: observation, found: found, state: state, sprintMoved: moved)
            side.write.key = observation.key
            side.take.key = observation.key
            if behind {
                side.checks.append("\(observation.key.app.name) still shows what Hub replaced. Hub takes nothing from it until it shows something newer.")
            }
            sides.append(side)
        }
        settleDone(item, &sides, plan: &plan, today: today, mode: mode)
        settleMoment(item, &sides, plan: &plan, today: today, mode: mode)
        settleTitle(item, &sides, plan: &plan, today: today, mode: mode)
        for var side in sides {
            side.state.check = side.checks.isEmpty ? nil : side.checks.joined(separator: " ")
            items[side.observation.key.raw] = side.state
            if side.write.moment != nil || side.write.done != nil || side.write.title != nil { writes.append(side.write) }
            if side.take.moment != nil || side.take.done != nil || side.take.title != nil { incoming.append(side.take) }
        }
    }

    /// What a write replaced is compared for a day at most: a read that has not caught up by then is not going
    /// to, and a comparison kept for ever would refuse the person's own return to the old value.
    private static let staleLimit: TimeInterval = 86_400

    /// Takes out of a read what may only be Hub's own last write not yet showing: a value Hub replaced, on an item
    /// not changed since. One read that has moved past it, a later change to the item, or `staleLimit` after the
    /// write, whichever comes first, ends the doubt.
    private static func withoutStale(_ found: inout Observation.Found, _ state: inout LinkedState, now: Date) -> Bool {
        guard var last = state.last else { return false }
        guard let written = last.at.flatMap({ try? Date($0, strategy: .iso8601) }),
              now.timeIntervalSince(written) < staleLimit else {
            state.last = nil
            return false
        }
        // The instant is kept to the second.
        let later = found.modified.map { $0.timeIntervalSince(written) > 1 } ?? false
        var behind = false
        if let old = last.when.flatMap(LinkedMoment.init(text:)), let seen = found.moment {
            if !later, seen.matches(old), state.when.flatMap(LinkedMoment.init(text:))?.matches(seen) != true {
                found.moment = nil; found.at = nil; behind = true
            } else { last.when = nil }
        }
        if let old = last.done, let seen = found.done {
            if !later, seen == old, state.done != seen { found.done = nil; behind = true } else { last.done = nil }
        }
        if let old = last.title, let seen = found.title {
            if !later, seen == old, state.title != seen { found.title = nil; behind = true } else { last.title = nil }
        }
        state.last = last.when == nil && last.done == nil && last.title == nil ? nil : last
        return behind
    }

    /// The base of an earlier sprint that put this checkpoint on the day Apple's app still shows.
    private static func earlierSprint(of item: LinkedItem, on outside: LinkedMoment, in plan: PlanData) -> String? {
        guard item.kind == .checkpoint, let workspace = plan.healthWorkspace, let mine = plan.linkedMoment(item),
              !mine.matches(outside) else { return nil }
        for cycle in workspace.archivedCycles.reversed() {
            var then = workspace
            then.startDate = cycle.startDate
            if let milestone = cycle.milestones.first(where: { $0.id == item.id }),
               HealthEngine.scheduledDate(for: milestone, in: then) == outside.day {
                return "\(cycle.cycleID ?? cycle.startDate)|\(cycle.startDate)"
            }
        }
        return nil
    }

    private static let off = "Keeping in step is off, so Hub does not change either by itself."
    private static let waits = "It is taken in once you say yes on Today."
    static let unseenNote = "Cannot be checked right now. The list or calendar it was in is not available."
    static func repeatNote(_ app: LinkedApp) -> String {
        "It repeats in \(app.name), so Hub neither writes it nor takes anything from it."
    }

    private static func settleDone(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, today: String,
                                   mode: AppleSync.Mode) {
        for index in sides.indices {
            guard let outside = sides[index].found.done, let mine = plan.linkedDone(item) else { continue }
            if !mine, let status = plan.linkedStatus(item) { sides[index].state.was = status }
            var result = verdict(plan: mine, outside: outside, synced: sides[index].state.done, matches: ==)
            // A tick only Hub has is neither sent nor taken back: the person says which.
            let own = plan.isTickedInHub(item)
            if own && mine && !outside { result = .check }
            else if own { plan.setTickedInHub(false, item) }
            // Hub already shows a to-do with its reminder's tick, recorded or not.
            if result == .check && item.kind == .todo && !(own && mine) { result = .adopt }
            let app = sides[index].app.name
            let differs = outside ? "It is ticked in \(app) and open in Hub." : "It is open in \(app) and ticked in Hub."
            switch result {
            case .same, .record: sides[index].state.done = outside
            case .adopt where mode == .ask:
                sides[index].take.done = outside
                sides[index].checks.append("\(differs) \(waits)")
            case .adopt where mode == .on:
                // A tick that was already there before anything was recorded did not just arrive.
                let arrived = outside && sides[index].state.done != nil
                let before = plan.linkedStatus(item) ?? "open"
                plan.setLinkedDone(outside, item, was: sides[index].state.was)
                sides[index].state.done = outside
                sides[index].state.tick = arrived ? LinkedChange(on: today, from: before, to: "done") : nil
            case .write where mode != .off && sides[index].found.writable && !sides[index].sprintMoved
                    && !holds(sides[index].state, plan, item).done:
                sides[index].write.done = mine
            case .adopt: sides[index].checks.append("\(differs) \(off)")
            case .check: sides[index].checks.append(own ? LinkedTasks.hubTickNote : differs)
            default: break
            }
        }
    }

    /// Which way one side's date goes, comparing the plan's day and time with the item's in its own zone. A side
    /// is unmoved when those are the ones agreed, or the instant is: one only re-zoned has not been moved.
    private static func verdict(of side: Side, against mine: LinkedMoment) -> SyncVerdict? {
        guard let outside = side.found.moment else { return nil }
        let synced = side.state.when.flatMap(LinkedMoment.init(text:))
        if outside.matches(mine) {
            return synced?.matches(mine) == true && (side.found.at == nil || side.found.at == side.state.at)
                ? .same : .record
        }
        guard let synced else { return .check }
        let stands = outside.matches(synced) || (side.found.at != nil && side.found.at == side.state.at)
        if mine.matches(synced) { return stands ? .same : .adopt }
        return stands ? .write : .check
    }

    private static func settleMoment(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, today: String,
                                     mode: AppleSync.Mode) {
        if mode != .off {
            for index in sides.indices {
                if let mixed = sides[index].found.mixed {
                    sides[index].checks.append("\(sides[index].app.name) has \(mixed). Hub keeps one time, so it changes nothing.")
                }
            }
        }
        guard var mine = plan.linkedMoment(item) else { return }
        // What is finished is not re-dated; agreement is still recorded.
        let open = plan.linkedDone(item) != true && !sides.contains { $0.take.done == true }
        let acts = open && mode == .on
        let adopting = sides.indices.filter { verdict(of: sides[$0], against: mine) == .adopt }
        if acts, let first = adopting.first {
            let values = adopting.compactMap { index in
                sides[index].found.moment.map { LinkedMoment(day: $0.day, time: $0.time ?? mine.time) }
            }
            if Set(values.map { $0.text }).count > 1 {
                let said = adopting.compactMap { index in
                    sides[index].found.moment.map { "\(sides[index].app.name) has \(words($0))" }
                }.joined(separator: " and ")
                for index in sides.indices where sides[index].found.moment != nil {
                    sides[index].checks.append("\(said). Make them match and Hub takes it in.")
                }
                return
            }
            let previous = plan.linkedRaw(item)
            let from = mine
            plan.setLinkedMoment(values[0], item)
            mine = plan.linkedMoment(item) ?? from
            // Moved twice before anyone looked: Undo still goes back to where it began.
            let unread = sides.compactMap(\.state.change).first { $0.seen != true }
            for index in sides.indices { sides[index].state.change = nil }
            sides[first].state.change = LinkedChange(on: today, from: unread?.from ?? from.text, to: mine.text,
                                                     previousDate: unread == nil ? previous.date : unread?.previousDate,
                                                     previousTime: unread == nil ? previous.time : unread?.previousTime)
        }
        let held = sides.contains { holds($0.state, plan, item).date }
        for index in sides.indices {
            guard let outside = sides[index].found.moment,
                  let result = verdict(of: sides[index], against: mine) else { continue }
            let app = sides[index].app.name
            let differs = "Hub has \(words(mine)) and \(app) has \(words(outside))."
            switch result {
            case .same, .record:
                sides[index].state.base = sides[index].observation.base
                if outside.matches(mine) {
                    sides[index].state.when = outside.text
                    sides[index].state.at = sides[index].found.at
                }
            case .write where open && mode != .off && sides[index].found.writable && !sides[index].sprintMoved && !held
                    && item.kind != .routine:
                // Hub never changes an item's time zone by itself.
                if let reason = sides[index].found.foreign { sides[index].state.unsent = reason }
                else { sides[index].write.moment = mine }
            case .adopt where open && mode == .ask:
                sides[index].take.moment = outside
                sides[index].checks.append("\(differs) \(waits)")
            case .adopt where open && mode == .off: sides[index].checks.append("\(differs) \(off)")
            case .check where open:
                sides[index].checks.append("\(differs) \(mode == .off ? off : "Make them match and Hub carries on.")")
            default: break
            }
        }
    }

    private static func settleTitle(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, today: String,
                                    mode: AppleSync.Mode) {
        // A checkpoint's and a routine's titles are Hub's wording: a changed one is shown, never taken.
        let theirs = item.kind == .todo || item.kind == .roadmap
        for index in sides.indices {
            guard let outside = sides[index].found.title, !outside.isEmpty, let stored = plan.linkedTitle(item) else { continue }
            // Apple's title is read cleaned, so the plan's is too, or a double space never matched.
            let mine = AppleSync.cleanTitle(stored) ?? stored
            let app = sides[index].app.name
            let differs = "Hub calls it “\(mine)” and \(app) “\(outside)”."
            switch verdict(plan: mine, outside: outside, synced: sides[index].state.title, matches: ==) {
            case .same, .record: sides[index].state.title = outside
            case .adopt where mode != .off && !theirs:
                sides[index].checks.append("\(app) calls it “\(outside)”. Hub keeps its own wording.")
            case .adopt where mode == .ask:
                sides[index].take.title = outside
                sides[index].checks.append("\(differs) \(waits)")
            case .adopt where mode == .on:
                plan.setLinkedTitle(outside, item)
                sides[index].state.title = outside
                let unread = sides[index].state.retitle.flatMap { $0.seen == true ? nil : $0 }
                sides[index].state.retitle = LinkedChange(on: today, from: unread?.from ?? stored, to: outside)
            case .write where mode != .off && theirs && sides[index].found.writable
                    && !holds(sides[index].state, plan, item).title:
                sides[index].write.title = stored
            case .adopt: sides[index].checks.append("\(differs) \(off)")
            case .check: sides[index].checks.append(differs)
            default: break
            }
        }
    }

    public static func words(_ moment: LinkedMoment) -> String {
        [moment.day.isEmpty ? nil : words(day: moment.day), moment.time].compactMap { $0 }.joined(separator: ", ")
    }

    public static func words(day: String) -> String {
        var style = Date.FormatStyle().day().month(.abbreviated).year()
        style.timeZone = HealthEngine.calendar.timeZone
        return HealthEngine.date(day).map { $0.formatted(style) } ?? day
    }
}
