import SwiftUI
import HubCore

/// The papers Hub can read, one row each. A paper with no importer has no row: broker holdings
/// have none (a broker's reports feed the tax figures only).
enum HubPaper: String, CaseIterable, Identifiable {
    case cardStatement, bankStatement, loanStatement, taxPapers
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cardStatement: "Credit card statement"
        case .bankStatement: "Bank statement"
        case .loanStatement: "Loan account statement"
        case .taxPapers: "Tax papers"
        }
    }

    /// What the file is, the formats taken and where it lands.
    var detail: String {
        switch self {
        case .cardStatement: "The PDF your card's bank sends. Goes to Finance, Cards & rewards."
        case .bankStatement: "Excel (.xlsx), for money you hold for someone else. Goes to Finance, Held for others."
        case .loanStatement: "Excel (.xlsx) from your home loan lender. Goes to Home, Loan & draws."
        case .taxPapers:
            "Payslip, employer tax statement, annual tax statement or capital-gains report, as PDF or Excel. Goes to Finance, Tax this year."
        }
    }

    var symbol: String {
        switch self {
        case .cardStatement: "creditcard"
        case .bankStatement: "building.columns"
        case .loanStatement: "house"
        case .taxPapers: "percent"
        }
    }

    var area: HubTheme.Area { self == .loanStatement ? .home : .finance }

    /// A bank statement is read only against money recorded as held, so without any it has no row.
    static func offered(holdsMoney: Bool, areas: HubAreas = .current) -> [HubPaper] {
        allCases.filter { ($0 != .bankStatement || holdsMoney) && areas.shows($0.needs) }
    }

    /// The area a paper lands in; without it the row has nowhere to put what it reads.
    private var needs: HubArea {
        switch self {
        case .cardStatement: .cards
        case .bankStatement: .heldMoney
        case .loanStatement: .homeLoan
        case .taxPapers: .tax
        }
    }
}

/// "Add a paper": which paper do you have, and the importer for it.
struct HubAddPaperSheet: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var importingTax = false

    var body: some View {
        let held = store.financeWorkspace.heldMoney ?? []
        NavigationStack {
            ScrollView {
                HubPageColumn {
                    Text("Which paper do you have?")
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, HubTheme.Space.inner)
                        .accessibilityAddTraits(.isHeader)
                    HubRowGroup {
                        ForEach(HubPaper.offered(holdsMoney: !held.isEmpty)) { paper in
                            HubListRow(paper.title, subtitle: paper.detail, symbol: paper.symbol, area: paper.area,
                                       identifier: "addPaper.\(paper.rawValue)", tap: tap(paper, held: held))
                        }
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Add a paper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("addPaper.done")
                }
            }
            .sheet(isPresented: $importingTax) {
                TaxImportDestination(year: store.financeWorkspace.taxYear?.year ?? "",
                                     today: HealthEngine.dateString(Date()))
            }
        }
    }

    private func tap(_ paper: HubPaper, held: [HeldMoney]) -> HubTap {
        let today = HealthEngine.dateString(Date())
        switch paper {
        case .cardStatement: return .push { CardImportView() }
        case .bankStatement:
            if held.count == 1, let only = held.first { return .push { HeldMoneyPage(id: only.id, today: today) } }
            return .push { HeldMoneyListPage(today: today) }
        case .loanStatement: return .push { HubLoanPaperPage() }
        case .taxPapers: return .action { importingTax = true }
        }
    }
}

/// The loan statement's upload control, which otherwise sits far down Loan & draws.
private struct HubLoanPaperPage: View {
    @Environment(PlanStore.self) private var store

    var body: some View {
        ScrollView {
            HubPageColumn {
                if let loan = store.data.homeStatus?.loan {
                    HomeLoanStatementUpload(loan: loan)
                        .padding(.top, HubTheme.Space.inner)
                } else {
                    ContentUnavailableView("No loan yet", systemImage: "house",
                                           description: Text("Hub checks a statement against your loan sanction, and none is recorded."))
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Loan statement")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The area pages' top-right menu. Finance has one already and takes the button alone.
struct HubAddPaperButton: View {
    let identifier: String

    var body: some View {
        Button("Add a paper", systemImage: "doc.badge.plus") { HubRouter.shared.addingPaper = true }
            .accessibilityIdentifier(identifier)
    }
}

struct HubUpdateMenu: ToolbarContent {
    let area: HubTheme.Area

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Update") { HubAddPaperButton(identifier: "\(HubSection(area).rawValue).menu.addPaper") }
                .accessibilityIdentifier("\(HubSection(area).rawValue).menu")
        }
    }
}
