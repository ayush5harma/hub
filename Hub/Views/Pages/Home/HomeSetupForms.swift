import SwiftUI
import HubCore

/// The frame every set-up sheet shares: Cancel, Back and Next between steps, Save on the last, and
/// the reason in an alert when something cannot be saved (at the large text sizes a message at the
/// end of a form is off screen).
struct HomeSetupSheet<Content: View>: View {
    private let title: String
    private let id: String
    private let steps: Int
    @Binding private var step: Int
    private let check: (Int) throws -> Void
    private let save: () throws -> Void
    private let content: Content

    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    /// Identifiers are "<id>.cancel", "<id>.back", "<id>.next" and "<id>.save". `check` throws why the
    /// step just filled in cannot be left. A form of several steps holds `step` itself and builds the
    /// step here, in its own body: built later, from a stored closure, a summary read the form's
    /// fields as they were when it opened, all empty (seen on the loan's summary, 27 Dec 2026).
    init(title: String, id: String, step: Binding<Int> = .constant(0), steps: Int = 1,
         check: @escaping (Int) throws -> Void = { _ in }, save: @escaping () throws -> Void,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.id = id
        _step = step
        self.steps = steps
        self.check = check
        self.save = save
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            Form { content }
                // Each step is a new form: two steps with fields in the same places must not share state.
                .id(step)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(step == 0 ? "Cancel" : "Back") {
                            if step == 0 { dismiss() } else { step -= 1 }
                        }
                        .accessibilityIdentifier(step == 0 ? "\(id).cancel" : "\(id).back")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(step == steps - 1 ? "Save" : "Next") { advance() }
                            .accessibilityIdentifier(step == steps - 1 ? "\(id).save" : "\(id).next")
                    }
                }
                .alert("Not saved yet", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(failure ?? "")
                }
        }
    }

    private func advance() {
        do {
            if step < steps - 1 {
                try check(step)
                step += 1
            } else {
                try save()
                dismiss()
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// One field with why it is asked, in a few words.
struct HomeSetupField<Field: View>: View {
    let reason: String
    @ViewBuilder let field: Field

    var body: some View {
        Section {
            field
        } footer: {
            Text(reason)
        }
    }
}

/// Removing something the person added, after asking once.
struct HomeSetupRemoveSection: View {
    let title: String
    let message: String
    let identifier: String
    let remove: () throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    @State private var failure: String?

    var body: some View {
        Section {
            Button(title, role: .destructive) { asking = true }
                .accessibilityIdentifier(identifier)
                .confirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
                    Button(title, role: .destructive) {
                        do {
                            try remove()
                            dismiss()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                    .accessibilityIdentifier("\(identifier).confirm")
                } message: {
                    Text(message)
                }
        } footer: {
            if let failure { Text(failure) }
        }
    }
}

/// "Set up your home": its name and what is being done, then where the person is, with the steps
/// that will be followed shown before saving.
struct HomeSetupForm: View {
    @Environment(PlanStore.self) private var store
    @State private var name = ""
    @State private var template = HomeTemplate.plotAndBuild
    @State private var current = HomeTemplate.plotAndBuild.usualPhaseID
    @State private var step = 0

    var body: some View {
        HomeSetupSheet(title: "Your Home", id: "home.setup", step: $step, steps: 2, check: check, save: save) {
            if step == 0 {
                HomeSetupField(reason: "What you call it. It names the house in Hub.") {
                    HubTextField(title: "Home name", text: $name, identifier: "home.setup.name")
                }
                Section {
                    Picker("What are you doing?", selection: $template) {
                        ForEach(HomeTemplate.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("What are you doing?")
                } footer: {
                    Text("This picks the steps to follow.")
                }
                .onChange(of: template) { _, chosen in current = chosen.usualPhaseID }
            } else {
                Section {
                    Picker("Where are you now?", selection: $current) {
                        ForEach(template.phases, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Where are you now?")
                } footer: {
                    Text("Earlier steps count as done. You add their dates later, when you have them.")
                }
                Section("Summary") {
                    LabeledContent("Home", value: name.trimmingCharacters(in: .whitespacesAndNewlines))
                    let index = template.phases.firstIndex { $0.id == current } ?? 0
                    ForEach(Array(template.phases.enumerated()), id: \.element.id) { position, phase in
                        LabeledContent(phase.title, value: position < index ? "Done" : position == index ? "Now" : "Ahead")
                    }
                }
                .accessibilityIdentifier("home.setup.summary")
            }
        }
    }

    private func check(_: Int) throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw HomeSetupError.missing("name") }
    }

    private func save() throws {
        let today = HealthEngine.dateString(Date())
        try store.applyHomeSetup { try $0.settingUpHome(name: name, template: template, currentPhaseID: current, today: today) }
    }
}

/// Where the person is now, the days they know and the line that says where things stand, changed as
/// the purchase moves on.
struct HomeStepsForm: View {
    @Environment(PlanStore.self) private var store
    let phases: [HomePhase]
    private let written: String
    @State private var current: String
    @State private var dates: [String: String]
    @State private var headline: String

    init(phases: [HomePhase], headline: String) {
        self.phases = phases
        written = headline
        _headline = State(initialValue: headline)
        _current = State(initialValue: phases.first { $0.status != .done }?.id ?? "")
        _dates = State(initialValue: Dictionary(phases.map { ($0.id, $0.date ?? "") }, uniquingKeysWith: { first, _ in first }))
    }

    var body: some View {
        HomeSetupSheet(title: "Your Steps", id: "home.steps", save: save) {
            Section {
                Picker("You are at", selection: $current) {
                    ForEach(phases) { Text($0.title).tag($0.id) }
                    Text("All done").tag("")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("You are at")
            }
            Section {
                ForEach(phases) { phase in
                    HubDateField(phase.title, iso: Binding(get: { dates[phase.id] ?? "" }, set: { dates[phase.id] = $0 }),
                                 identifier: "home.steps.date.\(phase.id)", clearable: true)
                }
            } header: {
                Text("Dates you know")
            } footer: {
                Text("The day a step finished, or the day you expect it to.")
            }
            HomeSetupField(reason: "One line at the top of Home, for example where the loan stands. Empty removes it.") {
                HubTextField(title: "Headline", text: $headline, axis: .vertical, identifier: "home.steps.headline")
            }
        }
    }

    private func save() throws {
        // Only what was changed is written: an untouched choice leaves the plan's own marks.
        let before = phases.first { $0.status != .done }?.id ?? ""
        let changed = dates.filter { id, date in date != (phases.first { $0.id == id }?.date ?? "") }
        let today = HealthEngine.dateString(Date())
        try store.applyHomeSetup {
            try $0.updatingHomePhases(current: current == before ? nil : current, dates: changed,
                                      headline: headline == written ? nil : headline, today: today)
        }
    }
}
