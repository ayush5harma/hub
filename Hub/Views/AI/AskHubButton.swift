import SwiftUI
import HubCore

/// The button that opens Ask Hub for one section. It is a speech
/// bubble: the sparkle stays with "Update with AI", which it was mistaken for. Self-contained:
/// it owns its sheet, so a page places it in its toolbar (or a top row) and nothing else:
///
///     .toolbar { ToolbarItem(placement: .topBarTrailing) { AskHubButton(section: .home) } }
///
/// Identifier `askHub.open.<section>` (for example `askHub.open.moveIn`) for UI tests.
struct AskHubButton: View {
    let section: HubAssistantSection
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label("Ask Hub", systemImage: "bubble.left.and.text.bubble.right")
                .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Ask Hub")
        .accessibilityHint("Ask about \(section.title) and get suggested changes")
        .accessibilityIdentifier("askHub.open.\(section.rawValue)")
        .sheet(isPresented: $showing) { AskHubSheet(section: section) }
    }
}
