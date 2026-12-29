import Foundation
import HubCore

/// The EventKit-free half of the Health Calendar preview: which Hub routine series to keep,
/// create, replace or remove, and with what title, length, alerts and signature.
/// HubScheduleService maps EKEvents in and out, so these decisions are unit-tested without
/// Calendar access.
enum HealthCalendarPlanner {
    /// Every routine occurrence alerts 10 minutes before and again at its start.
    static let routineAlarmOffsets: [TimeInterval] = [-10 * 60, 0]
    /// A checkpoint block alerts once, at its start.
    static let milestoneAlarmOffsets: [TimeInterval] = [0]
    static let milestoneMinutes = 30

    /// One future occurrence of an event in the selected calendar.
    struct Occurrence: Equatable {
        /// Shared by every occurrence of one recurring series.
        let seriesID: String
        /// The event's URL; empty when it has none. Hub's own series carry a hub://health marker.
        let marker: String
        let notes: String?
        let title: String?
        /// When this occurrence starts; nil when unknown.
        var start: Date? = nil
        /// The series' days, Calendar weekdays 1 Sunday ... 7 Saturday, empty for every day; nil
        /// when the event does not repeat daily or weekly, so it is never adopted as a routine.
        var weekdays: [Int]? = nil
        /// An occurrence of the series that was changed on its own.
        var detached = false
        /// The occurrence's own identifier, for the row of one Hub leaves alone.
        var id = ""
    }
    struct RoutineAddition: Equatable {
        let habit: HealthHabit
        let marker: URL
        let title: String
        let start: Date
        /// The recurrence end: one second before the day after the sprint's last day.
        let end: Date
        let minutes: Int
        let signature: String
    }
    struct RoutinePlan {
        var rows: [HubSchedulePreviewRow] = []
        var additions: [RoutineAddition] = []
        /// Series whose future occurrences are removed, from their first future occurrence on.
        var removals: [String] = []
    }

    // MARK: Where Calendar blocks go

    /// A calendar reduced to what the destination rule reads, so the rule is tested without EventKit.
    struct CalendarCandidate: Equatable {
        let id: String
        let title: String
        let isICloud: Bool
        let writable: Bool
    }
    /// The owner's rule (26 Nov 2026): never the shared "Family" calendar; by default the iCloud
    /// calendar named "Calendar". "Hub Health" is no longer created.
    static let excludedCalendarTitle = "Family"
    static let automaticCalendarTitle = "Calendar"

    /// The one Family rule for every path that writes to Calendar (Health blocks, Ask Hub, Siri):
    /// the title trimmed and compared ignoring case.
    nonisolated static func isExcluded(_ title: String) -> Bool { sameTitle(title, excludedCalendarTitle) }
    /// Whether a calendar is titled "Calendar", by the same comparison.
    nonisolated static func isAutomaticTitle(_ title: String) -> Bool { sameTitle(title, automaticCalendarTitle) }
    private nonisolated static func sameTitle(_ title: String, _ expected: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(expected) == .orderedSame
    }
    /// What the destination picker lists: writable calendars, never Family.
    static func eventDestinations(_ calendars: [CalendarCandidate]) -> [CalendarCandidate] {
        calendars.filter { $0.writable && !isExcluded($0.title) }
    }
    /// Where Calendar blocks go. A saved choice is honoured while it is writable and not Family
    /// (else an error says to choose again); with none saved, only the one writable iCloud calendar
    /// titled "Calendar". The system default is never a stand-in: it can be another account's or
    /// Family. nil means the owner has to choose in Connections; nothing is saved for them.
    static func eventDestination(_ calendars: [CalendarCandidate], savedID: String) throws -> CalendarCandidate? {
        guard !savedID.isEmpty else { return try automaticEventDestination(calendars) }
        if let saved = eventDestinations(calendars).first(where: { $0.id == savedID }) { return saved }
        if calendars.contains(where: { $0.id == savedID && isExcluded($0.title) }) {
            throw HubScheduleError.message("Hub never writes to the Family calendar. Choose Automatic or another calendar.")
        }
        throw HubScheduleError.message("The selected destination is missing or read only. Choose an available list or calendar before previewing.")
    }
    /// The automatic destination: the one writable iCloud "Calendar", else none. Two are ambiguous
    /// and refused.
    static func automaticEventDestination(_ calendars: [CalendarCandidate]) throws -> CalendarCandidate? {
        let named = eventDestinations(calendars).filter { $0.isICloud && isAutomaticTitle($0.title) }
        if named.count > 1 {
            throw HubScheduleError.message("Several iCloud calendars are named Calendar. Choose the intended one in Connections.")
        }
        return named.first
    }

