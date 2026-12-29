import Foundation
import HubCore

/// What Hub may delete, or must only point out, among the reminders and events already in Apple's apps.
/// Plain values in and out, so each rule runs in a test without EventKit (29 Dec 2026). A title or notes
/// are never a reason to delete anything: only the link Hub wrote, or the identifier this plan saved.
extension HealthCalendarPlanner {
    /// A reminder or an event, as far as these rules read it.
    struct Record: Equatable {
        /// `calendarItemIdentifier`.
        var id: String
        /// Every identifier a checkpoint may have saved for it.
        var linkIDs: [String] = []
        var title = ""
        var url: URL?
        /// Its own due or start day, "yyyy-MM-dd", in the zone it was written in.
        var day: String?
        var start: Date?
        /// The Reminders list or the calendar holding it.
        var listID = ""
        var completed = false
        var repeats = false
        /// One occurrence of a repeating event that was changed on its own. EventKit gives it no
        /// recurrence rule and an identifier of its own (iOS 27.0, 29 Dec 2026).
        var detached = false
        /// The same for every occurrence of one series, detached ones included; see `seriesKey`.
        var seriesID = ""

        /// A Hub block is made as a single event. Once it repeats, or is an occurrence of one that
        /// does, the person has made it theirs.
        var madeRepeating: Bool { repeats || detached }
    }

    /// One preview row about a record Hub does not rewrite.
    struct Finding: Equatable {
        let recordID: String
        /// "Remove" and "Remove future" delete on Apply; "Check" is only shown.
        let action: String
        let detail: String
    }

    /// How far a deletion reaches. A checkpoint block is one event; a routine goes from its next occurrence.
    enum RemovalSpan: Equatable { case thisOccurrence, thisAndFuture }
    static let blockRemovalSpan = RemovalSpan.thisOccurrence
    static let seriesRemovalSpan = RemovalSpan.thisAndFuture

    static let checkpointBlockPrefix = "Health checkpoint · "

    /// EventKit gives a changed occurrence its series' external identifier with "/RID=…" added, and an
    /// identifier of its own; a "this and future" edit gets a new external identifier, so a split series
    /// stays two (iOS 27.0 local calendar, 29 Dec 2026).
    static func seriesKey(external: String?, item: String, detached: Bool) -> String {
        guard let external, !external.isEmpty else { return item }
        guard detached, let suffix = external.range(of: "/RID=", options: .backwards) else { return external }
        return String(external[..<suffix.lowerBound])
    }

    /// The row for a block the person made repeat: Hub neither rewrites nor removes any part of it.
    static func madeRepeatingDetail(_ record: Record) -> String {
        (record.day.map { "Dated \($0)." } ?? "It has no date.") + " You made this block repeat; Hub leaves it alone."
    }

    // MARK: what Apply would change

    /// What a reminder or a block holds, as far as Hub writes it, so that what it would write can be
    /// compared with what is there.
    struct Written: Equatable {
        var title = "", notes = "", url = ""
        /// A reminder's due date and a block's start and end, as `moment` gives them.
        var begins = "", ends = ""
        var alarms: [String] = []
        var zone = ""
        var completed = false
        var allDay = false
    }

    /// The fields Hub sets and the zone. Read back, a reminder's components carry an era, a weekday and
    /// more, so they are not equal to the ones written (iOS 27.0, 29 Dec 2026).
    static func moment(_ parts: DateComponents?) -> String {
        guard let parts else { return "" }
        let fields = [parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second].map { String($0 ?? 0) }
        return (fields + [(parts.timeZone ?? parts.calendar?.timeZone)?.identifier ?? ""]).joined(separator: " ")
    }
    /// To the whole second: EventKit drops the fraction of an event's date.
    static func moment(_ date: Date?) -> String { date.map { String($0.timeIntervalSinceReferenceDate.rounded(.down)) } ?? "" }
    static func alarm(offset: TimeInterval, at: Date?) -> String { at.map { "at " + moment($0) } ?? "offset \(Int(offset))" }

