import SwiftUI
import HubCore

/// Ask Hub for one section: suggested questions, a text field
/// (the keyboard's dictation works in it), the answer with who gave it, and one card per proposed
/// change. Nothing changes until Apply is tapped on a card.
struct AskHubSheet: View {
    let section: HubAssistantSection
    @State private var model: AskHubModel
    @FocusState private var fieldFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(section: HubAssistantSection) {
        self.section = section
        _model = State(initialValue: AskHubModel(section: section))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                HubPageColumn {
                    suggestions
                    composer
                    phaseContent
                }
                .padding(.top, HubTheme.Space.inner)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Ask Hub · \(section.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                        .hubMinimumTarget(perform: close)
                        .accessibilityIdentifier("askHub.close")
                }
            }
        }
        .onDisappear { model.cancel() }
    }

    // MARK: Asking

    private var suggestions: some View {
        HubPageSection("Try asking") {
            HubRowGroup {
                ForEach(Array(model.suggestions.enumerated()), id: \.offset) { index, text in
                    Button {
                        fieldFocused = false
                        model.send(text)
                    } label: {
                        Label(text, systemImage: "sparkles")
                            .font(.body)
                            .foregroundStyle(HubTheme.actionText)
                            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                            .padding(.horizontal, HubTheme.Space.cardPadding)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isAsking || model.isApplying)
                    .accessibilityHint("Asks this question")
                    .accessibilityIdentifier("askHub.suggestion.\(index)")
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Ask about \(section.title)", text: $model.question, axis: .vertical)
                .lineLimit(1...5)
                .focused($fieldFocused)
                .submitLabel(.send)
                .onSubmit { model.send() }
                .accessibilityLabel("Question")
                .accessibilityIdentifier("askHub.question")
            ViewThatFits(in: .horizontal) {
                HStack { sendButton; Spacer(); dictationHint }
                VStack(alignment: .leading, spacing: 8) { sendButton; dictationHint }
            }
        }
        .hubCardSurface()
    }

    private var sendButton: some View {
        Button(action: send) {
            Label("Send", systemImage: "arrow.up.circle.fill").font(HubType.sectionAction)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(HubTheme.prominentFill)
        .accessibilityHint("Sends the question")
        .hubMinimumTarget(perform: send)
        .disabled(!model.canSend)
        .accessibilityIdentifier("askHub.send")
    }

    private func send() {
        fieldFocused = false
        model.send()
    }

    private func close() {
        model.cancel()
        dismiss()
    }

    private var dictationHint: some View {
        Text("Use the keyboard's microphone to dictate.")
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
    }

    // MARK: Answer

    @ViewBuilder private var phaseContent: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .asking(let status):
            HStack(spacing: 12) {
                ProgressView()
                Text(status).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
            }
            .hubCardSurface()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("askHub.progress")
        case .failed(let message, let needsConnection):
            failure(message, needsConnection: needsConnection)
        case .answered(let outcome):
            answer(outcome)
            if !outcome.result.actions.isEmpty {
                HubPageSection("Suggested changes") {
                    ForEach(outcome.result.actions) { action in
                        AskHubActionCard(action: action, state: model.state(of: action),
                                         apply: { Task { await model.apply(action) } },
                                         skip: { model.skip(action) })
                    }
                }
            }
        }
    }

    private func answer(_ outcome: HubAssistantService.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(outcome.provider.label, systemImage: outcome.provider.symbol)
                .font(HubType.headerCaption)
                .foregroundStyle(HubTheme.secondaryText)
                .accessibilityLabel("Answered by \(outcome.provider.label)")
                .accessibilityIdentifier("askHub.provider")
            Text(outcome.result.answer)
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("askHub.answer")
            if let note = outcome.note {
                Text(note).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
            }
            if !outcome.provider.hasWebAccess {
                Text("Apple Intelligence answers from Hub's plan only; it cannot check prices or pages.")
                    .font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
            }
            ForEach(Array(outcome.result.dropped.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "minus.circle")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .hubCardSurface()
    }

    private func failure(_ message: String, needsConnection: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("No answer", systemImage: "exclamationmark.bubble")
                .font(HubType.cardTitle)
            Text(message)
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("askHub.error")
            if needsConnection {
                NavigationLink {
                    HubBridgeSettingsView()
                } label: {
                    Label("Open Hub connection", systemImage: "server.rack").font(HubType.sectionAction)
                }
                .accessibilityHint("Set up your Hub so Claude can answer")
                .accessibilityIdentifier("askHub.connection")
            }
        }
        .hubCardSurface()
    }
}

/// One proposed change: what it acts on, before and after, why, and Apply / Skip; then the result.
struct AskHubActionCard: View {
    let action: HubAssistantAction
    let state: AskHubModel.CardState
    let apply: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(action.target).font(HubType.cardTitle)
            change
            if !action.why.isEmpty {
                Text(action.why).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
            }
            controls
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("askHub.action.\(action.id)")
    }

    @ViewBuilder private var change: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let before = action.before {
                Text("Now: \(before)").font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                Label(action.after, systemImage: "arrow.right")
                    .font(HubType.supporting.weight(.semibold))
            } else {
                Label(action.after, systemImage: "plus.circle")
                    .font(HubType.supporting.weight(.semibold))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(action.before.map { "Changes from \($0) to \(action.after)" } ?? action.after)
    }

    @ViewBuilder private var controls: some View {
        switch state {
        case .pending:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { applyButton; skipButton }
                VStack(alignment: .leading, spacing: 8) { applyButton; skipButton }
            }
        case .applying:
            HStack(spacing: 8) { ProgressView(); Text("Applying…").font(HubType.supporting) }
        case .skipped:
            result("Skipped. Nothing changed.", symbol: "forward", failed: false)
        case .finished(.done(let line)):
            result(line, symbol: "checkmark.circle.fill", failed: false)
        case .finished(.failed(let line)):
            result("Not applied: \(line)", symbol: "xmark.octagon.fill", failed: true)
        }
    }

    private var applyButton: some View {
        Button(action: apply) { Text("Apply").font(HubType.sectionAction) }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(HubTheme.prominentFill)
            .accessibilityHint("Makes this change on this \(HubDevice.name)")
            .hubMinimumTarget(perform: apply)
            .accessibilityIdentifier("askHub.action.\(action.id).apply")
    }

    private var skipButton: some View {
        Button(action: skip) { Text("Skip").font(HubType.sectionAction) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityHint("Leaves everything as it is")
            .hubMinimumTarget(perform: skip)
            .accessibilityIdentifier("askHub.action.\(action.id).skip")
    }

    /// One element read as the line alone: left to itself the Label exposes its symbol as a second
    /// element ("Selected" for the check mark) that carries the same identifier.
    private func result(_ line: String, symbol: String, failed: Bool) -> some View {
        Label(line, systemImage: symbol)
            .font(HubType.supporting)
            .foregroundStyle(failed ? Color.red : Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("askHub.action.\(action.id).result")
    }
}
