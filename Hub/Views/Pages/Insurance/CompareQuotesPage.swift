import SwiftUI
import HubCore

/// Two to four quotes for one cover, fact by fact. It marks the lowest premium and the largest cover
/// and says what to read twice and what is unknown; it gives no score and picks nothing.
struct CompareQuotesPage: View {
    let coverID: String

    @Environment(PlanStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editing: InsuranceQuote?
    @State private var editingCover: InsuranceCover?
    /// The quote whose "Choose this one" is asking what to do with the cover.
    @State private var choosing: String?
    @State private var problem: String?
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 148

    var body: some View {
        let cover = store.insurance.cover(coverID)
        HubCategoryPage("Compare quotes", area: cover?.kind.isTerm == true ? .home : .health, level: .inner) {
            if let cover {
                content(cover)
            } else {
                ContentUnavailableView("Cover removed", systemImage: "shield.slash",
                                       description: Text("This cover is no longer in your plan."))
            }
        } secondary: {
            HubAboutSection(paragraphs: [InsuranceCompare.footnote, InsuranceCompare.noScoreNote])
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("insurance.compare")
        .sheet(item: $editing) { QuoteSheet(quote: $0, kind: cover?.kind ?? .health) }
        .sheet(item: $editingCover) { cover in
            CoverSheet(cover: cover, kinds: cover.kind.isTerm ? [.term] : [.health, .accident, .other])
        }
        .alert("Could not save it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }

    @ViewBuilder private func content(_ cover: InsuranceCover) -> some View {
        let quotes = store.insurance.quotes(for: cover.id)
        HubRowGroup {
            HubValueRow(title: cover.displayTitle, subtitle: cover.stateText(today: HealthEngine.dateString(Date())),
                        trailing: cover.coverAmount.map(HubFormat.compactRupees))
                .accessibilityIdentifier("insurance.compare.cover")
            HubListRow("Edit cover", symbol: "pencil", identifier: "insurance.compare.editCover",
                       tap: .action { editingCover = cover })
        }
        .padding(.top, HubTheme.Space.inner)
        if quotes.count == 1 {
            Text("Add one more quote to compare.")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
        }
        if !quotes.isEmpty {
            // Side by side needs room for words in each column; at accessibility sizes each quote is a card.
            if dynamicTypeSize.isAccessibilitySize {
                ForEach(Array(quotes.enumerated()), id: \.element.id) { index, quote in
                    card(quote, number: index + 1, among: quotes, kind: cover.kind)
                }
            } else {
                table(quotes, kind: cover.kind)
            }
        }
        if store.insurance.canAddQuote(for: cover.id) {
            HubRowGroup {
                HubListRow("Add a quote", subtitle: "What the insurer, a brochure or an advisor says", symbol: "plus",
                           identifier: "insurance.quote.add",
                           tap: .action { editing = InsuranceQuote(id: PlanStore.newHomeID("quote"), coverID: cover.id) })
            }
        } else {
            Text("Four quotes is the most side by side. Delete one to add another.")
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
        }
    }

    private func table(_ quotes: [InsuranceQuote], kind: CoverKind) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(quotes.enumerated()), id: \.element.id) { index, quote in
                        header(quote, number: index + 1).frame(width: columnWidth, alignment: .leading)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(InsuranceFact.facts(for: kind)) { fact in
                    GridRow {
                        label(fact.title).gridCellColumns(quotes.count)
                    }
                    GridRow {
                        ForEach(Array(quotes.enumerated()), id: \.element.id) { index, quote in
                            value(fact, quote, number: index + 1, among: quotes)
                                .frame(width: columnWidth, alignment: .leading)
                        }
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                if InsuranceCompare.hasChecks(quotes, kind: kind) {
                    GridRow {
                        label("To check").gridCellColumns(quotes.count)
                    }
                    GridRow {
                        ForEach(quotes) { quote in
                            check(quote, kind: kind).frame(width: columnWidth, alignment: .leading)
                        }
                    }
                }
                GridRow {
                    ForEach(quotes) { quote in
                        actions(quote).frame(width: columnWidth, alignment: .leading)
                    }
                }
            }
            .padding(HubTheme.Space.cardPadding)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: HubTheme.cardShape)
        .clipShape(HubTheme.cardShape)
        .accessibilityIdentifier("insurance.compare.table")
    }

    private func card(_ quote: InsuranceQuote, number: Int, among quotes: [InsuranceQuote], kind: CoverKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(quote, number: number)
            ForEach(InsuranceFact.facts(for: kind)) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    label(fact.title).accessibilityHidden(true)
                    value(fact, quote, number: number, among: quotes)
                }
            }
            if InsuranceCompare.hasChecks([quote], kind: kind) {
                label("To check")
                check(quote, kind: kind)
            }
            actions(quote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubCardSurface()
    }

    private func header(_ quote: InsuranceQuote, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(InsuranceCompare.name(quote, number: number))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if quote.chosen {
                Label("Chosen", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold))
            }
            let from = [quote.source.isEmpty ? nil : quote.source,
                        quote.asOf.isEmpty ? nil : "as of \(HubFormat.date(quote.asOf))"].compactMap { $0 }
            Text(from.isEmpty ? "Source not noted" : from.joined(separator: ", "))
                .font(HubType.supporting)
                .foregroundStyle(HubTheme.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(HubType.supporting)
            .foregroundStyle(HubTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
    }

    private func value(_ fact: InsuranceFact, _ quote: InsuranceQuote, number: Int,
                       among quotes: [InsuranceQuote]) -> some View {
        let value = fact.value(of: quote)
        let mark = InsuranceCompare.mark(fact, quote, among: quotes)
        return VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "Not known")
                .font(.body.monospacedDigit())
                .foregroundStyle(value == nil ? AnyShapeStyle(HubTheme.secondaryText) : AnyShapeStyle(.primary))
            if let mark {
                Text(mark).font(.caption.weight(.semibold))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(InsuranceCompare.spoken(fact, quote, number: number, among: quotes))
        .accessibilityIdentifier("quote.\(quote.id).\(fact.rawValue)")
    }

    private func check(_ quote: InsuranceQuote, kind: CoverKind) -> some View {
        let warnings = InsuranceCompare.warnings(quote, kind: kind)
        let missing = InsuranceCompare.missingLine(quote, kind: kind)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(warnings, id: \.self) { HubVerdictLine(text: $0, tone: .caution) }
            if let missing {
                Text(missing).foregroundStyle(HubTheme.secondaryText)
            }
            if let clear = InsuranceCompare.clearLine(quote, kind: kind) {
                Text(clear)
            }
        }
        .font(HubType.supporting)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quote.\(quote.id).check")
    }

    private func actions(_ quote: InsuranceQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if quote.chosen { save { $0.choose(quote: quote.id, false) } } else { choosing = quote.id }
            } label: {
                Text(quote.chosen ? "Undo choice" : "Choose this one").frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("quote.\(quote.id).choose")
            .confirmationDialog("Use this quote for the cover too?",
                                isPresented: Binding(get: { choosing == quote.id }, set: { if !$0 { choosing = nil } }),
                                titleVisibility: .visible) {
                Button("Fill the cover from it") {
                    save { $0.choose(quote: quote.id); $0.fillCover(from: quote.id) }
                }
                .accessibilityIdentifier("insurance.choose.fill")
                Button("Only mark it chosen") { save { $0.choose(quote: quote.id) } }
                    .accessibilityIdentifier("insurance.choose.only")
            } message: {
                Text("Filling gives the cover this insurer, plan, amount and premium. Its status stays as it is.")
            }
            Button { editing = quote } label: { Text("Edit").frame(maxWidth: .infinity, minHeight: 30) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("quote.\(quote.id).edit")
        }
        .padding(.top, 6)
    }

    private func save(_ edit: (inout InsurancePlan) -> Void) {
        do { try store.editInsurance(edit) } catch { problem = error.localizedDescription }
    }
}
