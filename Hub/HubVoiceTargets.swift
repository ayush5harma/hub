import AppIntents
import HubCore
import Foundation

// Siri by name (the owner's iPhone test, 27 Nov 2026): the reminder, event and to-do intents took
// a raw ID, so "Move a reminder in Hub" asked for an ID nobody can know. These entities list what
// Hub links to by title; a spoken or picked name resolves to the ID the intents' unchanged `run`
// functions take.

/// One reminder, event or to-do as Siri and Shortcuts list it.
struct HubVoiceTarget: Equatable, Sendable {
    let id: String
    let title: String
    /// YYYY-MM-DD or YYYY-MM-DDTHH:MM; nil when undated.
    let when: String?
    /// Done ones still resolve by ID, so a saved shortcut keeps working, but are never offered.
    let done: Bool
    /// A Health checkpoint's reminder or event: moving it moves the checkpoint in Hub too.
    let checkpoint: Bool

    var moment: HubAssistantMoment? { when.flatMap(HubAssistantMoment.init) }

    /// "Due Fri 4 Dec 2026, 09:00", with "Health checkpoint" first for a checkpoint's item.
    func displayRepresentation(dated verb: String) -> DisplayRepresentation {
        let date = moment.map { "\(verb) \($0.display)" } ?? "No date"
        let subtitle = checkpoint ? "Health checkpoint · \(date)" : date
        return DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }
}

/// The lists behind the entities, from the plan alone, so tests need no EventKit.
enum HubVoiceTargets {
    /// Siri reads its options aloud; more than this is a list nobody listens to the end of.
    static let suggestionLimit = 20

    /// The reminders to-dos and Health checkpoints link to: the same set Ask Hub may act on
    /// (HubAssistantTargets). The title is the reminder's own when Hub has read it, else Hub's.
    static func reminders(plan: PlanData, table: LinkedReminderTable) -> [HubVoiceTarget] {
        HubAssistantTargets(plan: plan, reminders: table).reminders.map { id, item in
            let live = table.reminders[id]
            let liveTitle = live?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return HubVoiceTarget(id: id, title: liveTitle.isEmpty ? item.title : liveTitle, when: item.when,
                                  done: item.done || live?.completed == true, checkpoint: item.checkpoint)
        }
    }

    /// The calendar events Health checkpoints link to. One in a calendar left alone is left out: Hub
    /// never changes it, so offering it would only end in a refusal. `calendarTitles` maps an
    /// event ID to its calendar's title where Hub could read it; an unread one stays listed and
    /// the move itself says why it failed.
    static func events(plan: PlanData, calendarTitles: [String: String]) -> [HubVoiceTarget] {
        let rules = plan.calendarRules
        return HubAssistantTargets(plan: plan, reminders: nil).events.compactMap { id, item in
            if let calendar = calendarTitles[id], rules.isLeftAlone(calendar) { return nil }
            return HubVoiceTarget(id: id, title: item.title, when: item.when, done: item.done, checkpoint: true)
        }
    }

    /// The to-dos that are not retired, with a linked reminder's live date and tick merged in.
    static func todos(plan: PlanData, table: LinkedReminderTable) -> [HubVoiceTarget] {
        HubAssistantTargets(plan: plan, reminders: table).todos.map { id, item in
            HubVoiceTarget(id: id, title: item.title, when: item.when, done: item.done, checkpoint: false)
        }
    }

    /// What Siri offers before a name is said: open ones, soonest due first, undated last.
    static func suggested(_ targets: [HubVoiceTarget]) -> [HubVoiceTarget] {
        Array(targets.filter { !$0.done }.sorted(by: soonestFirst).prefix(suggestionLimit))
    }

    /// Open ones whose title holds `text`, ignoring case and accents, best match first: the whole
    /// title, its start, a word's start, anywhere, then every spoken word somewhere (Siri drops
    /// small words such as "the"). Soonest due first within each.
    static func matching(_ text: String, in targets: [HubVoiceTarget]) -> [HubVoiceTarget] {
        let query = fold(text)
        guard !query.isEmpty else { return suggested(targets) }
        let ranked = targets.filter { !$0.done }.compactMap { target in
            rank(of: query, in: fold(target.title)).map { (target, $0) }
        }
        return ranked.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : soonestFirst($0.0, $1.0) }.map(\.0)
    }

    /// The targets with these IDs, in the order asked, done ones included.
    static func resolving(_ ids: [String], in targets: [HubVoiceTarget]) -> [HubVoiceTarget] {
        let byID = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    // Owner's rule: nothing Siri does changes his Reminders or Calendar without his yes, and a
    // spoken name is matched loosely, so every edit reads the item back first.

    /// What Siri asks before a move.
    static func moveQuestion(_ target: HubVoiceTarget, to moment: HubAssistantMoment) -> String {
        "Move ‘\(target.title)’ to \(moment.display)?" + (target.checkpoint ? " Its Health checkpoint in Hub moves with it." : "")
    }

    /// What Siri asks before ticking a reminder or a to-do.
    static func completeQuestion(_ target: HubVoiceTarget) -> String {
        "Mark ‘\(target.title)’ done?"
    }

    /// What Siri asks before adding a note, with the note as heard.
    static func noteQuestion(_ target: HubVoiceTarget, note: String) -> String {
        "Add the note “\(note.trimmingCharacters(in: .whitespacesAndNewlines))” to ‘\(target.title)’?"
    }

    /// Why a picked item cannot be moved now, or nil when it can. The list Siri learnt at launch,
    /// or a saved shortcut, may name one that was ticked or removed since; `current` is read now.
    static func moveRefusal(_ picked: HubVoiceTarget, current: [HubVoiceTarget]) -> String? {
        guard let now = resolving([picked.id], in: current).first else { return "‘\(picked.title)’ is no longer in Hub." }
        return now.done ? "‘\(now.title)’ is already done." : nil
    }

    static func soonestFirst(_ a: HubVoiceTarget, _ b: HubVoiceTarget) -> Bool {
        switch (a.moment?.date, b.moment?.date) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return (fold(a.title), a.id) < (fold(b.title), b.id)
        }
    }

    /// Lower case without accents, every run of punctuation and spaces one space, so "To-do:
    /// Café" and "to do cafe" compare equal.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }

    private static func rank(of query: String, in title: String) -> Int? {
        if title == query { return 0 }
        if title.hasPrefix(query) { return 1 }
        if title.contains(" " + query) { return 2 }
        if title.contains(query) { return 3 }
        let words = query.split(separator: " ")
        if words.count > 1, words.allSatisfy({ title.contains($0) }) { return 4 }
        return nil
    }
}

