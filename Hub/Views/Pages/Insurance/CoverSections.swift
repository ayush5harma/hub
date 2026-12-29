import SwiftUI
import HubCore

/// The Health area's "Health cover": health, accident and other covers, each opening its comparison,
/// and the advisor call.
struct HealthCoverSection: View {
    @Environment(PlanStore.self) private var store
    @State private var adding: InsuranceCover?

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let covers = store.insurance.healthCovers
        HubPageSection("Health cover", action: "Show All", hint: "Opens health cover", identifier: "health.cover.showAll",
                       tap: .category(.healthCover)) {
            HubRowGroup {
                ForEach(covers) { cover in
                    let quotes = store.insurance.quotes(for: cover.id).count
                    HubListRow(cover.displayTitle, subtitle: cover.listLine(quotes: quotes, today: today), symbol: "cross.case",
                               area: .health, value: cover.coverAmount.map(HubFormat.compactRupees),
                               warns: cover.isPressing(today: today), hint: "Compares quotes for this cover",
                               identifier: "health.cover.\(cover.id)", tap: .push { CompareQuotesPage(coverID: cover.id) })
                }
                if covers.isEmpty {
                    HubListRow("Add a health cover", subtitle: "What you have or mean to buy, and quotes to compare",
                               symbol: "plus", area: .health, identifier: "health.cover.add",
                               tap: .action { adding = InsuranceCover(id: PlanStore.newHomeID("cover")) })
                }
                if let call = store.insurance.advisorCall {
                    HubListRow("Advisor call", subtitle: call.line(today: today), symbol: "phone", area: .health,
                               identifier: "health.cover.call", tap: .category(.healthCover))
                }
            }
        }
        .sheet(item: $adding) { CoverSheet(cover: $0, kinds: [.health, .accident, .other]) }
    }
}

/// The Home area's "Term cover for the loan": whether each cover is assigned to the lender, and
/// whether it would clear the loan.
struct TermCoverSection: View {
    @Environment(PlanStore.self) private var store
    @State private var adding: InsuranceCover?

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let covers = store.insurance.termCovers
        HubPageSection("Term cover for the loan", action: "Show All", hint: "Opens term cover",
                       identifier: "home.term.showAll", tap: .category(.termCover)) {
            HubRowGroup {
                ForEach(covers) { cover in
                    let check = LoanCoverCheck.of(coverAmount: cover.coverAmount, loan: store.data.homeStatus?.loan)
                    HubListRow(cover.displayTitle, subtitle: cover.termLine(check), symbol: "shield.lefthalf.filled", area: .home,
                               value: cover.coverAmount.map(HubFormat.compactRupees),
                               warns: cover.needsAttention(check, today: today),
                               hint: "Compares quotes for this cover", identifier: "home.term.\(cover.id)",
                               tap: .push { CompareQuotesPage(coverID: cover.id) })
                }
                if covers.isEmpty {
                    HubListRow("Add term cover", subtitle: "Life cover that could clear the loan", symbol: "plus", area: .home,
                               identifier: "home.term.add",
                               tap: .action { adding = InsuranceCover(id: PlanStore.newHomeID("cover"), kind: .term) })
                }
            }
        }
        .sheet(item: $adding) { CoverSheet(cover: $0, kinds: [.term]) }
    }
}
