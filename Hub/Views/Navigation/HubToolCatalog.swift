import SwiftUI
import HubCore

/// One screen in Hub's single catalogue: Browse search, Show All Tools, category pages, deep links
/// and App Intents all read it. `category` places the tool in Browse; nil means it lives in
/// Settings (Connections, Hub connection). The destination closure runs on the main actor.
struct HubToolItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let category: HubCategory?
    let area: HubTheme.Area
    let keywords: [String]
    let destination: @MainActor () -> AnyView

    /// Tools whose screen became their category's page in the redesign (Cards & rewards, Money
    /// roadmap, Checkpoints, Plan & apps, Home loan). A link to one lands on the category alone, so the
    /// same page is never pushed twice.
    static let categoryPageIDs: Set<String> = ["cards", "roadmap", "milestones", "references", "repayment"]
    var isCategoryPage: Bool { Self.categoryPageIDs.contains(id) }

    @MainActor init<Destination: View>(_ id: String, _ title: String, _ subtitle: String, symbol: String,
                                       category: HubCategory?, area: HubTheme.Area, keywords: [String] = [],
                                       @ViewBuilder destination: @escaping @MainActor () -> Destination) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.symbol = symbol
        self.category = category; self.area = area; self.keywords = keywords
        self.destination = { AnyView(destination()) }
    }

    /// Title, subtitle, keywords and the name of the place it lives.
    func matches(_ query: String) -> Bool {
        HubSearch.matches(query, in: [title, subtitle, category?.title ?? "Settings"] + keywords)
    }
}

/// Every destination in Hub, once, with the words people reach for.
@MainActor enum HubToolCatalog {
    static func item(_ id: String) -> HubToolItem? { items.first { $0.id == id } }

    /// Screens removed once the house was bought. Saved links and pins still name them, so each opens
    /// the page that has its facts now. `repayment` and `offset` are the Home loan page's to drop.
    static let removedTools: [String: HubCategory] = [
        "meeting": .history, "decisions": .history, "token": .history, "cases": .history, "banks": .history, "steps": .history,
        "property": .history, "valuation": .history, "deal": .history, "journey": .history, "snapshot": .history,
        "money": .history, "tax": .tax, "repayment": .homeLoan, "offset": .homeLoan
    ]

    /// Where a removed tool's link goes now; nil for a tool that still exists or never did.
    static func successor(of id: String) -> HubCategory? {
        guard !items.contains(where: { $0.id.lowercased() == id.lowercased() }) else { return nil }
        return removedTools.first { $0.key.lowercased() == id.lowercased() }?.value
    }
    static func items(in category: HubCategory) -> [HubToolItem] { items.filter { $0.category == category } }
    static var settingsItems: [HubToolItem] { items.filter { $0.category == nil } }
    /// A to Z, for Show All Tools.
    static var alphabetical: [HubToolItem] {
        items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static var items: [HubToolItem] {
        [
            HubToolItem("evidence", "Evidence", "Original sources, notes, report and backup", symbol: "doc.text.magnifyingglass", category: .history, area: .home,
                        keywords: ["source", "export", "import", "JSON", "report", "reset", "backup", "restore"]) { EvidenceView() },
            HubToolItem("roadmap", "Money roadmap", "Month by month in and out, the cash low point and what to do next", symbol: "point.topleft.down.to.point.bottomright.curvepath", category: .roadmap, area: .finance,
                        keywords: ["cash flow", "salary", "EMI", "reserve", "balance", "alert", "reminder", "plan", "month"]) { RoadmapView() },
            HubToolItem("repayment", "Home loan payoff", "When the loan ends, and prepayments", symbol: "chart.line.downtrend.xyaxis", category: .homeLoan, area: .finance,
                        keywords: ["EMI", "prepayment", "job", "payoff", "interest", "debt-free"]) { HomeLoanPage() },
            HubToolItem("offset", "Offset calculator", "Interest saved by a parked balance", symbol: "arrow.left.arrow.right", category: .homeLoan, area: .finance,
                        keywords: ["OD", "overdraft", "parked", "deposit"]) { OffsetCalculatorPage() },
            HubToolItem("balances", "Bank balance", "Bank cash and card dues, with their date", symbol: "creditcard", category: .roadmap, area: .finance,
                        keywords: ["bank", "cash", "card", "due", "snapshot"]) { FinanceSnapshotView() },
            HubToolItem("cards", "Cards & rewards", "Cycle spend, expected vs credited, caps and milestones", symbol: "creditcard.and.123", category: .cards, area: .finance,
                        keywords: ["credit card", "cashback", "points", "reward", "milestone", "cap", "statement", "shortfall"]) { CardsListView() },
            HubToolItem("cardImport", "Import a card statement", "Unlock and mask on the \(HubDevice.phone), extract on your hub, review", symbol: "doc.badge.plus", category: .cards, area: .finance,
                        keywords: ["PDF", "statement", "upload", "password", "transactions"]) { CardImportView() },
            HubToolItem("whichCard", "Which card", "The best two cards for each kind of spend right now", symbol: "questionmark.circle", category: .cards, area: .finance,
                        keywords: ["best card", "advisor", "Amazon", "UPI", "Swiggy", "Zomato", "fuel", "tap"]) { CardAdvisorView() },
            HubToolItem("cardRules", "Card rules", "Status per card, refresh from the issuer's terms, approve or undo", symbol: "checkmark.seal", category: .cards, area: .finance,
                        keywords: ["terms", "T&C", "refresh", "verify", "approve", "undo"]) { CardRulesView() },
            HubToolItem("hubConnection", "Hub connection", "Hub address, app token and mask list", symbol: "network", category: nil, area: .finance,
                        keywords: ["bridge", "token", "server", "mask", "settings"]) { HubBridgeSettingsView() },
            HubToolItem("milestones", "Milestones", "Sprint checkpoints and fixed clinical dates", symbol: "flag.checkered", category: .checkpoints, area: .health,
                        keywords: ["checkpoint", "clinical", "appointment", "lipid", "review", "day 100"]) { HealthMilestonesView() },
            HubToolItem("references", "Plan reference", "Imported meals, training and care notes", symbol: "text.book.closed", category: .planApps, area: .health,
                        keywords: ["diet", "meal", "training", "medication", "supplement", "plan"]) { HealthReferencesView() },
            HubToolItem("connections", "Connections", "Reminders, Calendar, Siri and the widget", symbol: "calendar.badge.clock", category: nil, area: .home,
                        keywords: ["reminder", "calendar", "siri", "shortcut", "widget", "sync", "preview", "apply"]) { HubConnectionsView() }
        ]
    }
}
