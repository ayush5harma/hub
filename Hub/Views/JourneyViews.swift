import SwiftUI
import PhotosUI
import UIKit
import HubCore

struct JourneyTaskEditor: View {
    @Binding var task: JourneyTask
    @Environment(PlanStore.self) private var store
    @State private var completionError: String?
    @State private var liveCheck = TaskLiveCheckModel()
    @State private var checkNowRequests = 0
    /// The typed-code step's requests: the serial makes a second Submit with the same action a new request.
    @State private var codeRequest: (serial: Int, action: LandCodeAction?) = (0, nil)
    /// The title as typed. It is written while it has words; cleared, the one the to-do had when the
    /// form opened comes back, so a title being retyped is never left as its first letter or empty.
    @State private var title: String
    @State private var opened: String

    init(task: Binding<JourneyTask>) {
        _task = task
        _title = State(initialValue: task.wrappedValue.title)
        _opened = State(initialValue: task.wrappedValue.title)
    }

    var body: some View {
        // A linked reminder's live tick wins (LinkedTasks), so the button shows and sets that one.
        let linked = LinkedTasks.merge(task, source: LinkedReminderStore.shared.table)
        let complete = linked.task.complete
        Form {
            Section("To-do") {
                // The bar cuts a long title off, so it is the first row, wrapping.
                HubTextField(title: "Title", text: $title, axis: .vertical, identifier: "home.todo.title")
                    .font(.headline)
                if Self.cleanTitle(title).isEmpty {
                    Text("A to-do needs a title. Left empty, it keeps “\(opened)”.").font(.footnote).foregroundStyle(.secondary)
                }
                HubTextField(title: "Details", text: $task.detail, axis: .vertical, identifier: "journey.taskDetail")
                Button {
                    do {
                        try store.setTaskComplete(task.id, !complete)
                        completionError = nil
                    } catch {
                        completionError = error.localizedDescription
                    }
                } label: {
                    HStack {
                        Text(complete ? "Completed" : "Mark complete")
                        Spacer()
                        Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(complete ? Color.teal : Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("journey.taskComplete")
                .accessibilityValue(complete ? "Completed" : "Not completed")
                .accessibilityHint(linked.isLive ? "Ticks the linked reminder too" : "Changes this task's completion record")
                if let completionError {
                    Text(completionError).font(.footnote).foregroundStyle(.red)
                }
                LabeledContent("Stage", value: task.stage.title)
                LabeledContent("Priority", value: task.required ? "Required" : "Optional")
                Toggle("No longer applies", isOn: Binding(get: { task.isRetired }, set: { task.retired = $0 ? true : nil }))
                    .accessibilityIdentifier("journey.taskRetired")
                    .accessibilityHint("A retired to-do stays on record but leaves the counts and the open list")
                HubDateField(linked.isLinked ? "Hub’s own due date" : "Due date", iso: $task.dueDate, identifier: "journey.taskDue")
                if linked.isLinked {
                    Text(store.connections.sync?.isAutomatic ?? true
                         ? "Kept in step with the linked reminder, as the title and tick are."
                         : "Used when the linked reminder can’t be read.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                HubTextField(title: "Notes and document references", text: $task.notes, axis: .vertical,
                             identifier: "journey.taskNotes")
                if linked.isLinked {
                    Text("The details and notes here are Hub’s own.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let link = task.link, let url = link.webURL { TaskLinkSection(link: link, url: url) }
            if let check = task.liveCheck, check.kind.isSupported {
                TaskLiveStatusSection(check: check, model: liveCheck, checkNow: { checkNowRequests += 1 },
                                      codeAction: { codeRequest = (codeRequest.serial + 1, $0) })
            }
            if linked.isLinked { LinkedReminderSection(linked: linked) }
            LinkedSyncSection(item: LinkedItem(.todo, task.id))
            Section { NoteBox(text: "Record what was reviewed and when. A completed to-do is a personal planning record, not independent verification.") }
            HomeSetupRemoveSection(title: "Delete to-do", message: Self.deleteMessage(linked: linked.isLinked,
                                                                     mutationRow: task.liveCheck?.kind.isSupported == true && !task.isRetired),
                                   identifier: "journey.taskDelete") {
                try store.applyHomeSetup { try $0.removingTask(id: task.id) }
            }
        }
        .hubReadableList()
        .navigationTitle("To-do")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: title) { _, typed in
            let clean = Self.cleanTitle(typed)
            let kept = clean.isEmpty ? opened : clean
            if kept != task.title { task.title = kept }
        }
        // Renamed from somewhere else while open, such as by an approved suggestion.
        .onChange(of: task.title) { _, saved in
            let typed = Self.cleanTitle(title)
            if typed.isEmpty ? saved != opened : saved != typed { (title, opened) = (saved, saved) }
        }
        // Only on opening the to-do, and only when the last answer is a day old (TaskLiveCheckModel).
        .task(id: task.id) { await liveCheck.checkIfDue(taskID: task.id, store: store) }
        // Check now runs here, not in a Task of its own: SwiftUI cancels this one when the to-do
        // closes, so an answer never lands after the screen is gone (a UI test showed it did).
        .task(id: checkNowRequests) {
            guard checkNowRequests > 0 else { return }
            await liveCheck.check(taskID: task.id, store: store)
        }
        .task(id: codeRequest.serial) {
            switch codeRequest.action {
            case .submit?: await liveCheck.submitCode(taskID: task.id, store: store)
            case .newCode?: await liveCheck.newCode(taskID: task.id, store: store)
            case nil: break
            }
        }
    }

    /// One line, without the blanks around it: the field wraps, so Return can put a newline in it.
    static func cleanTitle(_ typed: String) -> String {
        typed.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func deleteMessage(linked: Bool, mutationRow: Bool) -> String {
        "It leaves the plan and every list, and cannot be brought back. To keep it on record instead, turn on No longer applies."
            + (mutationRow ? " Its row under Ownership, Mutation goes with it." : "")
            + (linked ? " The linked reminder stays in Reminders." : "")
    }
}

struct SnagEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlanStore.self) private var store
    @State var initial: SnagItem
    let save: (SnagItem) -> Void
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        Form {
            Section("Repair record") {
                HubTextField(title: "Room / area", text: $initial.room)
                HubTextField(title: "Issue", text: $initial.issue, axis: .vertical)
                HubTextField(title: "Agreed fix", text: $initial.agreedFix, axis: .vertical)
                HubTextField(title: "Responsible person", text: $initial.responsible)
                HubDateField("Due date", iso: $initial.dueDate, identifier: "journey.snagDue")
                Picker("Status", selection: $initial.status) {
                    ForEach(SnagStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                HubTextField(title: "Notes", text: $initial.notes, axis: .vertical)
            }
            Section("Photos") {
                ForEach(initial.photoNames, id: \.self) { name in
                    if let url = store.photoURL(name), let picture = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: picture)
                            .resizable().scaledToFit().frame(maxHeight: 180)
                            .accessibilityLabel("Photo of \(initial.room) repair")
                    } else {
                        Label("Photo unavailable: \(name)", systemImage: "photo")
                    }
                }
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    Label("Add photo", systemImage: "photo.badge.plus")
                }
                .accessibilityIdentifier("journey.addPhoto")
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                NoteBox(text: "Photos stay on this device. Removing a repair does not delete its stored photo files.")
            }
        }
        .navigationTitle("Repair")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    guard !initial.issue.trimmingCharacters(in: .whitespaces).isEmpty else {
                        error = "Describe the issue before saving."
                        return
                    }
                    guard validPlanDate(initial.dueDate, optional: true) else {
                        error = "The due date is not a real day: pick one or clear it."
                        return
                    }
                    save(initial)
                }
                .accessibilityIdentifier("journey.saveSnag")
            }
        }
        .onChange(of: pickedPhoto) { _, selected in
            guard let selected else { return }
            Task { @MainActor in
                do {
                    guard let bytes = try await selected.loadTransferable(type: Data.self) else {
                        throw StoreError.message("The selected photo could not be read.")
                    }
                    let name = try store.addPhoto(bytes)
                    initial.photoNames.append(name)
                    error = nil
                } catch { self.error = error.localizedDescription }
                pickedPhoto = nil
            }
        }
    }
}

