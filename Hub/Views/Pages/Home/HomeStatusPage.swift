import SwiftUI
import HubCore

/// House status: the five phases in full, the dates that fix the plan,
/// and the questions still open: a circle marks one answered, its words open it to change or delete.
struct HomeStatusPage: View {
    @Environment(PlanStore.self) private var store
    @State private var showsResolved = false
    @State private var settingUp = false
    @State private var changingSteps = false
    @State private var editingQuestion: HomeQuestionEdit?

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: the phases and key dates on the left, open questions and About on the right.
        HubCategoryPage(HomeCategory.status.title, area: .home) {
            if let status = model.status, !status.phases.isEmpty {
                phases(status, model: model)
                keyDates(status, model: model)
            } else {
                HubHeroCard("Your home", value: HubMetricValue(value: nil),
                            verdict: "Say what you are buying and where you are with it.",
                            addTitle: "Set up", add: .action { settingUp = true })
                    .addButtonIdentifier("home.setup")
                    .padding(.top, HubTheme.Space.inner)
                if let status = model.status { keyDates(status, model: model) }
            }
        } secondary: {
            // Listed before the home is set up too, so a first question has somewhere to be added.
            questions(model)
            if let status = model.status {
                HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.status), paragraphs: ["Phases and dates come from your plan, as of \(HomeText.date(status.asOf)). Resolving a question is your own tick; it does not change a document or a figure."],
                                sources: [status.headline].filter { !$0.isEmpty })
            }
        }
        .accessibilityIdentifier("home.status")
        .sheet(isPresented: $settingUp) { HomeSetupForm() }
        .sheet(isPresented: $changingSteps) {
            HomeStepsForm(phases: store.data.homeStatus?.phases ?? [], headline: store.data.homeStatus?.headline ?? "")
        }
        .sheet(item: $editingQuestion) { HomeQuestionForm(question: $0.question) }
    }

    private func phases(_ status: HomeStatus, model: HomeAreaModel) -> some View {
        HubPageSection("Phases", action: "Change", hint: "Changes where you are now, the dates of the steps and the headline",
                       identifier: "home.steps.edit", tap: .action { changingSteps = true }) {
            HubRowGroup {
                ForEach(status.phases) { phase in
                    HomePhaseRow(phase: phase, today: model.today)
                }
            }
        }
    }

    private func keyDates(_ status: HomeStatus, model: HomeAreaModel) -> some View {
        HubPageSection("Key dates") {
            HubRowGroup {
                HomeInfoRow(label: "Registered", value: HomeText.date(model.purchasePhase?.status == .done ? model.purchasePhase?.date : nil))
                HomeInfoRow(label: "Loan sanctioned", value: HomeText.date(status.loan?.sanctionedOn))
                HomeInfoRow(label: "Construction agreement", value: HomeText.date(status.construction?.agreementDate))
                HomeInfoRow(label: "Construction target", value: HomeText.date(status.construction?.targetDate),
                            detail: status.construction?.durationNote)
                HomeInfoRow(label: "First EMI", value: HomeText.date(status.loan?.firstEMIDate))
                if let valid = status.loan?.sanctionValidUntil {
                    HomeInfoRow(label: "Sanction valid until", value: HomeText.date(valid))
                }
            }
        }
    }

    @ViewBuilder private func questions(_ model: HomeAreaModel) -> some View {
        let all = model.status?.questions ?? []
        let open = all.filter { !$0.resolved }
        let resolved = all.filter(\.resolved)
        HubPageSection("Open questions", action: "Add", hint: "Adds something still to settle",
                       identifier: "home.questions.add", tap: .action { editingQuestion = HomeQuestionEdit(question: nil) }) {
            HubRowGroup {
                if open.isEmpty { HomeEmptyRow(text: "No open questions.") }
                ForEach(open) { question in
                    HomeQuestionRow(question: question, model: model) { editingQuestion = HomeQuestionEdit(question: question) }
                }
            }
            if !resolved.isEmpty {
                HubRowGroup {
                    Button {
                        withAnimation { showsResolved.toggle() }
                    } label: {
                        HStack {
                            Text("Resolved (\(resolved.count))").font(.body).foregroundStyle(HubTheme.actionText)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(HubType.cardStatus.weight(.semibold))
                                .foregroundStyle(HubTheme.actionText)
                                .rotationEffect(.degrees(showsResolved ? 90 : 0))
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsResolved ? "Shown" : "Hidden")
                    .accessibilityIdentifier("home.questions.resolved")
                    if showsResolved {
                        ForEach(resolved) { question in
                            HomeQuestionRow(question: question, model: model) { editingQuestion = HomeQuestionEdit(question: question) }
                        }
                    }
                }
            }
        }
    }
}

