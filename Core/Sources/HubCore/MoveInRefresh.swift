import Foundation

// The hub's `shopping-refresh` app job: what Hub sends, what it gets back, and the reviewable
// changes between the answer and the plan. Nothing in the answer reaches the plan until the owner
// approves it change by change.

/// The job input: `{city, month, currency, categories: [{category, constraints}], prompt}`.
public struct MoveInRefreshInput: Codable, Equatable, Sendable {
    public struct Category: Codable, Equatable, Sendable {
        public var category: String
        /// Short: the titles, budgets and notes of the items still to buy in this category.
        public var constraints: String
        public init(category: String, constraints: String) { self.category = category; self.constraints = constraints }
    }

    public var city: String
    public var month: String
    public var currency: String
    public var categories: [Category]
    public var prompt: String

    public init(city: String, month: String, currency: String = "INR", categories: [Category], prompt: String) {
        self.city = city; self.month = month; self.currency = currency; self.categories = categories; self.prompt = prompt
    }
}

/// The job result: `{checkedOn, categories: [{category, options: [...], recommendation}], notes}`.
/// Lenient like the rest of the hub contract: missing lists are empty, missing text is nil, and
/// `notes` may be one string or a list.
public struct MoveInRefreshResponse: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var name: String
        public var priceINR: Double?
        public var seller: String?
        public var url: String?
        public var saleNote: String?
        public var verified: Bool

        public init(name: String, priceINR: Double? = nil, seller: String? = nil, url: String? = nil,
                    saleNote: String? = nil, verified: Bool = false) {
            self.name = name; self.priceINR = priceINR; self.seller = seller; self.url = url
            self.saleNote = saleNote; self.verified = verified
        }

        private enum CodingKeys: String, CodingKey { case name, priceINR, seller, url, saleNote, verified }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.value(.name, or: "")
            priceINR = try c.decodeIfPresent(Double.self, forKey: .priceINR)
            seller = try c.decodeIfPresent(String.self, forKey: .seller)
            url = try c.decodeIfPresent(String.self, forKey: .url)
            saleNote = try c.decodeIfPresent(String.self, forKey: .saleNote)
            verified = try c.value(.verified, or: false)
        }
    }

    public struct Category: Codable, Equatable, Sendable {
        public var category: String
        public var options: [Option]
        public var recommendation: String?

        public init(category: String, options: [Option] = [], recommendation: String? = nil) {
            self.category = category; self.options = options; self.recommendation = recommendation
        }

        private enum CodingKeys: String, CodingKey { case category, options, recommendation }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            category = try c.value(.category, or: "")
            options = try c.value(.options, or: [])
            recommendation = try c.decodeIfPresent(String.self, forKey: .recommendation)
        }
    }

    public var checkedOn: String?
    public var categories: [Category]
    public var notes: [String]

    public init(checkedOn: String? = nil, categories: [Category] = [], notes: [String] = []) {
        self.checkedOn = checkedOn; self.categories = categories; self.notes = notes
    }

    private enum CodingKeys: String, CodingKey { case checkedOn, categories, notes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkedOn = try c.decodeIfPresent(String.self, forKey: .checkedOn)
        categories = try c.value(.categories, or: [])
        if let list = try? c.decodeIfPresent([String].self, forKey: .notes) {
            notes = list
        } else if let text = try c.decodeIfPresent(String.self, forKey: .notes), !text.isEmpty {
            notes = [text]
        } else {
            notes = []
        }
    }
}

/// One change the owner can approve or leave.
public struct MoveInChange: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A price for an option the item already has; `verified` replaces the option's flag with it.
        case price(optionID: String, optionName: String, old: Double?, new: Double, verified: Bool)
        case saleNote(optionID: String, optionName: String, old: String?, new: String)
        case newOption(MoveInOption)
    }

    public var itemID: String
    public var itemTitle: String
    public var category: String
    public var kind: Kind

    public var id: String {
        switch kind {
        case .price(let optionID, _, _, _, _): "\(itemID)/\(optionID)/price"
        case .saleNote(let optionID, _, _, _): "\(itemID)/\(optionID)/sale"
        case .newOption(let option): "\(itemID)/\(option.id)/new"
        }
    }
}

public struct MoveInRecommendation: Equatable, Sendable, Identifiable {
    public var category: String
    public var text: String
    public var id: String { category }
}

/// Everything a refresh answer would change, with the hub's own advice beside it.
public struct MoveInRefreshReview: Equatable, Sendable {
    /// The answer's checkedOn when it is a real day, else the day the review was made.
    public var checkedOn: String
    public var changes: [MoveInChange]
    public var recommendations: [MoveInRecommendation]
    public var notes: [String]
    /// Answer categories with no item to attach to: no item of that name, or none left to buy.
    public var unmatchedCategories: [String]
}

