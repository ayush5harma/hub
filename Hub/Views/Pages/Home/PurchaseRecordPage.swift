import SwiftUI
import HubCore

/// Purchase record: what was agreed and paid for the house, read only. It replaces the decision
/// screens (owner, 25 Dec 2026: "remove those tools which are now outdated", "preserve important
/// details"), so every fact they held is shown here, on Before you bought, or has its own page.
struct PurchaseRecordPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        let plan = store.data
        let record = PurchaseRecord(plan: plan)
        HubCategoryPage(HubCategory.history.title, area: .home, level: .inner) {
            // Reached by search or an old link on a plan that never had a purchase recorded.
            if !PurchaseRecord.hasContent(plan) {
                HubRowGroup { HomeEmptyRow(text: "Nothing was recorded about a purchase.") }
                    .padding(.top, HubTheme.Space.inner)
            }
            if record.price != nil && record.price != PurchaseInputs().price || record.registeredOn != nil {
                price(record, plan: plan)
                    .padding(.top, HubTheme.Space.inner)
            }
            payments(record)
            charges(plan.inputs)
            included(plan)
        } secondary: {
            property(plan)
            approvals(plan.propertyReview)
            decisions(record)
            notes(record)
            more(plan)
            HubAboutSection(howTo: HubPageHelp.lines(for: HubCategory.history), paragraphs: [])
        }
        .accessibilityIdentifier("record.page")
    }

    private func price(_ record: PurchaseRecord, plan: PlanData) -> some View {
        let asOf = plan.homeStatus?.asOf ?? plan.asOf
        let registered = record.registeredOn.map { "Bought. Registered \(HubFormat.date($0))." }
        return VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
            HubCardHeader(title: plan.propertyName, area: .home, symbol: "house.fill",
                          status: asOf.isEmpty ? nil : "As of \(HubFormat.shortDate(asOf))", showsChevron: false)
            HubMetricValueView(value: HubMetricValue(caption: record.registeredOn == nil ? "Price discussed, from your records" : "Price agreed, from your records",
                                                     value: record.price.map(HubFormat.fullRupees)))
            Text(registered ?? "Registration is not recorded.")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hubCardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("record.price")
    }

    @ViewBuilder private func payments(_ record: PurchaseRecord) -> some View {
        if !record.payments.isEmpty || !record.constructionPayments.isEmpty {
            paymentRows(record)
        }
    }

    private func paymentRows(_ record: PurchaseRecord) -> some View {
        HubPageSection("Payments") {
            HubRowGroup {
                ForEach(record.payments) { payment in
                    HomeInfoRow(label: payment.title.isEmpty ? "Payment" : payment.title,
                                value: HubFormat.fullRupees(payment.grossAmount),
                                detail: detail(payment), isAmount: true)
                        .accessibilityIdentifier("record.payment.\(payment.id)")
                }
                if !record.constructionPayments.isEmpty {
                    HubListRow("Construction payments",
                               subtitle: record.constructionPaid.map { "\(HubFormat.fullRupees($0)) paid" } ?? "None paid yet",
                               symbol: "hammer.fill", area: .home, identifier: "record.construction", tap: .category(.construction))
                }
                if let tax = record.taxWithheld {
                    HomeInfoRow(label: "Tax withheld (TDS)", value: HubFormat.fullRupees(tax),
                                detail: "Deducted from payments to the seller", isAmount: true)
                        .accessibilityIdentifier("record.tds")
                }
            }
        }
    }

    private func detail(_ payment: PaymentMilestone) -> String {
        let first = [payment.paid ? "Paid" : "Not paid", payment.date.isEmpty ? nil : HubFormat.date(payment.date),
                     payment.tdsWithheld > 0 ? "TDS \(HubFormat.fullRupees(payment.tdsWithheld))" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return [first, payment.receipt, payment.note].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Once any charge is entered, stamp duty and registration show too, as "Not set" if need be.
    @ViewBuilder private func charges(_ inputs: PurchaseInputs) -> some View {
        let rows: [(String, Double?)] = [("Stamp duty", inputs.stampDuty), ("Registration fee", inputs.registrationFee)]
            + [("Value used for stamp duty", inputs.stampValue), ("GST", inputs.gst), ("Mortgage charges", inputs.mortgageCharges),
               ("Other fees", inputs.otherFees), ("Bank's valuation", inputs.bankValuation),
               ("Cost the bank accepted", inputs.bankAcceptedCost)].filter { $0.1 != nil }
        if rows.contains(where: { $0.1 != nil }) {
            HubPageSection("Charges and values") {
                HubRowGroup {
                    ForEach(rows, id: \.0) { label, value in
                        HomeInfoRow(label: label, value: value.map(HubFormat.fullRupees) ?? HubMetricValue.notSet, isAmount: true)
                    }
                }
                footnote("Entered before registration. Check them against the receipts.")
            }
        }
    }

    /// The furniture list is edited under Handover; this says what came with the deal and opens it.
    @ViewBuilder private func included(_ plan: PlanData) -> some View {
        if !plan.furniture.isEmpty {
            HubPageSection("Included with the house") {
                HubRowGroup {
                    HubListRow("Furniture and fittings", subtitle: plan.furniture.map(Self.inclusion).joined(separator: "\n"),
                               symbol: "sofa.fill", area: .home, hint: "Opens Handover", identifier: "record.furniture",
                               tap: .category(.handover))
                }
            }
        }
    }

    static func inclusion(_ item: FurnitureItem) -> String {
        [item.name + ": " + item.disposition, item.agreedValue.map(HubFormat.fullRupees), item.confirmed ? nil : "not confirmed"]
            .compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private func property(_ plan: PlanData) -> some View {
        let review = plan.propertyReview
        let approved = review?.approvedPlotSqM ?? (plan.approvedPlotSqM > 0 ? plan.approvedPlotSqM : nil)
        let blank = PlanData()
        let entered: (Double?, Double) -> Double? = { value, placeholder in value == placeholder ? nil : value }
        let facts: [(String, String?)] = [
            ("Address", plan.propertyAddress == blank.propertyAddress ? nil : plan.propertyAddress),
            ("Plot on the approved plan", (review?.approvedPlotSqM ?? entered(approved, blank.approvedPlotSqM))
                .map { "\(number($0)) m² (\(number($0 * 10.7639104)) sq ft)" }),
            ("Plot as advertised", plan.advertisedPlotSqFt > 0 && plan.advertisedPlotSqFt != blank.advertisedPlotSqFt
                ? "\(number(plan.advertisedPlotSqFt)) sq ft" : nil),
            ("Measured building area", area(review?.measuredBuildingAreaSqFt, basis: review?.measuredBuildingAreaBasis)),
            ("Marketed area", area(review?.marketedAreaSqFt, basis: review?.marketedAreaBasis)),
            ("Project", review?.officialProjectName),
            ("Promoter", review?.officialPromoter),
            ("Seller's authority", review?.individualAuthorityStatus),
            ("Sale by the promoter", plan.inputs.isPromoterSale.map { $0 ? "Yes" : "No" }),
            ("Seller resident in India", plan.inputs.sellerResident.map { $0 ? "Yes" : "No" })
        ]
        let shown = facts.filter { !($0.1 ?? "").isEmpty }
        let map = plan.mapURL.isEmpty || plan.mapURL == blank.mapURL ? nil : URL(string: plan.mapURL)
        if !shown.isEmpty || map != nil || brochure != nil {
            HubPageSection("The property") {
                HubRowGroup {
                    ForEach(shown, id: \.0) { label, value in
                        HomeInfoRow(label: label, value: value ?? "", stacked: true)
                    }
                    if let map {
                        HubListRow("Open the property map", symbol: "map.fill", area: .home, identifier: "record.map",
                                   tap: .action { openURL(map) })
                    }
                    if let image = brochure {
                        HubListRow("Site brochure", subtitle: "The builder's drawing, not the approved plan", symbol: "photo.fill",
                                   area: .home, identifier: "record.brochure", tap: .push { SitePlanView(image: image) })
                    }
                }
            }
        }
    }

    /// The builder's brochure: brought in with a profile (media/), else bundled by a personal build.
    private var brochure: UIImage? {
        HouseMedia.sitePlan(mediaFolder: store.mediaDirectory).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

    private func area(_ value: Double?, basis: String?) -> String? {
        value.map { ["\(number($0)) sq ft", basis].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    @ViewBuilder private func approvals(_ review: PropertyReviewData?) -> some View {
        if let review, !review.reportSections.isEmpty {
            HubPageSection("Approvals and checks") {
                HubRowGroup {
                    ForEach(review.reportSections) { section in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: HubTheme.Space.inner) {
                                Text(section.body).font(HubType.supporting)
                                SourceLinks(addresses: section.sourceURLs)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title).font(.body).foregroundStyle(.primary)
                                Text(section.status).font(HubType.supporting).foregroundStyle(HubTheme.secondaryText)
                            }
                            .frame(minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
                        }
                        .padding(.horizontal, HubTheme.Space.cardPadding)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("record.check.\(section.id)")
                    }
                }
                footnote("Reviewed \(review.asOf.isEmpty ? "on a date not recorded" : HubFormat.date(review.asOf)), before you bought.")
            }
        }
    }

    @ViewBuilder private func decisions(_ record: PurchaseRecord) -> some View {
        if !record.decisions.isEmpty {
            HubPageSection("Decisions and dates") {
                HubRowGroup {
                    ForEach(Array(record.decisions.enumerated()), id: \.offset) { _, decision in
                        HomeInfoRow(label: "\(decision.title) · \(HubFormat.date(decision.date))",
                                    value: decision.detail.isEmpty ? "Recorded" : decision.detail, stacked: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func notes(_ record: PurchaseRecord) -> some View {
        if !record.notes.isEmpty {
            HubPageSection("Notes") {
                HubRowGroup {
                    ForEach(record.notes, id: \.title) { note in
                        HomeInfoRow(label: note.title, value: note.text, stacked: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func more(_ plan: PlanData) -> some View {
        let research = PurchaseResearchPage.hasContent(plan)
        if !plan.evidence.isEmpty || research {
            HubPageSection("More") {
                HubRowGroup {
                    if !plan.evidence.isEmpty {
                        HubListRow("Sources and documents", subtitle: HubFormat.count(plan.evidence.count, "source") + " behind these facts",
                                   symbol: "doc.text.magnifyingglass", area: .home, identifier: "record.sources",
                                   tap: .push { EvidenceView() })
                    }
                    if research {
                        HubListRow("Before you bought", subtitle: "Banks, offers, valuation and meeting papers",
                                   symbol: "clock.arrow.circlepath", area: .home, identifier: "record.research",
                                   tap: .push { PurchaseResearchPage() })
                    }
                }
            }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(HubType.footnote)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
    }
}

/// Web sources of a check or a price, each a link; anything that is not a web address is left out.
private struct SourceLinks: View {
    let addresses: [String]

    var body: some View {
        ForEach(Array(addresses.enumerated()), id: \.offset) { _, address in
            if let url = URL(string: address), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), let host = url.host() {
                Link(host, destination: url)
                    .font(HubType.supporting)
                    .frame(minHeight: HubTheme.Size.minimumTarget, alignment: .leading)
            }
        }
    }
}

private struct SitePlanView: View {
    let image: UIImage
    @State private var zoom = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Builder's brochure. Check boundaries against the approved plan and the deed.")
                .font(.footnote).foregroundStyle(HubTheme.secondaryText).padding(.horizontal)
            HStack {
                Text("Zoom")
                Slider(value: $zoom, in: 1...4)
            }
            .padding(.horizontal)
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .frame(width: geometry.size.width * zoom)
                        .accessibilityLabel("The builder's site brochure")
                }
            }
        }
        .navigationTitle("Site brochure")
    }
}

/// What was weighed before the purchase: kept as written, with nothing recalculated.
struct PurchaseResearchPage: View {
    @Environment(PlanStore.self) private var store

    /// One line of the page: a title and the words saved under it.
    struct Entry: Identifiable {
        let id: String
        let title: String
        let text: String
    }

    static func hasContent(_ plan: PlanData) -> Bool { !sections(plan).isEmpty }

    var body: some View {
        let sections = Self.sections(store.data)
        let left = HubPageColumnsLayout.leftCount(sections.map { $0.entries.count + 1 })
        HubCategoryPage("Before you bought", area: .home, level: .inner) {
            footnote
            ForEach(sections.prefix(left), id: \.title) { group($0.title, $0.entries) }
        } secondary: {
            ForEach(sections.dropFirst(left), id: \.title) { group($0.title, $0.entries) }
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("record.research.page")
    }

    private func group(_ title: String, _ entries: [Entry]) -> some View {
        HubPageSection(title) {
            HubRowGroup {
                ForEach(entries) { entry in
                    HomeInfoRow(label: entry.title, value: entry.text, stacked: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var footnote: some View {
        Text("Kept as written at the time. None of it is a current quote or price.")
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, HubTheme.Space.cardPadding)
            .padding(.top, HubTheme.Space.inner)
    }

    static func sections(_ plan: PlanData) -> [(title: String, entries: [Entry])] {
        [("Price and advance", offer(plan)), ("Banks compared", banks(plan)), ("Meeting papers", meeting(plan)),
         ("Safeguards", safeguards(plan)), ("Property review and prices", review(plan)), ("Purchase cases", cases(plan))]
            .filter { !$0.1.isEmpty }
    }

    /// Joins what is there; an empty part leaves no separator behind.
    private static func words(_ parts: [String?], _ separator: String = " · ") -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: separator)
    }

    private static func rupees(_ label: String, _ value: Double?) -> String? {
        value.map { "\(label) \(HubFormat.fullRupees($0))" }
    }

    private static func day(_ text: String) -> String? { text.isEmpty ? nil : HubFormat.date(text) }

    private static func offer(_ plan: PlanData) -> [Entry] {
        let inputs = plan.inputs
        let values: [(String, Double?)] = [("Negotiation target", plan.negotiationTarget), ("Highest offer", plan.maximumOffer),
                                           ("Advance asked", inputs.tokenRequested), ("Already paid, as entered", inputs.alreadyPaid),
                                           ("Loan asked for", inputs.requestedLoan > 0 && inputs.requestedLoan != PurchaseInputs().requestedLoan
                                                                      ? inputs.requestedLoan : nil),
                                           ("Renovation budget", inputs.renovationBudget)]
        var entries = values.compactMap { label, value in
            value.map { Entry(id: label, title: label, text: HubFormat.fullRupees($0)) }
        }
        if let closing = day(inputs.closingDate) { entries.append(Entry(id: "closing", title: "Planned closing", text: closing)) }
        return entries
    }

    private static func banks(_ plan: PlanData) -> [Entry] {
        plan.banks.map { bank in
            let terms = plan.decisionWorkspace?.bankTerms.first { $0.bankID == bank.id }
            let rate = words([bank.rate.map { "\($0.formatted())% a year" }, day(bank.quotedOn).map { "quoted \($0)" }, bank.status.rawValue])
            let fees = words([rupees("Processing fee", terms?.processingFee), rupees("Other fees", terms?.otherUpfrontFees),
                              rupees("Yearly fees", terms?.annualFees), bank.offsetRate.map { "Offset rate \($0.formatted())%" }])
            return Entry(id: bank.id, title: words([bank.name, bank.product]),
                         text: words([rate, fees, bank.structure, bank.servicing, bank.costs, bank.notes, terms?.conditions,
                                      words(bank.questions, "\n"), words(bank.sourceURLs, "\n")], "\n"))
        }
    }

    private static func meeting(_ plan: PlanData) -> [Entry] {
        let brief = plan.meetingPreparation
        let groups = [("Brief", brief?.referenceBrief), ("Lender route", brief?.lenderRouteNotes),
                      ("Advance and cash", brief?.liquidityTokenGuidance), ("Draft annexure", brief?.agreementAnnexureDraft)]
        return groups.flatMap { group, items in
            (items ?? []).map { item in
                Entry(id: "\(group)-\(item.id)", title: "\(group): \(item.title)",
                      text: words([item.summary, words([item.status.rawValue, day(item.asOf), item.source]), item.url], "\n"))
            }
        }
    }

    private static func safeguards(_ plan: PlanData) -> [Entry] {
        guard let workspace = plan.decisionWorkspace else { return [] }
        let tokens = workspace.tokenOptions.map { option in
            Entry(id: "token-\(option.id)", title: words(["Advance option", option.title], ": "),
                  text: words([option.amount.map(HubFormat.fullRupees),
                               option.refundable.map { $0 ? "Stated refundable" : "Stated not refundable" },
                               option.refundTerms, option.status.rawValue]))
        }
        let protections = workspace.protections.map { protection in
            Entry(id: "protection-\(protection.id)", title: protection.kind.displayTitle,
                  text: words([protection.confirmed ? "Confirmed" : "Not confirmed", protection.evidence]))
        }
        return tokens + protections
    }

    private static func review(_ plan: PlanData) -> [Entry] {
        guard let review = plan.propertyReview else { return [] }
        var entries: [Entry] = []
        if !review.summary.isEmpty {
            entries.append(Entry(id: "summary", title: words(["Review", review.status], ": "),
                                 text: words([review.summary, review.scope], "\n")))
        }
        entries += review.comparables.map { item in
            Entry(id: "comparable-\(item.id)", title: item.title,
                  text: words([rupees("Asking", item.askingPrice), rupees("Sold at", item.soldPrice),
                               item.areaSqFt.map { "\($0.formatted()) sq ft" }, item.areaBasis, day(item.checkedAt), item.caveats,
                               item.sourceURL]))
        }
        let inputs = review.valuationInputs
        let cost = words([inputs.landAreaSqFt.map { "Land \($0.formatted()) sq ft" }, rupees("at", inputs.landRatePerSqFt),
                          inputs.buildingAreaSqFt.map { "Building \($0.formatted()) sq ft" }, rupees("at", inputs.replacementRatePerSqFt),
                          inputs.depreciationPercent.map { "less \($0.formatted())% for age" }, rupees("Furniture", inputs.furnitureResidual),
                          rupees("Total", inputs.totalScenario), inputs.sourceNote, day(inputs.asOf)])
        if !cost.isEmpty { entries.append(Entry(id: "cost", title: "Cost estimate, not a valuation", text: cost)) }
        return entries
    }

    private static func cases(_ plan: PlanData) -> [Entry] {
        (plan.decisionWorkspace?.scenarios ?? []).map { scenario in
            let funding = scenario.funding.map { row in
                words([row.title, row.amount.map(HubFormat.fullRupees), day(row.availableOn), row.note])
            }
            return Entry(id: scenario.id, title: scenario.title,
                         text: words([words([rupees("Price", scenario.inputs.price), rupees("Loan", scenario.inputs.requestedLoan),
                                             day(scenario.asOf)]), scenario.notes, words(funding, "\n")], "\n"))
        }
    }
}
