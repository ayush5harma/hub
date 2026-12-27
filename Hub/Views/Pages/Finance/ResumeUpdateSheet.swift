import QuickLook
import SwiftUI
import HubCore

/// "Update with AI" for the résumé: say what should change, see the new PDF and what really changed, then
/// keep it or not. Nothing is saved before a Keep button.
struct ResumeUpdateSheet: View {
    @State private var model: ResumeUpdateModel
    @State private var preview: URL?
    @FocusState private var fieldFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `lead` opens it ready to tailor the résumé for that job.
    init(lead: JobLead? = nil) {
        _model = State(initialValue: ResumeUpdateModel(lead: lead))
    }

    private static let top = "resume.update.top"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    HubPageColumn {
                        Color.clear.frame(height: 1).id(Self.top)
                        if !model.hasSource {
                            Text("Bring in your résumé's LaTeX source first, from the menu at the top of the Résumé page.")
                                .fixedSize(horizontal: false, vertical: true)
                                .hubCardSurface()
                        } else if let proposal = model.proposal {
                            result(proposal)
                        } else {
                            if let problem = model.problem { ResumeProblemCard(problem: problem, prefix: "resume.update") }
                            if model.running { progress }
                            composer
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                // The answer, or what went wrong, replaces the top of the sheet.
                .onChange(of: model.proposal) { proxy.scrollTo(Self.top, anchor: .top) }
                .onChange(of: model.problem) { proxy.scrollTo(Self.top, anchor: .top) }
                .onChange(of: model.running) { proxy.scrollTo(Self.top, anchor: .top) }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Update with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                        .hubMinimumTarget(perform: close)
                        .accessibilityIdentifier("resume.update.close")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { fieldFocused = false }
                        .accessibilityIdentifier("resume.update.keyboardDone")
                }
            }
        }
        .quickLookPreview($preview)
        // A swipe must not throw away an answer that took a minute or two.
        .interactiveDismissDisabled(model.running || model.proposal != nil)
        .onDisappear { model.cancel() }
    }

    private func close() {
        model.cancel()
        model.discard()
        dismiss()
    }

    // MARK: Asking

    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ResumeUpdateModel.examples.enumerated()), id: \.offset) { index, example in
                Button(example) { model.instruction = example }
                    .font(HubType.supporting)
                    .multilineTextAlignment(.leading)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .accessibilityHint("Fills in what should change")
                    .accessibilityIdentifier("resume.update.example.\(index)")
            }
        }
    }

    private var composer: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 12) {
            Text("The AI may only reorder, cut and rephrase what your résumé\(model.hasFacts ? " and your facts list" : "") already say\(model.hasFacts ? "" : "s").")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("resume.update.rule")
            TextField("What should change?", text: $model.instruction, axis: .vertical)
                .lineLimit(large ? 2...6 : 3...8)
                .focused($fieldFocused)
                .padding(12)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("What should change?")
                .accessibilityIdentifier("resume.update.text")
            if model.isCut {
                Text("Keep it under 2,000 characters.").font(HubType.footnote)
            }
            // At the largest sizes they would push Send screens away, so there they follow it.
            if !large { examples }
            if !model.leads.isEmpty { jobPicker }
            Button {
                fieldFocused = false
                model.send()
            } label: {
                Label("Send", systemImage: "sparkles").font(HubType.sectionAction).frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(HubTheme.prominentFill)
            .disabled(!model.canSend || model.isCut)
            .accessibilityIdentifier("resume.update.send")
            if large { examples }
        }
        .disabled(model.running)
        .hubCardSurface()
    }

    private var jobPicker: some View {
        let picker = Picker("Tailor for a job", selection: $model.leadID) {
            Text("No particular job").tag(String?.none)
            ForEach(model.leads) { lead in
                Text(verbatim: "\(lead.company) · \(lead.role)").tag(String?.some(lead.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(minHeight: HubTheme.Size.minimumTarget)
        .accessibilityIdentifier("resume.update.job")
        return VStack(alignment: .leading, spacing: 0) {
            Text("Tailor for a job (optional)").font(HubType.supporting.weight(.semibold)).accessibilityHidden(true)
            picker
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                ProgressView()
                Text("Your hub is rewriting the résumé. This can take a minute or two.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("resume.update.progress")
            Button("Cancel") { model.cancel() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("resume.update.cancel")
        }
        .hubCardSurface()
    }

    // MARK: Answer

    @ViewBuilder private func result(_ proposal: ResumeUpdateModel.Proposal) -> some View {
        if let url = proposal.preview {
            Button { preview = url } label: {
                ResumeThumbnail(url: url, width: dynamicTypeSize.isAccessibilitySize ? 180 : 230)
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel("First page of the new résumé, not yet kept")
            .accessibilityHint("Opens the PDF")
            .accessibilityIdentifier("resume.update.preview")
            .frame(maxWidth: .infinity)
        } else {
            Text("Your hub does not build PDFs, so the page preview was not refreshed. Keeping this saves the new LaTeX source "
                 + "without a PDF; a PDF you keep as your main résumé now moves to Earlier versions.")
                .fixedSize(horizontal: false, vertical: true)
                .hubCardSurface()
                .accessibilityIdentifier("resume.update.noPDF")
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Not saved yet").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if !proposal.summary.isEmpty {
                Text(verbatim: proposal.summary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("resume.update.summary")
            }
            ForEach(Array(proposal.warnings.enumerated()), id: \.offset) { _, warning in
                Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(HubType.supporting)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()

        changes(proposal)

        if let reading = proposal.reading {
            VStack(alignment: .leading) {
                ResumeCheckLine(check: reading.check, identifier: "resume.update.check")
            }
            .hubCardSurface()
        }

        if let problem = model.problem { ResumeProblemCard(problem: problem, prefix: "resume.update") }
        keepButtons(proposal)
    }

    @ViewBuilder private func changes(_ proposal: ResumeUpdateModel.Proposal) -> some View {
        let words = proposal.changes.filter { $0.kind != .formatting }
        let layout = proposal.changes.filter { $0.kind == .formatting }
        HubPageSection("What changed") {
            if proposal.changes.isEmpty {
                Text(proposal.sourceDiffers ? "Only blank lines or spacing in the source changed." : "Nothing in your résumé changed.")
                    .fixedSize(horizontal: false, vertical: true)
                    .hubCardSurface()
                    .accessibilityIdentifier("resume.update.unchanged")
            }
            if !words.isEmpty {
                FinanceRowCard {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, change in
                        row(change).accessibilityIdentifier("resume.update.change.\(index)")
                    }
                }
            }
            if !layout.isEmpty {
                DisclosureGroup("Layout and source lines that changed: \(layout.count)") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(layout.enumerated()), id: \.offset) { _, change in
                            VStack(alignment: .leading, spacing: 4) {
                                if let before = change.before { source("Before", before) }
                                if let after = change.after { source("Now", after) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(minHeight: HubTheme.Size.minimumTarget)
                .hubCardSurface()
                .accessibilityIdentifier("resume.update.layout")
            }
        }
    }

    private func source(_ title: String, _ lines: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(HubType.footnote.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
            Text(verbatim: lines).font(.system(.footnote, design: .monospaced))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ change: ResumeChange) -> some View {
        let title = switch change.kind {
        case .changed: "Reworded"
        case .added: "Added"
        case .removed: "Removed"
        case .moved: "Moved"
        case .formatting: "Layout"
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(HubType.footnote.weight(.semibold)).foregroundStyle(HubTheme.secondaryText)
            if change.kind == .changed, let before = change.before, let after = change.after {
                Text(verbatim: "Before: \(before)").foregroundStyle(HubTheme.secondaryText)
                Text(verbatim: "Now: \(after)")
            } else if let text = change.after ?? change.before {
                Text(verbatim: text)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(HubTheme.Space.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func keepButtons(_ proposal: ResumeUpdateModel.Proposal) -> some View {
        VStack(spacing: 12) {
            if proposal.canKeep { saveButtons(proposal) }
            Button(role: .destructive) { model.discard() } label: {
                Text("Discard").font(HubType.sectionAction).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("resume.update.discard")
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    @ViewBuilder private func saveButtons(_ proposal: ResumeUpdateModel.Proposal) -> some View {
        Button { if model.keep(forJobOnly: false) { dismiss() } } label: {
            Text("Keep as my main résumé").font(HubType.sectionAction).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(HubTheme.prominentFill)
        .accessibilityIdentifier("resume.update.keepMain")
        if let job = proposal.job {
            Button { if model.keep(forJobOnly: true) { dismiss() } } label: {
                Text("Keep for this job only").font(HubType.sectionAction).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Kept for \(job.company). Your main résumé stays as it is.")
            .accessibilityIdentifier("resume.update.keepJob")
        }
    }
}
