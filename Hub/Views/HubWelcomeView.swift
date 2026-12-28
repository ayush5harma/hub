import SwiftUI
import HubCore

/// The first run: what a launch with nothing saved asks before the app shows.
struct HubWelcomeView: View {
    var done: () -> Void
    @Environment(PlanStore.self) private var store
    @Environment(CardsStore.self) private var cards
    @State private var choosingAreas = false
    @State private var restoring = false
    @State private var problem: String?
    /// A personal build starts from the plan it carries, so it asks nothing about areas.
    private var carriesPlan: Bool { store.policy == .personal }

    var body: some View {
        NavigationStack {
            ScrollView {
                HubPageColumn {
                    // In the page, not the navigation bar: a large title there cuts off at large
                    // text sizes ("Welcome to…", 27 Dec 2026).
                    Text("Welcome to Hub")
                        .font(.largeTitle.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, HubTheme.Space.section)
                        .accessibilityAddTraits(.isHeader)
                    Text("Your house, money and health plan, kept on this \(HubDevice.name). No account, and nothing is sent anywhere until you connect something.")
                        .font(.body)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: HubTheme.Space.inner) {
                        Button(carriesPlan ? "Start with my plan" : "Start fresh") { startFresh() }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("firstRun.fresh")
                        Button("Look around with sample data") { HubSample.start(store: store, cards: cards); done() }
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("firstRun.sample")
                        Button("Restore a backup or a profile") { restoring = true }
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("firstRun.restore")
                    }
                    .controlSize(.large)
                    .buttonSizing(.flexible)
                    .padding(.top, HubTheme.Space.section)
                    Text("The sample is invented and nothing you do in it is saved.")
                        .font(.footnote)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $choosingAreas) { HubFirstAreasView(done: finish) }
            .sheet(isPresented: $restoring) { HubBringBackSheet(restored: finish, imported: finishImport) }
            .alert("Hub could not start", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func startFresh() {
        guard !carriesPlan else { return finish() }
        do {
            // Marked first, so an app closed on the next screen does not show What's New.
            HubSample.markFirstRunSeen()
            try store.startBlank()
            try cards.startBlank()
            choosingAreas = true
        } catch {
            problem = error.localizedDescription
        }
    }

    /// A profile with no plan or no cards leaves those blank, as Start fresh would; both calls do
    /// nothing where the import saved one.
    private func finishImport() {
        do {
            if !carriesPlan {
                try store.startBlank()
                try cards.startBlank()
            }
            finish()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func finish() {
        HubSample.markFirstRunSeen()
        UserDefaults.standard.set(true, forKey: HubBackupService.restoreOfferedKey)
        done()
    }
}

/// The one question after "Start fresh".
private struct HubFirstAreasView: View {
    var done: () -> Void
    @AppStorage(HubAreas.defaultsKey) private var stored = ""

    var body: some View {
        Form {
            Section {
                ForEach(HubArea.tabs) { area in
                    HubAreaToggle(area: area, stored: $stored)
                        .accessibilityIdentifier("firstRun.area.\(area.rawValue)")
                }
            } footer: {
                Text("You can change this later in Settings, under Areas.")
            }
            Section {
                Button("Continue", action: done)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("firstRun.continue")
            }
        }
        .hubReadableList()
        .navigationTitle("What do you want to keep here?")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
    }
}

/// Bringing what you already have: a backup file, or a profile folder.
private struct HubBringBackSheet: View {
    var restored: () -> Void
    var imported: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var picked: PickedFile?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Restore a backup", systemImage: "arrow.down.doc") {
                        if let url = HubBackupService.testFile { picked = PickedFile(url: url) } else { choosing = true }
                    }
                    .accessibilityIdentifier("firstRun.restoreBackup")
                } footer: {
                    Text("A .hubbackup file made by Hub, with everything it held.")
                }
                Section {
                    NavigationLink {
                        HubProfileImportView {
                            dismiss()
                            imported()
                        }
                    } label: {
                        Label("Import a profile", systemImage: "folder")
                    }
                    .accessibilityIdentifier("firstRun.profile")
                } footer: {
                    Text("A folder of your own plan, cards and settings.")
                }
            }
            .navigationTitle("Bring your data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
                do { picked = PickedFile(url: try HubBackupService.take(result.get())) } catch { problem = error.localizedDescription }
            }
            .sheet(item: $picked) { file in
                HubRestoreSheet(file: file.url) { _ in
                    picked = nil
                    dismiss()
                    restored()
                }
            }
            .alert("Could not open the file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
    }
}

/// The sample: the fictional rich seed in a temporary folder. Nothing about it is saved, and the
/// next launch asks the first-run question again.
@MainActor enum HubSample {
    static func start(store: PlanStore, cards: CardsStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plan-sample-\(UUID().uuidString)", isDirectory: true)
        store.showSample(in: folder)
        cards.showSample(in: folder)
        HubRouter.shared.reset()
    }

    static func leave(store: PlanStore, cards: CardsStore) {
        HubTour.shared.finish()
        HubRouter.shared.reset()
        store.reload()
        cards.reload()
        store.publishWidget()
    }

    /// A first install has nothing new to hear about, and the tour rings things an empty plan lacks.
    static func markFirstRunSeen(defaults: UserDefaults = .standard) {
        defaults.set(HubWhatsNew.edition, forKey: HubWhatsNew.seenKey)
        defaults.set(HubOnboarding.tourVersion, forKey: HubOnboarding.seenKey)
    }
}
