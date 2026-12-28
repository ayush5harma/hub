import SwiftUI
import HubCore

/// Move-in shopping (Home, after Handover): what to buy for the possession month, in the order of
/// the owner's own categories, with the budget against what was chosen. Every figure is the plan's
/// own record; an unknown price or budget reads Not set and is never added as zero.
struct HomeMoveInPage: View {
    @Environment(PlanStore.self) private var store
    @State private var research = MoveInResearchModel.shared
    @State private var adding = false
    @State private var importer = WalkthroughImporter()
    @State private var choosingVideo = false
    @State private var starting = false
    @State private var changingList = false
    /// The item open from a row. The page holds it: ticking an item on its own page moves its row
    /// to Bought, which must not close that page.
    @State private var opened: String?

    var body: some View {
        HubCategoryPage(HomeCategory.moveIn.title, area: .home) {
            if let plan = store.data.moveIn {
                if let walkthrough = plan.walkthrough {
                    HubRowGroup {
                        HubListRow("House walkthrough", subtitle: walkthroughSubtitle(walkthrough), symbol: "video.fill",
                                   area: .home, hint: "Opens the video with its rooms", identifier: "home.moveIn.walkthrough",
                                   tap: .push { HomeWalkthroughPage() })
                    }
                    .padding(.top, HubTheme.Space.inner)
                }
                MoveInSummaryCard(plan: plan)
                    .padding(.top, walkthroughShown(plan) ? 0 : HubTheme.Space.inner)
                HubPageSection("Prices") {
                    HubRowGroup {
                        HubListRow("Add item", subtitle: HubBridgeSettings.isConfigured ? "Hub researches it as soon as you save"
                                       : "Something you need to buy", symbol: "plus.circle.fill",
                                   area: .home, hint: "Opens a form to add an item to the list", identifier: "home.moveIn.addItem",
                                   tap: .action { adding = true })
                        HubListRow("Refresh prices", subtitle: refreshSubtitle(plan), symbol: "arrow.triangle.2.circlepath",
                                   area: .home, hint: "Opens the price refresh", identifier: "home.moveIn.refresh",
                                   tap: .push { HomeMoveInRefreshPage() })
                        HubListRow("Month and city", subtitle: monthAndCity(plan), symbol: "calendar",
                                   area: .home, hint: "Changes when and where you move in", identifier: "home.moveIn.editList",
                                   tap: .action { changingList = true })
                    }
                }
                buying(plan)
            } else {
                HubHeroCard("Move-in shopping", value: HubMetricValue(value: nil),
                            verdict: "List what you need to buy when you move in, with budgets and prices.",
                            addTitle: "Start list", add: .action { starting = true })
                    .addButtonIdentifier("movein.start")
                    .padding(.top, HubTheme.Space.inner)
            }
        } secondary: {
            // What is already there, and the page's help, beside what is still to buy.
            if let plan = store.data.moveIn {
                inHouseSection(plan)
                if plan.walkthrough == nil {
                    HubPageSection("House walkthrough") {
                        HubRowGroup {
                            HubListRow("Add a walkthrough video", subtitle: "Pick your video of the house from Photos", symbol: "video.badge.plus",
                                       area: .home, hint: "Opens your videos", identifier: "home.moveIn.walkthrough.add",
                                       tap: .action { choosingVideo = true })
                        }
                        if importer.importing { ProgressView("Adding the video") }
                        if let message = importer.message {
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .font(HubType.supporting)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.moveIn), paragraphs: about)
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("home.moveIn")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AskHubButton(section: .moveIn) } }
        .sheet(isPresented: $adding) { HomeMoveInAddItemSheet(editing: nil) }
        .sheet(isPresented: $starting) { HomeShoppingStartForm() }
        .sheet(isPresented: $changingList) { HomeShoppingStartForm(existing: store.data.moveIn) }
        .walkthroughVideoPicker(isPresented: $choosingVideo, importer: importer)
        .task { research.start(store: store) }
        .navigationDestination(item: $opened) { HomeMoveInItemPage(itemID: $0) }
    }

    /// One list to shop from, each item ticked off where it is; a header per category gave almost
    /// every item a header of its own. What is bought sits under it, and its page undoes a tick.
    @ViewBuilder private func buying(_ plan: MoveInPlan) -> some View {
        let listed = plan.groups.flatMap(\.items)
        let toBuy = listed.filter(\.status.isStillToBuy)
        let bought = listed.filter { $0.status == .bought }
        if !listed.isEmpty {
            HubPageSection("To buy") {
                HubRowGroup {
                    if toBuy.isEmpty { HomeEmptyRow(text: "Nothing left to buy on this list.") }
                    ForEach(toBuy) { item in
                        MoveInBuyRow(item: item, open: { opened = item.id })
                        if item.research != nil {
                            MoveInResearchRow(item: item, research: research)
                        }
                    }
                }
            }
        }
        if !bought.isEmpty {
            HubPageSection("Bought") {
                HubRowGroup {
                    ForEach(bought) { item in row(item) }
                }
            }
        }
    }

    private func walkthroughShown(_ plan: MoveInPlan) -> Bool { plan.walkthrough != nil }

    private func walkthroughSubtitle(_ walkthrough: HouseWalkthrough) -> String {
        let rooms = walkthrough.rooms.isEmpty ? "No rooms marked yet" : HubFormat.count(walkthrough.rooms.count, "room")
        return "Recorded \(HubFormat.date(walkthrough.recordedOn)) · \(rooms)"
    }

    /// What the house already has, under what is still to buy: no budget, no price, no research.
    @ViewBuilder private func inHouseSection(_ plan: MoveInPlan) -> some View {
        let items = plan.inHouseItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HubPageSection("Already in the house") {
                    HubRowGroup {
                        ForEach(items) { item in row(item) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.moveIn.inHouse.section")
        }
    }

    private func monthAndCity(_ plan: MoveInPlan) -> String {
        let parts = [plan.month.isEmpty ? "Month not set" : HubFormat.monthYear(plan.month),
                     plan.city.isEmpty ? "City not set" : plan.city]
        return parts.joined(separator: " · ")
    }

    private var about: [String] {
        ["Budgets, options and prices are your plan's own records. Lowest verified counts only prices read on the seller's page; a quote that is not verified is shown but never used for it.",
         "A refresh changes nothing until you approve each change, and every approved price keeps the day it was checked.",
         "An item you add is researched at once: by Claude through your Hub when it is connected, reading sellers' pages; otherwise by Apple Intelligence, whose suggestions carry estimated prices only and are checked again by the Hub once it connects."]
    }

    private func refreshSubtitle(_ plan: MoveInPlan) -> String {
        let checked = plan.items.flatMap(\.options).compactMap(\.checkedOn).max()
        return checked.map { "Last checked \(HubFormat.date($0))" } ?? "Not checked yet"
    }

    private func row(_ item: MoveInItem) -> some View {
        HubListRow(item.title, subtitle: "\(item.category) · \(MoveInText.rowSubtitle(item))", symbol: MoveInText.symbol(item.status),
                   hint: "Opens the item", identifier: "home.moveIn.item.\(item.id)",
                   tap: .action { opened = item.id })
    }
}

/// An item still to buy: a circle that marks it bought, and the row that opens it.
private struct MoveInBuyRow: View {
    @Environment(PlanStore.self) private var store
    let item: MoveInItem
    let open: () -> Void
    @ScaledMetric(relativeTo: .body) private var symbolWidth = HubTheme.Size.rowSymbol

    var body: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation { store.setMoveInStatus(item.id, .bought) }
            } label: {
                Image(systemName: "circle")
                    .font(.title3)
                    .foregroundStyle(HubTheme.secondaryText)
                    .frame(width: symbolWidth)
                    .padding(.leading, HubTheme.Space.cardPadding)
                    .padding(.trailing, 12)
                    .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(item.title) as bought")
            .accessibilityIdentifier("home.moveIn.bought.\(item.id)")
            Button(action: open) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body).foregroundStyle(.primary)
                        Text("\(item.category) · \(MoveInText.rowSubtitle(item))")
                            .font(HubType.supporting)
                            .foregroundStyle(HubTheme.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(HubType.cardStatus.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.trailing, HubTheme.Space.cardPadding)
                .padding(.vertical, 12)
                .frame(minHeight: HubTheme.Size.minimumTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityHint("Opens the item")
            .accessibilityIdentifier("home.moveIn.item.\(item.id)")
        }
    }
}

/// Budget against the chosen total, how many items each leaves out, and the counts by status.
struct MoveInSummaryCard: View {
    let plan: MoveInPlan

    var body: some View {
        let totals = plan.totals
        let budget = totals.budgetINR.map { "Of a \(HubFormat.compactRupees($0)) budget. " } ?? "No budget set. "
        HubHeroCard("Chosen so far", value: .rupees(totals.chosenINR),
                    freshness: [plan.month.isEmpty ? nil : "Possession \(HubFormat.monthYear(plan.month))", plan.city.isEmpty ? nil : plan.city]
                        .compactMap { $0 }.joined(separator: " · "),
                    // "Every item has a price" is no news about a list with no items.
                    verdict: budget + (plan.items.isEmpty ? "No items yet." : MoveInText.missing(totals)),
                    identifier: "home.moveIn.summary", rows: {
            if !plan.items.isEmpty {
                HubValueRow(title: "Items", subtitle: MoveInText.counts(plan))
            }
        })
    }
}

/// One item: its status, the pick and every option with price, seller, sale, day checked and
/// whether the price was verified.
struct HomeMoveInItemPage: View {
    let itemID: String
    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var research = MoveInResearchModel.shared
    @State private var editing = false
    @State private var confirmingDelete = false
    @State private var showingReview = false
    @State private var researchMessage: String?
    @State private var showingWalkthrough = false
    @State private var editingOption: HomeMoveInOptionEdit?

    var body: some View {
        let item = store.data.moveIn?.item(itemID)
        ScrollView {
            // A wide iPad sets the options found beside the item.
            HubPageColumns {
                if let item {
                    header(item)
                        .padding(.top, HubTheme.Space.inner)
                    if item.status.isStillToBuy {
                        Button {
                            store.setMoveInStatus(item.id, .bought)
                        } label: {
                            Label("Mark as Bought", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                        }
                        .hubPrimary()
                        .accessibilityIdentifier("home.moveIn.markBought")
                    }
                    if item.status.isStillToBuy { researchSection(item) }
                    walkthroughSection(item)
                    statusSection(item)
                } else {
                    HomeEmptyRow(text: "This item is no longer in the list.")
                }
            } secondary: {
                if let item {
                    HubPageSection("Options", action: "Add", hint: "Adds an option you found yourself",
                                   identifier: "home.moveIn.option.add",
                                   tap: .action { editingOption = HomeMoveInOptionEdit(option: nil) }) {
                        if item.options.isEmpty {
                            HomeEmptyRow(text: "No options recorded yet. Add one you found, research the item or refresh prices.")
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
                        }
                        ForEach(item.options) { option in optionCard(option, item: item) }
                    }
                }
            }
            .columnsOnPadOnly()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(item?.title ?? "Item")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit", systemImage: "pencil") { editing = true }
                            .accessibilityIdentifier("home.moveIn.item.edit")
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                            .accessibilityIdentifier("home.moveIn.item.delete")
                    } label: {
                        Label("Item actions", systemImage: "ellipsis.circle")
                            .frame(minWidth: HubTheme.Size.minimumTarget, minHeight: HubTheme.Size.minimumTarget)
                    }
                    .accessibilityIdentifier("home.moveIn.item.actions")
                }
            }
        }
        .sheet(isPresented: $editing) {
            if let item { HomeMoveInAddItemSheet(editing: item) }
        }
        .sheet(item: $editingOption) { HomeMoveInOptionSheet(itemID: itemID, option: $0.option) }
        .confirmationDialog("Delete \(item?.title ?? "this item")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Item", role: .destructive) {
                store.removeMoveInItem(itemID)
                dismiss()
            }
            .accessibilityIdentifier("home.moveIn.item.delete.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The item, its options and its research leave the list. This cannot be undone.")
        }
        .navigationDestination(isPresented: $showingReview) { HomeMoveInRefreshPage() }
        .navigationDestination(isPresented: $showingWalkthrough) { HomeWalkthroughPage(startAt: item?.seenAt) }
        .accessibilityIdentifier("home.moveIn.detail")
    }

    /// What the walkthrough shows about this item, and a button to watch the moment it is seen.
    @ViewBuilder private func walkthroughSection(_ item: MoveInItem) -> some View {
        if item.hasWalkthroughDetail {
            let plan = store.data.moveIn
            let rooms = plan?.rooms(forItem: item.id).map(\.name) ?? []
            HubPageSection("In the walkthrough") {
                VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                    if let note = item.houseNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        Text(note)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("home.moveIn.houseNote")
                    }
                    if !rooms.isEmpty { HomeInfoLine(label: "Room", value: rooms.joined(separator: ", ")) }
                    if let seenAt = item.seenAt, plan?.walkthrough != nil {
                        Button {
                            showingWalkthrough = true
                        } label: {
                            Label("Watch at \(HouseWalkthrough.clock(seenAt))", systemImage: "play.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                                .hubTextOnFill(.home)
                        }
                        .buttonStyle(.bordered)
                        .tint(HubTheme.Area.home.tint)
                        .accessibilityLabel("Watch the walkthrough at \(HouseWalkthrough.spokenClock(seenAt))")
                        .accessibilityIdentifier("home.moveIn.watchAt")
                    }
                }
                .hubCardSurface()
            }
        }
    }

    private func researchSection(_ item: MoveInItem) -> some View {
        HubPageSection("Research") {
            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                if item.research != nil {
                    MoveInResearchLine(item: item, research: research)
                } else {
                    Text("From your plan's own list. Research Again asks your Hub to check it, or Apple Intelligence when it has no options yet.")
                        .font(HubType.supporting)
                        .foregroundStyle(HubTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    researchAgain(item)
                } label: {
                    Label("Research Again", systemImage: "sparkle.magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: HubTheme.Size.minimumTarget)
                        .hubTextOnFill(.home)
                }
                .buttonStyle(.bordered)
                .tint(HubTheme.Area.home.tint)
                .disabled(research.current?.itemID == item.id || MoveInRefreshModel.shared.running)
                .accessibilityIdentifier("home.moveIn.researchAgain")
                if let researchMessage {
                    Label(researchMessage, systemImage: "info.circle")
                        .font(HubType.supporting)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.moveIn.researchMessage")
                }
            }
            .hubCardSurface()
        }
    }

    /// Options the research may replace go to the research model; anything else (the owner's own
    /// options, or a chosen one) only through the reviewed one-item refresh, which needs the hub.
    private func researchAgain(_ item: MoveInItem) {
        researchMessage = nil
        if MoveInResearchModel.canReplaceOptions(item) {
            research.research(itemID: item.id, store: store)
            return
        }
        Task {
            guard let bridge = await research.dependencies.hub() else {
                researchMessage = "Hub keeps this item's options unless you approve a change, and that needs your Hub. Connect it in Settings, Hub connection."
                return
            }
            MoveInRefreshModel.shared.refreshItem(item.id, store: store, bridge: bridge)
            showingReview = true
        }
    }

    private func header(_ item: MoveInItem) -> some View {
        VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            HubCardHeader(title: item.category.isEmpty ? "No category" : item.category, area: .home,
                          symbol: MoveInText.symbol(item.status), status: MoveInText.status(item.status), showsChevron: false)
            HubMetricValueView(value: .rupees(item.budgetINR, caption: "Budget"))
            if let price = item.priceINR { HomeInfoLine(label: "Your price", value: HubFormat.fullRupees(price)) }
            HomeInfoLine(label: "Chosen", value: item.chosenOption.map { MoveInText.optionSummary($0) } ?? "None chosen")
            HomeInfoLine(label: "Lowest verified", value: item.cheapestVerifiedOption.map { MoveInText.optionSummary($0) } ?? "No verified price")
            if let needs = item.needs, !needs.isEmpty { HomeInfoLine(label: "Must fit", value: needs) }
            if let note = item.note, !note.isEmpty { HomeInfoLine(label: "Note", value: note) }
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.moveIn.itemSummary")
    }

    private func statusSection(_ item: MoveInItem) -> some View {
        HubPageSection("Status") {
            HubRowGroup {
                ForEach(MoveInStatus.allCases, id: \.self) { status in
                    Button {
                        store.setMoveInStatus(item.id, status)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: MoveInText.symbol(status))
                                .foregroundStyle(HubTheme.Area.home.tint)
                                .frame(width: HubTheme.Size.rowSymbol)
                                .accessibilityHidden(true)
                            Text(MoveInText.status(status)).foregroundStyle(.primary)
                            Spacer()
                            if item.status == status {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(HubTheme.actionText)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .padding(.vertical, 12)
                        .frame(minHeight: HubTheme.Size.minimumTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item.status == status ? .isSelected : [])
                    .accessibilityIdentifier("home.moveIn.status.\(status.rawValue)")
                }
            }
        }
    }

    private func optionCard(_ option: MoveInOption, item: MoveInItem) -> some View {
        let chosen = item.chosenOptionID == option.id
        let link = MoveInText.httpsURL(option.url)
        return VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(option.name.isEmpty ? "Unnamed option" : option.name)
                        .font(HubType.cardTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if chosen {
                        Label("Chosen", systemImage: "checkmark.circle.fill")
                            .font(HubType.cardStatus.weight(.semibold))
                            .foregroundStyle(HubTheme.Area.home.textTint)
                    }
                }
                HubMetricValueView(value: .rupees(option.priceINR), prominent: false)
                Label(option.verified ? "Verified on the seller's page"
                        : MoveInText.isApple(option) ? "Estimated price, not live" : "Not verified",
                      systemImage: option.verified ? "checkmark.seal.fill" : "questionmark.diamond")
                    .font(HubType.supporting)
                    .foregroundStyle(option.verified ? AnyShapeStyle(HubTheme.Area.home.textTint) : AnyShapeStyle(HubTheme.secondaryText))
                HomeInfoLine(label: "Found by", value: MoveInText.source(option))
                HomeInfoLine(label: MoveInText.isApple(option) ? "Usually sold at" : "Seller", value: option.seller ?? "Not given")
                if let sale = option.saleNote, !sale.isEmpty { HomeInfoLine(label: "Sale", value: sale) }
                HomeInfoLine(label: "Checked", value: option.checkedOn.map(HubFormat.date) ?? "Not checked")
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.moveIn.option.\(option.id)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { optionButtons(option, item: item, chosen: chosen, link: link) }
                VStack(alignment: .leading, spacing: 8) { optionButtons(option, item: item, chosen: chosen, link: link) }
            }
        }
        // No identifier here: on the card it replaced the Choose and Open Seller buttons' own.
        .hubCardSurface()
    }

    @ViewBuilder private func optionButtons(_ option: MoveInOption, item: MoveInItem, chosen: Bool, link: URL?) -> some View {
        Button {
            store.chooseMoveInOption(item.id, optionID: chosen ? nil : option.id)
        } label: {
            Text(chosen ? "Clear Choice" : "Choose").hubTextOnFill(.home)
        }
        .buttonStyle(.bordered)
        .tint(HubTheme.Area.home.tint)
        .accessibilityLabel(chosen ? "Clear choice of \(option.name)" : "Choose \(option.name)")
        .accessibilityIdentifier("home.moveIn.option.\(option.id).choose")
        // Typed by the owner or brought by the plan: those carry no source.
        if option.source == nil {
            Button {
                editingOption = HomeMoveInOptionEdit(option: option)
            } label: {
                Text("Edit").hubTextOnFill(.home)
            }
            .buttonStyle(.bordered)
            .tint(HubTheme.Area.home.tint)
            .accessibilityLabel("Edit \(option.name)")
            .accessibilityIdentifier("home.moveIn.option.\(option.id).edit")
        }
        if let link {
            Button {
                openURL(link)
            } label: {
                Label("Open Seller", systemImage: "arrow.up.right.square").hubTextOnFill(.home)
            }
            .buttonStyle(.bordered)
            .tint(HubTheme.Area.home.tint)
            .accessibilityLabel("Open the seller's page for \(option.name)")
            .accessibilityIdentifier("home.moveIn.option.\(option.id).open")
        }
    }
}

