import Foundation

/// A part of the app that can be switched off. The three tabs, and the parts of Money that not
/// everyone has.
public enum HubArea: String, CaseIterable, Sendable, Identifiable {
    case home, money, health
    case homeLoan, cards, investments, tax, heldMoney, jobSwitch

    public static let tabs: [HubArea] = [.home, .money, .health]
    public static let moneyParts: [HubArea] = [.homeLoan, .cards, .investments, .tax, .heldMoney, .jobSwitch]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: "Home"
        case .money: "Finance"
        case .health: "Health"
        case .homeLoan: "Home loan"
        case .cards: "Cards"
        case .investments: "Investments"
        case .tax: "Tax"
        case .heldMoney: "Held for others"
        case .jobSwitch: "Job switch"
        }
    }

    public var parent: HubArea? { Self.moneyParts.contains(self) ? .money : nil }

    /// The area a page belongs to, by the page's route id. Nil for a page that is never hidden.
    public static func of(category id: String) -> HubArea? {
        switch id {
        case "status", "ownership", "loan-draws", "construction", "todos", "handover", "move-in", "history", "term-cover": .home
        case "roadmap": .money
        case "home-loan": .homeLoan
        case "cards": .cards
        case "holdings": .investments
        case "tax": .tax
        case "held": .heldMoney
        case "job-switch": .jobSwitch
        case "today", "checkpoints", "plan-apps", "health-cover": .health
        default: nil
        }
    }
}

/// Which areas are switched off. Saved as a line of words, so an older build reading a newer list
/// ignores the words it does not know.
public struct HubAreas: Equatable, Sendable {
    public static let defaultsKey = "hub.areas.hidden"

    public private(set) var hidden: Set<HubArea>

    public init(hidden: Set<HubArea> = []) {
        // With every tab off there would be nothing to open, so such a list hides no tab.
        self.hidden = HubArea.tabs.allSatisfy(hidden.contains) ? hidden.subtracting(HubArea.tabs) : hidden
    }

    public init(stored: String) {
        self.init(hidden: Set(stored.split(separator: ",").compactMap { HubArea(rawValue: String($0)) }))
    }

    public var stored: String { HubArea.allCases.filter(hidden.contains).map(\.rawValue).joined(separator: ",") }

    public func shows(_ area: HubArea) -> Bool {
        !hidden.contains(area) && area.parent.map(shows) != false
    }

    public func shows(category id: String) -> Bool { HubArea.of(category: id).map(shows) ?? true }

    /// False only for the last tab still on.
    public func canHide(_ area: HubArea) -> Bool {
        !HubArea.tabs.contains(area) || HubArea.tabs.contains { $0 != area && !hidden.contains($0) }
    }

    public mutating func set(_ area: HubArea, shown: Bool) {
        if shown { hidden.remove(area) }
        else if canHide(area) { hidden.insert(area) }
    }
}
