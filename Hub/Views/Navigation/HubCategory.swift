import SwiftUI
import HubCore

/// The categories each area is divided into. Raw values are stable ids, so
/// the lead and the area pages refer to the same names. What each one opens is decided in
/// HubDestinations.swift and nowhere else.
enum HubCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Home, after registration.
    case status, ownership, loanDraws = "loan-draws", construction, todos, handover, moveIn = "move-in", history
    case termCover = "term-cover"
    // Finance.
    case roadmap, homeLoan = "home-loan", cards, holdings, tax, heldMoney = "held", jobSwitch = "job-switch"
    // Health.
    // Body (weight and measurements) left in 3.1: Apple Health keeps them (owner, 26 Nov 2026).
    case today, checkpoints, planApps = "plan-apps", healthCover = "health-cover"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: "House status"
        case .ownership: "Ownership & documents"
        case .loanDraws: "Loan & draws"
        case .construction: "Construction & payments"
        case .todos: "To-dos"
        case .handover: "Handover"
        case .moveIn: "Move-in shopping"
        case .history: "Purchase record"
        case .termCover: "Term cover"
        case .roadmap: "Money roadmap"
        case .homeLoan: "Home loan"
        case .cards: "Cards & rewards"
        case .holdings: "Investments"
        case .tax: "Tax"
        case .heldMoney: "Held for others"
        case .jobSwitch: "Job switch"
        case .today: "Today"
        case .checkpoints: "Checkpoints"
        case .planApps: "Plan & apps"
        case .healthCover: "Health cover"
        }
    }

    /// Public SF Symbols only (no Health artwork).
    var symbol: String {
        switch self {
        case .status: "house.fill"
        case .ownership: "doc.text.fill"
        case .loanDraws: "building.columns.fill"
        case .construction: "hammer.fill"
        case .todos: "checklist"
        case .handover: "key.fill"
        case .moveIn: "cart.fill"
        case .history: "archivebox.fill"
        case .termCover: "shield.lefthalf.filled"
        case .roadmap: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .homeLoan: "chart.line.downtrend.xyaxis"
        case .cards: "creditcard.fill"
        case .holdings: "chart.pie.fill"
        case .tax: "percent"
        case .heldMoney: "person.2.fill"
        case .jobSwitch: "briefcase.fill"
        case .today: "sun.max.fill"
        case .checkpoints: "flag.checkered"
        case .planApps: "square.grid.2x2.fill"
        case .healthCover: "cross.case.fill"
        }
    }

    var area: HubTheme.Area {
        switch self {
        case .status, .ownership, .loanDraws, .construction, .todos, .handover, .moveIn, .history, .termCover: .home
        case .roadmap, .homeLoan, .cards, .holdings, .tax, .heldMoney, .jobSwitch: .finance
        case .today, .checkpoints, .planApps, .healthCover: .health
        }
    }

    /// Extra words search matches on besides the title.
    var keywords: [String] {
        switch self {
        case .status: ["phase", "registered", "plot", "possession"]
        case .ownership: ["deed", "mortgage", "sanction", "KFS", "valuation", "agreement", "documents", "mutation"]
        case .loanDraws: ["draw", "disbursement", "sanction", "moratorium", "bank"]
        case .construction: ["stage", "builder", "payment", "contract"]
        case .todos: ["tasks", "due", "open"]
        case .handover: ["possession", "repairs", "snag", "furniture"]
        case .moveIn: ["shopping", "buy", "appliances", "furniture", "geyser", "prices", "sale", "move-in"]
        case .history: ["purchase", "history", "deal", "price", "paid", "payment", "TDS", "stamp duty", "registration", "furniture",
                       "plot", "area", "approval", "RERA", "promoter", "valuation", "bank offer", "token", "meeting", "decisions", "evidence"]
        case .roadmap: ["cash", "reserve", "floor", "salary", "month"]
        case .homeLoan: ["EMI", "payoff", "prepayment", "debt-free", "offset"]
        case .cards: ["credit card", "statement", "reward", "due"]
        case .holdings: ["holdings", "capital gains", "funds", "shares", "deposits", "lots"]
        case .tax: ["advance tax", "salary", "refund", "Form 16", "AIS", "payslip"]
        case .heldMoney: ["held money", "relative", "family", "bank statement"]
        case .jobSwitch: ["job", "offer", "salary", "interview", "company"]
        case .today: ["routine", "sprint", "day", "blocks", "walk", "training"]
        case .checkpoints: ["milestone", "clinical", "appointment"]
        case .planApps: ["meals", "training", "apps", "reference"]
        case .termCover: ["term insurance", "life insurance", "lien", "assignment", "compare", "premium"]
        case .healthCover: ["health insurance", "mediclaim", "accident", "advisor", "compare", "premium"]
        }
    }

    static func categories(in area: HubTheme.Area) -> [HubCategory] { allCases.filter { $0.area == area } }

    func matches(_ query: String) -> Bool {
        HubSearch.matches(query, in: [title, area.title] + keywords)
    }
}

enum HubSearch {
    /// Every word of the query must appear somewhere in the fields, in any case.
    static func matches(_ query: String, in fields: [String]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let haystack = fields.joined(separator: " ")
        return trimmed.split(separator: " ").allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
    }
}

extension HubSection {
    init(_ area: HubTheme.Area) {
        switch area {
        case .home: self = .home
        case .finance: self = .finance
        case .health: self = .health
        }
    }
}

/// The tabs: Today, the owner's three areas, and Search.
enum HubTab: String, Hashable, Sendable {
    case today, home, finance, health, search

    init(_ area: HubTheme.Area) {
        switch area {
        case .home: self = .home
        case .finance: self = .finance
        case .health: self = .health
        }
    }

    /// The area this tab shows; Today and Search are never switched off.
    var area: HubArea? {
        switch self {
        case .today, .search: nil
        case .home: .home
        case .finance: .money
        case .health: .health
        }
    }
}

extension HubSection {
    var hubArea: HubArea {
        switch self {
        case .home: .home
        case .finance: .money
        case .health: .health
        }
    }
}

/// Everything a NavigationStack in Hub can push. The tabs' stacks and Settings share it, so a deep
/// link is a tab plus a path.
enum HubRoute: Hashable, Sendable {
    /// "Home >", "Finance >", "Health >": the area overview.
    case area(HubSection)
    case category(HubCategory)
    /// A HubToolCatalog id.
    case tool(String)
    /// Opened from an overdue row; the page holds the route, since a to-do ticked on its detail
    /// leaves the list the row was in.
    case todo(String)
    /// The full to-do list behind Today's "Show all": one area's, or all three when nil.
    case todoList(HubSection?)
    case taxYear
    /// "How to use Hub": its contents, or one chapter scrolled to a topic (a search result).
    case guide
    case guideChapter(HubGuideChapter, topic: String? = nil)
    case whatsNew
}
