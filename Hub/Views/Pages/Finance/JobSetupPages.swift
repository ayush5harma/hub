import SwiftUI
import UIKit
import HubCore

// The pages behind the job page's Setup rows.

/// What the owner is paid now, what he is aiming for and what an offer would come to.
struct JobPayPage: View {
    @Environment(PlanStore.self) private var store
    let today: String
    @State private var sheet: JobSheet?

    var body: some View {
        let record = store.financeWorkspace.jobSwitch ?? JobSwitchWorkspace()
        let current = record.current
        HubCategoryPage("My pay and offers", area: .finance) {
            FinanceRowCard {
                FinanceInfoRow(title: "Target fixed pay",
                               subtitle: record.profile.minFixedAnnual.map { "A year, at least \(JobSwitchText.rupees($0))" } ?? "A year",
                               trailing: FinanceFigure.full(record.profile.targetFixedAnnual))
                    .accessibilityIdentifier("finance.jobSwitch.target")
                FinanceInfoRow(title: "Fixed pay now", subtitle: "A year", trailing: FinanceFigure.full(current?.fixedAnnual))
                    .accessibilityIdentifier("finance.jobSwitch.current.fixed")
                FinanceInfoRow(title: "In hand now", subtitle: "A month", trailing: FinanceFigure.full(current?.monthlyInHand))
                    .accessibilityIdentifier("finance.jobSwitch.current.inHand")
                if let payback = current.flatMap(JobSwitchText.payback) {
                    FinanceInfoRow(title: "If you leave early", subtitle: payback)
                        .accessibilityIdentifier("finance.jobSwitch.payback")
                }
            }
            if let source = current?.source {
                Text("Current pay from: \(source)")
                    .font(HubType.footnote)
                    .foregroundStyle(HubTheme.secondaryText)
                    .padding(.horizontal, HubTheme.Space.cardPadding)
            }
        } secondary: {
            HubRowGroup {
                HubListRow("Check an offer", subtitle: "Pay in hand and any payback", symbol: "indianrupeesign.circle",
                           area: .finance, identifier: "finance.jobSwitch.offer", tap: .action { sheet = .offer })
                HubListRow("Edit my pay now", subtitle: "Pay, notice period and payback", symbol: "briefcase",
                           area: .finance, identifier: "finance.jobSwitch.editPackage", tap: .action { sheet = .package })
            }
        }
        .columnsOnPadOnly()
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .offer: JobOfferSheet()
            default: JobPackageSheet(package: current, today: today)
            }
        }
    }
}

/// The Google Sheet: connecting it, its state, and what may be written to it.
struct JobSheetPage: View {
    var body: some View {
        HubCategoryPage("Shared sheet", area: .finance) {
            LedgerSection()
        }
        .refreshable { await Task { await LedgerModel.shared.sync() }.value }
    }
}

/// The search brief for an assistant outside Hub. It leaves by the clipboard, the share sheet or a link.
struct JobAssistantsPage: View {
    @Environment(PlanStore.self) private var store
    @Environment(\.openURL) private var openURL
    let today: String
    /// The last copy, said on the row that made it until the page is left.
    @State private var copied: (row: Errand, said: String)?
    private let ledger = LedgerModel.shared

    private enum Errand { case brief, recurring, lines, daily, morning }

    private static let duet = URL(string: "https://claude.ai/duet")!

    var body: some View {
        let record = store.financeWorkspace.jobSwitch ?? JobSwitchWorkspace()
        let sheet = store.data.ledger?.sheet
        HubCategoryPage("Other assistants", area: .finance) {
            HubPageSection("Search brief") {
                HubRowGroup {
                    HubListRow("Copy brief", subtitle: said(on: .brief) ?? "What to look for, never what you earn",
                               symbol: "doc.on.doc", area: .finance, identifier: "finance.jobSwitch.copyBrief",
                               tap: .action { copy(brief(record, recurring: false), on: .brief) })
                    HubListRow("Share brief", subtitle: "To any assistant app", symbol: "square.and.arrow.up", area: .finance,
                               identifier: "finance.jobSwitch.shareBrief", tap: .share(brief(record, recurring: false)))
                    HubListRow("Copy recurring brief", subtitle: said(on: .recurring) ?? "For an assistant that runs on a schedule",
                               symbol: "repeat", area: .finance, identifier: "finance.jobSwitch.copyRecurring",
                               tap: .action { copy(brief(record, recurring: true), on: .recurring) })
                    // For an assistant that cannot open the sheet: its answer is pasted through the sparkle.
                    if ledger.isConnected {
                        HubListRow("Copy brief without the sheet", subtitle: said(on: .lines) ?? "The answer is pasted back",
                                   symbol: "text.alignleft", area: .finance, identifier: "finance.jobSwitch.copyLines",
                                   tap: .action { copy(JobSearchBrief.text(profile: record.profile, current: record.current,
                                                                           today: today), on: .lines) })
                    }
                    HubListRow("Open Claude Duet", subtitle: "claude.ai, outside Hub", symbol: "arrow.up.right.square",
                               area: .finance, identifier: "finance.jobSwitch.openDuet", tap: .action { openURL(Self.duet) })
                }
            }
        } secondary: {
            if ledger.isConnected {
                HubPageSection("Daily check") {
                    HubRowGroup {
                        HubListRow("Copy daily check", subtitle: said(on: .daily) ?? "What is due, and new bills and dates",
                                   symbol: "checklist", area: .finance, identifier: "finance.jobSwitch.dailyCheck",
                                   tap: .action { copy(DailyCheckBrief.text(today: today, sheet: sheet, everyMorning: false), on: .daily) })
                        HubListRow("Copy every-morning check", subtitle: said(on: .morning) ?? "For an assistant that runs on a schedule",
                                   symbol: "sunrise", area: .finance, identifier: "finance.jobSwitch.morningCheck",
                                   tap: .action { copy(DailyCheckBrief.text(today: today, sheet: sheet, everyMorning: true), on: .morning) })
                    }
                }
            }
        }
        .columnsOnPadOnly()
    }

    /// With a ledger the assistant writes into the sheet; without one it answers with lines to paste back.
    private func brief(_ record: JobSwitchWorkspace, recurring: Bool) -> String {
        if ledger.isConnected {
            let text = recurring ? JobSearchBrief.ledgerRecurringText : JobSearchBrief.ledgerText
            return text(record.profile, record.current, today, store.data.ledger?.sheet)
        }
        let text = recurring ? JobSearchBrief.recurringText : JobSearchBrief.text
        return text(record.profile, record.current, today)
    }

    private func said(on row: Errand) -> String? { copied?.row == row ? copied?.said : nil }

    private func copy(_ text: String, on row: Errand) {
        UIPasteboard.general.string = text
        let said = "Copied. Paste it into your assistant."
        copied = (row, said)
        AccessibilityNotification.Announcement(said).post()
    }
}