/// A label and its value on one line, wrapping under each other when they do not fit.
struct HomeInfoLine: View {
    let label: String
    let value: String

    var body: some View {
        Text("\(Text(label + ": ").foregroundStyle(HubTheme.secondaryText))\(Text(value))")
            .font(HubType.supporting)
            .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor enum MoveInText {
    static func status(_ status: MoveInStatus) -> String {
        switch status {
        case .toResearch: "To research"
        case .shortlisted: "Shortlisted"
        case .bought: "Bought"
        case .inHouse: "Already in the house"
        }
    }

    static func symbol(_ status: MoveInStatus) -> String {
        switch status {
        case .toResearch: "magnifyingglass"
        case .shortlisted: "star.circle.fill"
        case .bought: "checkmark.circle.fill"
        case .inHouse: "house.fill"
        }
    }

    static func price(_ amount: Double?) -> String {
        amount.map(HubFormat.fullRupees) ?? "price not set"
    }

    static func optionSummary(_ option: MoveInOption) -> String {
        "\(option.name), \(price(option.priceINR))"
    }

    static func rowSubtitle(_ item: MoveInItem) -> String {
        var parts = [status(item.status)]
        // Nothing is bought for it, so no price line: what the walkthrough saw is the useful part.
        if item.status == .inHouse {
            if let seenAt = item.seenAt { parts.append("Seen at \(HouseWalkthrough.clock(seenAt))") }
            return parts.joined(separator: " · ")
        }
        if let price = item.priceINR {
            parts.append("Price \(HubFormat.fullRupees(price))")
        } else if let chosen = item.chosenOption {
            parts.append("Chosen \(chosen.priceINR.map(HubFormat.fullRupees) ?? chosen.name)")
        }
        parts.append(item.cheapestVerifiedPriceINR.map { "Lowest verified \(HubFormat.fullRupees($0))" } ?? "No verified price")
        return parts.joined(separator: " · ")
    }

    static func missing(_ totals: MoveInTotals) -> String {
        let parts = [
            totals.itemsWithoutBudget > 0 ? "\(HubFormat.count(totals.itemsWithoutBudget, "item")) without a budget" : nil,
            totals.itemsWithoutChosenPrice > 0 ? "\(totals.itemsWithoutChosenPrice) without a chosen price" : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? "Every item has a budget and a chosen price." : parts.joined(separator: " · ")
    }

    static func counts(_ plan: MoveInPlan) -> String {
        // "0 already in the house" says nothing on a list that never had one.
        MoveInStatus.allCases.filter { $0 != .inHouse || plan.count($0) > 0 }
            .map { "\(plan.count($0)) \(status($0).lowercased())" }.joined(separator: " · ")
    }

    /// Only an https link opens; anything else is shown nowhere as a button.
    static func httpsURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }
}

/// How an added item's research stands, with a spinner while it runs and Retry when it failed.
struct MoveInResearchLine: View {
    let item: MoveInItem
    let research: MoveInResearchModel
    @Environment(PlanStore.self) private var store

    var body: some View {
        let running = research.current?.itemID == item.id
        let text = MoveInText.research(item, current: research.current, waiting: research.isWaiting(item.id))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content(text, running: running) }
            VStack(alignment: .leading, spacing: 8) { content(text, running: running) }
        }
    }