    /// "Keep" writes nothing. An item Hub would write as it already stands is still an "Update" until
    /// the plan has saved which item it is, because Apply is what saves that. The note says what the row
    /// would not otherwise: that a reminder gets completed.
    static func change(found: Written?, wanted: Written, linked: Bool) -> (action: String, note: String) {
        guard var found else { return ("Create", "") }
        let completes = wanted.completed && !found.completed
        found.alarms.sort()
        var wanted = wanted
        wanted.alarms.sort()
        if found == wanted && linked { return ("Keep", "") }
        return ("Update", completes ? " It will be marked completed." : "")
    }

    // MARK: cycles and links

    static func currentCycleKey(_ workspace: HealthWorkspace) -> String { workspace.cycleID ?? workspace.startDate }

    /// A cycle never given an identifier is named by its first day in Hub's links. An update or an import
    /// can move that day without archiving it, so a key of this shape is taken as Hub's own earlier one.
    static func isUnnamedCycleKey(_ key: String) -> Bool { HealthEngine.date(key) != nil }

    static func isUnknownCycle(_ key: String, in workspace: HealthWorkspace) -> Bool {
        key != currentCycleKey(workspace) && !workspace.endedCycleKeys.contains(key)
    }

    /// The checkpoint and cycle a link names; nil unless it is exactly a link Hub writes.
    static func checkpointLink(_ url: URL?) -> (id: String, cycle: String?)? {
        guard let url else { return nil }
        let parts = url.pathComponents
        guard parts.count == 3 || parts.count == 4, parts[1] == "milestone" else { return nil }
        let id = parts[2], cycle = parts.count == 4 ? parts[3] : nil
        return url == marker("milestone", id, cycle: cycle) ? (id, cycle) : nil
    }

    /// A checkpoint reminder or block Hub made that no longer belongs to the sprint.
    struct Leftover: Equatable {
        /// The checkpoint the link names.
        let checkpointID: String
        /// Its checkpoint is gone from the sprint, rather than left from an earlier start date.
        let removed: Bool
        /// Another device running its own copy of the plan can have made the same link, and this one
        /// cannot tell, so the preview says so before anything is deleted.
        var reason: String {
            (removed ? "Its checkpoint was removed from the sprint." : "Left over from another start date.")
                + " If another device runs this sprint, check it there first."
        }
    }

    /// Read from the link; nil when it belongs, or when this plan does not know its checkpoint or its
    /// cycle. Unknown ones are left alone: another device's own plan can have made them.
    static func leftover(_ url: URL?, in workspace: HealthWorkspace) -> Leftover? {
        guard let link = checkpointLink(url) else { return nil }
        if workspace.droppedCheckpointIDs.contains(link.id) {
            if let cycle = link.cycle, isUnknownCycle(cycle, in: workspace), !isUnnamedCycleKey(cycle) { return nil }
            return Leftover(checkpointID: link.id, removed: true)
        }
        guard let cycle = link.cycle, workspace.endedCycleKeys.contains(cycle),
              workspace.milestones.contains(where: { $0.id == link.id }) else { return nil }
        return Leftover(checkpointID: link.id, removed: false)
    }

    // MARK: what a removal row says

    /// Whether a title is none this plan has given the checkpoint. False when the plan no longer holds any.
    static func retitled(_ title: String, checkpoint id: String, prefix: String, in workspace: HealthWorkspace) -> Bool {
        let held = workspace.milestones + workspace.archivedCycles.flatMap(\.milestones)
        let known = Set(held.filter { $0.id == id }.map { prefix + $0.title })
        if !title.hasPrefix(prefix) { return true }
        return !known.isEmpty && !known.contains(title)
    }

