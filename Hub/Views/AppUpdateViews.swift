import SwiftUI
import HubCore

/// Today's note that a newer release exists. It sits in the page and blocks nothing.
struct AppUpdateBanner: View {
    let offer: AppUpdateOffer
    let showNotes: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Beside the words at the largest size the symbol left them one word to a line (2026-12-27).
                if !textSize.isAccessibilitySize {
                    Image(systemName: "arrow.down.circle.fill").accessibilityHidden(true)
                }
                Text("Hub \(offer.version) is available")
            }
            .font(HubType.highlight)
            .fixedSize(horizontal: false, vertical: true)
            // One row where the three fit, else one under another: at the largest text size a row cut them off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HubTheme.Space.inner) { buttons }
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) { buttons }
            }
        }
        .hubCardSurface()
        .hubContainerIdentifier("update.banner")
    }

    @ViewBuilder private var buttons: some View {
        Button("What's New", action: showNotes)
            .hubSecondary()
            .accessibilityIdentifier("update.banner.whatsNew")
        Button("Update") { Task { await AppUpdateModel.shared.update() } }
            .hubPrimary()
            .accessibilityHint("Opens Eider, or the release page where Eider is not installed")
            .accessibilityIdentifier("update.banner.update")
        Button("Later") { AppUpdateModel.shared.later() }
            .hubSecondary()
            .accessibilityHint("Hides this until Hub is next started")
            .accessibilityIdentifier("update.banner.later")
    }
}

/// What changed in every release newer than this one. The notes are remote text: they are drawn as text
/// with bold and inline code only, so nothing in them can be tapped or loaded.
struct AppUpdateNotesSheet: View {
    let offer: AppUpdateOffer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ScrollView {
                // Every block is its own child of the lazy stack: notes at the limit make thousands, and built
                // all at once they held the screen for seconds (2026-12-27).
                LazyVStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    // Above the notes, which can run to many screens.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: HubTheme.Space.inner) { actions }
                        VStack(alignment: .leading, spacing: HubTheme.Space.inner) { actions }
                    }
                    ForEach(offer.notes.releases) { release in
                        header(release).padding(.top, HubTheme.Space.inner)
                        let blocks = ReleaseMarkdown.blocks(release.body)
                        ForEach(blocks.indices, id: \.self) { block(blocks[$0]) }
                    }
                    if offer.notes.wasCut {
                        Text("The notes are cut here. The release page has the rest.")
                            .font(.footnote)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(HubTheme.Space.margin)
            }
            .accessibilityIdentifier("update.sheet")
            .navigationTitle("What's New")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Skip This Version") {
            AppUpdateModel.shared.skip(offer.version)
            dismiss()
        }
        .hubSecondary()
        .accessibilityHint("Hides Hub \(offer.version) until a newer version is out")
        .accessibilityIdentifier("update.sheet.skip")
        if let page = offer.releasePage {
            Button("Open Release Page") { openURL(page) }
                .hubSecondary()
                .accessibilityIdentifier("update.sheet.releasePage")
        }
    }

    private func header(_ release: AppReleaseNote) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Hub \(release.version)").font(.title3.weight(.semibold))
            if let date = release.date {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(HubTheme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func block(_ block: ReleaseMarkdown.Block) -> some View {
        switch block {
        case .heading(let level, let spans):
            Text(styled(spans))
                .font(level <= 2 ? .headline : .subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let depth, let spans):
            HStack(alignment: .firstTextBaseline, spacing: HubTheme.Space.inner) {
                Text(marker).foregroundStyle(HubTheme.secondaryText)
                Text(styled(spans))
            }
            .padding(.leading, CGFloat(depth) * 16)
            .accessibilityElement(children: .combine)
        case .paragraph(let spans):
            Text(styled(spans))
        case .code(let text):
            Text(verbatim: text)
                .font(.callout.monospaced())
                .padding(HubTheme.Space.inner)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func styled(_ spans: [ReleaseMarkdown.Span]) -> AttributedString {
        spans.reduce(into: AttributedString()) { result, span in
            var piece = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.code { intent.insert(.code) }
            piece.inlinePresentationIntent = intent
            result += piece
        }
    }
}

/// Settings > Updates: the switch, the button, what the last check found and the version running.
struct AppUpdateSettings: View {
    @Binding var notes: AppUpdateOffer?

    var body: some View {
        let model = AppUpdateModel.shared
        if model.isEnabled {
            Section {
                Toggle("Check for updates automatically",
                       isOn: Binding(get: { model.automatic }, set: { model.setAutomatic($0) }))
                    .accessibilityIdentifier("settings.update.automatic")
                Button("Check for Updates", systemImage: "arrow.clockwise") { Task { await model.check() } }
                    .disabled(model.status == .checking)
                    .accessibilityIdentifier("settings.update.check")
                Text(text(model.status, running: model.runningVersion))
                    .foregroundStyle(HubTheme.secondaryText)
                    .accessibilityIdentifier("settings.update.status")
                if let offer = model.listed {
                    Button("What's New in Hub \(offer.version)", systemImage: "sparkles") { notes = offer }
                        .accessibilityIdentifier("settings.update.whatsNew")
                    Button("Update", systemImage: "arrow.down.circle") { Task { await model.update() } }
                        .accessibilityIdentifier("settings.update.update")
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Hub asks GitHub for its list of releases once a day, or an hour after a failed try. Nothing about you is sent.")
            }
        }
    }

    private func text(_ status: AppUpdateModel.Status, running: String) -> String {
        switch status {
        case .notChecked: "You have Hub \(running)."
        case .checking: "Checking..."
        case .upToDate: "Hub \(running) is up to date."
        case .available(let version): "Hub \(version) is available. You have \(running)."
        case .skipped(let version): "You skipped Hub \(version). Check for Updates shows it again."
        case .failed(let reason): "Could not check for updates. \(reason)"
        }
    }
}
