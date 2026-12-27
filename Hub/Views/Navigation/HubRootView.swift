import SwiftUI
import HubCore

/// Today, the three areas and Search, in the system glass tab bar. The bar stays monochrome (no
/// per-area tint) and stays whole on scroll; on iPad it adapts to a sidebar.
/// Each tab carries a `hub.tab.<name>` identifier for the UI tests on the iPad, which draws its
/// items outside any tab bar (buttons in the top bar, cells in the sidebar) with their symbol name
/// as the identifier (29 Nov 2026, iOS 27.0). The iPhone's tab bar takes it only after the first
/// tab switch, so the tests find the iPhone's tabs by title.
struct RootView: View {
    @Environment(PlanStore.self) private var store
    @State private var router = HubRouter.shared
    @AppStorage(HubAreas.defaultsKey) private var hiddenAreas = ""

    var body: some View {
        @Bindable var navigation = router
        let areas = HubAreas(stored: hiddenAreas)
        TabView(selection: $navigation.tab) {
            Tab("Today", systemImage: "checklist", value: HubTab.today) {
                NavigationStack(path: $navigation.todayPath) {
                    HubTodayView().hubRouteDestinations()
                }
            }
            .accessibilityIdentifier("hub.tab.today")
            if areas.shows(.home) {
                area(.home, path: $navigation.homePath)
                    .accessibilityIdentifier("hub.tab.home")
            }
            if areas.shows(.money) {
                area(.finance, path: $navigation.financePath)
                    .accessibilityIdentifier("hub.tab.finance")
            }
            if areas.shows(.health) {
                area(.health, path: $navigation.healthPath)
                    .accessibilityIdentifier("hub.tab.health")
            }
            Tab(value: HubTab.search, role: .search) {
                NavigationStack(path: $navigation.searchPath) {
                    HubSearchView().hubRouteDestinations()
                }
            }
            .accessibilityIdentifier("hub.tab.search")
        }
        .tabViewStyle(.sidebarAdaptable)
        // Minimised, the bar became a round button lying over the text of pushed pages (walk-through
        // of 25 Dec 2026). Whole, the content scrolls clear of it.
        .tabBarMinimizeBehavior(.never)
        .sheet(isPresented: $navigation.showingSettings) { HubSettingsView() }
        .sheet(isPresented: $navigation.addingPaper, onDismiss: { navigation.sheetDismissed() }) { HubAddPaperSheet() }
        .sheet(isPresented: $navigation.showingWhatsNew, onDismiss: { navigation.sheetDismissed() }) { HubWhatsNewSheet() }
        .hubOnboarding()
        .safeAreaInset(edge: .top) {
            if let message = store.persistenceMessage {
                HubPersistenceBanner(message: message)
            }
        }
    }

    private func area(_ section: HubSection, path: Binding<[HubRoute]>) -> some TabContent<HubTab> {
        Tab(section.area.title, systemImage: section.area.filledSymbol, value: HubTab(section.area)) {
            NavigationStack(path: path) {
                HubDestinations.area(section).hubRouteDestinations()
            }
        }
    }
}

/// Saving failed: symbol plus primary text.
private struct HubPersistenceBanner: View {
    let message: String

    var body: some View {
        Label {
            Text(message).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.footnote)
        .padding(.horizontal, HubTheme.Space.margin)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("persistence.warning")
    }
}

/// The owner's initials, or a person symbol until a name is entered in Settings. No photo.
struct HubMonogram: View {
    @AppStorage(HubMonogram.nameKey) private var name = ""
    var size: CGFloat

    static let nameKey = "hub.profile.name"

    static func initials(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = PersonNameComponentsFormatter()
        formatter.style = .abbreviated
        if let components = formatter.personNameComponents(from: trimmed) {
            let text = formatter.string(from: components)
            if !text.isEmpty { return String(text.prefix(2)).uppercased() }
        }
        return String(trimmed.prefix(1)).uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(uiColor: .systemGray2), Color(uiColor: .systemGray)],
                                         startPoint: .top, endPoint: .bottom))
            if let initials = Self.initials(name) {
                Text(initials)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The avatar in Today's toolbar: opens Settings.
struct HubAvatarToolbar: ToolbarContent {
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 34

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { HubRouter.shared.go(.settings([])) } label: {
                HubMonogram(size: size)
                    .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityHint("Connections, Hub connection and plan data")
            .accessibilityIdentifier("hub.avatar")
        }
        .sharedBackgroundVisibility(.hidden)
    }
}
