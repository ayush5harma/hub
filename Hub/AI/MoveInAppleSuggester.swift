import Foundation
import FoundationModels
import HubCore

// Move-in research without the hub: Apple Intelligence (HubAIRouter: on device unless the build allows Private Cloud Compute)
// suggests three options from what it knows. Apple's models have no web access, so every option is
// stored unverified with an estimate for a price, and the hub researches the item again once it
// connects (MoveInResearchModel).

/// What one item's research asks about.
struct MoveInSuggestionRequest: Equatable, Sendable {
    var title: String
    var category: String
    var budgetINR: Double?
    var needs: String?
    var city: String
    var month: String

    init(item: MoveInItem, plan: MoveInPlan) {
        title = item.title
        category = item.category
        budgetINR = item.budgetINR
        needs = item.needs
        city = plan.city
        month = plan.month
    }
}

struct MoveInSuggestedOption: Equatable, Sendable {
    enum Tier: String, CaseIterable, Sendable {
        case value, best, premium
        var label: String {
            switch self {
            case .value: "Value pick"
            case .best: "Best pick"
            case .premium: "Premium pick"
            }
        }
    }

    var tier: Tier
    var name: String
    /// A typical price from the model's own knowledge: an estimate, never a live price.
    var typicalPriceINR: Double?
    var whereSold: String?
    var why: String?
}

struct MoveInSuggestion: Equatable, Sendable {
    var options: [MoveInSuggestedOption]
    var provider: HubAIProvider
}

/// Suggests options for one item. The app uses Apple's models; tests inject a fake and never call one.
protocol MoveInSuggesting: Sendable {
    func suggest(_ request: MoveInSuggestionRequest) async throws -> MoveInSuggestion
}

@Generable
struct MoveInAppleOption {
    @Guide(description: "Brand and model when you are confident of one, else a clear product type")
    var name: String
    @Guide(description: "A typical price in Indian rupees, a whole number", .range(1...10_000_000))
    var typicalPriceINR: Int
    @Guide(description: "Where it is usually sold in India: a kind of shop or a well-known online store")
    var whereSold: String
    @Guide(description: "One short line on why it fits what the owner needs")
    var why: String
}

@Generable
struct MoveInAppleOptions {
    @Guide(description: "A good option that costs less")
    var value: MoveInAppleOption
    @Guide(description: "The best balance of quality and price")
    var best: MoveInAppleOption
    @Guide(description: "A premium option for when quality matters most")
    var premium: MoveInAppleOption
}

struct MoveInAppleSuggester: MoveInSuggesting {
    static let instructions = """
    You help someone in India shop for a new home. Suggest exactly three options for the item: value, best and premium.
    You have no web access: give typical prices you are reasonably sure of, in rupees, and well-known sellers or kinds
    of shop. Never invent a link, an offer or a stock level. Respect the budget and what the item must fit when given.
    """

    func suggest(_ request: MoveInSuggestionRequest) async throws -> MoveInSuggestion {
        let (answer, provider) = try await HubAIRouter.generateWithApple(MoveInAppleOptions.self, instructions: Self.instructions,
                                                                         prompt: Self.prompt(request))
        let options = Self.options(from: answer)
        guard !options.isEmpty else { throw HubAIError.invalidAnswer("Apple Intelligence named no options.") }
        return MoveInSuggestion(options: options, provider: provider)
    }

    static func prompt(_ request: MoveInSuggestionRequest) -> String {
        var lines = ["Item: \(request.title)", "Category: \(request.category)"]
        if let budget = request.budgetINR { lines.append("Budget: about INR \(Int(saturating: budget.rounded()))") }
        if let needs = request.needs, !needs.isEmpty { lines.append("It must fit: \(needs)") }
        if !request.city.isEmpty { lines.append("City: \(request.city)") }
        if !request.month.isEmpty { lines.append("Buying in: \(request.month)") }
        return lines.joined(separator: "\n")
    }

    /// Drops an option with no name and a price that is not above zero; trims the text.
    static func options(from answer: MoveInAppleOptions) -> [MoveInSuggestedOption] {
        [(MoveInSuggestedOption.Tier.value, answer.value), (.best, answer.best), (.premium, answer.premium)]
            .compactMap { tier, option in
                let name = option.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                return MoveInSuggestedOption(tier: tier, name: String(name.prefix(MoveInPlan.nameLimit)),
                                             typicalPriceINR: option.typicalPriceINR > 0 ? Double(option.typicalPriceINR) : nil,
                                             whereSold: trimmed(option.whereSold), why: trimmed(option.why))
            }
    }

    private static func trimmed(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(200))
    }
}