/// "Retired", else required or optional and the target, for a task row.
func journeyTaskCaption(_ task: JourneyTask, target: String?) -> String {
    if task.isRetired { return "Retired · no longer applies" }
    return [task.required ? "Required to-do" : "Optional to-do", target].compactMap { $0 }.joined(separator: " · ")
}

func journeyTaskState(_ task: JourneyTask) -> String {
    task.isRetired ? "Retired" : (task.complete ? "Completed" : "Not completed")
}

/// A to-do's web page, such as an office's case-status search, and the number to paste into it.
/// Such sites take the number in a search box rather than the URL, hence Copy beside the note.
struct TaskLinkSection: View {
    let link: TaskLink
    let url: URL
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var copied = false

    var body: some View {
        Section {
            Button {
                openURL(url)
            } label: {
                Label(link.title, systemImage: "arrow.up.right.square")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            }
            .accessibilityLabel(link.title)
            .accessibilityHint("Opens \(url.host() ?? "the page") in Safari")
            .accessibilityIdentifier("todo.link")
            if let note = link.copyableNote {
                // Side by side the Copy button squeezes the note to a few letters a line at the
                // accessibility sizes, so there it goes under the note.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: HubTheme.Space.inner))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                layout {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("todo.link.note")
                    Button {
                        UIPasteboard.general.string = note
                        copied = true
                        AccessibilityNotification.Announcement("Copied").post()
                    } label: {
                        // Seen 27 Nov 2026 on the iOS 27 simulator: in this Form row the bordered
                        // button showed only its icon until the label style was set.
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .labelStyle(.titleAndIcon)
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(copied ? "Copied \(note)" : "Copy \(note)")
                    .accessibilityHint("Puts it on the clipboard to paste into the page")
                    .accessibilityIdentifier("todo.link.copy")
                }
            }
        } header: {
            Text("Website")
        } footer: {
            if link.copyableNote != nil {
                Text("Copy the note, then paste it into the page’s search box.")
            }
        }
    }
}

