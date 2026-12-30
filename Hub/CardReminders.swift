import Foundation
import SwiftUI
@preconcurrency import EventKit
import HubCore

// Card statement and due dates through the same Preview then Apply contract as the roadmap. Only
// reminders whose URL is hub://finance/cards/<cardId>/<due|statement>/<date> are ever edited;
// card dates never go to Calendar.

struct CardReminderOperation {
    let reminder: CardReminder
    let existing: EKReminder?
}

struct CardRemindersPlan {
    let preview: HubSchedulePreview
    let workspace: CardsWorkspace
    let selectedID: String
    /// Nil records the explicit preview intent to create a new Hub list.
    let resolvedID: String?
    let operations: [CardReminderOperation]
    /// Hub-owned, still open reminders for a coming date that is no longer the card's date.
    let completions: [EKReminder]
}

enum CardReminderPlanner {
    /// Open Hub card reminders dated today or later that no longer match a coming date (the date
    /// moved, say from an estimate to the printed due date, or the card stopped being tracked).
    /// Past ones are left for the owner.
    static func superseded(open: [URL], wanted: Set<URL>, today: String) -> [URL] {
        open.filter { url in
            guard let marker = CardSchedule.parseMarker(url) else { return false }
            return !wanted.contains(url) && marker.date >= today
        }
    }
}

extension HubScheduleService {
    func previewCardReminders(store: PlanStore, cards: CardsStore, now: Date = Date()) async throws -> HubSchedulePreview {
        try await permission(.reminder)
        let calendar = try preferred(.reminder, selectedID: store.connections.reminderListID)
        let owned = try await reminderItems(in: calendar).filter { CardSchedule.parseMarker($0.url) != nil }
        let today = HealthEngine.dateString(now)
        let workspace = cards.workspace.settled(through: store.financeWorkspace.cardsSettledThrough)
        let candidates = CardSchedule.reminders(workspace, today: today)
        var rows: [HubSchedulePreviewRow] = []
        var operations: [CardReminderOperation] = []
        for item in candidates {
            let id = "card-\(item.id)"
            let matches = owned.filter { $0.url == item.marker }
            if matches.count > 1 {
                rows.append(row(id, item.title, "Conflict", "Several Hub reminders carry this marker. Resolve the duplicates in Reminders.")); continue
            }
            let existing = matches.first
            if let existing, existing.isCompleted {
                rows.append(row(id, item.title, "Keep completed", "Completed in Reminders; retained.", revision: stamp(existing))); continue
            }
            if let existing, store.connections.sync?.isAutomatic ?? true,
               let check = LinkedSync.cardCheck(outside: AppleReader.moment(existing.dueDateComponents), planned: AppleReader.planMoment(item.due)) {
                rows.append(row(id, item.title, "Check", check, revision: stamp(existing))); continue
            }
            if let existing {
                do { _ = try reminderSchedule(existing, due: item.due, isNew: false) } catch {
                    rows.append(row(id, item.title, "Conflict", error.localizedDescription, revision: stamp(existing))); continue
                }
            }
            let when = "\(HubFormat.date(item.date)) \(HubFormat.time(item.time)) \(HubCalendar.timeZoneName) · alert at that time"
            rows.append(row(id, item.title, existing == nil ? "Create" : "Update",
                            when + (item.item.estimated ? " · estimated from the card's usual days" : ""), revision: existing.map(stamp) ?? ""))
            operations.append(CardReminderOperation(reminder: item, existing: existing))
        }
        let open = owned.filter { !$0.isCompleted }
        let stale = Set(CardReminderPlanner.superseded(open: open.compactMap(\.url), wanted: Set(candidates.map(\.marker)), today: today))
        let completions = open.filter { $0.url.map(stale.contains) == true }
        for reminder in completions {
            guard let url = reminder.url, let marker = CardSchedule.parseMarker(url) else { continue }
            rows.append(row("card-\(marker.cardId)/\(marker.kind.rawValue)/\(marker.date)", reminder.title ?? "Card date", "Complete",
                            "No longer this card's coming \(marker.kind == .due ? "due" : "statement") date; its reminder is completed.",
                            revision: stamp(reminder)))
        }
        let preview = HubSchedulePreview(kind: "Card reminders", destination: calendar?.title ?? "New Hub Health list", rows: rows, createdAt: now)
        preparedCards = CardRemindersPlan(preview: preview, workspace: workspace, selectedID: store.connections.reminderListID,
                                          resolvedID: calendar?.calendarIdentifier, operations: operations, completions: completions)
        return preview
    }

