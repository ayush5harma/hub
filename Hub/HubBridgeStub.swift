#if DEBUG
import Foundation
import UIKit
import PDFKit
import Synchronization
import HubCore

// Test doubles for DEBUG builds only. Every name, number and amount below is invented; nothing is
// taken from a real statement. They match the bundled example cards (CardsExample.json): the
// fixture is a statement of the example "Airtel Axis" card ending 0001.

/// -HubCardsStubBridge: canned answers, with a short delay so the progress UI is exercised.
/// -HubCardsStubShortRows <n>: the first n statement extractions of this launch drop rows, so the
/// short-extraction warning and "Run extraction again" can be driven from a UI test.
/// -HubCardsStubCreditBalance: full extractions print both balances unsigned, as a statement in
/// credit does with "Cr" dropped, so the import reconciles only with signs corrected.
/// -HubRateStubChanged: the rate check finds a repo rate 0.25 higher, passed on by the lender;
/// without it the repo rate is the one the demo loan's rate already follows.
/// -HubRateStubDelay <seconds>: the rate check takes that long, so its progress row can be seen.
struct HubBridgeStub: HubBridging {
    var delay: Duration = .milliseconds(400)
    var shortExtractions = 0
    var creditBalance = false
    var rateChanged = false
    var rateDelay: Duration?
    /// -HubJobStub: this hub also searches for and reads jobs (JobSearchStub).
    var jobs = ProcessInfo.processInfo.arguments.contains("-HubJobStub")

    /// Statement extractions answered so far, across stub instances: the screens make a new client
    /// for every send, and "the first n" must span them.
    static let statementCalls = Mutex(0)

    func health() async throws -> HubBridgeHealth {
        HubBridgeHealth(ok: true, types: ["statement-extract", "terms-extract", "shopping-refresh", "assistant", "rate-check"]
                            + (jobs ? ["job-search", "job-parse"] : []),
                        defaultModel: "sonnet", running: 0, queued: 0)
    }