public enum MoveInRefresh {
    /// The hub's limits on a shopping job; it refuses anything longer with a 400.
    public static let maxCategories = 12
    static let cityLimit = 100, monthLimit = 40, categoryLimit = 100, constraintsLimit = 300, promptLimit = 4096

    /// The categories with something still to buy, each with a constraints line built from those
    /// items: the first `maxCategories` of them, every text cut to the hub's limits.
    public static func input(for plan: MoveInPlan) -> MoveInRefreshInput {
        let categories = openGroups(plan).prefix(maxCategories).map { group in
            MoveInRefreshInput.Category(category: clipped(group.category, categoryLimit),
                                        constraints: constraints(group.items.filter { $0.status.isStillToBuy }))
        }
        return MoveInRefreshInput(city: clipped(plan.city, cityLimit), month: clipped(plan.month, monthLimit),
                                  categories: Array(categories), prompt: clipped(plan.refreshPrompt, promptLimit))
    }

    /// One item's job: its category (Other when it has none) with a constraints line from its name,
    /// budget, needs and note. nil when the plan has no such item.
    public static func input(forItem itemID: String, in plan: MoveInPlan) -> MoveInRefreshInput? {
        guard let item = plan.item(itemID) else { return nil }
        return MoveInRefreshInput(city: clipped(plan.city, cityLimit), month: clipped(plan.month, monthLimit),
                                  categories: [.init(category: jobCategory(item), constraints: constraints([item]))],
                                  prompt: clipped(plan.refreshPrompt, promptLimit))
    }

    static func jobCategory(_ item: MoveInItem) -> String {
        let category = item.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return clipped(category.isEmpty ? MoveInPlan.otherCategory : category, categoryLimit)
    }

    /// A one-item answer as that item's whole option list, for an item with nothing to overwrite or
    /// whose only options are Apple's suggestions (they are replaced, never matched). The answer's
    /// category maps to the item by name; when it holds a single category of another name, that one
    /// is taken, since the job asked about this item alone. Every option is stamped with the day
    /// checked and marked as the hub's.
    public static func researchedOptions(_ response: MoveInRefreshResponse, for item: MoveInItem,
                                         today: String) -> (options: [MoveInOption], checkedOn: String, recommendation: String?) {
        var blank = item
        blank.options = []
        blank.chosenOptionID = nil
        blank.status = .toResearch
        blank.category = jobCategory(item)
        var answer = response
        let key = MoveInPlan.categoryKey(blank.category)
        if !answer.categories.contains(where: { MoveInPlan.categoryKey($0.category) == key }), answer.categories.count == 1 {
            answer.categories[0].category = blank.category
        }
        let review = review(answer, against: MoveInPlan(month: "", items: [blank]), today: today)
        let options = review.changes.compactMap { change -> MoveInOption? in
            if case .newOption(let option) = change.kind { return option }
            return nil
        }
        return (options, review.checkedOn, review.recommendations.first { MoveInPlan.categoryKey($0.category) == key }?.text)
    }

    /// Categories with something to buy that one job cannot carry; the page names them.
    public static func omittedCategories(for plan: MoveInPlan) -> [String] {
        openGroups(plan).dropFirst(maxCategories).map(\.category)
    }

    private static func openGroups(_ plan: MoveInPlan) -> [MoveInCategoryGroup] {
        plan.groups.filter { $0.items.contains { $0.status.isStillToBuy } }
    }