/// Which question the form opens on; nil is a new one.
struct HomeQuestionEdit: Identifiable {
    let question: HomeQuestion?
    var id: String { question?.id ?? "" }
}

/// Which document the form opens on; nil is a new one.
struct HomeDocumentEdit: Identifiable {
    let document: HomeDocument?
    var id: String { document?.id ?? "" }
}

/// One phase: its mark, title and summary, and the day it closed or is aimed at.
struct HomePhaseRow: View {
    let phase: HomePhase
    let today: String
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: HomeText.phaseSymbol(phase.status))
                .font(.body.weight(.semibold))
                .foregroundStyle(phase.status == .upcoming ? AnyShapeStyle(HubTheme.secondaryText) : AnyShapeStyle(HubTheme.Area.home.tint))
                .frame(width: symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(phase.title).font(.body.weight(phase.status == .current ? .semibold : .regular))
                Text(caption)
                    .font(HubType.supporting.weight(.semibold))
                    .foregroundStyle(HubTheme.secondaryText)
                if !phase.summary.isEmpty {
                    Text(phase.summary)
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, HubTheme.Space.cardPadding)
        .padding(.vertical, 12)
        .frame(minHeight: HubTheme.Size.minimumTarget)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.phase.\(phase.id)")
    }

    private var caption: String {
        // A closed phase is history; one still open counts the days to its target.
        let date = phase.date.map { day in
            phase.status == .done || HealthEngine.date(day) == nil ? HubFormat.date(day) : HomeText.due(day, today: today)
        }
        switch phase.status {
        case .done: return ["Done", date].compactMap { $0 }.joined(separator: " · ")
        case .current: return ["In progress", date.map { "target \($0)" }].compactMap { $0 }.joined(separator: " · ")
        case .upcoming: return ["Upcoming", date.map { "target \($0)" }].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

/// A question as a to-do row: the circle marks it answered, the words open it, as a to-do's do.
struct HomeQuestionRow: View {
    @Environment(PlanStore.self) private var store
    let question: HomeQuestion
    let model: HomeAreaModel
    let edit: @MainActor () -> Void

    var body: some View {
        HubTodoRow(question.title, due: DueLine(day: question.dueDate, today: model.today, done: question.resolved),
                   notes: [question.detail].filter { !$0.isEmpty }, area: .home,
                   leading: .tick(done: question.resolved, action: toggle), hint: "Opens the question to edit or delete it",
                   identifier: "home.question.\(question.id).text", tickIdentifier: "home.question.\(question.id)",
                   tap: .action(edit))
    }

    private func toggle() {
        store.setQuestionResolved(question.id, !question.resolved)
    }
}

/// One to-do with a live check: the last stored answer, when it was read, and whether the step is
/// finished (the answer says so, or the owner ticked the to-do; nothing is ticked here).
struct HomeMutationRow: View {
    let task: JourneyTask
    let check: TaskLiveCheck
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let done = task.complete || check.isFinished
        let checked = check.lastResult.map { "Checked \(TaskLiveCheckText.ago($0.checkedAt, now: Date()))" } ?? "Not checked yet"
        let state = HStack(spacing: 4) {
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(HubTheme.Area.home.tint).accessibilityHidden(true)
            }
            Text(done ? "Done" : "In progress")
                .accessibilityIdentifier("home.ownership.live.\(task.id).state")
        }
        .font(HubType.supporting.weight(.semibold))
        .foregroundStyle(HubTheme.secondaryText)
        NavigationLink {
            HomeTaskDetail(taskID: task.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title).font(.body).foregroundStyle(.primary)
                    TaskLiveStatusLine(task: task)
                    Text(checked).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    if dynamicTypeSize.isAccessibilitySize { state }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize { state }
                Image(systemName: "chevron.right")
                    .font(HubType.cardStatus.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel([task.title, TaskLiveCheckText.rowLine(task), checked, done ? "Done" : "In progress"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens the to-do, where the status can be checked")
        .accessibilityIdentifier("home.ownership.live.\(task.id)")
    }
}

/// Ownership & documents: the facts with the paper each comes from and its
/// evidence status, and the documents with their reference, date and where they live. A document
/// with a copy in the app (the personal build's masked PDFs, or a video) opens in Hub. The others are
/// not buttons: Files and Photos can only be opened at their top level, which the owner found to be a
/// dead end, so the row says where the original is and nothing more.
struct HomeOwnershipPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editing: HomeDocumentEdit?

    var body: some View {
        let model = HomeAreaModel(store: store)
        // A wide iPad: the bank's papers and the ownership facts on the left; documents and About
        // on the right.
        HubCategoryPage(HomeCategory.ownership.pageTitle, area: .home) {
            if let status = model.status {
                bankPaperwork(BundledDocuments.bankPaperwork(in: status.documents, mediaFolder: store.mediaDirectory))
                purchaseRecord
                // Facts come only with an imported plan, so the section is left out when there are none.
                if !status.ownership.isEmpty {
                    HubPageSection("Ownership") {
                        HubRowGroup {
                            ForEach(status.ownership) { fact in
                                HomeInfoRow(label: fact.label, value: fact.value,
                                            detail: "\(fact.status.rawValue) · \(fact.source)", stacked: true)
                                    .accessibilityIdentifier("home.fact.\(fact.id)")
                            }
                        }
                    }
                }
            } else {
                purchaseRecord
            }
            mutation(model)
        } secondary: {
            HubPageSection("Documents", action: "Add", hint: "Adds a paper, with a PDF or photo of it if you have one",
                           identifier: "home.documents.add", tap: .action { editing = HomeDocumentEdit(document: nil) }) {
                HubRowGroup {
                    if model.status?.documents.isEmpty ?? true {
                        HomeEmptyRow(text: "No documents yet. Add the deed, the sanction letter or the agreement.")
                    }
                    ForEach(model.status?.documents ?? []) { document in
                        // One row of the card, so no divider falls between a paper and its button.
                        VStack(alignment: .leading, spacing: 0) {
                            documentRow(document)
                            Button { editing = HomeDocumentEdit(document: document) } label: {
                                Text(document.bundledFile == nil ? "Edit or attach a copy" : "Edit")
                                    .font(HubType.sectionAction)
                                    .foregroundStyle(HubTheme.actionText)
                                    .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                                    .padding(.horizontal, HubTheme.Space.cardPadding)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Edit \(document.title)")
                            .accessibilityIdentifier("home.document.\(document.id).edit")
                        }
                    }
                }
            }
            if let status = model.status {
                HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.ownership), paragraphs: ["Evidence status says what each fact rests on: Document verified means you read it on the registered paper; Reported means someone said it; Pending means it is still to be checked.",
                                             "Documents marked In Hub open here: a PDF with a Share button, a video in a player. Attach a PDF or a photo to a document and Hub keeps its own copy, a photo as a one-page PDF, which is part of your backup."],
                                sources: ["As of \(HomeText.date(status.asOf))"])
            }
        }
        .accessibilityIdentifier("home.ownership")
        .sheet(item: $editing) { HomeDocumentForm(document: $0.document) }
    }

    @ViewBuilder private var purchaseRecord: some View {
        if PurchaseRecord.hasContent(store.data) {
            HubRowGroup {
                HubListRow("Purchase record", subtitle: "Price, payments, the property and your notes",
                           symbol: HubCategory.history.symbol, area: .home, hint: "Opens Purchase record",
                           identifier: "home.purchaseRecord", tap: .category(.history))
            }
            .padding(.top, HubTheme.Space.inner)
        }
    }

    /// The to-dos a government portal answers for (the mutation and the land record), finished ones
    /// included so the page shows that it is over. Retired ones are left out, as in every to-do list.
    @ViewBuilder private func mutation(_ model: HomeAreaModel) -> some View {
        let tasks = model.activeTasks.filter { $0.liveCheck?.kind.isSupported == true }
        if !tasks.isEmpty {
            HubPageSection("Mutation") {
                HubRowGroup {
                    ForEach(tasks) { task in
                        if let check = task.liveCheck { HomeMutationRow(task: task, check: check) }
                    }
                }
                Text("A regional feature (India, Madhya Pradesh): these check the state's government portals from the \(HubDevice.phone).")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.ownership.mutation")
        }
    }

    /// The quick way to the loan papers when the bank calls: one opens directly, several open a list.
    @ViewBuilder private func bankPaperwork(_ documents: [HomeDocument]) -> some View {
        if let first = documents.first, let url = BundledDocuments.url(for: first.bundledFile, mediaFolder: store.mediaDirectory) {
            HubRowGroup {
                HubListRow("Bank paperwork",
                           subtitle: documents.count == 1 ? first.title : documents.map(\.title).joined(separator: " · "),
                           symbol: "building.columns.fill", area: .home,
                           trailing: documents.count == 1 ? "In Hub" : "\(documents.count) in Hub",
                           hint: documents.count == 1 ? "Opens the document in Hub" : "Lists the loan papers that open in Hub",
                           identifier: "home.bankPaperwork",
                           tap: documents.count == 1
                               ? .push { HomeDocumentViewer(title: first.title, url: url) }
                               : .push { HomeBankPaperworkPage(documents: documents) })
            }
            .padding(.top, HubTheme.Space.inner)
        }
    }

    @ViewBuilder private func documentRow(_ document: HomeDocument) -> some View {
        if let url = BundledDocuments.url(for: document.bundledFile, mediaFolder: store.mediaDirectory) {
            NavigationLink {
                HomeDocumentViewer(title: document.title, url: url)
            } label: {
                documentLabel(document, url: url)
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel([document.title, documentDetails(document, inHub: true), document.location]
                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(BundledDocuments.isVideo(url) ? "Plays the video in Hub" : "Opens the document in Hub")
            .accessibilityIdentifier("home.document.\(document.id)")
        } else {
            documentLabel(document, url: nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([document.title, documentDetails(document, inHub: false), "Not in Hub",
                                     document.location.isEmpty ? nil : "Original kept at \(document.location)", document.note]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityIdentifier("home.document.\(document.id)")
        }
    }

    private func documentDetails(_ document: HomeDocument, inHub: Bool) -> String {
        [inHub ? "In Hub" : nil, document.reference, document.date.map(HubFormat.date), document.status.rawValue]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// `url` is the copy that opens; without one the row carries "Not in Hub" and no chevron.
    private func documentLabel(_ document: HomeDocument, url: URL?) -> some View {
        let inPhotos = document.location.localizedCaseInsensitiveContains("photos")
        let notInHub = Text("Not in Hub").font(HubType.supporting.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: url.map(BundledDocuments.symbol) ?? (inPhotos ? "photo.on.rectangle" : "doc.text.fill"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(url == nil ? AnyShapeStyle(HubTheme.secondaryText) : AnyShapeStyle(HubTheme.Area.home.tint))
                    .frame(minWidth: HubTheme.Size.rowSymbol)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.title).font(.body).foregroundStyle(.primary)
                    Text(documentDetails(document, inHub: url != nil)).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    if !document.location.isEmpty {
                        Text(document.location).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                    if let note = document.note, !note.isEmpty {
                        Text(note).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                    }
                    // Beside the text it would squeeze the title to a column at the large sizes.
                    if url == nil, dynamicTypeSize.isAccessibilitySize { notInHub }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if url != nil {
                    Image(systemName: "chevron.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                } else if !dynamicTypeSize.isAccessibilitySize {
                    notInHub
                }
            }
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 12)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .contentShape(Rectangle())
    }
}
