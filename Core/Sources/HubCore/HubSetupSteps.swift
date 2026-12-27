import Foundation

/// One thing a blank plan does not have yet. Today lists the next few until each is done or put
/// away; tapping one opens the page that adds it.
public struct HubSetupStep: Identifiable, Sendable {
    public static let dismissedKey = "hub.setup.dismissed"
    public static let shownAtOnce = 3

    public let id: String
    public let title: String
    public let area: HubArea
    /// The route id of the page that adds it.
    public let category: String
    public let isDone: @Sendable (_ plan: PlanData, _ hasCard: Bool) -> Bool

    public static let all: [HubSetupStep] = [
        HubSetupStep(id: "house", title: "Add your home", area: .home, category: "status") { plan, _ in
            plan.homeStatus != nil
        },
        HubSetupStep(id: "loan", title: "Add your home loan", area: .homeLoan, category: "home-loan") { plan, _ in
            plan.homeStatus?.loan != nil || plan.financeWorkspace?.repayment.principal != nil
        },
        HubSetupStep(id: "roadmap", title: "Set up your money plan", area: .money, category: "roadmap") { plan, _ in
            plan.financeWorkspace?.roadmap != nil
        },
        HubSetupStep(id: "card", title: "Add a card", area: .cards, category: "cards") { _, hasCard in
            hasCard
        },
        HubSetupStep(id: "sprint", title: "Start a health sprint", area: .health, category: "today") { plan, _ in
            guard let health = plan.healthWorkspace else { return false }
            return !health.startDate.isEmpty && !health.habits.isEmpty
        },
    ]

    public static func pending(plan: PlanData, hasCard: Bool, areas: HubAreas, dismissed: Set<String>) -> [HubSetupStep] {
        Array(all.filter { areas.shows($0.area) && !dismissed.contains($0.id) && !$0.isDone(plan, hasCard) }
            .prefix(shownAtOnce))
    }
}
