import SwiftUI
import HubCore

/// "Update with AI" for one Finance page: paste or type, send it to the hub, tick the proposed changes and
/// apply them. Nothing is saved before Apply.
struct UpdateWithAISheet: View {
    @State private var model: HubUpdateModel
    @FocusState private var fieldFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `pasted` starts the box filled, for figures another sheet fetched (Refresh from INDmoney); they are sent
    /// only when the owner taps Send.
    init(page: HubUpdatePage, pasted: String = "") {
        let model = HubUpdateModel(page: page)
        model.pasted = pasted
        _model = State(initialValue: model)
    }

    private static let resultAnchor = "updateAI.resultAnchor"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    HubPageColumn {
                        // At accessibility sizes this text alone filled the screen and hid the box and its
                        // buttons (screenshots of 26 Dec 2026), so there it follows them.
                        if !dynamicTypeSize.isAccessibilitySize { intro }
                        composer
                        if dynamicTypeSize.isAccessibilitySize { intro }
                        outcome.id(Self.resultAnchor)
                    }
                    .padding(.top, HubTheme.Space.inner)
                }
                .scrollDismissesKeyboard(.interactively)
                // The answer arrives under the text box, which at large text sizes fills the screen.
                .onChange(of: model.result) { _, result in
                    if result != nil { withAnimation { proxy.scrollTo(Self.resultAnchor, anchor: .top) } }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Update with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                        .hubMinimumTarget(perform: close)
                        .accessibilityIdentifier("updateAI.close")
                }
                // At the largest text size the keyboard covers Paste and Send, and the box takes Return as a new
                // line, so nothing else puts it away (screen recording of 26 Dec 2026).
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { fieldFocused = false }
                        .accessibilityIdentifier("updateAI.keyboardDone")
                }
            }
        }
        .onDisappear { model.cancel() }
    }

    private func close() {
        model.cancel()
        dismiss()
    }

    // MARK: Asking

    private var intro: some View {
        Text("Paste a bank message, a line from your broker app, or type what changed. You confirm every change.")
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Paste or type here", text: $model.pasted, axis: .vertical)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3...6 : 4...10)
                .focused($fieldFocused)
                .accessibilityLabel("What changed")
                .accessibilityIdentifier("updateAI.text")
            if model.isCut {
                Text("Only the first 8,000 characters are sent.")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("updateAI.cut")
            }
            ViewThatFits(in: .horizontal) {
                HStack { pasteButton; Spacer(); sendButton }
                VStack(alignment: .leading, spacing: 8) { pasteButton; sendButton }
            }
        }
        .hubCardSurface()
    }

    private var pasteButton: some View {
        HubPasteControl { text in
            model.pasted = model.pasted.isEmpty ? text : model.pasted + "\n" + text
        }
        .fixedSize()
        .accessibilityIdentifier("updateAI.paste")
    }

    private var sendButton: some View {
        Button(action: send) {
            Label("Send", systemImage: "sparkles")
                .font(HubType.sectionAction)
                .frame(minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(HubTheme.prominentFill)
        .disabled(!model.canSend)
        .accessibilityIdentifier("updateAI.send")
    }

    private func send() {
        fieldFocused = false
        model.send()
    }

    // MARK: Answer

    @ViewBuilder private var outcome: some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            if let status = model.status {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(status).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                }
                .hubCardSurface()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("updateAI.progress")
            }
            if let problem = model.problem { failure(problem) }
            if let result = model.result {
                answer(result)
                if let line = model.doneLine {
                    done(line)
                } else if !result.actions.isEmpty {
                    checklist(result.actions)
                }
            }
        }
    }

    private func answer(_ result: HubAssistantResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(result.answer)
                .font(.body)
                .textSelection(.enabled)
                .accessibilityIdentifier("updateAI.answer")
            if result.actions.isEmpty {
                Text("No changes proposed.").font(HubType.supporting.weight(.semibold))
                    .accessibilityIdentifier("updateAI.none")
            }
            ForEach(Array(result.dropped.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "minus.circle")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
    }

    private func checklist(_ changes: [HubAssistantAction]) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.cardGap) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(changes) { change in
                    if change.id != changes.first?.id { Divider().padding(.leading, HubTheme.Space.cardPadding) }
                    row(change)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
            Button { model.apply() } label: {
                Text(model.applyTitle)
                    .font(HubType.sectionAction)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(HubTheme.prominentFill)
            .disabled(!model.canApply)
            .accessibilityIdentifier("updateAI.apply")
        }
    }

    private func row(_ change: HubAssistantAction) -> some View {
        let ticked = model.ticked.contains(change.id)
        // Beside the mark at large text there is too little width for an amount on one line.
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                         : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return Button { model.toggle(change.id) } label: {
            layout {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(HubTheme.actionText)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.preview).font(.body).foregroundStyle(.primary)
                    if !change.why.isEmpty {
                        Text(change.why).font(HubType.footnote).foregroundStyle(HubTheme.secondaryText)
                    }
                    if let caution = change.caution {
                        Label(caution, systemImage: "exclamationmark.circle")
                            .font(HubType.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(HubTheme.Space.cardPadding)
            .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(HubCardPressStyle())
        .accessibilityLabel(Text([change.spokenPreview, change.why, change.caution].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityValue(ticked ? "Ticked" : "Not ticked")
        .accessibilityAddTraits(.isToggle)
        .accessibilityIdentifier("updateAI.change.\(change.id)")
    }

    private func done(_ line: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(line)
                .font(.body.weight(.semibold))
                .accessibilityIdentifier("updateAI.done")
            if model.canUndo {
                Button { model.undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(HubType.sectionAction)
                        .frame(minHeight: 28)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("updateAI.undo")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hubCardSurface()
    }

    private func failure(_ problem: HubUpdateProblem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(problem.message)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("updateAI.error")
            if problem.opensSettings {
                NavigationLink {
                    HubBridgeSettingsView()
                } label: {
                    Label("Open Hub connection", systemImage: "server.rack")
                        .font(HubType.sectionAction)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                }
                .accessibilityIdentifier("updateAI.connection")
            }
        }
        .hubCardSurface()
    }
}

/// UIKit's paste button, which reads the pasteboard without asking each time. SwiftUI's PasteButton does too,
/// but stayed 34 pt tall at both larger control sizes (measured 26 Dec 2026), under the 44 pt minimum.
private struct HubPasteControl: UIViewRepresentable {
    var received: (String) -> Void

    func makeCoordinator() -> Receiver { Receiver() }

    func makeUIView(context: Context) -> UIPasteControl {
        let configuration = UIPasteControl.Configuration()
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor(HubTheme.prominentFill)
        configuration.baseForegroundColor = .white
        let control = UIPasteControl(configuration: configuration)
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) { context.coordinator.received = received }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? {
        let natural = uiView.intrinsicContentSize
        return CGSize(width: max(natural.width, 96), height: max(natural.height, HubTheme.Size.minimumTarget))
    }

    final class Receiver: UIResponder {
        var received: (String) -> Void = { _ in }

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            for provider in itemProviders where provider.canLoadObject(ofClass: String.self) {
                _ = provider.loadObject(ofClass: String.self) { [weak self] text, _ in
                    guard let text else { return }
                    Task { @MainActor in self?.received(text) }
                }
            }
        }
    }
}
