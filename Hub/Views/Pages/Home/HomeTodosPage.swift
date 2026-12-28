import SwiftUI
import HubCore

/// To-dos: open tasks by due date with the overdue ones first, undated
/// ones after, done ones collapsed, retired ones hidden. Each check is a toggle; the row opens
/// the existing task editor.
struct HomeTodosPage: View {
    @Environment(PlanStore.self) private var store
    @State private var showsDone = false
    @State private var showsDropped = false
    @State private var adding = false
    /// The last tick on an open group: the row is folded away under Done, so its way back stays.
    @State private var last: (group: String, id: String, tick: HubDoneTick)?

    var body: some View {
        let model = HomeAreaModel(store: store)
        HubCategoryPage(HomeCategory.todos.title, area: .home) {
            HubRowGroup {
                HubListRow("Add to-do", subtitle: "Something to do, with a day if you have one", symbol: "plus", area: .home,
                           hint: "Opens a new to-do", identifier: "todos.add", tap: .action { adding = true })
            }
            .padding(.top, HubTheme.Space.inner)
            if !model.overdueTasks.isEmpty || undo(in: "Overdue", model) != nil {
                group("Overdue", tasks: model.overdueTasks, model: model)
            }
            group("Upcoming", tasks: model.datedOpenTasks, model: model, empty: "Nothing dated ahead.")
        } secondary: {
            if !model.undatedOpenTasks.isEmpty || undo(in: "No date", model) != nil {
                group("No date", tasks: model.undatedOpenTasks, model: model)
            }
            done(model)
            dropped(model)
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.todos), paragraphs: ["A tick is your own record that a to-do is done; it is not proof by itself."])
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("home.todos")
        .sheet(isPresented: $adding) { HomeTodoForm(stage: HomeTodoForm.stage(for: store.data.homeStatus)) }
    }

    private func group(_ title: String, tasks: [JourneyTask], model: HomeAreaModel, empty: String? = nil) -> some View {
        let back = undo(in: title, model)
        return HubPageSection(title) {
            HubRowGroup {
                if tasks.isEmpty, back == nil, let empty { HomeEmptyRow(text: empty) }
                ForEach(tasks) { task in
                    HomeTaskRow(task: task, model: model) { last = (title, task.id, $0) }
                }
                if let back {
                    HubUndoRow(back.title, identifier: "home.todos.undo") {
                        back.undo()
                        last = nil
                    }
                }
            }
        }
    }

    /// Gone once the to-do is open again, however that happened.
    private func undo(in group: String, _ model: HomeAreaModel) -> HubDoneTick? {
        guard let last, last.group == group, model.doneTasks.contains(where: { $0.id == last.id }) else { return nil }
        return last.tick
    }

    @ViewBuilder private func done(_ model: HomeAreaModel) -> some View {
        folded("Done", tasks: model.doneTasks, noun: "done to-do", identifier: "home.todos.showDone", isOpen: $showsDone, model: model)
    }

    /// Retired to-dos keep their notes; this is the one place they are still listed.
    private func dropped(_ model: HomeAreaModel) -> some View {
        folded("No longer needed", tasks: model.plan.tasks.filter(\.isRetired), noun: "dropped to-do",
               identifier: "home.todos.showDropped", isOpen: $showsDropped, model: model)
    }

    @ViewBuilder private func folded(_ title: String, tasks: [JourneyTask], noun: String, identifier: String,
                                     isOpen: Binding<Bool>, model: HomeAreaModel) -> some View {
        if !tasks.isEmpty {
            HubPageSection(title) {
                HubRowGroup {
                    Button {
                        withAnimation { isOpen.wrappedValue.toggle() }
                    } label: {
                        HStack {
                            Text("\(isOpen.wrappedValue ? "Hide" : "Show") \(HubFormat.count(tasks.count, noun))")
                                .font(.body)
                                .foregroundStyle(HubTheme.actionText)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(HubType.cardStatus.weight(.semibold))
                                .foregroundStyle(HubTheme.actionText)
                                .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(identifier)
                    if isOpen.wrappedValue {
                        ForEach(tasks) { task in HomeTaskRow(task: task, model: model) }
                    }
                }
            }
        }
    }
}

/// Handover: the possession target, the possession checklist, repairs
/// (through the existing snag editor) and furniture (through the existing furniture editor).
struct HomeHandoverPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editingSnag: SnagItem?

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: the target, the possession checklist and repairs on the left; furniture
        // and About on the right (the checklist alone left the left column a third as long).
        HubCategoryPage(HomeCategory.handover.title, area: .home) {
            target(model)
                .padding(.top, HubTheme.Space.inner)
            checklist(model)
            HubPageSection("Repairs", action: "Add", hint: "Adds a repair", identifier: "home.handover.addRepair",
                           tap: .action { editingSnag = SnagItem() }) {
                HubRowGroup {
                    if store.data.snags.isEmpty { HomeEmptyRow(text: "No repairs recorded.") }
                    ForEach(store.data.snags) { snag in
                        HubListRow(snag.issue.isEmpty ? "Issue not set" : snag.issue,
                                   subtitle: [snag.room.isEmpty ? "Room not set" : snag.room, snag.status.rawValue,
                                              repairDue(snag, today: model.today)].compactMap { $0 }.joined(separator: " · "),
                                   symbol: snag.status == .accepted ? "checkmark.circle.fill" : "wrench.and.screwdriver",
                                   area: .home, hint: "Opens the repair", identifier: "home.repair.\(snag.id)",
                                   tap: .action { editingSnag = snag })
                        .contextMenu {
                            Button("Delete repair", systemImage: "trash", role: .destructive) {
                                store.data.snags.removeAll { $0.id == snag.id }
                            }
                        }
                    }
                }
            }
        } secondary: {
            HubPageSection("Furniture", action: "Add", hint: "Adds a furniture item", identifier: "home.handover.addFurniture",
                           tap: .action { store.data.furniture.append(FurnitureItem(id: UUID().uuidString, name: "New item")) }) {
                HubRowGroup {
                    if store.data.furniture.isEmpty { HomeEmptyRow(text: "No furniture recorded.") }
                    ForEach(store.data.furniture) { item in
                        // Both can read "To confirm", so each says what it is about.
                        HubListRow(item.name, subtitle: "Disposition: \(item.disposition) · Seller: \(item.confirmed ? "Confirmed" : "To confirm")",
                                   symbol: "sofa.fill", area: .home,
                                   trailing: item.agreedValue.map(HubFormat.compactRupees) ?? HubMetricValue.notSet,
                                   hint: "Opens the item", identifier: "home.furniture.\(item.id)",
                                   tap: .push { FurnitureEditor(item: binding(to: item)) })
                        .contextMenu {
                            Button("Delete item", systemImage: "trash", role: .destructive) {
                                store.data.furniture.removeAll { $0.id == item.id }
                            }
                        }
                    }
                }
            }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.handover), paragraphs: ["Repairs and furniture are your own records, with photos kept on this device. A repair counts as open until you mark it reinspected and accepted."])
        }
        .accessibilityIdentifier("home.handover")
        .sheet(item: $editingSnag) { snag in
            NavigationStack {
                SnagEditor(initial: snag) { edited in
                    if let index = store.data.snags.firstIndex(where: { $0.id == edited.id }) {
                        store.data.snags[index] = edited
                    } else {
                        store.data.snags.append(edited)
                    }
                    editingSnag = nil
                }
            }
        }
    }

    /// By id, not position: deleting a row must not leave an editor bound to its neighbour.
    private func binding(to item: FurnitureItem) -> Binding<FurnitureItem> {
        Binding(get: { store.data.furniture.first { $0.id == item.id } ?? item },
                set: { edited in
                    if let index = store.data.furniture.firstIndex(where: { $0.id == item.id }) { store.data.furniture[index] = edited }
                })
    }

    private func repairDue(_ snag: SnagItem, today: String) -> String? {
        guard HealthEngine.date(snag.dueDate) != nil else { return nil }
        let day = snag.status == .accepted ? HomeText.day(snag.dueDate, today: today) : HomeText.due(snag.dueDate, today: today)
        return "Due \(day)"
    }

    private func target(_ model: HomeAreaModel) -> some View {
        let construction = model.status?.construction
        let handover = model.status?.phases.first { $0.id == "handover" }
        let days = model.summary?.daysToTarget
        let metric: HubMetricBody
        if let days, let date = construction?.targetDate {
            metric = .value(HubMetricValue(caption: days >= 0 ? "Days to \(HubFormat.date(date))" : "Days past \(HubFormat.date(date))",
                                           value: abs(days).formatted(), unit: abs(days) == 1 ? "day" : "days"))
        } else {
            metric = .notSet("No possession target recorded.")
        }
        return VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            HubCardHeader(title: "Possession target", area: .home, symbol: "key.fill",
                          status: construction?.targetDate == nil ? "Not set" : "From the agreement", showsChevron: false)
            switch metric {
            case .value(let value): HubMetricValueView(value: value)
            default: HubMetricValueView(value: HubMetricValue(value: nil))
            }
            if let summary = handover?.summary, !summary.isEmpty {
                Text(summary)
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.handover.target")
    }

    private func checklist(_ model: HomeAreaModel) -> some View {
        let tasks = model.activeTasks.filter { $0.stage == .handover }
        return HubPageSection("Possession to-dos") {
            HubRowGroup {
                if tasks.isEmpty { HomeEmptyRow(text: "No possession to-dos.") }
                ForEach(tasks) { task in HomeTaskRow(task: task, model: model) }
            }
        }
    }
}
