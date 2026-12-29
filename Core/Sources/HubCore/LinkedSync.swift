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
            public init(link: String, moment: LinkedMoment? = nil, done: Bool? = nil, title: String? = nil,
                        writable: Bool = true, mixed: String? = nil) {
                self.link = link; self.moment = moment; self.done = done; self.title = title
                self.writable = writable; self.mixed = mixed
            }
        }
        public var key: LinkedKey
        /// The sprint a checkpoint or routine is counted from now.
        public var base: String?
        public var found: Found?

        public init(key: LinkedKey, base: String? = nil, found: Found? = nil) {
            self.key = key; self.base = base; self.found = found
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
        /// Empty unless `automatic`. Recorded as agreed only once written (`wrote`).
        public var writes: [Write]
    }

    /// Takes in what was changed outside and says what to write. With `automatic` off it only remembers what
    /// agrees, and what has been deleted.
    public static func reconcile(_ plan: PlanData, observed: [Observation], today: String, automatic: Bool) -> Result {
        var next = plan
        let before = plan.hubConnections?.sync ?? AppleSync()
        var sync = before
        var items = sync.items ?? [:]
        var writes: [Write] = []
        let stopped = Set((plan.healthWorkspace?.habits ?? []).filter { !$0.enabled || $0.appleCoverage != nil }.map(\.id))
        for raw in items.keys {
            guard let key = LinkedKey(raw: raw), plan.linkedTitle(key.item) != nil,
                  !(key.item.kind == .routine && stopped.contains(key.item.id)) else { items[raw] = nil; continue }
            // A doubt is worked out afresh each pass; one left from an item no longer seen blocked its preview.
            items[raw]?.check = nil
        }
        var order: [LinkedItem] = []
        var groups: [LinkedItem: [Observation]] = [:]
        for observation in observed where next.linkedTitle(observation.key.item) != nil {
            if groups[observation.key.item] == nil { order.append(observation.key.item) }
            groups[observation.key.item, default: []].append(observation)
        }
        for item in order {
            settle(item, groups[item] ?? [], plan: &next, items: &items, writes: &writes, today: today, automatic: automatic)
        }
        sync.items = items.isEmpty ? nil : items
        if sync != before { store(sync, in: &next) }
        return Result(plan: next, writes: writes)
    }

    /// Records what was just written as agreed by both sides.
    public static func wrote(_ plan: PlanData, _ writes: [Write], today: String, automatic: Bool = true) -> PlanData {
        guard !writes.isEmpty else { return plan }
        var next = plan
        var sync = plan.hubConnections?.sync ?? AppleSync()
        for write in writes {
            guard var state = sync.items?[write.key.raw] else { continue }
            if let moment = write.moment { state.when = moment.text }
            if let done = write.done { state.done = done }
            if let title = write.title { state.title = title }
            state.held = nil
            state.check = nil
            sync.items?[write.key.raw] = state
        }
        if automatic, sync.firstWrite == nil { sync.firstWrite = today }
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
        if let clean = AppleSync.cleanTitle(found), clean == own { return clean }
        let text = ownTitle(found, suffix: suffix)
        guard text == AppleSync.cleanTitle(found) else { return text }
        return text.replacing(/[ ]· -?₹[0-9,]+(\.[0-9]+)?$/, with: "")
    }

    /// Which of the values an Undo put back still stand. The date and the title are held apart, so renaming
    /// afterwards does not send the undone date out.
    static func holds(_ state: LinkedState, _ plan: PlanData, _ item: LinkedItem) -> (date: Bool, title: Bool) {
        guard let held = state.held else { return (false, false) }
        func parts(_ value: String) -> (Substring, Substring) {
            let split = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            return (split[0], split.count > 1 ? split[1] : "")
        }
        let then = parts(held), now = parts(plan.linkedHoldValue(item))
        return (then.0 == now.0, then.1 == now.1)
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
        var app: LinkedApp { observation.key.app }
    }

    private static func settle(_ item: LinkedItem, _ observed: [Observation], plan: inout PlanData,
                               items: inout [String: LinkedState], writes: inout [Write], today: String,
                               automatic: Bool) {
        var sides: [Side] = []
        for observation in observed {
            let raw = observation.key.raw
            var state = items[raw] ?? LinkedState()
            var moved = state.base != nil && observation.base != nil && state.base != observation.base
            guard let found = observation.found else {
                // Never seen here is not deleted, and one left behind by a new sprint is the preview's.
                guard state.link != nil else { continue }
                if moved || (item.kind == .routine && state.link != observation.base) { items[raw] = nil; continue }
                state.removed = state.removed ?? today
                state.check = nil
                state.held = nil
                items[raw] = state
                continue
            }
            if state.link != nil && state.link != found.link {
                state = LinkedState(change: state.change, retitle: state.retitle)
            }
            state.link = found.link
            state.removed = nil
            state.check = nil
            if state.when == nil, observation.base != nil, let outside = found.moment,
               let earlier = earlierSprint(of: item, on: outside, in: plan) {
                // A new sprint saved before anything was recorded: this is the day it has not been moved from
                // yet, which the preview's batch does.
                state.when = outside.text
                state.base = earlier
                moved = true
            }
            var side = Side(observation: observation, found: found, state: state, sprintMoved: moved)
            side.write.key = observation.key
            sides.append(side)
        }
        settleDone(item, &sides, plan: &plan, automatic: automatic)
        settleMoment(item, &sides, plan: &plan, today: today, automatic: automatic)
        settleTitle(item, &sides, plan: &plan, today: today, automatic: automatic)
        for var side in sides {
            side.state.check = side.checks.isEmpty ? nil : side.checks.joined(separator: " ")
            items[side.observation.key.raw] = side.state
            if side.write.moment != nil || side.write.done != nil || side.write.title != nil { writes.append(side.write) }
        }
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

    private static func settleDone(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, automatic: Bool) {
        for index in sides.indices {
            guard let outside = sides[index].found.done, let mine = plan.linkedDone(item) else { continue }
            var result = verdict(plan: mine, outside: outside, synced: sides[index].state.done, matches: ==)
            // Hub already shows a to-do with its reminder's tick, recorded or not.
            if result == .check && item.kind == .todo { result = .adopt }
            switch result {
            case .same, .record: sides[index].state.done = outside
            case .adopt where automatic:
                plan.setLinkedDone(outside, item)
                sides[index].state.done = outside
            case .write where automatic && sides[index].found.writable && !sides[index].sprintMoved:
                sides[index].write.done = mine
            case .check where automatic:
                sides[index].checks.append(outside ? "It is ticked in \(sides[index].app.name) and open in Hub."
                                           : "It is open in \(sides[index].app.name) and ticked in Hub.")
            default: break
            }
        }
    }

    private static func settleMoment(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, today: String,
                                     automatic: Bool) {
        if automatic {
            for index in sides.indices {
                if let mixed = sides[index].found.mixed {
                    sides[index].checks.append("\(sides[index].app.name) has \(mixed). Hub keeps one time, so it changes nothing.")
                }
            }
        }
        guard var mine = plan.linkedMoment(item) else { return }
        // What is finished is not re-dated; agreement is still recorded.
        let acts = automatic && plan.linkedDone(item) != true
        func result(_ side: Side, _ mine: LinkedMoment) -> SyncVerdict? {
            side.found.moment.map {
                verdict(plan: mine, outside: $0, synced: side.state.when.flatMap(LinkedMoment.init(text:)),
                        matches: { $0.matches($1) })
            }
        }
        let adopting = sides.indices.filter { result(sides[$0], mine) == .adopt }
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
            guard let outside = sides[index].found.moment, let verdict = result(sides[index], mine) else { continue }
            switch verdict {
            case .same, .record:
                sides[index].state.when = outside.text
                sides[index].state.base = sides[index].observation.base
            case .write where acts && sides[index].found.writable && !sides[index].sprintMoved && !held
                    && item.kind != .routine:
                sides[index].write.moment = mine
            case .check where acts:
                sides[index].checks.append("Hub has \(words(mine)) and \(sides[index].app.name) has \(words(outside)). Make them match and Hub carries on.")
            default: break
            }
        }
    }

    private static func settleTitle(_ item: LinkedItem, _ sides: inout [Side], plan: inout PlanData, today: String,
                                    automatic: Bool) {
        // A checkpoint's and a routine's titles are Hub's wording: a changed one is shown, never taken.
        let theirs = item.kind == .todo || item.kind == .roadmap
        for index in sides.indices {
            guard let outside = sides[index].found.title, !outside.isEmpty, let mine = plan.linkedTitle(item) else { continue }
            let app = sides[index].app.name
            switch verdict(plan: mine, outside: outside, synced: sides[index].state.title, matches: ==) {
            case .same, .record: sides[index].state.title = outside
            case .adopt where automatic:
                guard theirs else {
                    sides[index].checks.append("\(app) calls it “\(outside)”. Hub keeps its own wording.")
                    continue
                }
                plan.setLinkedTitle(outside, item)
                sides[index].state.title = outside
                let unread = sides[index].state.retitle.flatMap { $0.seen == true ? nil : $0 }
                sides[index].state.retitle = LinkedChange(on: today, from: unread?.from ?? mine, to: outside)
            case .write where automatic && theirs && sides[index].found.writable
                    && !holds(sides[index].state, plan, item).title:
                sides[index].write.title = mine
            case .check where automatic:
                sides[index].checks.append("Hub calls it “\(mine)” and \(app) “\(outside)”.")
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
