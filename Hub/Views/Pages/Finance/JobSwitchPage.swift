import SwiftUI
import HubCore

/// What one of the job pages' sheets is for.
enum JobSheet: Identifiable {
    case profile, offer, package, add
    /// The text the paste box opens with.
    case paste(String)
    case lead(JobLead)

    var id: String {
        switch self {
        case .profile: "profile"
        case .offer: "offer"
        case .package: "package"
        case .add: "add"
        case .paste: "paste"
        case .lead(let lead): "lead.\(lead.id)"
        }
    }
}

/// Which jobs need the owner's answer. The page asks the hub for new ones when it opens, takes pasted ones
/// through the sparkle and moves each along with one tap; everything that sets the search up is behind a row.
struct JobSwitchPage: View {
    @Environment(PlanStore.self) private var store
    private let today: String
    @State private var sheet: JobSheet?
    @State private var showingAllNew = false
    /// The scores the new jobs are ordered by, taken when the page appears or is pulled down, so no row moves
    /// under the finger while ratings arrive.
    @State private var ranks: [String: Int] = [:]
    private let fit = JobFitModel.shared
    private let ledger = LedgerModel.shared
    private let jobs = JobSearchModel.shared

    /// Newer jobs than these wait behind one button, so the ones in progress stay near the top.
    private static let newShown = 5

    init(today: String = HealthEngine.dateString(Date())) { self.today = today }

    var body: some View {
        let record = store.financeWorkspace.jobSwitch
        Group {
            if let record {
                content(record)
            } else {
                start
            }
        }
        .refreshable {
            await Task { await ledger.sync() }.value
            takeRanks()
            fit.readResume()
        }
        // Nothing is rated here: rating sends the résumé, and waits for its button.
        .onAppear { takeRanks() }
        // In its own task, so leaving the page does not cancel a request half way. The sheet is read first,
        // so the search is told about the links it already has.
        .task {
            await Task {
                await ledger.syncIfDue()
                await jobs.searchIfDue()
            }.value
        }
        .toolbar {
            if let record {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Paste jobs", systemImage: "doc.on.clipboard") { paste() }
                            .accessibilityIdentifier("finance.jobSwitch.update.paste")
                        Button("Find jobs now", systemImage: "magnifyingglass") { find(record) }
                            .disabled(jobs.state == .searching)
                            .accessibilityIdentifier("finance.jobSwitch.update.find")
                        let stale = JobFitDue.stale(record.leads, stamp: fit.resumeStamp)
                        if !stale.isEmpty {
                            Button(JobFitText.rateAll(stale.count), systemImage: "arrow.clockwise") {
                                Task { await fit.rate(stale.map(\.id)) }
                            }
                            .accessibilityIdentifier("finance.jobSwitch.update.rateAll")
                        }
                    } label: {
                        Label("Update jobs", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("finance.jobSwitch.update")
                }
            }
        }
        // A search profile just filled in is searched for at once.
        .sheet(item: $sheet, onDismiss: { Task { await jobs.searchIfDue() } }) { sheet in
            switch sheet {
            case .profile: JobProfileSheet(profile: record?.profile ?? JobSearchProfile(), today: today)
            case .offer: JobOfferSheet()
            case .package: JobPackageSheet(package: record?.current, today: today)
            case .add: JobAddSheet(today: today)
            case .paste(let text): JobPasteSheet(text: text)
            case .lead(let lead): JobLeadSheet(lead: lead, today: today)
            }
        }
    }

