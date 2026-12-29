import Foundation

// Move-in shopping: the things to buy in the possession month, the options found for each and
// what was chosen. The app embeds no shopping list: the example plan carries a fictional one and a
// personal seed the owner's. Amounts are rupees; an unknown price or budget stays nil and is never
// added as zero. Dates are YYYY-MM-DD like the rest of the plan; the month is YYYY-MM.

public enum MoveInStatus: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    case toResearch, shortlisted, bought
    /// The house already has it (seen in the walkthrough, or came with the house). Costs nothing,
    /// so it counts like bought for money and for what is left to do, but it is not "bought": the
    /// owner's counts of what was purchased stay true.
    case inHouse
    public static let fallback: MoveInStatus = .toResearch

    /// Still to be bought: researched, shortlisted or not. False for bought and for in the house.
    /// Every "what is left" list, total and research sweep asks this, never `!= .bought`.
    public var isStillToBuy: Bool { self != .bought && self != .inHouse }
}

/// One place an item can be bought, as found on `checkedOn`. `verified` means the price was read
/// from the seller's own page, not quoted from memory or a search snippet.
public struct MoveInOption: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var priceINR: Double?
    public var seller: String?
    public var url: String?
    public var saleNote: String?
    public var checkedOn: String?
    public var verified: Bool
    /// Who found the option: a `HubAIProvider` raw value ("hub", "privateCloud", "onDevice"), or nil
    /// for one the owner's plan already had. Kept as text so Core needs no AI framework.
    public var source: String?

    public init(id: String, name: String, priceINR: Double? = nil, seller: String? = nil, url: String? = nil,
                saleNote: String? = nil, checkedOn: String? = nil, verified: Bool = false, source: String? = nil) {
        self.id = id; self.name = name; self.priceINR = priceINR; self.seller = seller; self.url = url
        self.saleNote = saleNote; self.checkedOn = checkedOn; self.verified = verified; self.source = source
    }

    private enum CodingKeys: String, CodingKey { case id, name, priceINR, seller, url, saleNote, checkedOn, verified, source }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.value(.name, or: "")
        priceINR = try c.decodeIfPresent(Double.self, forKey: .priceINR)
        seller = try c.decodeIfPresent(String.self, forKey: .seller)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        saleNote = try c.decodeIfPresent(String.self, forKey: .saleNote)
        checkedOn = try c.decodeIfPresent(String.self, forKey: .checkedOn)
        verified = try c.value(.verified, or: false)
        source = try c.decodeIfPresent(String.self, forKey: .source)
    }
}

public enum MoveInResearchState: String, CardFallbackEnum, CaseIterable, Equatable, Hashable {
    /// Added and waiting for the hub or Apple Intelligence.
    case pending
    /// A research run started. One left over after the app was closed mid-run is marked failed on
    /// the next launch (`failingInterruptedResearch`), so it backs off like any failure.
    case researching
    /// Apple Intelligence suggested options from what it knows: no live prices, unverified.
    case suggested
    /// The hub read sellers' pages for it.
    case checked
    case failed
    public static let fallback: MoveInResearchState = .pending
}

/// How an item the owner added was researched. Items from the plan itself carry none and are
/// never researched on their own; the whole-list refresh covers them.
public struct MoveInResearch: Codable, Equatable, Sendable {
    /// The `source` of options and research the hub produced.
    public static let hubSource = "hub"
    /// Automatic retries stop after this many failures in a row; Retry still works.
    public static let maxAutomaticFailures = 3
    public static let noteLimit = 500

    public var state: MoveInResearchState
    /// The `HubAIProvider` raw value that answered (or was asked, while researching).
    public var source: String?
    /// The day of the last change, YYYY-MM-DD.
    public var on: String?
    /// The hub's recommendation, or the reason a run failed.
    public var note: String?
    /// Failed runs in a row.
    public var failures: Int

    public init(state: MoveInResearchState, source: String? = nil, on: String? = nil, note: String? = nil, failures: Int = 0) {
        self.state = state; self.source = source; self.on = on; self.note = note; self.failures = failures
    }

    private enum CodingKeys: String, CodingKey { case state, source, on, note, failures }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try c.value(.state, or: .pending)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        on = try c.decodeIfPresent(String.self, forKey: .on)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        failures = try c.value(.failures, or: 0)
    }
}

