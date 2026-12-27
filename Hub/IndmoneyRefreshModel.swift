import HubCore
import Foundation
import Observation

/// The state of one "Refresh from INDmoney" sheet, and the lines it says. It holds figures only, never
/// anything that signs in, and nothing is saved.
@MainActor @Observable
final class IndmoneyRefreshModel {
    typealias Run = @MainActor (@escaping @Sendable (IndmoneyRefresh.Phase) async -> Void) async -> IndmoneyRefresh.Outcome

    enum State: Equatable {
        case ready
        case working(IndmoneyRefresh.Phase)
        case finished(IndmoneyRefresh.Outcome)
    }

    private(set) var state = State.ready
    /// The owner asked to stop and the access is still being removed.
    private(set) var isStopping = false
    /// yyyy-MM-dd of the read.
    private(set) var readOn = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let run: Run
    @ObservationIgnored private let today: () -> String

    init(today: @escaping () -> String = { HealthEngine.dateString(Date()) },
         run: @escaping Run = { await IndmoneyRefreshService().refresh(progress: $0) }) {
        self.today = today
        self.run = run
    }

    var isWorking: Bool {
        if case .working = state { true } else { false }
    }

    func start() {
        guard !isWorking else { return }
        isStopping = false
        state = .working(.signingIn)
        // Holds the model until the run ends, so closing the sheet cannot drop it before access is removed.
        task = Task {
            let outcome = await run { phase in await self.show(phase) }
            readOn = today()
            isStopping = false
            // Closing the sign-in page is a change of mind, not a result.
            if outcome.access == .notGranted, outcome.holdings == .failure(.cancelled) {
                state = .ready
            } else {
                state = .finished(outcome)
            }
        }
    }

    func stop() {
        guard isWorking else { return }
        isStopping = true
        task?.cancel()
    }

    /// For tests: returns when the current run has ended.
    func wait() async { await task?.value }

    private func show(_ phase: IndmoneyRefresh.Phase) {
        if isWorking { state = .working(phase) }
    }

    var progressLine: String {
        switch state {
        case .working(.signingIn): "Signing in"
        case .working(.reading): "Reading holdings"
        case .working(.removingAccess): "Removing access"
        case .ready, .finished: ""
        }
    }

    private var outcome: IndmoneyRefresh.Outcome? {
        if case .finished(let outcome) = state { outcome } else { nil }
    }

    var holdings: IndmoneyHoldings? {
        if case .success(let holdings) = outcome?.holdings { holdings } else { nil }
    }

    var failureLine: String? {
        if case .failure(let error) = outcome?.holdings { error.errorDescription } else { nil }
    }

    var accessLine: String? {
        switch outcome?.access {
        case .removed: "Access removed. Hub can no longer read your INDmoney."
        case .notRemoved: "Access was not removed. In INDmoney's settings, remove the connection named Hub."
        case .unknown: "Hub may still have access. In INDmoney's settings, remove any connection named Hub."
        case .notGranted: "Hub was not given access."
        case nil: nil
        }
    }

    /// The owner has something to do in INDmoney.
    var accessNeedsOwner: Bool { outcome?.access == .notRemoved || outcome?.access == .unknown }

    /// The kinds with something to say; one with nothing held is left out.
    var totals: [IndmoneyClass] {
        holdings?.classes.filter { !$0.readable || !$0.rows.isEmpty || $0.unreadRows > 0 || ($0.totalINR ?? 0) > 0 } ?? []
    }

    /// nil when there is no figure to hand on.
    var digest: String? {
        guard let holdings, !holdings.rows.isEmpty || holdings.classes.contains(where: { ($0.totalINR ?? 0) > 0 }) else { return nil }
        return holdings.digest(asOf: readOn)
    }
}
