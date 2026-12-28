import SwiftUI
import HubCore

/// The Plan & apps category: tiles that open Fitness, Health, Fitia and Reminders, the
/// imported plan's reference sections, and where the plan came from. Everything about the plan
/// is read from the imported record; nothing about it is written into the app.
struct HealthPlanAppsPage: View {
    @Environment(PlanStore.self) private var store
    @State private var apps: [(link: HealthAppLink, url: URL)] = []
    @State private var adding = false

    var body: some View {
        let workspace = store.healthWorkspace
        // A wide iPad: the apps and the plan on the left, tools and About on the right.
        HubCategoryPage("Plan & apps", area: .health) {
            HubPageSection("Open") {
                if apps.isEmpty {
                    HubRowGroup {
                        HealthInfoRow(title: "No linked apps found",
                                      subtitle: "Fitness, Health, Fitia and Reminders appear here when they are installed.",
                                      symbol: "arrow.up.forward.app")
                    }
                } else {
                    HealthAppTiles(apps: apps)
                }
            }
            HubPageSection("Plan") {
                HubRowGroup {
                    if workspace.referenceSections.isEmpty {
                        HealthInfoRow(title: "Plan reference", subtitle: "Meals, training and care notes, imported or typed here.",
                                      symbol: "text.book.closed", trailing: HubMetricValue.notSet)
                    } else {
                        ForEach(workspace.referenceSections) { section in
                            HubListRow(section.title, symbol: "text.book.closed", area: .health,
                                       hint: "Opens the note", identifier: "health.note.\(section.id)",
                                       tap: .push { HealthReferenceTextPage(sectionID: section.id) })
                        }
                    }
                    HubListRow("Add a note", subtitle: "A title and the text to keep", symbol: "plus", area: .health,
                               identifier: "health.note.add", tap: .action { adding = true })
                }
            }
        } secondary: {
            HubPageSection(HubSectionTitle.tools) {
                HubRowGroup {
                    HubListRow("Reminders & calendars", subtitle: "Calendar blocks and Reminders checkpoints",
                               symbol: "calendar.badge.clock", area: .health, identifier: "health.connections",
                               tap: .push { HubConnectionsView() })
                }
            }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.planApps), paragraphs: [
                "The sprint runs in your own apps: Calendar holds its blocks and Reminders its checkpoints, Fitness the workouts, Health the records and Fitia the meals. Hub links to them rather than copying them.",
                "Imported targets and treatment notes describe a historical plan. Confirm current medical, diet, exercise and medication instructions with your clinician. A sprint restart does not extend a medication course."
            ], sources: [source(workspace)])
            HealthProvenanceFootnote()
        }
        .onAppear { apps = installedHealthApps() }
        .sheet(isPresented: $adding) { HealthNoteEditor(section: nil) }
    }

    private func source(_ workspace: HealthWorkspace) -> String {
        let title = workspace.sourceTitle.isEmpty ? "No source imported" : workspace.sourceTitle
        guard !workspace.sourceDate.isEmpty else { return title + ", source date unknown" }
        return "\(title), source date \(HubFormat.date(workspace.sourceDate))"
    }
}

/// One reference section, as text, with its editor. It reads the section from the plan by id, so it
/// shows what was just saved and leaves when the section is deleted.
struct HealthReferenceTextPage: View {
    let sectionID: String

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        let section = store.healthWorkspace.referenceSections.first { $0.id == sectionID }
        ScrollView {
            HubPageColumn {
                if let section {
                    Text(section.body.isEmpty ? "No text yet." : section.body)
                        .font(.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .hubCardSurface()
                        .accessibilityIdentifier("health.note.body")
                }
            }
            .padding(.top, HubTheme.Space.inner)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(section?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
                    .accessibilityIdentifier("health.note.edit")
            }
        }
        .sheet(isPresented: $editing) { if let section { HealthNoteEditor(section: section) } }
        .onChange(of: section == nil) { _, gone in if gone { dismiss() } }
    }
}

/// Adds, changes or deletes one reference section.
struct HealthNoteEditor: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    @State private var draft: HealthReferenceSection
    @State private var error: String?
    @State private var confirmingDelete = false

    init(section: HealthReferenceSection?) {
        isNew = section == nil
        _draft = State(initialValue: section ?? HealthReferenceSection(title: "", body: ""))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Title", text: $draft.title, identifier: "health.note.title")
                    HubTextField(title: "Text", text: $draft.body, axis: .vertical, identifier: "health.note.text")
                }
                if !isNew {
                    Section {
                        Button("Delete this note", role: .destructive) { confirmingDelete = true }
                            .accessibilityIdentifier("health.note.delete")
                            .confirmationDialog("Delete \(draft.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                                Button("Delete note", role: .destructive) { save { try $0.removingReferenceSection(id: draft.id) } }
                            } message: {
                                Text("Its text goes with it.")
                            }
                    }
                }
                if let error {
                    Section { HubCaution(text: error).accessibilityIdentifier("health.note.error") }
                }
            }
            .navigationTitle(isNew ? "Add a note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save { try $0.savingReferenceSection(draft) } }
                        .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("health.note.save")
                }
            }
        }
        .tint(HubTheme.Area.health.tint)
    }

    private func save(_ edit: (HealthWorkspace) throws -> HealthWorkspace) {
        do {
            store.healthWorkspace = try edit(store.healthWorkspace)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
