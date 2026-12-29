import HubCore
import SwiftUI
import Observation

/// Where Hub is showing: a tab plus a navigation path per stack, and the sheets that hang on the
/// root. Deep links, App Intents, the widget and in-app links all go through `open` so every
/// entry point lands the same way.
@MainActor @Observable final class HubRouter {
    static let shared = HubRouter()

    var tab: HubTab = .today
    var todayPath: [HubRoute] = []
    var homePath: [HubRoute] = []
    var financePath: [HubRoute] = []
    var healthPath: [HubRoute] = []
    var searchPath: [HubRoute] = []
    var showingSettings = false
    var settingsPath: [HubRoute] = []
    /// "Add a paper", from Search or an area's Update menu.
    var addingPaper = false
    /// "What's new", once after an update that moves HubWhatsNew.version.
    var showingWhatsNew = false
    private var settingsAfterSheet = false

    enum Destination: Equatable {
        case tab(HubTab, [HubRoute])
        case settings([HubRoute])
    }

    /// The route a `hub://` URL names, or nil for anything Hub does not know.
    /// hub://today, hub://home|finance|health (the tab), hub://search, hub://settings, hub://guide
    /// and hub://<tool id> (the tool pushed in its area's tab, or in Settings). Links saved by
    /// earlier versions still land: summary, browse, tools, outlook[/<page>], insights[/<page>]
    /// and section/<name> (written into Calendar reminders).
    static func destination(for url: URL) -> Destination? {
        guard url.scheme == "hub", let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let page = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch host {
        case "today", "summary": return .tab(.today, [])
        case "search", "browse", "tools": return .tab(.search, [])
        case "settings": return .settings([])
        case "guide": return .tab(.search, [.guide])
        case "insights":
            switch page {
            case "", "overview": return .tab(.today, [])
            case "move-in": return category(.moveIn)
            default: return HubSection(rawValue: page).map { .tab(HubTab($0.area), []) }
            }
        case "outlook":
            switch page {
            case "", "overview": return .tab(.today, [])
            case "debt-free": return category(.homeLoan)
            default: return nil
            }
        case "section":
            return HubSection(rawValue: page).map { .tab(HubTab($0.area), []) } ?? .tab(.today, [])
        default: break
        }
        if let section = HubSection(rawValue: host) { return .tab(HubTab(section.area), []) }
        // Tool ids are camel case ("cardImport"); hosts arrive lowercased from some callers.
        guard let tool = HubToolCatalog.items.first(where: { $0.id.lowercased() == host }) else {
            // A link to a screen that no longer exists opens the page that took its place.
            // Last, a category by its own name: a page with no tool of its own (the two cover pages) has no
            // other link.
            return (HubToolCatalog.successor(of: host) ?? HubCategory(rawValue: host)).map { .tab(HubTab($0.area), [.category($0)]) }
        }
        guard let category = tool.category else { return .settings([.tool(tool.id)]) }
        return .tab(HubTab(category.area), tool.isCategoryPage ? [.category(category)] : [.category(category), .tool(tool.id)])
    }

    private static func category(_ category: HubCategory) -> Destination {
        .tab(HubTab(category.area), [.category(category)])
    }

    @discardableResult func open(_ url: URL) -> Bool {
        guard let destination = Self.destination(for: url) else { return false }
        go(destination)
        return true
    }

    func go(_ destination: Destination) {
        // A root sheet still on screen makes Settings wait for its onDismiss.
        let hadSheet = addingPaper || showingWhatsNew
        addingPaper = false
        showingWhatsNew = false
        switch destination {
        case .tab(let tab, let path):
            settingsAfterSheet = false
            showingSettings = false
            show(tab, path)
        case .settings(let path):
            settingsPath = path
            // Two sheets hang on the root: Settings waits for the other to be gone instead of
            // presenting in the same update that dismisses it.
            if hadSheet { settingsAfterSheet = true } else { showingSettings = true }
        }
    }

    /// The root's "Add a paper" and What's new sheets call this once they are gone.
    func sheetDismissed() {
        guard settingsAfterSheet else { return }
        settingsAfterSheet = false
        showingSettings = true
    }

    /// Back to Today with every stack empty: the plan behind them was swapped.
    func reset() {
        todayPath = []; homePath = []; financePath = []; healthPath = []; searchPath = []; settingsPath = []
        showingSettings = false; addingPaper = false; showingWhatsNew = false; settingsAfterSheet = false
        tab = .today
    }

    func openArea(_ section: HubSection) { go(.tab(HubTab(section.area), [])) }

    /// "How to use Hub", from anywhere (What's new's button, hub://guide).
    func openGuide() { go(.tab(.search, [.guide])) }

    func openTool(_ id: String) {
        if let url = URL(string: "hub://" + id), let destination = Self.destination(for: url) { go(destination) }
    }

    private func show(_ tab: HubTab, _ path: [HubRoute]) {
        // A link into a switched-off area still opens its page, on Today, since that tab is gone.
        var tab = tab
        if let area = tab.area, !HubAreas.current.shows(area) { tab = .today }
        self.tab = tab
        switch tab {
        case .today: todayPath = path
        case .home: homePath = path
        case .finance: financePath = path
        case .health: healthPath = path
        case .search: searchPath = path
        }
    }
}