/// The Apple Reminder a to-do links to, as Hub read it: due date, completion and the first lines
/// of its notes, with a way into Reminders. The owner edits the reminder there, never here.
struct LinkedReminderSection: View {
    let linked: LinkedTask
    @Environment(\.openURL) private var openURL

    var body: some View {
        let reminders = LinkedReminderStore.shared
        Section {
            if let reminder = linked.reminder {
                LabeledContent("Due", value: reminder.dueDate.map { HubFormat.date($0) } ?? "No date in Reminders")
                    .accessibilityIdentifier("journey.reminder.due")
                LabeledContent("Status", value: reminder.completed
                               ? "Completed" + (reminder.completedOn.map { " · \(HubFormat.date($0))" } ?? "")
                               : "Open")
                if let notes = LinkedTasks.preview(reminder.notes, lines: 4) {
                    Text(notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .accessibilityLabel("Reminder notes: \(notes)")
                        .accessibilityIdentifier("journey.reminder.notes")
                }
            }
            if let note = linked.note {
                Label(note, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("journey.reminder.fallback")
            }
            if reminders.canAsk {
                Button("Allow Reminders access") { Task { await reminders.requestAccess() } }
                    .accessibilityIdentifier("journey.reminder.allow")
            }
            Button {
                if let url = LinkedReminderStore.openURL(for: linked.reminder) { openURL(url) }
            } label: {
                Label("Open in Reminders", systemImage: "arrow.up.forward.app")
            }
            .accessibilityHint("Opens the Reminders app to change the date or notes")
            .accessibilityIdentifier("journey.reminder.open")
        } header: {
            Text("Linked reminder")
        } footer: {
            Text("Change the date, notes or tick in Reminders; Hub reads them each time it opens.")
        }
    }
}