    private var start: some View {
        HubCategoryPage("Job switch", area: .finance) {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                Text("Find a better-paid job").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("Say what to look for and your hub searches for you.")
                    .font(HubType.supporting)
                    .foregroundStyle(HubTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .hubCardSurface()
            HubRowGroup {
                HubListRow("Set up", subtitle: "Job titles, skills and lowest pay", symbol: "plus.circle", area: .finance,
                           identifier: "finance.jobSwitch.setUp", tap: .action {
                               store.setUpJobSwitch(today: today)
                               sheet = .profile
                           })
                sheetRow
            }
        } secondary: {
            ResumeSection()
        }
        .columnsOnPadOnly()
    }

    private func content(_ record: JobSwitchWorkspace) -> some View {
        HubCategoryPage("Job switch", area: .finance) {
            standing(record)
            ResumeSection()
            leads(record)
            LedgerSuggestionsSection()
        } secondary: {
            setup(record)
        }
    }

    private func takeRanks() { ranks = JobFitOrder.scores(store.jobLeads) }

    private func find(_ record: JobSwitchWorkspace) {
        if record.profile.roles.isEmpty { sheet = .profile } else { Task { await jobs.search() } }
    }

    private func paste() {
        #if DEBUG
        // A UI test's clipboard does not reach the app, so it hands the message over in the launch environment.
        if let text = ProcessInfo.processInfo.environment["HubTestJobLeads"] {
            sheet = .paste(text)
            return
        }
        #endif
        sheet = .paste("")
    }

    // MARK: Where it stands

    private func standing(_ record: JobSwitchWorkspace) -> some View {
        let waiting = record.awaitingDecision
        let headline = waiting == 1 ? "1 job needs your answer"
            : waiting > 1 ? "\(waiting) jobs need your answer"
            : record.leads.isEmpty ? "No jobs yet" : "Nothing waits for your answer"
        return VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("finance.jobSwitch.headline")
                if let lead = record.nextStep, let date = lead.nextDate {
                    let late = date < today
                    let what = lead.status == .interviewing ? "Interview at \(lead.company)" : "Next step at \(lead.company)"
                    Text("\(late ? "Overdue: " : "")\(what), \(HubFormat.date(date))")
                        .font(.body)
                        .foregroundStyle(late ? Color.red : .primary)
                        .accessibilityIdentifier("finance.jobSwitch.next")
                }
            }
            JobSearchLine(record: record) { find(record) }
            JobFitLine(record: record)
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
    }

    // MARK: Jobs