    func syncCardReminders(store: PlanStore, cards: CardsStore, expectedPreviewID: UUID) async throws -> String {
        guard let plan = preparedCards, plan.preview.id == expectedPreviewID else {
            throw HubScheduleError.message("The approved reminder preview is no longer current. Preview again before applying.")
        }
        guard plan.workspace == cards.workspace, plan.selectedID == store.connections.reminderListID,
              Date().timeIntervalSince(plan.preview.createdAt) < 600 else {
            throw HubScheduleError.message("The cards changed or this preview expired. Preview again.")
        }
        let refreshed = try await previewCardReminders(store: store, cards: cards)
        guard let fresh = preparedCards, refreshed.rows == plan.preview.rows, fresh.resolvedID == plan.resolvedID,
              fresh.workspace == plan.workspace else {
            throw HubScheduleError.message("Reminders or the destination changed since the preview. Review a fresh preview before applying.")
        }
        let backup = try saveBackup(kind: "card-reminders", records: fresh.operations.compactMap(\.existing) + fresh.completions)
        var created = 0, updated = 0
        do {
            let calendar = try destination(.reminder, resolvedID: fresh.resolvedID)
            for operation in fresh.operations {
                let item = operation.reminder
                let reminder = operation.existing ?? EKReminder(eventStore: events)
                if operation.existing == nil { reminder.calendar = calendar; created += 1 } else { updated += 1 }
                reminder.title = item.title
                reminder.url = item.marker
                reminder.notes = "Hub cards · \(item.item.kind == .due ? "payment due" : "statement") date" +
                    (item.item.estimated ? " (estimated from the card's usual days)" : "") + ". A planning date, not a payment instruction."
                let schedule = try reminderSchedule(reminder, due: item.due, isNew: operation.existing == nil)
                reminder.dueDateComponents = schedule.due
                reminder.startDateComponents = schedule.start
                reminder.alarms = schedule.alarms
                try events.save(reminder, commit: false)
            }
            for reminder in fresh.completions {
                reminder.isCompleted = true
                try events.save(reminder, commit: false)
            }
            try events.commit()
            store.connections.reminderListID = calendar.calendarIdentifier
            store.connections.lastReminderSync = ISO8601DateFormatter().string(from: Date())
        } catch { events.reset(); preparedCards = nil; throw error }
        preparedCards = nil
        let message = "Saved \(created + updated) card reminders (\(created) created, \(updated) updated), \(fresh.completions.count) completed; the rest retained or conflicted. Backup: \(backup.lastPathComponent)."
        store.connections.syncNote = message
        return message
    }
}

/// Preview, then Apply: card statement and due dates only.
struct CardRemindersSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @Environment(\.dismiss) private var dismiss
    @State private var service = HubScheduleService.shared
    @State private var preview: HubSchedulePreview?
    @State private var busy = false
    @State private var feedback: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Hub adds a reminder for each card's next statement and payment due date, at 9:00 am \(HubCalendar.timeZoneName) with an alert. Estimated dates say so. Only reminders Hub created for cards are ever changed; completed ones are kept.")
                        .font(.subheadline)
                    Button("Allow access & preview", systemImage: "eye") {
                        run { try await service.loadReminderDestinations(store: store); preview = try await service.previewCardReminders(store: store, cards: cards) }
                    }
                    .accessibilityIdentifier("cards.reminders.preview")
                }
                if let preview {
                    Section("Preview · \(preview.destination)") {
                        Text("\(preview.writableCount) proposed changes · \(preview.rows.count) items reviewed").font(.headline)
                        ForEach(preview.rows) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.title)
                                    Spacer()
                                    Text(item.action).font(.caption.weight(.semibold))
                                        .foregroundStyle(item.action == "Conflict" ? Color.orange : Color.secondary)
                                }
                                Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Button("Apply changes", systemImage: "checkmark.circle") {
                            run { feedback = try await service.syncCardReminders(store: store, cards: cards, expectedPreviewID: preview.id); self.preview = nil }
                        }
                        .disabled(preview.writableCount == 0)
                        .accessibilityIdentifier("cards.reminders.apply")
                        Text("A private local backup is saved before records are changed.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if busy { Section { ProgressView("Working…") } }
                if let error { Section("Could not complete") { Text(error).foregroundStyle(.orange).textSelection(.enabled) } }
                if let feedback { Section("Result") { Text(feedback).textSelection(.enabled) } }
            }
            .navigationTitle("Card dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .disabled(busy)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil; feedback = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}
