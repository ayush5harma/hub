import SwiftUI
import HubCore

/// Setting up a sprint and changing its blocks, checkpoints and length by hand.

private extension PlanStore {
    /// Saves an edit, or says why it was refused.
    func editSprint(_ edit: (HealthWorkspace) throws -> HealthWorkspace) -> String? {
        do { healthWorkspace = try edit(healthWorkspace); return nil } catch { return error.localizedDescription }
    }
}

/// A first sprint asks for Day 1 and the length; a sprint that has a Day 1 changes only its length here,
/// because moving Day 1 starts a new cycle and is done on its own sheet.
struct HealthSprintSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var start = HealthEngine.dateString(Date())
    @State private var days: Int?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            let isNew = !store.healthWorkspace.hasStart
            Form {
                Section {
                    if isNew {
                        HubDateField("Day 1", iso: $start, identifier: "health.setup.start", clearable: false)
                    }
                    OptionalIntField(title: "Length", value: $days, unit: "days", identifier: "health.setup.days")
                } footer: {
                    Text(isNew ? "A sprint is a stretch of days with blocks that repeat and checkpoints along the way."
                               : "Day 1 stays where it is.")
                }
                if let error {
                    Section { HubCaution(text: error).accessibilityIdentifier("health.setup.error") }
                }
            }
            .navigationTitle(isNew ? "Set up a sprint" : "Sprint length")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(isNew: isNew) }
                        .disabled(days == nil)
                        .accessibilityIdentifier("health.setup.save")
                }
            }
        }
        .tint(HubTheme.Area.health.tint)
        .onAppear { if days == nil, store.healthWorkspace.hasStart { days = store.healthWorkspace.durationDays } }
    }

    private func save(isNew: Bool) {
        guard let days else { return }
        error = store.editSprint {
            try isNew ? $0.settingUpSprint(start: start, days: days, today: HealthEngine.dateString(Date()))
                      : $0.settingLength(days)
        }
        if error == nil { dismiss() }
    }
}

/// Every block and checkpoint of the sprint, each opening its editor.
struct HealthPlanEditPage: View {
    private enum Sheet: Identifiable {
        case length, start, block(HealthHabit?), checkpoint(HealthMilestone?)
        var id: String {
            switch self {
            case .length: "length"
            case .start: "start"
            case .block(let habit): "block-" + (habit?.id ?? "new")
            case .checkpoint(let milestone): "checkpoint-" + (milestone?.id ?? "new")
            }
        }
    }

    @Environment(PlanStore.self) private var store
    @State private var sheet: Sheet?
    @State private var confirmingUndo = false

    var body: some View {
        let workspace = store.healthWorkspace
        HubCategoryPage("Edit sprint", area: .health) {
            HubPageSection("Sprint") {
                HubRowGroup {
                    HubListRow("Length", subtitle: HealthEngine.endDate(in: workspace).map { "Ends \(HubFormat.date($0))" },
                               symbol: "ruler", area: .health, trailing: HubFormat.count(workspace.durationDays, "day"),
                               identifier: "health.edit.length", tap: .action { sheet = .length })
                    HubListRow("Day 1", symbol: "calendar", area: .health,
                               trailing: workspace.hasStart ? HubFormat.weekdayDate(workspace.startDate) : HubMetricValue.notSet,
                               identifier: "health.edit.start", tap: .action { sheet = .start })
                    if let previous = SprintUndoSlot.shared.previousStart(for: workspace) {
                        HealthUndoRestartRow(previous: previous, confirming: $confirmingUndo)
                    }
                }
            }
            HubPageSection("Blocks") {
                HubRowGroup {
                    ForEach(workspace.habits.sorted { ($0.time, $0.title) < ($1.time, $1.title) }) { habit in
                        HubListRow(habit.title, subtitle: Self.blockCaption(habit), symbol: "calendar", area: .health,
                                   identifier: "health.edit.block.\(habit.id)", tap: .action { sheet = .block(habit) })
                    }
                    HubListRow("Add a block", subtitle: "A routine that repeats, such as a walk", symbol: "plus", area: .health,
                               identifier: "health.block.add", tap: .action { sheet = .block(nil) })
                }
            }
        } secondary: {
            HubPageSection("Checkpoints") {
                HubRowGroup {
                    ForEach(workspace.milestones) { milestone in
                        HubListRow(milestone.title, subtitle: HealthFormat.checkpointWhen(milestone, in: workspace),
                                   symbol: "flag.checkered", area: .health, identifier: "health.edit.checkpoint.\(milestone.id)",
                                   tap: .action { sheet = .checkpoint(milestone) })
                    }
                    HubListRow("Add a checkpoint", subtitle: "A day to check how it is going", symbol: "plus", area: .health,
                               identifier: "health.checkpoint.add", tap: .action { sheet = .checkpoint(nil) })
                }
            }
        }
        .columnsOnPadOnly()
        .healthUndoRestart(confirming: $confirmingUndo)
        .sheet(item: $sheet) { which in
            switch which {
            case .length: HealthSprintSheet()
            case .start: HealthRestartSheet()
            case .block(let habit): HealthBlockEditor(habit: habit)
            case .checkpoint(let milestone): HealthCheckpointEditor(milestone: milestone)
            }
        }
    }

