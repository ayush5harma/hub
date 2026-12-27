#if DEBUG
import Foundation
import HubCore

/// `-HubBlankSetup` empties the roadmap, the health sprint and the cards of a throwaway run, so that the
/// UI tests can drive set-up from nothing. It does nothing unless both the plan and the cards are already
/// in temporary folders, so a saved plan cannot be emptied by it.
@MainActor enum HubBlankSetup {
    static func applyIfAsked(plan: PlanStore, cards: CardsStore) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-HubBlankSetup"), arguments.contains("-HubPlanEphemeral"),
              arguments.contains("-HubCardsEphemeral") else { return }
        plan.data.financeWorkspace?.roadmap = nil
        plan.data.healthWorkspace = nil
        try? cards.update { workspace in
            var empty = workspace
            empty.profiles = []; empty.statements = []; empty.transactions = []
            return empty
        }
    }
}
#endif