    /// The row is the only safeguard before a deletion, so it carries the item's own day and says when its
    /// title is no longer Hub's.
    static func rowDetail(_ why: String, record: Record, checkpoint id: String, prefix: String,
                          ending: String, in workspace: HealthWorkspace) -> String {
        [record.day.map { "Dated \($0)." } ?? "It has no date.",
         retitled(record.title, checkpoint: id, prefix: prefix, in: workspace) ? "Its title was changed since Hub wrote it." : nil,
         why, ending].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: reminders

    /// Checkpoints that have their reminder, get one now, or are done. An old reminder of any other may be
    /// the only one there is.
    static func settled(writing: [String], keptCompleted: [String], in workspace: HealthWorkspace) -> Set<String> {
        Set(writing).union(keptCompleted).union(workspace.milestones.filter(\.completed).map(\.id))
    }

    /// `linked` are the identifiers checkpoints have saved; `kept` the reminders this Apply rewrites.
    static func reminderFindings(_ records: [Record], listID: String, linked: Set<String>, kept: Set<String>,
                                 settled: Set<String>, in workspace: HealthWorkspace) -> [Finding] {
        let saved = linked.subtracting([""])
        return records.sorted { $0.id < $1.id }.compactMap { record in
            guard record.listID == listID, !record.completed, !record.repeats, !kept.contains(record.id),
                  saved.isDisjoint(with: record.linkIDs), let link = checkpointLink(record.url) else { return nil }
            if let left = leftover(record.url, in: workspace) {
                guard left.removed || settled.contains(left.checkpointID) else { return nil }
                return Finding(recordID: record.id, action: "Remove",
                               detail: rowDetail(left.reason, record: record, checkpoint: link.id, prefix: "",
                                                 ending: "The reminder is deleted.", in: workspace))
            }
            // Perhaps made before an older plan was restored: Apply would add a second one beside it.
            guard let cycle = link.cycle, isUnknownCycle(cycle, in: workspace) else { return nil }
            return Finding(recordID: record.id, action: "Check",
                           detail: rowDetail("Made for a sprint this plan does not know, perhaps on another device.",
                                             record: record, checkpoint: link.id, prefix: "",
                                             ending: "It stays. Delete it in Reminders if it is a copy.", in: workspace))
        }
    }

    // MARK: checkpoint blocks

    /// A checkpoint's own future block left on a date the checkpoint no longer has.
    struct Stranded: Equatable {
        /// "Remove future" deletes on Apply; "Check" is only shown.
        let action: String
        let reason: String
    }

    /// Only a block this plan has linked: another device's block carries the same link, and only the saved
    /// id tells them apart. Nil for an upcoming checkpoint, whose block is moved instead.
    static func stranded(_ url: URL?, eventID: String, eventDay: String, today: String, in workspace: HealthWorkspace) -> Stranded? {
        guard !eventID.isEmpty, let milestone = workspace.milestones.first(where: { $0.calendarEventID == eventID }),
              milestone.dayOffset != nil, milestone.fixedDate?.isEmpty ?? true, url == marker("milestone", milestone.id),
              let day = HealthEngine.scheduledDate(for: milestone, in: workspace), day != eventDay else { return nil }
        if milestone.completed { return Stranded(action: "Remove future", reason: "Its checkpoint is recorded, and this block is on another date.") }
        // Perhaps moved by hand to make up a missed checkpoint, so it is not Hub's to delete.
        guard day < today else { return nil }
        return Stranded(action: "Check", reason: "Its checkpoint's date has passed and this block is still ahead. Delete it in Calendar if it is not wanted.")
    }

    /// Future blocks in the chosen calendar that carry Hub's checkpoint link. Only a single one is ever
    /// removed; a repeating one, or a changed occurrence, is only shown.
    static func blockFindings(_ records: [Record], calendarID: String, linked: Set<String>, now: Date,
                              in workspace: HealthWorkspace) -> [Finding] {
        let saved = linked.subtracting([""])
        return records.compactMap { record in
            guard record.listID == calendarID, let start = record.start, start >= now,
                  let link = checkpointLink(record.url), link.cycle == nil else { return nil }
            if record.madeRepeating {
                let gone = leftover(record.url, in: workspace)?.removed == true
                    ? " Its checkpoint was removed from the sprint. Delete it in Calendar if it is not wanted." : ""
                return Finding(recordID: record.id, action: "Check", detail: madeRepeatingDetail(record) + gone)
            }
            let isLinked = !saved.isDisjoint(with: record.linkIDs)
            let stranded = stranded(record.url, eventID: record.linkIDs.first ?? "", eventDay: record.day ?? "",
                                    today: HealthEngine.dateString(now), in: workspace)
            // A linked block is never a leftover by its link, only by the date its checkpoint now has.
            let why = stranded?.reason ?? (isLinked ? nil : leftover(record.url, in: workspace)?.reason)
            guard let why else { return nil }
            let action = stranded?.action ?? "Remove future"
            return Finding(recordID: record.id, action: action,
                           detail: rowDetail(why, record: record, checkpoint: link.id, prefix: checkpointBlockPrefix,
                                             ending: action == "Check" ? "It stays." : "The block is deleted.", in: workspace))
        }
    }

    /// `blockFindings`, each kept with the very item it was judged from. Occurrences of one event share an
    /// identifier, so finding it again by id could delete a different one from the one listed (29 Dec 2026).
    /// A repeating block is listed once, by its next occurrence, and not at all when `rowed` names its
    /// checkpoint, which then has a row already.
    static func judgedBlocks<Item>(_ items: [Item], record: (Item) -> Record, calendarID: String, linked: Set<String>,
                                   now: Date, in workspace: HealthWorkspace, rowed: Set<String> = []) -> [(item: Item, finding: Finding)] {
        var listed: Set<String> = []
        return items.flatMap { item -> [(item: Item, finding: Finding)] in
            let value = record(item)
            return blockFindings([value], calendarID: calendarID, linked: linked, now: now, in: workspace).compactMap { finding in
                if finding.action == "Check", value.madeRepeating,
                   rowed.contains(checkpointLink(value.url)?.id ?? "") || !listed.insert(value.seriesID.isEmpty ? value.id : value.seriesID).inserted {
                    return nil
                }
                return (item, finding)
            }
        }
    }

    enum BlockMatch: Equatable {
        case conflict(String)
        /// The person made it their own: listed as "Check", never rewritten and never removed.
        case theirs(String)
        /// Rewrite `existing`, or create one when it is nil.
        case write(existing: String?, keepsPast: Bool)
    }

    /// Which event a checkpoint's block is. `linked` are the events its saved identifier finds, `marked`
    /// the future ones carrying its link.
    static func blockMatch(savedID: String?, linked: [Record], marked: [Record], calendarID: String,
                           url: URL, now: Date) -> BlockMatch {
        // Before every other question: nothing of a block made repeating is written, and no second block
        // is made beside it. The row names its next occurrence.
        let repeating = (linked + marked).filter(\.madeRepeating).sorted { ($0.start ?? now) < ($1.start ?? now) }
        if let shown = repeating.first(where: { ($0.start ?? now) >= now }) ?? repeating.last {
            return .theirs(madeRepeatingDetail(shown))
        }
        if linked.count > 1 { return .conflict("The stored identifier matches several calendar events.") }
        // Hub's own block already in the past stays as history, and the new date gets a new one, as a
        // finished reminder does. Without this a moved sprint left its passed checkpoints in conflict.
        let passed = linked.first.map { ($0.start ?? now) < now && $0.url == url } ?? false
        let byID = passed ? nil : linked.first
        // Against the linked block even when it is past: a future one under the same checkpoint that this
        // plan did not link may be another device's, and must not be taken over.
        if let saved = linked.first, let other = marked.first, saved.id != other.id {
            return .conflict("Saved identifier and Hub marker identify different events. Both were retained.")
        }
        if let byID, byID.listID != calendarID { return .conflict("Linked event belongs to another calendar.") }
        if marked.count > 1 { return .conflict("Several owned events match this milestone.") }
        let match = byID ?? marked.first
        if let savedID, !savedID.isEmpty, match == nil, !passed {
            return .conflict("Legacy event identifier not found. Skipped to avoid a duplicate.")
        }
        if let match, (match.start ?? now) < now || (match.url != nil && match.url != url) {
            return .conflict("Linked event is past or has another owner URL. It was retained.")
        }
        return .write(existing: match?.id, keepsPast: passed)
    }

    /// A link to a deleted block would read as a conflict if its checkpoint were unticked later.
    static func clearingBlockLinks(_ workspace: HealthWorkspace, removed: Set<String>) -> HealthWorkspace {
        var result = workspace
        for index in result.milestones.indices where removed.contains(result.milestones[index].calendarEventID ?? "") {
            result.milestones[index].calendarEventID = nil
        }
        return result
    }

    // MARK: plain values

    /// Whether a series is Hub's to end: its regular occurrences carry the link, not only a changed one.
    /// Those ahead decide; a past link counts only when no regular occurrence is left ahead.
    static func isHubSeries(_ series: [Occurrence], now: Date) -> Bool {
        let regular = series.filter { !$0.detached }
        let ahead = regular.filter { ($0.start ?? now) >= now }
        return (ahead.isEmpty ? regular : ahead).contains { isRoutineMarker(URL(string: $0.marker)) }
    }

    /// Why one changed occurrence of a routine series is the person's own, so that it is never removed;
    /// nil when it goes with its series, as one only moved in time does. `series` is every occurrence of
    /// it that was read, past ones too.
    static func keptOccurrenceReason(_ occurrence: Occurrence, in series: [Occurrence], now: Date) -> String? {
        guard occurrence.detached else { return nil }
        guard isRoutineMarker(URL(string: occurrence.marker)) else { return "You removed Hub's link from this occurrence; Hub leaves it." }
        guard isHubSeries(series, now: now), let regular = series.last(where: { !$0.detached && isRoutineMarker(URL(string: $0.marker)) }) else {
            return "Only this changed occurrence of its series carries Hub's link; Hub leaves it."
        }
        guard occurrence.title == regular.title else { return "You renamed this occurrence; Hub leaves it." }
        return occurrence.notes == regular.notes ? nil : "You changed this occurrence's notes; Hub leaves it."
    }

    /// What to delete to end one series from now on, in the order to delete it. "This and future" also
    /// takes every changed occurrence first dated at or after the one it starts from, wherever that has
    /// been moved since, even into the past (iOS 27.0, 29 Dec 2026). So it starts after the last one that
    /// must stay (the person's own, or one now in the past), and the occurrences before that go one by one.
    static func seriesRemoval<Item>(_ items: [Item], detached: (Item) -> Bool, kept: (Item) -> Bool,
                                    start: (Item) -> Date, original: (Item) -> Date, now: Date) -> [(item: Item, span: RemovalSpan)] {
        let ahead = items.filter { start($0) >= now }.sorted { start($0) < start($1) }
        let regular = ahead.filter { !detached($0) }
        let moved = ahead.filter { detached($0) && !kept($0) }
        let stays = items.filter { detached($0) && (kept($0) || start($0) < now) }.map { original($0) }.max()
        let cut = regular.firstIndex { item in stays.map { original(item) > $0 } ?? true }
        return (moved + regular.prefix(cut ?? regular.count)).map { ($0, blockRemovalSpan) }
            + (cut.map { [(regular[$0], seriesRemovalSpan)] } ?? [])
    }

    /// The day an instant falls on where it was written, so a block read after travelling keeps its date.
    static func day(of date: Date, zone: TimeZone?) -> String {
        var calendar = HealthEngine.calendar
        if let zone { calendar.timeZone = zone }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
