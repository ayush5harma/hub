import SwiftUI
import HubCore

/// Shown instead of the app when a saved file cannot be used. Nothing is written over it: the
/// person can try again, take the file out, or set it aside and start empty.
struct HubRecoveryView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @State private var exported: URL?
    @State private var confirmingEmpty = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(store.recovery ?? cards.recovery ?? "")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("recovery.reason")
                }
                Section {
                    Button("Try again", systemImage: "arrow.clockwise") {
                        store.reload()
                        cards.reload()
                        exported = nil
                    }
                    .accessibilityIdentifier("recovery.retry")
                    if let exported {
                        ShareLink(item: exported) { Label("Share the saved file", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("recovery.share")
                    } else if store.hasSavedPlan || cards.recovery != nil {
                        Button("Export the saved file", systemImage: "doc.badge.arrow.up") {
                            attempt { exported = try store.recovery != nil ? store.exportSavedFile() : cards.exportSavedFile() }
                        }
                        .accessibilityIdentifier("recovery.export")
                    }
                } footer: {
                    Text("The exported file is exactly what is saved and is not encrypted. Keep it private.")
                }
                Section {
                    Button(store.recovery != nil ? "Start empty" : "Start with no cards", role: .destructive) { confirmingEmpty = true }
                        .accessibilityIdentifier("recovery.startEmpty")
                } footer: {
                    Text("The unreadable file is set aside on this \(HubDevice.name), not deleted.")
                }
            }
            .navigationTitle(store.recovery != nil ? "Your plan could not be opened" : "Your cards could not be opened")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Start empty?", isPresented: $confirmingEmpty, titleVisibility: .visible) {
                Button("Start empty", role: .destructive) {
                    attempt {
                        if store.recovery != nil { try store.startEmpty() } else { try cards.startEmpty() }
                        exported = nil
                    }
                }
                .accessibilityIdentifier("recovery.confirmEmpty")
            }
            .alert("Could not do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }
}