/// One thing to buy. `category` is free text ("Geyser", "Curtains and blinds"): the owner's list is
/// theirs to name, so items group by it rather than by a fixed set.
public struct MoveInItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var category: String
    public var title: String
    public var status: MoveInStatus
    public var budgetINR: Double?
    /// What the person says it costs them: quoted or paid, typed by hand. It counts in place of the chosen
    /// option's price. Absent in plans saved before it existed.
    public var priceINR: Double?
    public var chosenOptionID: String?
    public var note: String?
    public var options: [MoveInOption]
    /// What it must fit, in the owner's words (size, capacity, room); sent with its research.
    public var needs: String?
    public var research: MoveInResearch?
    /// Seconds into the house walkthrough where the thing, or its empty spot, can be seen.
    public var seenAt: Int?
    /// What the walkthrough shows about it, in one or two sentences.
    public var houseNote: String?

    public static let houseNoteLimit = 400

    public init(id: String, category: String, title: String, status: MoveInStatus = .toResearch, budgetINR: Double? = nil,
                chosenOptionID: String? = nil, note: String? = nil, options: [MoveInOption] = [], needs: String? = nil,
                research: MoveInResearch? = nil, seenAt: Int? = nil, houseNote: String? = nil, priceINR: Double? = nil) {
        self.id = id; self.category = category; self.title = title; self.status = status; self.budgetINR = budgetINR
        self.priceINR = priceINR
        self.chosenOptionID = chosenOptionID; self.note = note; self.options = options; self.needs = needs
        self.research = research; self.seenAt = seenAt; self.houseNote = houseNote
    }

    private enum CodingKeys: String, CodingKey {
        case id, category, title, status, budgetINR, priceINR, chosenOptionID, note, options, needs, research, seenAt, houseNote
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        category = try c.value(.category, or: "")
        title = try c.value(.title, or: "")
        status = try c.value(.status, or: .toResearch)
        budgetINR = try c.decodeIfPresent(Double.self, forKey: .budgetINR)
        priceINR = try c.decodeIfPresent(Double.self, forKey: .priceINR)
        chosenOptionID = try c.decodeIfPresent(String.self, forKey: .chosenOptionID)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        options = try c.value(.options, or: [])
        needs = try c.decodeIfPresent(String.self, forKey: .needs)
        research = try c.decodeIfPresent(MoveInResearch.self, forKey: .research)
        seenAt = try c.decodeIfPresent(Int.self, forKey: .seenAt)
        houseNote = try c.decodeIfPresent(String.self, forKey: .houseNote)
    }

    /// The walkthrough has something to say about it: a note or a moment to watch.
    public var hasWalkthroughDetail: Bool {
        seenAt != nil || !(houseNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// The option the owner picked, or nil when none is picked or the id no longer names one.
    public var chosenOption: MoveInOption? {
        guard let chosenOptionID else { return nil }
        return options.first { $0.id == chosenOptionID }
    }

    /// The lowest price among options read from the seller's page; an unverified quote never counts.
    public var cheapestVerifiedOption: MoveInOption? {
        options.filter { $0.verified && $0.priceINR != nil }.min { ($0.priceINR ?? 0) < ($1.priceINR ?? 0) }
    }

    public var cheapestVerifiedPriceINR: Double? { cheapestVerifiedOption?.priceINR }

    /// The price that counts for what was chosen: the typed one, else the chosen option's; nil when
    /// Changes which option is chosen, dropping a price typed for the one before. A price typed while
    /// nothing was chosen is the item's own, and stays through the first choice.
    mutating func choose(_ optionID: String?) {
        guard optionID != chosenOptionID else { return }
        if chosenOptionID != nil { priceINR = nil }
        chosenOptionID = optionID
    }

    /// neither is known.
    public var knownPriceINR: Double? { priceINR ?? chosenOption?.priceINR }
}

/// Items of one category, in the order the category first appears in the list.
public struct MoveInCategoryGroup: Identifiable, Equatable, Sendable {
    public var category: String
    public var items: [MoveInItem]
    public var id: String { MoveInPlan.categoryKey(category) }
}

/// Sums of what is known, with how many items had nothing to add. nil means no item had a value.
public struct MoveInTotals: Equatable, Sendable {
    public var budgetINR: Double?
    public var itemsWithoutBudget: Int
    public var chosenINR: Double?
    /// Items with no typed price and no chosen option with a known price.
    public var itemsWithoutChosenPrice: Int
}

public struct MoveInPlan: Codable, Equatable, Sendable {
    /// The possession month the list is for, YYYY-MM.
    public var month: String
    public var city: String
    /// What the hub (or the owner, by hand) is asked when prices are refreshed.
    public var refreshPrompt: String
    public var items: [MoveInItem]
    /// The phone video of the house, with its room chapters; nil until one is added.
    public var walkthrough: HouseWalkthrough?

    public init(month: String, city: String = "", refreshPrompt: String = "", items: [MoveInItem] = [],
                walkthrough: HouseWalkthrough? = nil) {
        self.month = month; self.city = city; self.refreshPrompt = refreshPrompt; self.items = items
        self.walkthrough = walkthrough
    }

    private enum CodingKeys: String, CodingKey { case month, city, refreshPrompt, items, walkthrough }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        month = try c.value(.month, or: "")
        city = try c.value(.city, or: "")
        refreshPrompt = try c.value(.refreshPrompt, or: "")
        items = try c.value(.items, or: [])
        walkthrough = try c.decodeIfPresent(HouseWalkthrough.self, forKey: .walkthrough)
    }

    /// Categories match ignoring case and surrounding spaces, so "Geyser" and "geyser " are one.
    public static func categoryKey(_ category: String) -> String {
        category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Items by category, groups in the order each category first appears; the first spelling names it.
    public var groups: [MoveInCategoryGroup] {
        var order: [String] = []
        var byKey: [String: MoveInCategoryGroup] = [:]
        for item in items {
            let key = Self.categoryKey(item.category)
            if byKey[key] == nil {
                order.append(key)
                byKey[key] = MoveInCategoryGroup(category: item.category.trimmingCharacters(in: .whitespacesAndNewlines), items: [])
            }
            byKey[key]?.items.append(item)
        }
        return order.compactMap { byKey[$0] }
    }

    /// Items the house already has cost nothing, so they add to no sum and are not counted as
    /// missing a budget or a price.
    public var totals: MoveInTotals {
        let spending = items.filter { $0.status != .inHouse }
        let budgets = spending.compactMap(\.budgetINR)
        let chosen = spending.compactMap(\.knownPriceINR)
        return MoveInTotals(budgetINR: budgets.isEmpty ? nil : budgets.reduce(0, +),
                            itemsWithoutBudget: spending.count - budgets.count,
                            chosenINR: chosen.isEmpty ? nil : chosen.reduce(0, +),
                            itemsWithoutChosenPrice: spending.count - chosen.count)
    }

    /// Items the owner has to buy for: every item except the ones already in the house. "3 of 8
    /// bought" counts out of these.
    public var itemsToBuy: [MoveInItem] { items.filter { $0.status != .inHouse } }

    /// Items still to be bought (not bought, not in the house), in list order.
    public var stillToBuy: [MoveInItem] { items.filter { $0.status.isStillToBuy } }

    public var inHouseItems: [MoveInItem] { items.filter { $0.status == .inHouse } }

    public func count(_ status: MoveInStatus) -> Int { items.filter { $0.status == status }.count }

    public var statusCounts: [MoveInStatus: Int] {
        Dictionary(uniqueKeysWithValues: MoveInStatus.allCases.map { ($0, count($0)) })
    }

    public func item(_ id: String) -> MoveInItem? { items.first { $0.id == id } }

    // MARK: Edits
    // Each returns the plan unchanged for an unknown id, so a stale tap saves nothing.

    public func settingStatus(itemID: String, to status: MoveInStatus) -> MoveInPlan {
        editing(itemID) { $0.status = status }
    }

    /// Picks an option (nil clears the pick). An item still being researched becomes shortlisted:
    /// picking one is shortlisting it. An id the item does not have changes nothing. A price typed
    /// beside a chosen option was quoted for it, so it goes when that choice does.
    public func choosingOption(itemID: String, optionID: String?) -> MoveInPlan {
        editing(itemID) { item in
            if let optionID, !item.options.contains(where: { $0.id == optionID }) { return }
            item.choose(optionID)
            if optionID != nil, item.status == .toResearch { item.status = .shortlisted }
        }
    }

    // MARK: Items the owner adds

    public static let nameLimit = 120, categoryLimit = 80, needsLimit = 500
    /// The category of an item added without one.
    public static let otherCategory = "Other"

    /// Four lowercase letters or digits: keeps two items of the same name apart without a counter
    /// that two devices could both take.
    public static func randomSuffix() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<4).map { _ in alphabet.randomElement()! })
    }

    /// Adds an item at the end of the list, to research, with research pending. The id is
    /// `mi-<slug of the name>-<suffix>`, numbered if taken. A category matching an existing one
    /// takes its spelling; none reads Other. nil for a blank name or a budget below zero.
    public func addingItem(name: String, category: String, budgetINR: Double?, needs: String?,
                           suffix: String = MoveInPlan.randomSuffix()) -> (plan: MoveInPlan, itemID: String)? {
        guard let title = Self.cleanName(name), Self.validBudget(budgetINR) else { return nil }
        let base = "mi-\(Self.slug(title))-\(suffix)"
        let taken = Set(items.map(\.id))
        var id = base
        var n = 2
        while taken.contains(id) { id = "\(base)-\(n)"; n += 1 }
        var copy = self
        copy.items.append(MoveInItem(id: id, category: spelling(of: category), title: title, status: .toResearch,
                                     budgetINR: budgetINR, needs: Self.cleanNeeds(needs), research: MoveInResearch(state: .pending)))
        return (copy, id)
    }

    /// Changes what the owner typed; research and options stay (the app researches the item again
    /// when its name or category changed and its options may be replaced). A blank name or a
    /// budget below zero changes nothing.
    public func updatingItem(itemID: String, name: String, category: String, budgetINR: Double?, needs: String?) -> MoveInPlan {
        guard let title = Self.cleanName(name), Self.validBudget(budgetINR) else { return self }
        let category = spelling(of: category, except: itemID)
        return editing(itemID) { item in
            item.title = title
            item.category = category
            item.budgetINR = budgetINR
            item.needs = Self.cleanNeeds(needs)
        }
    }

    /// The price and note typed on the item's form; nil or blank removes either. A price below zero or
    /// past what a plan may hold changes nothing.
    public func settingPriceAndNote(itemID: String, priceINR: Double?, note: String?) -> MoveInPlan {
        guard Self.validBudget(priceINR) else { return self }
        // Trimmed only: a note the plan came with may be long, and saving the form must not cut it.
        let text = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return editing(itemID) { item in
            item.priceINR = priceINR
            item.note = text?.isEmpty == false ? text : nil
        }
    }

    /// Adds or replaces an option typed by hand. It has no `source`, so research keeps it and only adds
    /// beside it. An item still waiting for, or showing, a research that has not checked a price stops:
    /// the owner has filled it in, and no run starts over options of the owner's own. A name, price or
    /// seller changed by hand is no longer what was read on a seller's page, so the option is not
    /// "verified" any more, and `today` is its checked day when the price is what changed. A blank name
    /// or a price below zero changes nothing.
    public func savingOption(itemID: String, option: MoveInOption, today: String) -> MoveInPlan {
        guard let name = Self.cleanName(option.name), Self.validBudget(option.priceINR) else { return self }
        var option = option
        option.name = name
        option.seller = Self.cleanName(option.seller ?? "")
        return editing(itemID) { item in
            if let index = item.options.firstIndex(where: { $0.id == option.id }) {
                let before = item.options[index]
                let samePrice = before.priceINR == option.priceINR
                guard !samePrice || before.name != option.name || before.seller != option.seller else { return }
                option.verified = false
                option.checkedOn = samePrice ? before.checkedOn : today
                item.options[index] = option
            } else {
                option.verified = false
                option.checkedOn = option.priceINR == nil ? nil : today
                item.options.append(option)
            }
            if item.research?.state != .checked { item.research = nil }
        }
    }

    /// Forgets the research record of an item whose options are now the owner's own.
    public func endingResearch(itemID: String) -> MoveInPlan {
        editing(itemID) { $0.research = nil }
    }

    public func removingOption(itemID: String, optionID: String) -> MoveInPlan {
        editing(itemID) { item in
            item.options.removeAll { $0.id == optionID }
            if item.chosenOptionID == optionID { item.choose(nil) }
        }
    }

    public func removingItem(itemID: String) -> MoveInPlan {
        guard items.contains(where: { $0.id == itemID }) else { return self }
        var copy = self
        copy.items.removeAll { $0.id == itemID }
        return copy
    }

    /// Replaces an item's options with researched ones. A pick that is still among them stays; one
    /// that is gone is cleared rather than left pointing at nothing.
    public func settingOptions(itemID: String, options: [MoveInOption], research: MoveInResearch) -> MoveInPlan {
        editing(itemID) { item in
            item.options = options
            if let chosen = item.chosenOptionID, !options.contains(where: { $0.id == chosen }) { item.choose(nil) }
            item.research = research
        }
    }

    public func settingResearch(itemID: String, _ research: MoveInResearch) -> MoveInPlan {
        editing(itemID) { $0.research = research }
    }

    /// Items the app researches on its own, in list order: pending ones, Apple's suggestions once
    /// the hub runs shopping jobs, and failures from an earlier day (any day once the hub has just
    /// been connected) until `maxAutomaticFailures`. One still researching is either running or was
    /// interrupted, which `failingInterruptedResearch` turns into a failure, so it is not picked.
    /// Bought and in-the-house items, and items with no research record (the plan's own list) are never picked.
    public func itemsNeedingResearch(hubRunsShopping: Bool, today: String, hubJustConnected: Bool = false) -> [String] {
        items.filter { item in
            guard item.status.isStillToBuy, let research = item.research else { return false }
            switch research.state {
            case .pending: return true
            case .researching: return false
            case .suggested: return hubRunsShopping && research.source != MoveInResearch.hubSource
            case .checked: return false
            case .failed:
                guard research.failures < MoveInResearch.maxAutomaticFailures else { return false }
                // YYYY-MM-DD compares in date order.
                return hubJustConnected || (research.on ?? "") < today
            }
        }.map(\.id)
    }

    /// Every item still researching except `liveID` (the run under way, if any) becomes failed on
    /// `today` with `note` and one more failure: no run survives the app closing, and without this
    /// a run that never finishes would start again on every launch.
    public func failingInterruptedResearch(except liveID: String?, today: String, note: String) -> MoveInPlan {
        var copy = self
        for index in copy.items.indices where copy.items[index].id != liveID {
            guard var research = copy.items[index].research, research.state == .researching else { continue }
            research.state = .failed
            research.on = today
            research.note = note
            research.failures += 1
            copy.items[index].research = research
        }
        return copy
    }

    static func cleanName(_ name: String) -> String? {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(nameLimit))
    }

    static func cleanNeeds(_ needs: String?) -> String? {
        guard let text = needs?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(needsLimit))
    }

    static func validBudget(_ budget: Double?) -> Bool {
        budget.map { AmountLimit.holds($0) && $0 >= 0 } ?? true
    }

    /// Lowercase letters and digits joined by dashes, at most 30 characters; "item" when none are left.
    static func slug(_ text: String) -> String {
        let words = text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            .split(separator: "-")
        var slug = ""
        for word in words {
            let next = slug.isEmpty ? String(word) : slug + "-" + word
            guard next.count <= 30 else { break }
            slug = next
        }
        return slug.isEmpty ? String((words.first ?? "item").prefix(30)) : slug
    }

    /// The spelling already used for this category by another item, else the typed one, trimmed.
    private func spelling(of category: String, except itemID: String? = nil) -> String {
        let typed = String(category.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.categoryLimit))
        guard !typed.isEmpty else { return Self.otherCategory }
        let key = Self.categoryKey(typed)
        return items.first { $0.id != itemID && Self.categoryKey($0.category) == key }?
            .category.trimmingCharacters(in: .whitespacesAndNewlines) ?? typed
    }

    private func editing(_ itemID: String, _ edit: (inout MoveInItem) -> Void) -> MoveInPlan {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return self }
        var copy = self
        edit(&copy.items[index])
        return copy
    }
}
