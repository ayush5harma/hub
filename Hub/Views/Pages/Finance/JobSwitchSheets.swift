import SwiftUI
import HubCore

// MARK: Search profile

/// The profile form's working copy: each list is typed as comma-separated text.
struct JobProfileDraft: Equatable {
    var roles: String
    var skills: String
    var minFixed: Double?
    var targetFixed: Double?
    var remotePreferred: Bool
    var cities: String
    var officeExtra: Double?
    var exclude: String
    var notes: String

    init(_ profile: JobSearchProfile) {
        roles = profile.roles.joined(separator: ", ")
        skills = profile.skills.joined(separator: ", ")
        minFixed = profile.minFixedAnnual
        targetFixed = profile.targetFixedAnnual
        remotePreferred = profile.remotePreferred
        cities = profile.officeCities.joined(separator: ", ")
        officeExtra = profile.officeExtraAnnual
        exclude = profile.exclude.joined(separator: ", ")
        notes = profile.notes ?? ""
    }

    var profile: JobSearchProfile {
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return JobSearchProfile(roles: Self.list(roles), skills: Self.list(skills), minFixedAnnual: minFixed,
                                targetFixedAnnual: targetFixed, remotePreferred: remotePreferred,
                                officeCities: Self.list(cities), officeExtraAnnual: officeExtra,
                                exclude: Self.list(exclude), notes: note.isEmpty ? nil : note)
    }

    private static func list(_ text: String) -> [String] {
        text.split { $0 == "," || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

struct JobProfileSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: JobSearchProfile
    private let today: String
    @State private var draft: JobProfileDraft
    @State private var refused = false

    init(profile: JobSearchProfile, today: String) {
        original = profile
        self.today = today
        _draft = State(initialValue: JobProfileDraft(profile))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HubTextField(title: "Job titles", text: $draft.roles, axis: .vertical, identifier: "finance.jobSwitch.profile.roles")
                    HubTextField(title: "Skills", text: $draft.skills, axis: .vertical, identifier: "finance.jobSwitch.profile.skills")
                    HubTextField(title: "Leave out", text: $draft.exclude, axis: .vertical, identifier: "finance.jobSwitch.profile.exclude")
                } header: {
                    Text("What to look for")
                } footer: {
                    Text("Separate with commas. Your hub is sent the job titles, skills, lowest pay, cities, leave-outs and the links you have.")
                }
                Section {
                    OptionalAmountField(title: "At least", value: $draft.minFixed, identifier: "finance.jobSwitch.profile.min")
                    OptionalAmountField(title: "Target", value: $draft.targetFixed, identifier: "finance.jobSwitch.profile.target")
                } header: {
                    Text("Fixed pay a year")
                } footer: {
                    Text("Salary paid as money, without bonus, stock or the employer's PF and NPS.")
                }
                Section("Where") {
                    Toggle("Prefer remote", isOn: $draft.remotePreferred)
                        .accessibilityIdentifier("finance.jobSwitch.profile.remote")
                    HubTextField(title: "Office cities", text: $draft.cities, axis: .vertical, identifier: "finance.jobSwitch.profile.cities")
                    OptionalAmountField(title: "Office extra a year", value: $draft.officeExtra, identifier: "finance.jobSwitch.profile.officeExtra")
                }
                Section {
                    HubTextField(title: "Note for the assistant", text: $draft.notes, axis: .vertical, identifier: "finance.jobSwitch.profile.notes")
                } footer: {
                    Text("Goes into the brief as written.")
                }
                if refused {
                    Section { HubCaution(text: "This profile could not be saved.") }
                }
            }
            .navigationTitle("Search profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .accessibilityIdentifier("finance.jobSwitch.profile.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        // Compared as typed, so opening and saving never rewrites what a data update wrote.
        if draft == JobProfileDraft(original) || store.saveJobProfile(draft.profile, today: today) { dismiss() } else { refused = true }
    }
}

// MARK: Current package

struct JobPackageSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: JobCurrentPackage
    private let today: String
    @State private var draft: JobCurrentPackage
    @State private var joinedOn: String
    @State private var paybackUntil: String
    @State private var source: String
    @State private var refused = false