    @ViewBuilder private func leads(_ record: JobSwitchWorkspace) -> some View {
        let new = JobFitOrder.newestFirst(record.leads.filter { $0.status == .new }, scores: ranks)
        let toApply = record.leads.filter { $0.status == .shortlisted }
        let going = [JobLeadStatus.offer, .interviewing, .applied].flatMap { status in record.leads.filter { $0.status == status } }
        let closed = record.leads.filter { $0.status == .rejected || $0.status == .skipped }
        if !new.isEmpty {
            HubPageSection("New jobs") {
                FinanceRowCard {
                    ForEach(showingAllNew ? new : Array(new.prefix(Self.newShown))) { row($0) }
                    if new.count > Self.newShown, !showingAllNew {
                        Button("Show all \(new.count) new jobs") { showingAllNew = true }
                            .font(HubType.sectionAction)
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                            .accessibilityIdentifier("finance.jobSwitch.showAll")
                    }
                }
            }
        }
        section("To apply", toApply)
        section("Applied and interviews", going)
        if !closed.isEmpty {
            FinanceRowCard {
                DisclosureGroup("\(closed.count) skipped or rejected") {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(closed) { row($0) }
                    }
                }
                .padding(HubTheme.Space.cardPadding)
                .accessibilityIdentifier("finance.jobSwitch.closed")
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ leads: [JobLead]) -> some View {
        if !leads.isEmpty {
            HubPageSection(title) {
                FinanceRowCard {
                    ForEach(leads) { row($0) }
                }
            }
        }
    }

    private func row(_ lead: JobLead) -> some View {
        let stale = fit.resumeStamp != nil && lead.fit != nil && lead.fit?.resumeStamp != fit.resumeStamp
        return JobLeadRow(lead: lead, stale: stale, open: { sheet = .lead(lead) }, checkOffer: { sheet = .offer }) { status in
            guard store.updateJobLead(id: lead.id, status: status, note: lead.note, nextDate: lead.nextDate, today: today)
            else { return }
            ledger.scheduleSync()
            AccessibilityNotification.Announcement("\(lead.company), \(JobSwitchText.status(status))").post()
        }
    }

    // MARK: Setup

    private func setup(_ record: JobSwitchWorkspace) -> some View {
        HubPageSection("Setup") {
            HubRowGroup {
                HubListRow("Add a role", subtitle: "Type one you found yourself", symbol: "plus.circle", area: .finance,
                           identifier: "finance.jobSwitch.add", tap: .action { sheet = .add })
                HubListRow("What to search for",
                           subtitle: record.profile.roles.isEmpty ? "No job titles yet" : record.profile.roles.joined(separator: ", "),
                           symbol: "slider.horizontal.3", area: .finance, identifier: "finance.jobSwitch.editProfile",
                           tap: .action { sheet = .profile })
                HubListRow("My pay and offers",
                           subtitle: record.profile.targetFixedAnnual.map { "Target \(JobSwitchText.lakh($0)) a year" } ?? "No target set",
                           symbol: "indianrupeesign.circle", area: .finance, identifier: "finance.jobSwitch.pay",
                           tap: .push { JobPayPage(today: today) })
                sheetRow
                HubListRow("Other assistants", subtitle: "Copy or share the search brief", symbol: "doc.on.doc",
                           area: .finance, identifier: "finance.jobSwitch.assistants", tap: .push { JobAssistantsPage(today: today) })
            }
        }
    }

    private var sheetRow: some View {
        let subtitle = !ledger.isConnected ? "Not connected" : ledger.problem != nil ? "Not synced. Open to see why." : "Connected"
        return HubListRow("Shared sheet", subtitle: subtitle, symbol: "tablecells", area: .finance,
                          identifier: "finance.jobSwitch.sheet", tap: .push { JobSheetPage() })
    }
}

/// The hub search in one line: what it is doing, when it last answered, or why it cannot and where to fix that.
private struct JobSearchLine: View {
    let record: JobSwitchWorkspace
    let find: () -> Void
    private let jobs = JobSearchModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if record.profile.roles.isEmpty {
                say("Add job titles so your hub can search.")
                button("Add job titles", "finance.jobSwitch.search.roles")
            } else {
                switch jobs.state {
                case .searching:
                    HStack(spacing: 8) {
                        ProgressView()
                        say("Looking for jobs")
                    }
                case .notSetUp:
                    say("Connect your hub and it finds jobs by itself.")
                    hubLink("Set up the hub")
                case .tooOld:
                    say("Your hub does not search for jobs. Update it or switch job search on there.")
                    hubLink("Hub connection")
                    button("Try again", "finance.jobSwitch.search.retry")
                case .switchedOff:
                    say("Job search is not switched on at the hub.")
                    button("Try again", "finance.jobSwitch.search.retry")
                case .failed(let why):
                    say("Could not search. \(why)")
                    button("Try again", "finance.jobSwitch.search.retry")
                case .idle:
                    if let run = record.lastSearch {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            say(JobSearchSchedule.line(run, now: context.date))
                        }
                        if let remark = run.remarks?.first {
                            Text(verbatim: remark).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText).lineLimit(3)
                        }
                    } else {
                        say("Not searched yet.")
                        button("Find jobs now", "finance.jobSwitch.search.find")
                    }
                }
            }
        }
    }

    private func say(_ text: String) -> some View {
        Text(verbatim: text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .accessibilityIdentifier("finance.jobSwitch.search")
    }

    private func button(_ title: String, _ identifier: String) -> some View {
        Button(title, action: find)
            .font(HubType.sectionAction)
            .buttonStyle(.borderless)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .accessibilityIdentifier(identifier)
    }

    private func hubLink(_ title: String) -> some View {
        NavigationLink(title) { HubBridgeSettingsView() }
            .font(HubType.sectionAction)
            .frame(minHeight: HubTheme.Size.minimumTarget)
            .accessibilityIdentifier("finance.jobSwitch.search.setUp")
    }
}

/// What the rating is doing, or why there is none.
private struct JobFitLine: View {
    let record: JobSwitchWorkspace
    private let fit = JobFitModel.shared
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if fit.resumeStamp == nil {
            if record.leads.contains(where: JobFitDue.isOpen) {
                say(JobFitText.noResume, "addResume")
            }
        } else {
            switch fit.state {
            case .idle:
                let due = JobFitDue.remaining(record.leads, tried: [], sent: 0)
                if due > 0 {
                    Button(JobFitText.sendToRate(due)) { Task { await fit.rateDue(visit: UUID()) } }
                        .font(HubType.sectionAction)
                        .buttonStyle(.borderless)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("finance.jobSwitch.fit.send")
                }
            case .rating(let count, let new):
                // Beside the spinner the words are left a narrow column at the accessibility sizes (seen 27 Dec 2026).
                let layout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    ProgressView()
                    say(JobFitText.rating(count, new: new), "rating")
                }
            case .failed(let why):
                VStack(alignment: .leading, spacing: 4) {
                    say("Could not rate your jobs. \(why)", "failed")
                    Button(JobFitText.sendAgain) { Task { await fit.retry() } }
                        .font(HubType.sectionAction)
                        .buttonStyle(.borderless)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .accessibilityIdentifier("finance.jobSwitch.fit.retry")
                }
            }
        }
    }

    private func say(_ text: String, _ key: String) -> some View {
        Text(verbatim: text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .accessibilityIdentifier("finance.jobSwitch.fit.\(key)")
    }
}

