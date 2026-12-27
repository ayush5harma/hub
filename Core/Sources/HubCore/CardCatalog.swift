import Foundation

// The bundled card resources live in the Core package (Core/Sources/HubCore/Resources) and are read
// through Bundle.module, so Core tests and the app load the same bytes: the generated Xcode project
// links HubCore as a local Swift package, which embeds the package's resource bundle in the app.
// The personal seed (CardsPersonal.json) is NOT here: it is never in git and is bundled into the app
// only by a personal build.

public enum CardResourceError: Error, Equatable, LocalizedError {
    case missing(String)
    public var errorDescription: String? {
        switch self { case .missing(let name): return "The bundled \(name) is missing." }
    }
}

extension CardRulesCatalog {
    /// The public rule sets bundled with Core (CardRulesCatalog.json).
    public static func bundled() throws -> CardRulesCatalog {
        try JSONDecoder().decode(CardRulesCatalog.self, from: CardResources.data("CardRulesCatalog"))
    }
}

extension CardsSeed {
    /// Fake cards for the example build and UI tests (CardsExample.json). Never personal data.
    public static func bundledExample() throws -> CardsSeed {
        try JSONDecoder().decode(CardsSeed.self, from: CardResources.data("CardsExample"))
    }
}

enum CardResources {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw CardResourceError.missing("\(name).json")
        }
        return try Data(contentsOf: url)
    }
}