    init(package: JobCurrentPackage?, today: String) {
        let package = package ?? JobCurrentPackage()
        original = package
        self.today = today
        _draft = State(initialValue: package)
        _joinedOn = State(initialValue: package.joinedOn ?? "")
        _paybackUntil = State(initialValue: package.paybackUntil ?? "")
        _source = State(initialValue: package.source ?? "")
    }

    private var edited: JobCurrentPackage {
        var package = draft
        package.joinedOn = joinedOn.isEmpty ? nil : joinedOn
        package.paybackUntil = paybackUntil.isEmpty ? nil : paybackUntil
        package.source = source.isEmpty ? nil : source
        return package
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Fixed pay a year", value: $draft.fixedAnnual, identifier: "finance.jobSwitch.package.fixed")
                    OptionalAmountField(title: "Bonus a year", value: $draft.bonusAnnual, identifier: "finance.jobSwitch.package.bonus")
                    OptionalAmountField(title: "In hand a month", value: $draft.monthlyInHand, identifier: "finance.jobSwitch.package.inHand")
                } header: {
                    Text("Pay")
                } footer: {
                    Text("Leave a field empty when you do not know it.")
                }
                Section("Leaving") {
                    HubDateField("Joined on", iso: $joinedOn, identifier: "finance.jobSwitch.package.joinedOn")
                    OptionalIntField(title: "Notice period", value: $draft.noticeDays, unit: "days",
                                     identifier: "finance.jobSwitch.package.notice")
                    OptionalAmountField(title: "Payback", value: $draft.paybackAmount, identifier: "finance.jobSwitch.package.payback")
                    HubDateField("Payback if gone by", iso: $paybackUntil, identifier: "finance.jobSwitch.package.paybackUntil")
                }
                Section {
                    HubTextField(title: "Where these come from", text: $source, axis: .vertical,
                                 identifier: "finance.jobSwitch.package.source")
                }
                if refused {
                    Section { HubCaution(text: "These figures could not be saved.") }
                }
            }
            .navigationTitle("Current package")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .accessibilityIdentifier("finance.jobSwitch.package.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        if edited == original || store.saveJobPackage(edited, today: today) { dismiss() } else { refused = true }
    }
}

// MARK: Paste jobs