    static func marker(_ kind: String, _ id: String, cycle: String? = nil) -> URL {
        HubLink.health(kind, id, cycle: cycle)
    }
    static func isRoutineMarker(_ url: URL?) -> Bool {
        url?.scheme == "hub" && url?.host == "health" && url?.pathComponents.dropFirst().first == "routine"
    }
    /// An event no Hub build wrote: no hub:// URL at all.
    static func isOwnersEvent(_ occurrence: Occurrence) -> Bool {
        URL(string: occurrence.marker)?.scheme != "hub"
    }

    // MARK: Adopting the owner's own series

    /// Lowercased, single-spaced, without a leading "Health · ", so "Health · Morning walk" and a
    /// routine titled "Morning walk" name the same block.
    static func comparableTitle(_ title: String) -> String {
        let spaced = title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let prefix = "health · "
        return spaced.hasPrefix(prefix) ? String(spaced.dropFirst(prefix.count)) : spaced
    }
    /// Every day of the week reads as daily, so [] and [1...7] compare equal.
    static func comparableWeekdays(_ days: [Int]) -> Set<Int> {
        let set = Set(days)
        return set.count == 7 ? [] : set
    }
    /// "05:30" for a date, the form routine times are stored in.
    static func clockTime(_ date: Date) -> String {
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
    /// A sprint's series may already be in Calendar, made by hand. A repeating event of the
    /// person's own is the same block as a routine when the title (with or without "Health · "), the days
    /// and the start time all match; Hub then keeps theirs and adds no copy.
    static func adopts(_ occurrence: Occurrence, _ habit: HealthHabit) -> Bool {
        guard isOwnersEvent(occurrence), let title = occurrence.title, let start = occurrence.start,
              let days = occurrence.weekdays, !habit.time.isEmpty else { return false }
        return comparableTitle(title) == comparableTitle(habit.title)
            && comparableWeekdays(days) == comparableWeekdays(habit.weekdays)
            && clockTime(start) == habit.time
    }
    static func routineTitle(_ habit: HealthHabit) -> String { "Health · \(habit.title)" }
    static func alertsText(_ offsets: [TimeInterval]) -> String {
        offsets.map { $0 == 0 ? "at start" : "\(Int(-$0 / 60)) min before" }.joined(separator: ", ")
    }
    /// Written to the event's notes. v2 adds the title, length and alerts, so a series written by
    /// an earlier build (15 minutes, no alerts) no longer matches and is replaced on Apply.
    static func routineSignature(_ habit: HealthHabit, workspace: HealthWorkspace) -> String {
        """
        Hub Health routine v2
        Cycle: \(workspace.startDate) · \(workspace.cycleID ?? "legacy")
        Through: \(HealthEngine.endDate(in: workspace) ?? "")
        Schedule: \(habit.time)|\(habit.weekdays.sorted())|\(habit.calendarMinutes) min
        Title: \(routineTitle(habit))
        Alerts: \(alertsText(routineAlarmOffsets))
        """
    }
    static func milestoneDetail(day: String) -> String {
        "Planning block · \(day) \(HubCalendar.timeZoneName), \(HubFormat.duration(minutes: milestoneMinutes)), alert at start; no appointment booked."
    }
    static func dueDate(_ date: String, time: String) -> Date? {
        guard let day = HealthEngine.date(date) else { return nil }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return HealthEngine.calendar.date(bySettingHour: parts.first ?? 9, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: day)
    }
    static func firstRoutineDate(_ habit: HealthHabit, start: Date, end: Date, now: Date) -> Date? {
        var day = max(start, HealthEngine.calendar.startOfDay(for: now))
        while day <= end {
            if let result = dueDate(HealthEngine.dateString(day), time: habit.time), result >= now,
               habit.weekdays.isEmpty || habit.weekdays.contains(HealthEngine.calendar.component(.weekday, from: day)) { return result }
            guard let next = HealthEngine.calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }

    /// `occurrences` are events in start order, past ones included: those say whose a series is, and only
    /// what starts from `now` on is shown or written. `stamp` gives a series' revision string.
    static func routines(workspace: HealthWorkspace, occurrences: [Occurrence], now: Date, replacing: Set<String> = [],
                         stamp: (String) -> String) -> RoutinePlan {
        var plan = RoutinePlan()
        guard let start = HealthEngine.date(workspace.startDate), let endString = HealthEngine.endDate(in: workspace),
              let lastDay = HealthEngine.date(endString),
              let end = HealthEngine.calendar.date(byAdding: .day, value: 1, to: lastDay) else { return plan }
        func row(_ id: String, _ title: String, _ action: String, _ detail: String, revision: String = "") {
            plan.rows.append(HubSchedulePreviewRow(id: id, title: title, action: action, detail: detail, revision: revision))
        }
        let series = Dictionary(grouping: occurrences, by: \.seriesID)
        let ahead = occurrences.filter { ($0.start ?? now) >= now }
        func own(_ occurrence: Occurrence) -> String? {
            keptOccurrenceReason(occurrence, in: series[occurrence.seriesID] ?? [], now: now)
        }
        func day(_ occurrence: Occurrence) -> String { occurrence.start.map { HealthEngine.dateString($0) } ?? "" }
        let hubSeries = Set(series.filter { isHubSeries($0.value, now: now) }.keys)
        /// Series with something of Hub's still ahead, so that there is something to end.
        let removable = Set(ahead.filter { hubSeries.contains($0.seriesID) && own($0) == nil }.map(\.seriesID))
        for occurrence in ahead where (series[occurrence.seriesID] ?? []).contains(where: { isRoutineMarker(URL(string: $0.marker)) }) {
            if let why = own(occurrence) {
                row("routine-check-\(occurrence.id)", occurrence.title ?? "Hub routine", "Check", "Dated \(day(occurrence)). \(why)")
            }
        }
        let groups = Dictionary(grouping: ahead.filter { isRoutineMarker(URL(string: $0.marker)) }, by: \.marker)
        let ownersEvents = ahead.filter(isOwnersEvent)
        /// A series that goes, goes with the occurrences its owner only moved; each is named.
        func movedAlong(_ seriesID: String) -> String {
            let names = ahead.filter { $0.seriesID == seriesID && $0.detached && own($0) == nil }
                .map { "\(day($0)) \($0.title ?? "Hub routine")" }
            return names.isEmpty ? "" : " Also removes what you moved: \(names.joined(separator: ", "))."
        }
        var keepMarkers = Set<String>()
        var adoptedMarkers = Set<String>()
        for habit in workspace.habits where habit.enabled {
            let id = "routine-\(habit.id)"
            if habit.appleCoverage != nil {
                row(id, habit.title, "Skip", "Apple's own app reminds about this, so Hub adds no block."); continue
            }
            if habit.requiresClinicalConfirmation {
                row(id, habit.title, "Skip", "Clinical routines are not mirrored into Calendar. Use the reviewed care plan."); continue
            }
            guard !habit.time.isEmpty, let first = firstRoutineDate(habit, start: start, end: lastDay, now: now) else {
                row(id, habit.title, "Skip", "No upcoming timed occurrence within this sprint."); continue
            }
            let url = marker("routine", habit.id, cycle: workspace.cycleID ?? workspace.startDate)
            if ownersEvents.contains(where: { adopts($0, habit) }) {
                // Hub's own copy of the same block, from an earlier Apply, goes from now on.
                adoptedMarkers.insert(url.absoluteString)
                row(id, habit.title, "Keep", "Your own series in Calendar matches this block (title, days and time). Hub adds no copy."); continue
            }
            keepMarkers.insert(url.absoluteString)
            // A series of which only the person's own occurrences are left is not the habit's series: read
            // as that, it kept a sprint "existing" while Apply removed the only live one (29 Dec 2026).
            let matches = (groups[url.absoluteString] ?? []).filter { removable.contains($0.seriesID) }
            if Set(matches.map(\.seriesID)).count > 1 {
                row(id, habit.title, "Conflict", "Several owned series share this marker. Resolve duplicate series in Calendar."); continue
            }
            let signature = routineSignature(habit, workspace: workspace)
            // The person's own occurrence says nothing about the series.
            let current = matches.first { !$0.detached } ?? matches.first { own($0) == nil }
            if let match = current, !replacing.contains(habit.id), LinkedSync.seriesIsCurrent(notes: match.notes, signature: signature,
                                                              time: match.start.map(clockTime), habitTime: habit.time) {
                row(id, habit.title, "Keep", "Existing future series through \(endString).", revision: stamp(match.seriesID)); continue
            }
            if let match = current, !plan.removals.contains(match.seriesID) { plan.removals.append(match.seriesID) }
            let repeats = habit.weekdays.isEmpty || Set(habit.weekdays).count == 7 ? "Daily" : "Weekly"
            row(id, habit.title, matches.isEmpty ? "Create" : "Replace future",
                "\(repeats) routine from \(HealthEngine.dateString(first)) through \(endString), \(habit.time) \(HubCalendar.timeZoneName), "
                + "\(HubFormat.duration(minutes: habit.calendarMinutes)), alerts 10 min before and at start. Past occurrences retained."
                + (current.map { movedAlong($0.seriesID) } ?? ""),
                revision: current.map { stamp($0.seriesID) } ?? "")
            plan.additions.append(RoutineAddition(habit: habit, marker: url, title: routineTitle(habit), start: first,
                                                  end: end.addingTimeInterval(-1), minutes: habit.calendarMinutes, signature: signature))
        }
        // A series is removed once even when its occurrences carry several markers (a detached
        // occurrence edited elsewhere); removing the same event twice would fail the whole apply.
        // A series is ended when it is of a sprint this plan has had, or of an unnamed sprint (keyed by its
        // start day) for a habit in this plan. Another device's cycle id is left alone. Its unnamed sprint
        // cannot be told from this one's earlier start, so each removal row says to check there (29 Dec 2026).
        let habitIDs = Set(workspace.habits.map(\.id))
        func isKnown(_ marker: String) -> Bool {
            guard let parts = URL(string: marker)?.pathComponents, parts.count == 4 else { return false }
            return !isUnknownCycle(parts[3], in: workspace) || (habitIDs.contains(parts[2]) && isUnnamedCycleKey(parts[3]))
        }
        let knownSeries = Set(groups.filter { isKnown($0.key) }.values.flatMap { $0.map(\.seriesID) })
        var unknownSeries: Set<String> = []
        for (url, series) in groups.sorted(by: { $0.key < $1.key }) where !keepMarkers.contains(url) {
            for (seriesID, items) in Dictionary(grouping: series, by: \.seriesID).sorted(by: { $0.key < $1.key }) {
                // Named after what goes: a renamed occurrence that stays would say the person's own
                // appointment is being removed (review of 29 Dec 2026).
                guard removable.contains(seriesID),
                      let first = items.first(where: { !$0.detached }) ?? items.first(where: { own($0) == nil }) ?? items.first,
                      !plan.removals.contains(seriesID) else { continue }
                guard knownSeries.contains(seriesID) else {
                    if unknownSeries.insert(seriesID).inserted {
                        row("unknown-\(seriesID)", first.title ?? "Hub routine", "Check",
                            "Made for a sprint this plan does not know, perhaps on another device, so it stays beside this plan's own. Delete it in Calendar if it is a copy.",
                            revision: stamp(seriesID))
                    }
                    continue
                }
                plan.removals.append(seriesID)
                let why = adoptedMarkers.contains(url) ? "Hub's copy of a block you already keep in Calendar."
                    : "Owned series from another cycle or disabled routine. If another device runs this sprint, check it there first."
                let next = items.filter { own($0) == nil }.compactMap(\.start).min().map { "Next on \(HealthEngine.dateString($0)). " } ?? ""
                row("remove-\(seriesID)", first.title ?? "Hub routine", "Remove future",
                    "\(next)\(why) Past occurrences retained.\(movedAlong(seriesID))", revision: stamp(seriesID))
            }
        }
        return plan
    }
}