    @ViewBuilder private func content(_ text: String, running: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if running {
                ProgressView().accessibilityHidden(true)
            } else {
                Image(systemName: MoveInText.researchSymbol(item.research?.state))
                    .foregroundStyle(item.research?.state == .failed ? AnyShapeStyle(HubTheme.cautionText) : AnyShapeStyle(HubTheme.Area.home.textTint))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(HubType.supporting)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityIdentifier("home.moveIn.research.\(item.id)")
        if item.research?.state == .failed, !running {
            Button { research.research(itemID: item.id, store: store) } label: { Text("Retry").hubTextOnFill(.home) }
                .buttonStyle(.bordered)
                .tint(HubTheme.Area.home.tint)
                .frame(minHeight: HubTheme.Size.minimumTarget)
                .accessibilityLabel("Retry research for \(item.title)")
                .accessibilityIdentifier("home.moveIn.research.\(item.id).retry")
        }
    }
}

/// The research line as a row under its item on the Move-in page.
struct MoveInResearchRow: View {
    let item: MoveInItem
    let research: MoveInResearchModel

    var body: some View {
        MoveInResearchLine(item: item, research: research)
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.vertical, 10)
            .frame(minHeight: HubTheme.Size.minimumTarget)
    }
}

extension MoveInText {
    /// The research line in the owner's words. `current` is the run in progress, if any.
    static func research(_ item: MoveInItem, current: MoveInResearchModel.Current?, waiting: Bool) -> String {
        if current?.itemID == item.id {
            switch current?.provider {
            case .hub: return "Researching with Claude via your Hub…"
            case .privateCloud, .onDevice: return "Researching with Apple Intelligence…"
            case nil: return "Starting research…"
            }
        }
        guard let research = item.research else { return "Not researched by Hub" }
        switch research.state {
        case .pending, .researching:
            return waiting ? "Waiting to research…" : "Waiting to research"
        case .suggested:
            return "Suggested by Apple Intelligence: no live prices, the Hub will check when connected"
        case .checked:
            return research.on.map { "Checked by your Hub on \(HubFormat.date($0))" } ?? "Checked by your Hub"
        case .failed:
            return "Research failed: \(research.note ?? "no reason given")"
        }
    }

    static func researchSymbol(_ state: MoveInResearchState?) -> String {
        switch state {
        case .suggested: "apple.intelligence"
        case .checked: "checkmark.seal.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .pending, .researching, nil: "hourglass"
        }
    }

    static func isApple(_ option: MoveInOption) -> Bool {
        option.source.flatMap(HubAIProvider.init(rawValue:)).map { !$0.hasWebAccess } ?? false
    }

    /// Who found an option: the hub, Apple Intelligence (named exactly), or the plan itself.
    static func source(_ option: MoveInOption) -> String {
        guard let raw = option.source else { return "You or your plan" }
        guard let provider = HubAIProvider(rawValue: raw) else { return raw }
        return provider.hasWebAccess ? provider.label : "\(provider.label), a suggestion"
    }
}