/// What Muse or anyone sent, read by the hub (or the phone when the hub cannot), with what was read shown
/// and ticked before anything is added.
struct JobPasteSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var reading: JobReading?
    @State private var left: Set<String> = []
    /// Links typed for the postings that came without one, by their place in the list.
    @State private var links: [Int: String] = [:]
    @State private var task: Task<Void, Never>?
    @State private var refused = false
    private let jobs = JobSearchModel.shared

    init(text: String) {
        _text = State(initialValue: text)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let reading {
                    review(reading)
                } else {
                    entry
                }
                if refused {
                    Section { HubCaution(text: "These jobs could not be saved.") }
                }
            }
            .navigationTitle("Paste jobs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let reading {
                        let count = chosen(reading).count + completed(reading).count
                        Button(count == 0 ? "Add" : "Add \(count)") { add(reading) }
                            .disabled(count == 0)
                            .accessibilityIdentifier("finance.jobSwitch.paste.add")
                    } else {
                        Button("Read", action: read)
                            .disabled(task != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tooLong)
                            .accessibilityIdentifier("finance.jobSwitch.paste.read")
                    }
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
        .onDisappear { task?.cancel() }
    }

    private var tooLong: Bool { text.utf16.count > JobParseRequest.textLimit }

    @ViewBuilder private var entry: some View {
        Section {
            TextEditor(text: $text)
                .frame(minHeight: 240)
                .disabled(task != nil)
                .accessibilityLabel("Paste what Muse or anyone sent you")
                .accessibilityIdentifier("finance.jobSwitch.paste.text")
            PasteButton(payloadType: String.self) { text = $0.joined(separator: "\n") }
                .disabled(task != nil)
        } header: {
            Text("Paste what Muse or anyone sent you")
        } footer: {
            Text("Your hub's AI reads it. Nothing is added until you tap Add.")
        }
        if tooLong {
            Section { HubCaution(text: "This is too long to read at once. Paste up to 20,000 characters.") }
        }
        if task != nil {
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("finance.jobSwitch.paste.reading")
            }
        }
    }

    @ViewBuilder private func review(_ reading: JobReading) -> some View {
        if let why = reading.simpler {
            Section {
                HubCaution(text: why)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("finance.jobSwitch.paste.simpler")
            }
        }
        Section {
            Text(summary(reading))
                .accessibilityIdentifier("finance.jobSwitch.paste.count")
            ForEach(reading.found) { lead in
                Toggle(isOn: Binding(get: { !left.contains(lead.id) },
                                     set: { if $0 { left.remove(lead.id) } else { left.insert(lead.id) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: lead.company)
                        Text(verbatim: [lead.role, lead.payText, JobLink.url(lead.link)?.host()].compactMap { $0 }
                            .joined(separator: " · "))
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .accessibilityIdentifier("finance.jobSwitch.paste.found.\(lead.id)")
            }
        }
        if !reading.incomplete.isEmpty {
            Section("Needs a link") {
                ForEach(Array(reading.incomplete.enumerated()), id: \.offset) { index, item in
                    unlinked(item, index)
                }
            }
        }
        Section {
            Button("Change the text") { self.reading = nil }
                .accessibilityIdentifier("finance.jobSwitch.paste.edit")
        }
    }

    private func unlinked(_ item: JobIncompleteLead, _ index: Int) -> some View {
        let posting = item.posting
        let title = [posting.company, posting.role].map { LedgerText.shown($0, max: 200) }.filter { !$0.isEmpty }
        let link = links[index] ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title.isEmpty ? "A posting" : title.joined(separator: " · "))
            if item.canTakeALink {
                TextField("Paste the posting's link", text: Binding(get: { link }, set: { links[index] = $0 }))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .accessibilityIdentifier("finance.jobSwitch.paste.link.\(index)")
                if !link.trimmingCharacters(in: .whitespaces).isEmpty, lead(item, index) == nil {
                    HubCaution(text: JobLink.url(link.trimmingCharacters(in: .whitespacesAndNewlines)) == nil
                               ? "That is not a full web address." : "That job is already in your list.")
                }
            } else {
                HubCaution(text: "Missing: \(LedgerText.shown(item.missing ?? "company or role", max: 100)).")
            }
        }
    }

    private func summary(_ reading: JobReading) -> String {
        var parts = [reading.found.count == 1 ? "1 new job read" : "\(reading.found.count) new jobs read"]
        if reading.alreadyKept > 0 { parts.append("\(reading.alreadyKept) already in your list") }
        return parts.joined(separator: ", ")
    }

    private func chosen(_ reading: JobReading) -> [JobLead] { reading.found.filter { !left.contains($0.id) } }

    /// The unlinked posting as a lead, once its link is a new web address.
    private func lead(_ item: JobIncompleteLead, _ index: Int) -> JobFoundLead? {
        guard item.canTakeALink, let link = links[index] else { return nil }
        let completed = item.completed(link: link)
        var record = store.financeWorkspace.jobSwitch ?? JobSwitchWorkspace()
        record.leads += reading?.found ?? []
        return record.newLeads(from: [completed], today: "").isEmpty ? nil : completed
    }

    private func completed(_ reading: JobReading) -> [JobFoundLead] {
        reading.incomplete.enumerated().compactMap { lead($0.element, $0.offset) }
    }

    private func read() {
        task = Task {
            let result = await jobs.read(text)
            guard !Task.isCancelled else { return }
            left = []
            links = [:]
            reading = result
            task = nil
        }
    }

    private func add(_ reading: JobReading) {
        if jobs.add(chosen(reading), completed: completed(reading)) { dismiss() } else { refused = true }
    }
}

// MARK: One lead