    /// "7:30 am · 30 min · Mon, Wed", with why a block is not on Today when it is not.
    private static func blockCaption(_ habit: HealthHabit) -> String {
        let days = habit.weekdays.isEmpty ? "Every day" : habit.weekdays.sorted().map { HealthWeekday.short($0) }.joined(separator: ", ")
        let parts = [HubFormat.time(habit.time), habit.durationMinutes.map { HubFormat.duration(minutes: $0) } ?? "", days,
                     habit.enabled ? "" : "Off", habit.appleCoverage == nil ? "" : "Not on Today: Apple's apps remind you"]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private enum HealthWeekday {
    private static var symbols: Calendar { HealthEngine.calendar }
    static func name(_ weekday: Int) -> String { symbols.weekdaySymbols[weekday - 1] }
    static func short(_ weekday: Int) -> String { symbols.shortWeekdaySymbols[weekday - 1] }
}

/// A time of day that may be left out, stored as "HH:mm".
private struct HealthTimeField: View {
    @Binding var time: String
    let identifier: String

    var body: some View {
        Toggle("At a set time", isOn: Binding(get: { !time.isEmpty }, set: { time = $0 ? "07:00" : "" }))
            .accessibilityIdentifier(identifier + ".on")
        if !time.isEmpty {
            DatePicker("Time", selection: Binding(get: { Self.date(time) }, set: { time = Self.text($0) }),
                       displayedComponents: .hourAndMinute)
                .environment(\.calendar, HealthEngine.calendar)
                .environment(\.timeZone, HealthEngine.calendar.timeZone)
                .accessibilityIdentifier(identifier)
        }
    }

    private static func date(_ text: String) -> Date {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        let components = DateComponents(year: 2000, month: 1, day: 1, hour: parts.first ?? 0, minute: parts.last ?? 0)
        return HealthEngine.calendar.date(from: components) ?? Date()
    }

    private static func text(_ date: Date) -> String {
        let parts = HealthEngine.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

struct HealthBlockEditor: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    private let opened: HealthHabit?
    @State private var draft: HealthHabit
    @State private var error: String?
    @State private var confirmingRemove = false

    init(habit: HealthHabit?) {
        isNew = habit == nil
        opened = habit
        _draft = State(initialValue: habit ?? HealthHabit(title: ""))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Name", text: $draft.title, identifier: "health.block.name")
                    HealthTimeField(time: $draft.time, identifier: "health.block.time")
                    OptionalIntField(title: "Length", value: $draft.durationMinutes, unit: "min", identifier: "health.block.minutes")
                    HubTextField(title: "Category", text: $draft.category, identifier: "health.block.category")
                    HubTextField(title: "Notes", text: $draft.detail, axis: .vertical, identifier: "health.block.notes")
                } footer: {
                    if let coverage = draft.appleCoverage {
                        Text(Self.hiddenReason(coverage)).accessibilityIdentifier("health.block.hidden")
                    }
                }
                Section {
                    ForEach(1...7, id: \.self) { day in
                        Toggle(HealthWeekday.name(day), isOn: weekday(day))
                            .accessibilityIdentifier("health.block.day.\(day)")
                    }
                } header: {
                    Text("Days")
                } footer: {
                    Text("With none chosen, the block is on every day.")
                }
                if !isNew { LinkedSyncSection(item: LinkedItem(.routine, draft.id)) }
                if !isNew {
                    Section {
                        Toggle("Shown in the week plan", isOn: $draft.enabled)
                        Button("Remove this block", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("health.block.remove")
                    }
                }
                if let error {
                    Section { HubCaution(text: error).accessibilityIdentifier("health.block.error") }
                }
            }
            .navigationTitle(isNew ? "Add a block" : "Edit block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var habit = draft
                        if let opened, let current = store.healthWorkspace.habits.first(where: { $0.id == habit.id }) {
                            habit = LinkedSync.merged(habit, opened: opened, current: current)
                        }
                        error = store.editSprint { try $0.savingHabit(habit) }
                        if error == nil { dismiss() }
                    }
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("health.block.save")
                }
            }
            .confirmationDialog("Remove \(draft.title)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove block", role: .destructive) {
                    error = store.editSprint { try $0.removingHabit(id: draft.id) }
                    if error == nil { dismiss() }
                }
            } message: {
                Text("Calendar events already made for it stay until you sync or remove them.")
            }
        }
        .tint(HubTheme.Area.health.tint)
    }

    private func weekday(_ day: Int) -> Binding<Bool> {
        Binding(get: { draft.weekdays.contains(day) },
                set: { on in
                    draft.weekdays.removeAll { $0 == day }
                    if on { draft.weekdays.append(day) }
                })
    }

    /// Hub does not repeat what Apple's apps already remind about, so such a block is kept but not listed.
    private static func hiddenReason(_ coverage: HealthAppleCoverage) -> String {
        let what = switch coverage {
        case .medications: "medicines, which Health already reminds you about"
        case .sleepSchedule: "sleep, which Health's sleep schedule covers"
        case .meals: "meals, which your food app covers"
        case .standReminders: "standing breaks, which your Watch covers"
        }
        return "This block is about \(what), so Hub will keep it but not list it on Today."
    }
}

