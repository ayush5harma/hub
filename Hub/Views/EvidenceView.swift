import SwiftUI
import HubCore

struct EvidenceView: View {
    @Environment(PlanStore.self) private var store
    @State private var reportExport: URL?
    @State private var actionError: String?

    var body: some View {
        @Bindable var editable = store
        List {
            Section("Source record") {
                LabeledContent("Planning snapshot", value: HubFormat.date(store.data.asOf))
                ForEach(store.data.evidence) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.headline)
                        // HubPill and the evidence symbols the Records page uses, instead of a hand-made
                        // capsule in teal (2.2:1) or orange.
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            HubPill(text: item.status.rawValue,
                                    tone: item.status == .documentVerified ? .positive : .caution,
                                    symbol: HomeText.evidenceSymbol(item.status))
                            Text(item.asOf.isEmpty ? "Date not set" : HubFormat.date(item.asOf))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(item.summary).font(.subheadline)
                        Text("Source: \(item.source)").font(.caption).foregroundStyle(.secondary)
                        if let link = item.url, let url = URL(string: link), !link.isEmpty {
                            Link("Open source", destination: url)
                                .font(.subheadline)
                                .accessibilityIdentifier("evidence.source.\(item.id)")
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            Section("General notes") {
                TextEditor(text: $editable.data.generalNotes)
                    .frame(minHeight: 140)
                    .accessibilityLabel("General notes")
                    .accessibilityIdentifier("evidence.generalNotes")
            }
            Section("Meeting report") {
                NoteBox(text: "The report holds personal financial information and notes. Photos are not in it.")
                Button("Prepare meeting report") {
                    do { reportExport = try store.exportReport(); actionError = nil }
                    catch { actionError = error.localizedDescription }
                }
                .accessibilityIdentifier("evidence.prepareReport")
                if let reportExport {
                    ShareLink(item: reportExport) { Label("Share text report", systemImage: "square.and.arrow.up") }
                }
            }
            Section {
                NavigationLink {
                    HubBackupView()
                } label: {
                    Label("Backup & restore", systemImage: "externaldrive")
                }
                .accessibilityIdentifier("evidence.backup")
            }
            Section("Save status") {
                if let message = store.persistenceMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if let lastSaved = store.lastSaved {
                    LabeledContent("Last saved", value: lastSaved.formatted(date: .abbreviated, time: .shortened))
                } else {
                    NoteBox(text: "Bundled plan loaded. Changes save locally on this device.")
                }
                if let actionError {
                    Label(actionError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .hubReadableList()
        .navigationTitle("Evidence")
        .accessibilityIdentifier("tab.evidence")
    }
}