struct JobLeadSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let lead: JobLead
    private let today: String
    @State private var status: JobLeadStatus
    @State private var note: String
    @State private var nextDate: String
    @State private var draft: JobLeadDraft
    @State private var deleting = false
    @State private var refused = false

    init(lead: JobLead, today: String) {
        self.lead = lead
        self.today = today
        _status = State(initialValue: lead.status)
        _note = State(initialValue: lead.note ?? "")
        _nextDate = State(initialValue: lead.nextDate ?? "")
        _draft = State(initialValue: JobLeadDraft(lead))
    }

    /// Only a changed posting is checked: an old record with a link Hub would not take today can still be moved on.
    private var problem: String? {
        draft == JobLeadDraft(lead) ? nil : draft.problem(among: store.jobLeads)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    JobPostingFields(draft: $draft, identifier: "finance.jobSwitch.detail")
                    if let problem { HubCaution(text: problem).accessibilityIdentifier("finance.jobSwitch.detail.problem") }
                } header: {
                    Text("Posting")
                } footer: {
                    Text(LedgerModel.shared.isConnected
                         ? "Company, role and pay changed here stay on this \(HubDevice.phone); the shared sheet keeps its own."
                         : "Change anything that was read wrongly.")
                }
                Section {
                    fact("Work mode", JobSwitchText.mode(lead.workMode))
                    fact("Location", lead.location)
                    fact("Found", [lead.foundOn.map(HubFormat.date), lead.source].compactMap { $0 }.joined(separator: ", "))
                    if let url = JobLink.url(lead.link) {
                        Link(destination: url) { Label("Open posting", systemImage: "arrow.up.right.square") }
                            .accessibilityHint(url.host() ?? "")
                            .accessibilityIdentifier("finance.jobSwitch.detail.link")
                    }
                }
                // As the store has it now, so a rating that arrives while the sheet is open shows.
                JobFitSections(lead: store.jobLeads.first { $0.id == lead.id } ?? lead)
                Section("Where it stands") {
                    Picker("Status", selection: $status) {
                        ForEach(JobLeadStatus.allCases, id: \.self) { Text(JobSwitchText.status($0)).tag($0) }
                    }
                    .accessibilityIdentifier("finance.jobSwitch.detail.status")
                    HubTextField(title: "Note", text: $note, axis: .vertical, identifier: "finance.jobSwitch.detail.note")
                    HubDateField("Next date", iso: $nextDate, identifier: "finance.jobSwitch.detail.nextDate")
                }
                if refused {
                    Section { HubCaution(text: "This job could not be saved.") }
                }
                Section {
                    Button("Delete job", role: .destructive) { deleting = true }
                        .accessibilityIdentifier("finance.jobSwitch.detail.delete")
                }
                .confirmationDialog("Delete the job at \(lead.company)?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Delete", role: .destructive, action: remove)
                        .accessibilityIdentifier("finance.jobSwitch.detail.confirmDelete")
                } message: {
                    Text("It comes off this list, and a search or a sync does not bring it back."
                         + (LedgerModel.shared.isConnected ? " Its row stays in your shared sheet." : ""))
                }
            }
            .navigationTitle("Job")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("finance.jobSwitch.detail.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func fact(_ title: String, _ value: String?) -> some View {
        LabeledContent(title, value: value ?? HubFieldText.notSet)
    }

    private func save() {
        guard problem == nil else { return }
        let unchanged = draft == JobLeadDraft(lead) && status == lead.status && note == (lead.note ?? "")
            && nextDate == (lead.nextDate ?? "")
        let saved = draft == JobLeadDraft(lead)
            ? store.updateJobLead(id: lead.id, status: status, note: note, nextDate: nextDate, today: today)
            : store.saveJobLead(draft, status: status, note: note, nextDate: nextDate, today: today)
        if unchanged || saved {
            LedgerModel.shared.scheduleSync()
            dismiss()
        } else {
            refused = true
        }
    }

    private func remove() {
        guard store.removeJobLead(id: lead.id, today: today) else {
            refused = true
            return
        }
        LedgerModel.shared.scheduleSync()
        dismiss()
    }
}

/// The four things that say which job it is, typed or read.
private struct JobPostingFields: View {
    @Binding var draft: JobLeadDraft
    let identifier: String