    static func clipped(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    static func constraints(_ items: [MoveInItem]) -> String {
        let parts = items.map { item -> String in
            var text = item.title
            var extras: [String] = []
            if let budget = item.budgetINR { extras.append("budget INR \(Int(saturating: budget.rounded()))") }
            if let needs = item.needs?.trimmingCharacters(in: .whitespacesAndNewlines), !needs.isEmpty { extras.append(needs) }
            if let note = item.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty { extras.append(note) }
            if !extras.isEmpty { text += " (" + extras.joined(separator: "; ") + ")" }
            return text
        }
        return clipped(parts.joined(separator: "; "), constraintsLimit)
    }

    /// The reviewable changes an answer makes to `plan`. A response category maps to the plan's
    /// items by name, ignoring case. An option matches an existing one of those items by name,
    /// ignoring case: a different price or a new sale note is a change. An option no item has is
    /// new; when a category holds several items it goes to the first one not yet bought, since the
    /// answer names only the category and that is the item still being shopped for. A price below
    /// zero is dropped, and so is a link that is not https.
    ///
    /// With `itemID`, only that item is matched and receives new options: a one-item job asked
    /// about it, so the answer is not handed to another item of the same category.
    public static func review(_ response: MoveInRefreshResponse, against plan: MoveInPlan, today: String,
                              itemID: String? = nil) -> MoveInRefreshReview {
        var plan = plan
        if let itemID { plan.items = plan.items.filter { $0.id == itemID } }
        let checkedOn = response.checkedOn.flatMap { HealthEngine.date($0) != nil ? $0 : nil } ?? today
        var changes: [MoveInChange] = []
        var recommendations: [MoveInRecommendation] = []
        var unmatched: [String] = []
        let groups = Dictionary(plan.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for answer in response.categories {
            let key = MoveInPlan.categoryKey(answer.category)
            if let text = answer.recommendation?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                recommendations.append(MoveInRecommendation(category: answer.category, text: text))
            }
            guard let group = groups[key] else { unmatched.append(answer.category); continue }
            let target = group.items.first { $0.status.isStillToBuy }
            var newIDs = Set<String>()
            var dropped = false
            for option in answer.options {
                let name = option.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let price = option.priceINR.flatMap { AmountLimit.holds($0) && $0 >= 0 ? $0 : nil }
                if let (item, existing) = match(name, in: group.items) {
                    if let price, price != existing.priceINR {
                        changes.append(MoveInChange(itemID: item.id, itemTitle: item.title, category: group.category,
                                                    kind: .price(optionID: existing.id, optionName: existing.name,
                                                                 old: existing.priceINR, new: price, verified: option.verified)))
                    }
                    if let note = option.saleNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty,
                       note != existing.saleNote {
                        changes.append(MoveInChange(itemID: item.id, itemTitle: item.title, category: group.category,
                                                    kind: .saleNote(optionID: existing.id, optionName: existing.name,
                                                                    old: existing.saleNote, new: note)))
                    }
                } else if let target {
                    let id = newOptionID(name, item: target, taken: &newIDs)
                    let fresh = MoveInOption(id: id, name: name, priceINR: price, seller: trimmed(option.seller),
                                             url: httpsOnly(option.url), saleNote: trimmed(option.saleNote),
                                             checkedOn: checkedOn, verified: option.verified,
                                             source: MoveInResearch.hubSource)
                    changes.append(MoveInChange(itemID: target.id, itemTitle: target.title, category: group.category,
                                                kind: .newOption(fresh)))
                } else {
                    dropped = true
                }
            }
            if dropped { unmatched.append(answer.category) }
        }
        return MoveInRefreshReview(checkedOn: checkedOn, changes: changes, recommendations: recommendations,
                                   notes: response.notes.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                                   unmatchedCategories: unmatched)
    }

    /// Applies only the approved changes and stamps `checkedOn` on every option one touched. A
    /// change whose item or option has gone since the review is skipped.
    public static func apply(_ changes: [MoveInChange], approved: Set<String>, to plan: MoveInPlan, checkedOn: String) -> MoveInPlan {
        var result = plan
        for change in changes where approved.contains(change.id) {
            guard let i = result.items.firstIndex(where: { $0.id == change.itemID }) else { continue }
            switch change.kind {
            case .price(let optionID, _, _, let new, let verified):
                guard let j = result.items[i].options.firstIndex(where: { $0.id == optionID }) else { continue }
                result.items[i].options[j].priceINR = new
                result.items[i].options[j].verified = verified
                result.items[i].options[j].checkedOn = checkedOn
            case .saleNote(let optionID, _, _, let new):
                guard let j = result.items[i].options.firstIndex(where: { $0.id == optionID }) else { continue }
                result.items[i].options[j].saleNote = new
                result.items[i].options[j].checkedOn = checkedOn
            case .newOption(var option):
                guard !result.items[i].options.contains(where: { $0.id == option.id }) else { continue }
                option.checkedOn = checkedOn
                result.items[i].options.append(option)
            }
        }
        return result
    }

    private static func match(_ name: String, in items: [MoveInItem]) -> (MoveInItem, MoveInOption)? {
        for item in items {
            if let option = item.options.first(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(name) == .orderedSame }) {
                return (item, option)
            }
        }
        return nil
    }

    /// `<item id>-<slug>`, numbered when the item or this answer already has it.
    private static func newOptionID(_ name: String, item: MoveInItem, taken: inout Set<String>) -> String {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        let base = "\(item.id)-\(slug.isEmpty ? "option" : String(slug.prefix(40)))"
        let existing = Set(item.options.map(\.id)).union(taken)
        var id = base
        var n = 2
        while existing.contains(id) { id = "\(base)-\(n)"; n += 1 }
        taken.insert(id)
        return id
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func httpsOnly(_ text: String?) -> String? {
        guard let text = trimmed(text), let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              !text.contains(where: \.isWhitespace) else { return nil }
        return text
    }
}