    func extractStatement(_ input: StatementJobInput,
                          progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> StatementExtraction {
        progress(HubJobProgress(status: "queued", done: 0, total: 1))
        try await Task.sleep(for: delay)
        progress(HubJobProgress(status: "running", done: 0, total: 1))
        try await Task.sleep(for: delay)
        progress(HubJobProgress(status: "done", done: 1, total: 1))
        let call = Self.statementCalls.withLock { calls in
            calls += 1
            return calls
        }
        if call <= shortExtractions { return StatementFixture.shortExtraction }
        return creditBalance ? StatementFixture.creditBalanceExtraction : StatementFixture.extraction
    }

    func extractTerms(_ input: TermsJobInput,
                      progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> TermsResult {
        progress(HubJobProgress(status: "running", done: 0, total: input.cards.count))
        try await Task.sleep(for: delay)
        let today = HealthEngine.dateString(Date())
        let cards = input.cards.map { card -> TermsCardResult in
            let sources = card.sources.map { TermsSourceResult(url: $0, title: "Synthetic source", fetchedVia: .direct, ok: card.cardKey == "axis-airtel") }
            guard card.cardKey == "axis-airtel", var proposed = card.current else {
                return TermsCardResult(cardKey: card.cardKey, status: .failed, checkedOn: today, sources: sources,
                                       notes: ["The stub hub could not read this source."])
            }
            // One changed cap, one stacking change and one new note, so the diff has something to show.
            if let i = proposed.earn.firstIndex(where: { $0.id == "partner-zomato-blinkit" }), !proposed.earn[i].caps.isEmpty {
                proposed.earn[i].caps[0].amountINR = 300
            }
            if let i = proposed.earn.firstIndex(where: { $0.id == "partner-district" }) { proposed.earn[i].stacks = true }
            proposed.notes.append("Stub refresh: a synthetic change for tests.")
            proposed.verifiedOn = today
            proposed.status = .verified
            return TermsCardResult(cardKey: card.cardKey, status: .verified, checkedOn: today, sources: sources, ruleSet: proposed)
        }
        progress(HubJobProgress(status: "done", done: input.cards.count, total: input.cards.count))
        return TermsResult(cards: cards)
    }

    /// A fictional answer built from the open plan's list: a lower price and a sale note on its
    /// first category's first option, and one new option, so the review has each kind of change.
    func refreshShopping(_ input: MoveInRefreshInput,
                         progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> MoveInRefreshResponse {
        progress(HubJobProgress(status: "running", done: 0, total: 1))
        try await Task.sleep(for: delay)
        progress(HubJobProgress(status: "done", done: 1, total: 1))
        let first = await MainActor.run { PlanStore.shared.data.moveIn?.groups.first }
        let existing = first?.items.first?.options.first
        let category = input.categories.first?.category ?? first?.category ?? "Stub category"
        var options: [MoveInRefreshResponse.Option] = [
            .init(name: "Stub Example Model", priceINR: 7_499, seller: "Example Appliances",
                  url: "https://example.com/stub-model", saleNote: "Stub sale: synthetic", verified: true)
        ]
        if let existing {
            options.insert(.init(name: existing.name, priceINR: (existing.priceINR ?? 10_000) - 500, seller: existing.seller,
                                 url: existing.url, saleNote: "Stub refresh: a synthetic sale note", verified: true), at: 0)
        }
        return MoveInRefreshResponse(checkedOn: HealthEngine.dateString(Date()),
                                     categories: [.init(category: category, options: options,
                                                        recommendation: "Stub recommendation: a synthetic pick for tests.")],
                                     notes: ["Stub hub: every figure here is invented."])
    }

    /// The demo loan's repo rate is 6% (its spread makes up the rest), so 6% is "unchanged". A change is dated a few
    /// days back, after the demo loan's sanction, as a lender's page would show one it has just made.
    func rateCheck(_ input: LoanRateCheckRequest) async throws -> LoanRateCheckResponse {
        try await Task.sleep(for: rateDelay ?? delay)
        let today = Date()
        func daysAgo(_ days: Int) -> String {
            HealthEngine.dateString(HealthEngine.calendar.date(byAdding: .day, value: -days, to: today) ?? today)
        }
        let repo = rateChanged ? 6.25 : 6
        return LoanRateCheckResponse(
            checkedOn: daysAgo(0),
            repo: .init(percent: repo, sourceUrl: input.sources.first, verified: true),
            benchmark: .init(name: input.benchmark, percent: repo + 3, effectiveFrom: daysAgo(rateChanged ? 5 : 40),
                             sourceUrl: input.sources.last, verified: true),
            sources: input.sources.map { .init(url: $0, fetched: true) })
    }

    /// A fictional Ask Hub answer. Home and Summary propose moving the first open to-do that has
    /// no linked reminder (so applying it never needs Reminders access) a week out; Finance
    /// proposes marking the oldest unpaid loan interest paid today. Other sections only answer.
    func assistant(_ input: HubAssistantRequest,
                   progress: @escaping @Sendable (HubJobProgress) -> Void) async throws -> HubAssistantReply {
        progress(HubJobProgress(status: "running", done: 0, total: 1))
        try await Task.sleep(for: delay)
        progress(HubJobProgress(status: "done", done: 1, total: 1))
        let plan = await MainActor.run { PlanStore.shared.data }
        let answer = "Stub answer for \(input.section.title): every figure here is invented."
        let weekOut = HubAssistantDigest.addingDays(7, to: input.today)
        if input.pasted != nil { return update(input, plan: plan) }
        switch input.section {
        case .home, .summary:
            guard input.actions.contains(.rescheduleTodo),
                  let task = plan.tasks.first(where: { $0.isOpen && ($0.reminderID ?? "").isEmpty && !$0.dueDate.isEmpty })
            else { return HubAssistantReply(answer: answer) }
            return HubAssistantReply(answer: answer, actions: [
                HubProposedAction(kind: HubActionKind.rescheduleTodo.rawValue, why: "Stub: you asked to move it.",
                                  due: weekOut, todoID: task.id)
            ])
        case .finance:
            guard input.actions.contains(.markInterestPaid),
                  let entry = plan.homeStatus?.loan?.account?.interest.filter({ !$0.isPaid }).min(by: { $0.appliedOn < $1.appliedOn })
            else { return HubAssistantReply(answer: answer) }
            return HubAssistantReply(answer: answer, actions: [
                HubProposedAction(kind: HubActionKind.markInterestPaid.rawValue, why: "Stub: the oldest unpaid month.",
                                  interestID: entry.id, paidOn: input.today)
            ])
        case .health, .moveIn:
            return HubAssistantReply(answer: answer)
        }
    }

    /// A canned "Update with AI" answer: the first coming to-do three days later, the second done today, and the
    /// first holding up by ₹22,500, each only where the page asks for that kind.
    private func update(_ input: HubAssistantRequest, plan: PlanData) -> HubAssistantReply {
        let coming = plan.financeWorkspace?.roadmap.map { RoadmapTodos.actions($0) }?
            .filter { $0.status.isOpen && $0.date >= input.today } ?? []
        var actions: [HubProposedAction] = []
        if let first = coming.first {
            actions.append(HubProposedAction(kind: HubActionKind.rescheduleRoadmapItem.rawValue, why: "Stub: the message moves it.",
                                             due: HubAssistantDigest.addingDays(3, to: first.date), itemID: first.id))
        }
        if coming.count > 1 {
            actions.append(HubProposedAction(kind: HubActionKind.completeRoadmapItem.rawValue, why: "Stub: the message says it is done.",
                                             itemID: coming[1].id, doneOn: input.today))
        }
        if let holding = plan.holdings.first {
            actions.append(HubProposedAction(kind: HubActionKind.setHoldingValue.rawValue, why: "Stub: the figure in the message.",
                                             asOf: input.today, holdingID: holding.id, valueINR: holding.value + 22_500))
        }
        // One account's balance, as a bank message gives it: the sheet must not tick it by itself.
        actions.append(HubProposedAction(kind: HubActionKind.setBankBalance.rawValue, why: "Stub: the balance in the message.",
                                         amountINR: 84_250, asOf: input.today))
        return HubAssistantReply(answer: "Stub answer: every figure here is invented.",
                                 actions: actions.filter { action in input.actions.contains { $0.rawValue == action.kind } })
    }
}

/// -HubCardsTestStatement: a synthetic, password-protected statement made in memory (never written
/// to disk), and the extraction the stub hub returns for it.
enum StatementFixture {
    static let password = "fixture"

    static let lines = [
        "EXAMPLE BANK CREDIT CARD STATEMENT",
        "Example Cardholder",
        "1 Sample Street, Example City 000000",
        "Card Number: 5555 XXXX XXXX 0001",
        "Statement Period: 12 Oct 2026 to 11 Nov 2026",
        "Statement Date: 12 Nov 2026    Payment Due Date: 02 Dec 2026",
        "Opening balance 5,000.00",
        "Date  Transaction Details  Amount (Rs)",
        "14 Oct 2026  AMAZON PAY INDIA  1,200.00 Dr",
        "20 Oct 2026  SWIGGY  450.00 Dr",
        "25 Oct 2026  AIRTEL THANKS APP  599.00 Dr",
        "02 Nov 2026  EXAMPLE GROCERY STORE  2,300.50 Dr",
        "05 Nov 2026  PAYMENT RECEIVED THANK YOU  5,000.00 Cr",
        "08 Nov 2026  SWIGGY REFUND  150.00 Cr",
        "Cashback credit Oct26-Base 1%:12",
        "Total amount due 4,399.50    Minimum amount due 220.00"
    ]

    @MainActor static func pdfData(password: String? = StatementFixture.password) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let plain = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let font = UIFont.systemFont(ofSize: 11)
            for (i, line) in lines.enumerated() {
                NSAttributedString(string: line, attributes: [.font: font]).draw(at: CGPoint(x: 48, y: 56 + CGFloat(i) * 20))
            }
        }
        guard let password, let document = PDFDocument(data: plain),
              let locked = document.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: password,
                                                                 PDFDocumentWriteOption.ownerPasswordOption: password + "-owner"])
        else { return plain }
        return locked
    }

    static let extraction = StatementExtraction(
        issuer: "Example Bank", product: "Example card", cardLast4: "0001", kind: .monthly,
        periodStart: "2026-10-12", periodEnd: "2026-11-11", statementDate: "2026-11-12", dueDate: "2026-12-02",
        totals: StatementExtractionTotals(openingBalance: 5_000, totalDue: 4_399.50, minimumDue: 220, purchases: 4_549.50, payments: 5_000),
        transactions: [
            StatementExtractionTransaction(date: "2026-10-14", description: "AMAZON PAY INDIA", amount: 1_200, channel: .online,
                                           merchantKey: "amazon", category: .shopping),
            StatementExtractionTransaction(date: "2026-10-20", description: "SWIGGY", amount: 450, channel: .online,
                                           merchantKey: "swiggy", category: .foodDelivery),
            StatementExtractionTransaction(date: "2026-10-25", description: "AIRTEL THANKS APP", amount: 599, channel: .online,
                                           merchantKey: "airtel", category: .telecom),
            StatementExtractionTransaction(date: "2026-11-02", description: "EXAMPLE GROCERY STORE", amount: 2_300.50, channel: .pos,
                                           category: .groceries),
            StatementExtractionTransaction(date: "2026-11-05", description: "PAYMENT RECEIVED THANK YOU", amount: 5_000,
                                           direction: .credit, kind: .payment),
            StatementExtractionTransaction(date: "2026-11-08", description: "SWIGGY REFUND", amount: 150, direction: .credit,
                                           kind: .refund, channel: .online, merchantKey: "swiggy", category: .foodDelivery)
        ],
        rewardLines: [CardRewardLine(kind: .cashback, label: "Cashback credit Oct26-Base 1%:12", amount: 12, unit: .inr)],
        notes: ["Synthetic statement for tests."])

    /// The statement prints six transaction dates under its table header.
    static let printedRows = 6

    /// The same rows from a card that was Rs 500 in credit: opening 500 Cr and total due 1,100.50 Cr,
    /// both extracted without their "Cr" (500 - 4,549.50 + 5,150 = 1,100.50 in credit).
    static var creditBalanceExtraction: StatementExtraction {
        var credit = extraction
        credit.totals.openingBalance = 500
        credit.totals.totalDue = 1_100.50
        credit.totals.minimumDue = 0
        return credit
    }

    /// The extraction with its last two rows dropped, as a model run that skipped a block would return.
    static var shortExtraction: StatementExtraction {
        var short = extraction
        short.transactions.removeLast(2)
        return short
    }
}
#endif