/// The rating in words, so nothing rests on its colour. It has a line of its own, so it never squeezes the
/// company or role at large text sizes.
struct JobFitChip: View {
    let fit: JobFit
    let stale: Bool

    var body: some View {
        Text(verbatim: JobFitText.chip(fit, stale: stale))
            .font(HubType.supporting.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// No red: on these pages red means overdue. A title-only guess gets no colour.
    private var tint: Color {
        guard fit.basis != .title, !stale else { return .gray }
        return switch fit.level {
        case .strong: .green
        case .good: .teal
        case .stretch, .weak: .gray
        }
    }
}

/// One job with its next move on it. Tapping the text opens the rest.
private struct JobLeadRow: View {
    let lead: JobLead
    let stale: Bool
    let open: () -> Void
    let checkOffer: () -> Void
    let move: (JobLeadStatus) -> Void

    private var moves: [(title: String, status: JobLeadStatus)] {
        switch lead.status {
        case .new: [("Shortlist", .shortlisted), ("Skip", .skipped)]
        case .shortlisted: [("Applied", .applied), ("Skip", .skipped)]
        case .applied: [("Got interview", .interviewing), ("Rejected", .rejected)]
        case .interviewing: [("Got offer", .offer), ("Rejected", .rejected)]
        case .offer, .rejected, .skipped: []
        }
    }

    var body: some View {
        let facts = [lead.role, lead.payText, lead.workMode == .unknown ? nil : JobSwitchText.mode(lead.workMode), lead.location]
            .compactMap { $0 }.joined(separator: " · ")
        let found = ["Found", lead.foundOn.map(HubFormat.date), lead.source.map { "on \($0)" }].compactMap { $0 }
        var said = [lead.company, facts]
        if found.count > 1 { said.append(found.joined(separator: " ")) }
        if lead.status == .interviewing || lead.status == .offer || lead.status == .applied {
            said.insert(JobSwitchText.status(lead.status), at: 1)
        }
        let rated = lead.fit.map { JobFitText.chip($0, stale: stale) }
        return VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(said.enumerated()), id: \.offset) { index, line in
                        Text(verbatim: line)
                            .font(index == 0 ? .body.weight(.semibold) : HubType.supporting)
                            .foregroundStyle(index == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(HubTheme.secondaryText))
                    }
                    if let rating = lead.fit {
                        JobFitChip(fit: rating, stale: stale).padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel((said + [rated].compactMap { $0 }).joined(separator: ", "))
            .accessibilityHint("Opens the status, note and next date")
            .accessibilityIdentifier("finance.jobSwitch.lead.\(lead.id)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            .controlSize(.large)
        }
        .padding(HubTheme.Space.cardPadding)
    }

    @ViewBuilder private var actions: some View {
        ForEach(Array(moves.enumerated()), id: \.element.status) { index, action in
            let button = Button(action.title) { move(action.status) }
                .accessibilityLabel("\(action.title), \(lead.company)")
                .accessibilityIdentifier("finance.jobSwitch.lead.\(lead.id).\(action.status.rawValue)")
            if index == 0 {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
        if lead.status == .offer {
            Button("Check the offer", action: checkOffer)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("finance.jobSwitch.lead.\(lead.id).checkOffer")
        }
        if let url = JobLink.url(lead.link) {
            Link("Open", destination: url)
                .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                .accessibilityLabel("Open the posting at \(lead.company)")
                .accessibilityHint(url.host() ?? "")
                .accessibilityIdentifier("finance.jobSwitch.lead.\(lead.id).link")
        }
    }
}