struct HealthCheckpointEditor: View {
    private enum When: String, CaseIterable { case day = "Day of sprint", date = "Fixed date" }

    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let isNew: Bool
    /// As the form opened, to tell what was edited here from what arrived meanwhile.
    private let opened: HealthMilestone
    @State private var draft: HealthMilestone
    @State private var when: When
    @State private var day: Int?
    @State private var date: String
    @State private var error: String?
    @State private var confirmingRemove = false

    init(milestone: HealthMilestone?) {
        isNew = milestone == nil
        let draft = milestone ?? HealthMilestone(title: "")
        opened = draft
        _draft = State(initialValue: draft)
        let fixed = draft.fixedDate ?? ""
        _when = State(initialValue: fixed.isEmpty ? .day : .date)
        _day = State(initialValue: draft.dayOffset.map { $0 + 1 })
        _date = State(initialValue: fixed.isEmpty ? HealthEngine.dateString(Date()) : fixed)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Name", text: $draft.title, identifier: "health.checkpoint.name")
                    Picker("When", selection: $when) {
                        ForEach(When.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .accessibilityIdentifier("health.checkpoint.when")
                    if when == .day {
                        OptionalIntField(title: "Day", value: $day, identifier: "health.checkpoint.day")
                    } else {
                        HubDateField("Date", iso: $date, identifier: "health.checkpoint.date", clearable: false)
                    }
                    HealthTimeField(time: $draft.time, identifier: "health.checkpoint.time")
                    HubTextField(title: "Notes", text: $draft.detail, axis: .vertical, identifier: "health.checkpoint.notes")
                    Toggle("Confirm with a clinician", isOn: $draft.requiresClinicalConfirmation)
                } footer: {
                    Text(when == .day ? "Day 1 is the first day of the sprint. It moves if the start moves."
                                      : "A fixed date stays where it is.")
                }
                if let moved = draft.movedDate, !moved.isEmpty {
                    Section { Text("Moved to \(HubFormat.weekdayDate(moved)). Choosing another day here replaces that.") }
                }
                if !isNew { LinkedSyncSection(item: LinkedItem(.checkpoint, draft.id)) }
                if !isNew {
                    Section {
                        Button("Remove this checkpoint", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("health.checkpoint.remove")
                    }
                }
                if let error {
                    Section { HubCaution(text: error).accessibilityIdentifier("health.checkpoint.error") }
                }
            }
            .navigationTitle(isNew ? "Add a checkpoint" : "Edit checkpoint")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty || (when == .day && (day ?? 0) < 1))
                        .accessibilityIdentifier("health.checkpoint.save")
                }
            }
            .confirmationDialog("Remove \(draft.title)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove checkpoint", role: .destructive) {
                    error = store.editSprint { try $0.removingMilestone(id: draft.id) }
                    if error == nil { dismiss() }
                }
            } message: {
                Text("Reminders & calendars then offers to delete the reminder and upcoming block Hub made for it. One already ticked off, repeating, in another list or calendar, or without Hub's link stays; delete it in Apple's app.")
            }
        }
        .tint(HubTheme.Area.health.tint)
    }

    private func save() {
        var milestone = draft
        milestone.dayOffset = when == .day ? day.map { $0 - 1 } : nil
        milestone.fixedDate = when == .date ? date : nil
        if !isNew, let current = store.healthWorkspace.milestones.first(where: { $0.id == milestone.id }) {
            milestone = LinkedSync.merged(milestone, opened: opened, current: current)
        }
        error = store.editSprint { try $0.savingMilestone(milestone) }
        if error == nil { dismiss() }
    }
}
