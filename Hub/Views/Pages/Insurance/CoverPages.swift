import SwiftUI
import HubCore

/// Health cover: every cover that is not term life, and the advisor call.
struct HealthCoverPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editing: InsuranceCover?
    @State private var editingCall = false
    @State private var problem: String?

    var body: some View {
        let covers = store.insurance.healthCovers
        HubCategoryPage(HubCategory.healthCover.title, area: .health) {
            ForEach(covers) { CoverCard(cover: $0, area: .health, editing: $editing) }
            addRow(empty: covers.isEmpty)
        } secondary: {
            advisorCall
            HubAboutSection(howTo: HubPageHelp.lines(for: .healthCover), paragraphs: [InsuranceCompare.footnote])
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("insurance.health")
        .sheet(item: $editing) { CoverSheet(cover: $0, kinds: [.health, .accident, .other]) }
        .sheet(isPresented: $editingCall) { AdvisorCallSheet() }
        .alert("Could not save it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }

    private func addRow(empty: Bool) -> some View {
        HubRowGroup {
            HubListRow(empty ? "Add a health cover" : "Add a cover", subtitle: empty ? "What you have or mean to buy" : nil,
                       symbol: "plus", area: .health, identifier: "insurance.cover.add",
                       tap: .action { editing = InsuranceCover(id: PlanStore.newHomeID("cover")) })
        }
    }

    private var advisorCall: some View {
        HubPageSection("Advisor call") {
            HubRowGroup {
                if let call = store.insurance.advisorCall {
                    HubValueRow(title: call.line(today: HealthEngine.dateString(Date())),
                                subtitle: call.note.isEmpty ? nil : call.note)
                        .accessibilityIdentifier("insurance.call")
                    if !call.done {
                        HubListRow("Done", symbol: "checkmark.circle", area: .health, identifier: "insurance.call.done",
                                   tap: .action {
                                       do { try store.setAdvisorCallDone(true) } catch { problem = error.localizedDescription }
                                   })
                    }
                    HubListRow("Change", symbol: "pencil", area: .health, identifier: "insurance.call.edit",
                               tap: .action { editingCall = true })
                } else {
                    HubListRow("Note a call", subtitle: "Who with and when, so it shows with your to-dos", symbol: "phone",
                               area: .health, identifier: "insurance.call.add", tap: .action { editingCall = true })
                }
            }
        }
    }
}

/// Term cover: the life covers, each with its lien and the check against the home loan.
struct TermCoverPage: View {
    @Environment(PlanStore.self) private var store
    @State private var editing: InsuranceCover?

    var body: some View {
        let covers = store.insurance.termCovers
        HubCategoryPage(HubCategory.termCover.title, area: .home) {
            ForEach(covers) { CoverCard(cover: $0, area: .home, editing: $editing) }
            HubRowGroup {
                HubListRow(covers.isEmpty ? "Add term cover" : "Add a cover",
                           subtitle: covers.isEmpty ? "What you have or mean to buy" : nil, symbol: "plus", area: .home,
                           identifier: "insurance.cover.add",
                           tap: .action { editing = InsuranceCover(id: PlanStore.newHomeID("cover"), kind: .term) })
            }
        } secondary: {
            HubAboutSection(howTo: HubPageHelp.lines(for: .termCover), paragraphs: [InsuranceCompare.footnote])
        }
        .columnsOnPadOnly()
        .accessibilityIdentifier("insurance.term")
        .sheet(item: $editing) { CoverSheet(cover: $0, kinds: [.term]) }
    }
}

/// One cover's figures and what can be done with it.
private struct CoverCard: View {
    let cover: InsuranceCover
    let area: HubTheme.Area
    @Binding var editing: InsuranceCover?
    @Environment(PlanStore.self) private var store
    @State private var problem: String?

    var body: some View {
        let today = HealthEngine.dateString(Date())
        let quotes = store.insurance.quotes(for: cover.id).count
        HubPageSection(cover.displayTitle) {
            HubRowGroup {
                row("Status", cover.stateText(today: today), "status")
                row("Cover", cover.coverAmount.map(HubFormat.fullRupees) ?? "Not known", "amount")
                row("Premium a year", cover.yearlyPremium.map(HubFormat.fullRupees) ?? "Not known", "premium")
                if let product = cover.productName {
                    HubValueRow(title: "Insurer and plan", subtitle: product)
                        .accessibilityIdentifier("cover.\(cover.id).product")
                }
                if !cover.policyNote.isEmpty {
                    HubValueRow(title: "Note", subtitle: cover.policyNote)
                }
                if cover.kind.isTerm {
                    let check = LoanCoverCheck.of(coverAmount: cover.coverAmount, loan: store.data.homeStatus?.loan)
                    HubValueRow(title: cover.lienText).accessibilityIdentifier("cover.\(cover.id).lien")
                    HubValueRow(title: check.words(active: cover.status == .active), subtitle: check.basisText(today: today))
                        .accessibilityIdentifier("cover.\(cover.id).loanCheck")
                }
                HubListRow("Compare quotes", symbol: "rectangle.split.3x1", area: area,
                           value: quotes == 0 ? nil : String(quotes), identifier: "cover.\(cover.id).compare",
                           tap: .push { CompareQuotesPage(coverID: cover.id) })
                if cover.kind.isTerm && cover.assignmentStatus == .planned {
                    HubListRow("Mark the lien done", symbol: "checkmark.circle", area: area,
                               identifier: "cover.\(cover.id).lienDone", tap: .action {
                                   do { try store.setAssignment(cover: cover.id, .done) } catch {
                                       problem = error.localizedDescription
                                   }
                               })
                }
                HubListRow("Edit cover", symbol: "pencil", area: area, identifier: "cover.\(cover.id).edit",
                           tap: .action { editing = cover })
            }
        }
        .alert("Could not save it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        } message: {
            Text(problem ?? "")
        }
    }

    private func row(_ title: String, _ value: String, _ id: String) -> some View {
        HubValueRow(title: title, trailing: value).accessibilityIdentifier("cover.\(cover.id).\(id)")
    }
}
