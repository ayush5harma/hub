import SwiftUI
import HubCore
import WidgetKit

@main
struct HubApp: App {
    @State private var store: PlanStore
    @State private var cards: CardsStore
    @State private var offersRestore: Bool
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Before the stores read their files: an interrupted restore is put back first.
        HubBackupService.prepareLaunch()
        _store = State(initialValue: PlanStore.shared)
        _cards = State(initialValue: CardsStore.shared)
        #if DEBUG
        HubBlankSetup.applyIfAsked(plan: .shared, cards: .shared)
        #endif
        // Copies the bundled résumé into an empty folder now, so a backup made before the page is
        // ever opened holds it and the job ratings have it to read.
        _ = ResumeStore.shared
        _offersRestore = State(initialValue: HubBackupService.offersRestore(hasSavedPlan: PlanStore.shared.hasSavedPlan))
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // The component gallery replaces the app for screenshots and the accessibility audit.
            if HubDesignGallery.isRequested {
                HubDesignGallery()
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    /// No cover while the scene is inactive: the owner chose no splash over hiding Hub in the app
    /// switcher (29 Nov 2026). Any cover flashes again on return, because iOS shows the switcher
    /// snapshot before the live app, so the two cannot both be had.
    private var root: some View {
        Group {
            // A saved file that cannot be used is dealt with first: nothing else may write over it. A
            // fresh install then asks how to start, before the app or its welcome card shows.
            // Neither this screen nor the welcome holds anything private, and marked private the welcome
            // drew as a blank white screen with its title redacted (iOS 27.0 simulator, 27 Dec 2026).
            if store.recovery != nil || cards.recovery != nil { HubRecoveryView() }
            else if offersRestore { HubWelcomeView { offersRestore = false } }
            // Redacts only where iOS sets the privacy reason (widgets, a locked screen); it does not
            // hide Hub in the app switcher, which shows the last screen by the owner's choice.
            else { RootView().privacySensitive() }
        }
            .environment(store)
            .environment(cards)
            .onOpenURL { HubRouter.shared.open($0) }
            // A newer release is looked for when the app opens or comes to the front; the model decides
            // whether one is due.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { Task { await AppUpdateModel.shared.checkIfDue() } }
            }
            // Leaving the sample brings the first-run question back, since nothing was saved.
            .onChange(of: store.isSample) { _, sample in
                if !sample { offersRestore = HubBackupService.offersRestore(hasSavedPlan: store.hasSavedPlan) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, store.recovery == nil, !store.isSample {
                    LinkedReminderStore.shared.refresh(); store.publishWidget()
                    HubAppleSync.shared.schedule()
                    // So a suggestion shows on Summary and Home without opening Job switch first.
                    Task { await LedgerModel.shared.syncIfDue() }
                }
                if phase == .background { WidgetCenter.shared.reloadTimelines(ofKind: "HubDashboard") }
            }
            .task {
                guard store.recovery == nil else { return }
                LinkedReminderStore.shared.start(tasks: store.data.tasks)
                HubAppleSync.shared.start()
                store.publishWidget(); HubShortcuts.updateAppShortcutParameters()
                // Added move-in items are researched as soon as the app opens, not only after the Move-in page is shown.
                MoveInResearchModel.shared.start(store: store)
                await LedgerModel.shared.syncIfDue()
            }
            .onChange(of: store.data.tasks.compactMap(\.reminderID)) { _, _ in
                LinkedReminderStore.shared.refresh(tasks: store.data.tasks)
            }
    }
}
