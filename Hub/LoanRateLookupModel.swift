import Foundation
import Observation
import HubCore

/// The one-tap loan rate lookup: one `rate-check` job and what it said, kept while the app runs. Shared, like
/// MoveInRefreshModel, so a lookup started on Summary is the one Loan & draws shows.
///
/// An unchanged rate stamps the check by itself; a new one is saved only by `apply`, the owner's tap.
@MainActor @Observable
final class LoanRateLookupModel {
    static let shared = LoanRateLookupModel()
    /// The demo's last automatic day: saved, one UI test's lookup would stop the next one's.
    private static var demoDay: String?

    /// What the lookup asks of the world; tests replace every part.
    struct Dependencies {
        /// A client when the hub is set up, healthy and runs `rate-check`; else nil.
        var hub: @MainActor () async -> (any HubBridging)?
        /// The day (YYYY-MM-DD) a lookup last started by itself.
        var lastAutomatic: @MainActor () -> String?
        var recordAutomatic: @MainActor (String) -> Void
        var automaticAllowed: @MainActor () -> Bool

        static var live: Dependencies {
            let key = "hub.loanRate.lastAutomaticLookup"
            return Dependencies(
                hub: {
                    guard HubBridgeSettings.isConfigured, let client = try? HubBridgeSettings.makeClient() else { return nil }
                    return await HubAIRouter.hubRuns("rate-check", bridge: client) ? client : nil
                },
                lastAutomatic: { DemoSeed.isActive ? LoanRateLookupModel.demoDay : UserDefaults.standard.string(forKey: key) },
                recordAutomatic: { day in
                    if DemoSeed.isActive { LoanRateLookupModel.demoDay = day } else { UserDefaults.standard.set(day, forKey: key) }
                },
                // As for move-in research: the fictional demo looks nothing up by itself unless the stub hub is on.
                automaticAllowed: { !DemoSeed.isActive || ProcessInfo.processInfo.arguments.contains("-HubCardsStubBridge") })
        }
    }

    /// The last lookup: what was asked, on which day, and the answer or why there is none.
    private struct Lookup {
        let request: LoanRateCheckRequest
        let day: String
        var response: LoanRateCheckResponse?
        var failure: String?
        /// The rate "Update rate" recorded from this answer.
        var appliedRate: Double?
    }

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var task: Task<Void, Never>?
    private var last: Lookup?
    private(set) var running = false
    /// nil until the hub has been asked whether it runs rate checks.
    private(set) var hubAvailable: Bool?

    init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
    }

    func refreshAvailability() async {
        hubAvailable = await dependencies.hub() != nil
    }

    /// Looks the rate up, unless a lookup is running or the loan says nothing about how its rate is set.
    /// The task is the model's own, so leaving the screen does not cancel the job.
    func start(store: PlanStore, today: String) {
        guard !running, let loan = store.data.homeStatus?.loan, let request = LoanRateCheckRequest(loan: loan) else { return }
        running = true
        last = nil
        task = Task {
            defer { running = false }
            var lookup = Lookup(request: request, day: today)
            if let bridge = await dependencies.hub() {
                do {
                    lookup.response = try await bridge.rateCheck(request)
                } catch {
                    // Nothing here resumes a rate check, so one past its deadline is not left on the hub.
                    if case HubBridgeError.stillRunning(let jobId, _) = error { await bridge.discardJob(jobId) }
                    lookup.failure = error.localizedDescription
                }
            } else {
                lookup.failure = "Your Hub cannot look the rate up right now. Check Hub connection in Settings."
            }
            last = lookup
            stampIfUnchanged(lookup, store: store)
        }
    }

    /// When the loan page appears: asks the hub what it can do, and looks the rate up by itself when a check is
    /// due, at most once a day. A day with no hub is not used up.
    func appeared(store: PlanStore, today: String) async {
        await refreshAvailability()
        guard hubAvailable == true, dependencies.automaticAllowed(), dependencies.lastAutomatic() != today,
              let loan = store.data.homeStatus?.loan, loan.rateCheckIsDue(asOf: today),
              LoanRateCheckRequest(loan: loan) != nil, !running, lookup(for: loan, today: today) == nil else { return }
        dependencies.recordAutomatic(today)
        start(store: store, today: today)
    }

    /// Records the new rate the last answer found, through the same edit as a rate typed by hand.
    func apply(store: PlanStore, today: String) {
        guard let loan = store.data.homeStatus?.loan,
              case .changed(let rate, let from, _, _, let note) = finding(for: loan, today: today) else { return }
        store.recordLoanRate(effectiveFrom: from, annualRate: rate, note: note, checkedOn: today)
        if store.data.homeStatus?.loan?.latestRate == rate { last?.appliedRate = rate }
    }

    /// What today's answer means for the loan as it is now, so a rate recorded since (by hand, or by `apply`)
    /// is not offered again.
    func finding(for loan: HomeLoanStatus, today: String) -> LoanRateFinding? {
        lookup(for: loan, today: today)?.response.map { LoanRateFinding.evaluate(loan: loan, result: $0, today: today) }
    }

    func failure(for loan: HomeLoanStatus, today: String) -> String? { lookup(for: loan, today: today)?.failure }

    func appliedRate(for loan: HomeLoanStatus, today: String) -> Double? { lookup(for: loan, today: today)?.appliedRate }

    /// The pages behind today's answer.
    func links(for loan: HomeLoanStatus, today: String) -> [URL] { lookup(for: loan, today: today)?.response?.links ?? [] }

    /// Waits until nothing is running; tests only.
    func waitUntilIdle() async { await task?.value }

    private func lookup(for loan: HomeLoanStatus, today: String) -> Lookup? {
        guard let last, last.day == today, last.request == LoanRateCheckRequest(loan: loan) else { return nil }
        return last
    }

    private func stampIfUnchanged(_ lookup: Lookup, store: PlanStore) {
        guard let loan = store.data.homeStatus?.loan, case .unchanged? = finding(for: loan, today: lookup.day) else { return }
        store.markLoanRateChecked(on: lookup.day)
    }
}