    var body: some View {
        HubTextField(title: "Company", text: $draft.company, identifier: identifier + ".company")
        HubTextField(title: "Role", text: $draft.role, axis: .vertical, identifier: identifier + ".role")
        HubTextField(title: "Pay as found", text: $draft.payText, identifier: identifier + ".pay")
        HubTextField(title: "Link", text: $draft.link, axis: .vertical, identifier: identifier + ".posting")
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

// MARK: Add a role

/// A job the owner types: what a paste would otherwise bring.
struct JobAddSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let today: String
    @State private var draft = JobLeadDraft()
    @State private var refused = false

    var body: some View {
        let problem = draft.problem(among: store.jobLeads)
        NavigationStack {
            Form {
                Section {
                    JobPostingFields(draft: $draft, identifier: "finance.jobSwitch.add")
                } footer: {
                    Text("The link is how Hub tells one job from another, so it is needed. Leave the pay empty when the posting gives none.")
                }
                // Said once something was typed, not on an untouched form.
                if draft != JobLeadDraft(), let problem {
                    Section { HubCaution(text: problem).accessibilityIdentifier("finance.jobSwitch.add.problem") }
                }
                if refused {
                    Section { HubCaution(text: "This job could not be saved.") }
                }
            }
            .navigationTitle("Add a role")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .hubMinimumTarget(perform: save)
                        .disabled(problem != nil)
                        .accessibilityIdentifier("finance.jobSwitch.add.save")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func save() {
        guard draft.problem(among: store.jobLeads) == nil else { return }
        guard store.addJobLead(draft, today: today) else {
            refused = true
            return
        }
        LedgerModel.shared.scheduleSync()
        dismiss()
    }
}

/// Why the job got its score, and asking for it again.
private struct JobFitSections: View {
    let lead: JobLead
    private let model = JobFitModel.shared
    @State private var tailoring = false

    var body: some View {
        let stale = model.resumeStamp != nil && lead.fit != nil && lead.fit?.resumeStamp != model.resumeStamp
        Section {
            if let fit = lead.fit {
                JobFitChip(fit: fit, stale: stale)
                    // Otherwise the line under the row starts at the words inside the chip.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .accessibilityIdentifier("finance.jobSwitch.detail.fit")
                if !fit.summary.isEmpty {
                    Text(verbatim: fit.summary).accessibilityIdentifier("finance.jobSwitch.detail.fit.summary")
                }
            } else {
                Text(model.resumeStamp == nil ? JobFitText.noResume : "Not rated yet")
                    .accessibilityIdentifier("finance.jobSwitch.detail.fit.none")
            }
            if model.pending.contains(lead.id) {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Rating against your résumé")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("finance.jobSwitch.detail.fit.rating")
            } else if model.resumeStamp != nil {
                Button(lead.fit == nil ? JobFitText.sendForThisJob : JobFitText.sendAgainForThisJob) { Task { await model.rate([lead.id]) } }
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .accessibilityIdentifier("finance.jobSwitch.detail.fit.rate")
                if model.unanswered.contains(lead.id) {
                    HubCaution(text: "Your hub sent no rating for this job.")
                }
                if case .failed(let why) = model.state {
                    HubCaution(text: why)
                }
            }
            if model.resumeStamp != nil {
                // The copy made here is kept for this job only; the main résumé stays as it is.
                Button("Tailor my résumé for this job") { tailoring = true }
                    .frame(minHeight: HubTheme.Size.minimumTarget)
                    .accessibilityIdentifier("finance.jobSwitch.detail.fit.tailor")
                    .sheet(isPresented: $tailoring) { ResumeUpdateSheet(lead: lead) }
            }
        } header: {
            Text("Fit")
        } footer: {
            if let fit = lead.fit {
                Text("\(JobFitText.basis(fit.basis)), \(HubFormat.date(fit.ratedOn)).\(stale ? " Your résumé has changed since." : "")")
                    .accessibilityIdentifier("finance.jobSwitch.detail.fit.basis")
            }
        }
        if let fit = lead.fit {
            points("What matches", fit.matches, "checkmark", "match")
            points("What is missing", fit.gaps, "minus", "gap")
        }
    }

    @ViewBuilder private func points(_ title: String, _ lines: [String], _ symbol: String, _ key: String) -> some View {
        if !lines.isEmpty {
            Section(title) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: symbol).foregroundStyle(HubTheme.secondaryText).accessibilityHidden(true)
                        Text(verbatim: line).accessibilityIdentifier("finance.jobSwitch.detail.fit.\(key).\(index)")
                    }
                }
            }
        }
    }
}

// MARK: Check an offer

