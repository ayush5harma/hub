import SwiftUI
import HubCore

/// Settings, from the avatar: name for the monogram, Connections, Hub connection, backup
/// and restore, and About.
struct HubSettingsView: View {
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var router = HubRouter.shared
    @AppStorage(HubMonogram.nameKey) private var name = ""
    @State private var releaseNotes: AppUpdateOffer?

    var body: some View {
        @Bindable var navigation = router
        NavigationStack(path: $navigation.settingsPath) {
            Form {
                Section {
                    HStack(spacing: 14) {
                        HubMonogram(size: 56)
                        TextField("Your name", text: $name)
                            .textContentType(.name)
                            .font(.title3.weight(.semibold))
                            .accessibilityIdentifier("settings.name")
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Shown as initials on the avatar. Kept on this device only.")
                }
                Section {
                    NavigationLink {
                        HubAreaSettings()
                    } label: {
                        Label("Areas", systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("settings.areas")
                }
                Section("Connections") {
                    toolRow("connections")
                    toolRow("hubConnection")
                }
                Section("Help") {
                    NavigationLink(value: HubRoute.guide) {
                        Label(HubGuide.title, systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("settings.guide")
                    if HubTourPart.applies(to: store.policy) {
                        NavigationLink {
                            HubTourPartsView()
                        } label: {
                            Label("Take the Tour", systemImage: "play.circle")
                        }
                        .accessibilityHint("The whole tour or one part, on your own plan")
                        .accessibilityIdentifier("settings.tour")
                    }
                    NavigationLink(value: HubRoute.whatsNew) {
                        Label("What's new in \(HubWhatsNew.version)", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings.whatsNew")
                }
                if store.isSample {
                    Section {
                        Button("Start with my own", systemImage: "arrow.uturn.backward.circle") {
                            HubSample.leave(store: store, cards: cards)
                        }
                        .accessibilityIdentifier("settings.sample.leave")
                    } footer: {
                        Text("This is sample data. Nothing you do in it is saved, so there is nothing to back up.")
                    }
                } else {
                    Section {
                        NavigationLink {
                            HubBackupView()
                        } label: {
                            Label("Backup & restore", systemImage: "externaldrive")
                        }
                        .accessibilityIdentifier("settings.backup")
                    }
                }
                AppUpdateSettings(notes: $releaseNotes)
                Section("About") {
                    LabeledContent("Version", value: Self.version)
                    LabeledContent("Saved", value: saveStatus)
                    Text("Hub keeps your plan on this device. Figures are your own records and scenarios, never advice.")
                        .font(.footnote)
                        .foregroundStyle(HubTheme.secondaryText)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("settings.done")
                }
            }
            .hubRouteDestinations()
            .sheet(item: $releaseNotes) { AppUpdateNotesSheet(offer: $0) }
        }
        .accessibilityIdentifier("hub.settings")
    }

    private func toolRow(_ id: String) -> some View {
        let item = HubToolCatalog.item(id)
        let title = Text(item?.title ?? id)
        let subtitle = (item?.subtitle).map { Text($0).font(.subheadline).foregroundStyle(HubTheme.secondaryText) }
        let symbol = item?.symbol ?? "gear"
        return NavigationLink(value: HubRoute.tool(id)) {
            // At accessibility sizes a Label indents the first line of each text past the icon and
            // breaks words early, so the subtitle goes under the whole label.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Label { title } icon: { Image(systemName: symbol) }
                    subtitle
                }
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        subtitle
                    }
                } icon: {
                    Image(systemName: symbol)
                }
            }
        }
        .accessibilityIdentifier("settings.\(id)")
    }

    private var saveStatus: String {
        if store.persistenceMessage != nil { return "Not saving" }
        if store.isSample { return "Sample data, not saved" }
        return store.lastSaved?.formatted(date: .abbreviated, time: .shortened)
            ?? (store.policy != .blank ? "Bundled plan" : store.hasSavedPlan ? "On this device" : "Nothing yet")
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