/// The live lists for the queries. Siri may have started Hub in the background, where the
/// scene's refresh has not run: the linked reminders are read first, or the list would show Hub's
/// titles and dates and a to-do move would skip its reminder (RescheduleHubTodoIntent.run asks
/// LinkedReminderStore.isLive). Reading never asks for access.
@MainActor
enum HubVoiceCatalog {
    @discardableResult
    static func readLinkedReminders(store: PlanStore = .shared) -> LinkedReminderTable {
        LinkedReminderStore.shared.refresh(tasks: store.data.tasks)
        return LinkedReminderStore.shared.table
    }

    static func reminders(store: PlanStore = .shared) -> [HubVoiceTarget] {
        HubVoiceTargets.reminders(plan: store.data, table: readLinkedReminders(store: store))
    }

    static func events(store: PlanStore = .shared) -> [HubVoiceTarget] {
        let ids = Array(HubAssistantTargets(plan: store.data, reminders: nil).events.keys)
        return HubVoiceTargets.events(plan: store.data, calendarTitles: HubScheduleService.shared.linkedEventCalendarTitles(ids))
    }

    static func todos(store: PlanStore = .shared) -> [HubVoiceTarget] {
        HubVoiceTargets.todos(plan: store.data, table: readLinkedReminders(store: store))
    }
}

// MARK: Entities
// Reminder titles are the owner's own: on 27.3 and later the system asks for Face ID before
// listing them, as the intents already do before acting.

struct HubReminderEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Hub reminder" }
    static var defaultQuery: HubReminderQuery { HubReminderQuery() }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    let target: HubVoiceTarget
    var id: String { target.id }
    var title: String { target.title }
    var displayRepresentation: DisplayRepresentation { target.displayRepresentation(dated: "Due") }
}

struct HubReminderQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [HubReminderEntity] {
        HubVoiceTargets.resolving(identifiers, in: await HubVoiceCatalog.reminders()).map(HubReminderEntity.init)
    }
    func entities(matching string: String) async throws -> [HubReminderEntity] {
        HubVoiceTargets.matching(string, in: await HubVoiceCatalog.reminders()).map(HubReminderEntity.init)
    }
    func suggestedEntities() async throws -> [HubReminderEntity] {
        HubVoiceTargets.suggested(await HubVoiceCatalog.reminders()).map(HubReminderEntity.init)
    }
}

struct HubEventEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Hub calendar event" }
    static var defaultQuery: HubEventQuery { HubEventQuery() }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    let target: HubVoiceTarget
    var id: String { target.id }
    var title: String { target.title }
    var displayRepresentation: DisplayRepresentation { target.displayRepresentation(dated: "On") }
}

struct HubEventQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [HubEventEntity] {
        HubVoiceTargets.resolving(identifiers, in: await HubVoiceCatalog.events()).map(HubEventEntity.init)
    }
    func entities(matching string: String) async throws -> [HubEventEntity] {
        HubVoiceTargets.matching(string, in: await HubVoiceCatalog.events()).map(HubEventEntity.init)
    }
    func suggestedEntities() async throws -> [HubEventEntity] {
        HubVoiceTargets.suggested(await HubVoiceCatalog.events()).map(HubEventEntity.init)
    }
}

struct HubTodoEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Hub to-do" }
    static var defaultQuery: HubTodoQuery { HubTodoQuery() }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    let target: HubVoiceTarget
    var id: String { target.id }
    var title: String { target.title }
    var displayRepresentation: DisplayRepresentation { target.displayRepresentation(dated: "Due") }
}

struct HubTodoQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [HubTodoEntity] {
        HubVoiceTargets.resolving(identifiers, in: await HubVoiceCatalog.todos()).map(HubTodoEntity.init)
    }
    func entities(matching string: String) async throws -> [HubTodoEntity] {
        HubVoiceTargets.matching(string, in: await HubVoiceCatalog.todos()).map(HubTodoEntity.init)
    }
    func suggestedEntities() async throws -> [HubTodoEntity] {
        HubVoiceTargets.suggested(await HubVoiceCatalog.todos()).map(HubTodoEntity.init)
    }
}