/// The offer's figures and what they come to. Nothing here is saved.
struct JobOfferSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var fixed: Double?
    @State private var retirement: Double?
    @State private var employeePF: Double?
    @State private var joining: Double?
    @State private var workMode = JobWorkMode.remote
    @State private var lastDay = ""

    var body: some View {
        let record = store.financeWorkspace.jobSwitch ?? JobSwitchWorkspace()
        let offer = JobOfferCheck(fixedAnnual: fixed, employerRetirementAnnual: retirement ?? 0,
                                  employeePFAnnual: employeePF ?? 0, joiningBonus: joining ?? 0, workMode: workMode,
                                  lastWorkingDay: lastDay.isEmpty ? nil : lastDay)
        // The table of today's tax year; a year Hub has no rules for leaves the tax lines unknown and says so.
        let result = offer.estimate(current: record.current, profile: record.profile)
        let rules = TaxPage.taxYear(containing: HealthEngine.dateString(Date())).flatMap(TaxRules.published)
        NavigationStack {
            Form {
                Section {
                    OptionalAmountField(title: "Fixed pay", value: $fixed, identifier: "finance.jobSwitch.offer.fixed")
                    OptionalAmountField(title: "Employer PF and NPS", value: $retirement, identifier: "finance.jobSwitch.offer.retirement")
                    OptionalAmountField(title: "Your PF", value: $employeePF, identifier: "finance.jobSwitch.offer.employeePF")
                    OptionalAmountField(title: "Joining bonus", value: $joining, identifier: "finance.jobSwitch.offer.joining")
                } header: {
                    Text("The offer, a year")
                } footer: {
                    Text("Fixed pay includes any employer PF and NPS inside it, and no bonus or stock. An empty field below it counts as none.")
                }
                Section("The move") {
                    Picker("Work mode", selection: $workMode) {
                        ForEach([JobWorkMode.remote, .hybrid, .office], id: \.self) { Text(JobSwitchText.mode($0)).tag($0) }
                    }
                    .accessibilityIdentifier("finance.jobSwitch.offer.mode")
                    HubDateField("Last working day", iso: $lastDay, identifier: "finance.jobSwitch.offer.lastDay")
                }
                Section {
                    line("Taxable salary", result.taxableSalary.map(JobSwitchText.rupees), "taxable")
                    line("Income tax for a year", result.incomeTax.map(JobSwitchText.rupees), "tax")
                    line("In hand a month", result.monthlyInHand.map(JobSwitchText.rupees), "inHand")
                    line("Change from now, a month", result.changeInHand.map(Self.change), "change")
                    if let bonus = result.joiningBonusAfterTax {
                        line("Joining bonus after tax", JobSwitchText.rupees(bonus), "joiningNet")
                    }
                    line("Payback to your employer", payback(result), "payback")
                    if workMode == .office {
                        line("Extra an office role needs, a year", result.extraNeededForOffice.map(JobSwitchText.rupees), "officeExtra")
                    }
                } header: {
                    Text("Estimate")
                } footer: {
                    if let rules {
                        Text("An estimate on this salary alone, under the new tax regime with a standard deduction of \(JobSwitchText.rupees(rules.standardDeduction)). Employer PF and NPS are taken as tax-free, and your other income is not counted.")
                    } else {
                        Text("Hub has no tax rules for \(result.missingRulesYear ?? "this tax year") yet, so the tax lines are left empty.")
                            .accessibilityIdentifier("finance.jobSwitch.offer.noRules")
                    }
                }
            }
            .navigationTitle("Check an offer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .hubMinimumTarget { dismiss() }
                        .accessibilityIdentifier("finance.jobSwitch.offer.done")
                }
            }
        }
        .tint(HubTheme.Area.finance.tint)
    }

    private func line(_ title: String, _ value: String?, _ key: String) -> some View {
        FinanceInfoRow(title: title, trailing: value ?? HubFieldText.notSet)
            .listRowInsets(EdgeInsets())
            .accessibilityIdentifier("finance.jobSwitch.offer.\(key)")
    }

    private func payback(_ result: JobOfferEstimate) -> String? {
        guard let applies = result.paybackApplies else { return nil }
        if !applies { return "None" }
        return result.paybackOwed.map(JobSwitchText.rupees) ?? "Owed, amount not set"
    }

    private static func change(_ value: Double) -> String {
        (value.rounded() > 0 ? "+" : "") + JobSwitchText.rupees(value)
    }
}
