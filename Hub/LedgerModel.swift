import Foundation
import Observation
import HubCore

/// Where the ledger's address and key are kept. Never the plan, which can be exported.
protocol LedgerSecrets: Sendable {
    func address() -> String?
    func key() -> String?
    func save(address: String) throws
    func save(key: String) throws
    func clear() throws
}

/// The app's own Keychain group, as the hub token is kept.
struct LedgerKeychain: LedgerSecrets {
    var keychain = HubKeychain.ledger
    func address() -> String? { try? keychain.read("url") }
    func key() -> String? { try? keychain.read("key") }
    func save(address: String) throws { try keychain.write(address, account: "url") }
    func save(key: String) throws { try keychain.write(key, account: "key") }
    func clear() throws {
        try keychain.delete("url")
        try keychain.delete("key")
    }
}

/// For launches on fictional data and for tests: nothing outlives the process.
final class LedgerMemorySecrets: LedgerSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    func address() -> String? { lock.withLock { values["url"] } }
    func key() -> String? { lock.withLock { values["key"] } }
    func save(address: String) throws { lock.withLock { values["url"] = address } }
    func save(key: String) throws { lock.withLock { values["key"] = key } }
    func clear() throws { lock.withLock { values = [:] } }
}

/// The connection to the shared sheet and the syncing of it. What is waiting to be sent lives in the plan
/// (LedgerState), so a failed or offline sync loses nothing.
@MainActor @Observable
final class LedgerModel {
    static let shared = LedgerModel.forThisLaunch()

    private(set) var isConnected = false
    private(set) var isBusy = false
    /// One line about the last failure; nil after a success.
    private(set) var problem: String?
    private(set) var needsReconnect = false
    /// Rows the script said the Snapshot tab holds, from the last sync of this launch that sent any.
    private(set) var snapshotWritten: Int?
    /// The last snapshot was not written because the sheet's script predates it.
    private(set) var scriptIsOld = false

    @ObservationIgnored private let store: PlanStore
    @ObservationIgnored private let cards: CardsStore
    @ObservationIgnored private let transport: any LedgerTransport
    @ObservationIgnored private let secrets: any LedgerSecrets
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var again = false
    /// Raised on every connect and disconnect, so an answer to an earlier connection is dropped.
    @ObservationIgnored private var connection = 0

    init(store: PlanStore, cards: CardsStore, transport: any LedgerTransport, secrets: any LedgerSecrets,
         debounce: Duration = .seconds(3), now: @escaping () -> Date = Date.init) {
        self.store = store; self.cards = cards; self.transport = transport; self.secrets = secrets
        self.debounce = debounce; self.now = now
        isConnected = secrets.key() != nil && secrets.address() != nil
    }

    /// A launch on fictional or throwaway data never touches the real ledger.
    private static func forThisLaunch() -> LedgerModel {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(LedgerStub.argument) {
            return LedgerModel(store: .shared, cards: .shared, transport: LedgerStub(), secrets: LedgerMemorySecrets(),
                               debounce: .milliseconds(300))
        }
        if DemoSeed.isActive || arguments.contains("-HubPlanEphemeral") {
            return LedgerModel(store: .shared, cards: .shared, transport: LedgerClient(), secrets: LedgerMemorySecrets())
        }
        #endif
        return LedgerModel(store: .shared, cards: .shared, transport: LedgerClient(), secrets: LedgerKeychain())
    }

    // MARK: Connecting

    /// Claims the sheet's key, then pings and syncs. The address is saved first: a Keychain that cannot be
    /// written must fail before the one-time claim, or the key would be lost and the sheet need resetting.
    func connect(to text: String) async {
        guard !isBusy else { return }
        guard let url = LedgerAddress.url(text) else { return fail(LedgerError.invalidAddress) }
        isBusy = true
        defer { isBusy = false }
        do {
            try secrets.save(address: url.absoluteString)
            guard let key = try await transport.send(.claim, to: url).key, !key.isEmpty else { throw LedgerError.unexpectedAnswer }
            try secrets.save(key: key)
            let reconnecting = isConnected
            connection += 1
            isConnected = true
            problem = nil
            needsReconnect = false
            forgetSnapshot()
            if !reconnecting { store.restartLedger() }
            _ = try await transport.send(.ping(key: key), to: url)
        } catch {
            fail(error)
            if !isConnected { try? secrets.clear() }
            return
        }
        await sync()
    }

    /// After the sheet forgot the key: claims again at the same address, keeping what is waiting to be sent.
    func reconnect() async {
        guard let address = secrets.address() else { return }
        await connect(to: address)
    }

    func disconnect() {
        do { try secrets.clear() } catch { return fail(error) }
        connection += 1
        waiting?.cancel()
        isConnected = false
        problem = nil
        needsReconnect = false
        lastAttempt = nil
        forgetSnapshot()
        store.endLedger()
    }

    /// After a restore changed what the Keychain holds: an answer still on its way belongs to the old data.
    func secretsChanged() {
        connection += 1
        waiting?.cancel()
        isConnected = secrets.key() != nil && secrets.address() != nil
        problem = nil
        needsReconnect = false
        lastAttempt = nil
        forgetSnapshot()
    }

    private func forgetSnapshot() {
        snapshotWritten = nil
        scriptIsOld = false
    }

    // MARK: Syncing

    /// For a page appearing or the app coming forward: at most once a minute.
    func syncIfDue() async {
        // The Keychain cannot be read while the phone is locked, which a launch in the background can meet.
        if !isConnected { isConnected = secrets.key() != nil && secrets.address() != nil }
        if let lastAttempt, now().timeIntervalSince(lastAttempt) < 60 { return }
        await sync()
    }

    /// After a change here: once the taps stop.
    func scheduleSync() {
        guard isConnected else { return }
        waiting?.cancel()
        waiting = Task { [debounce] in
            guard (try? await Task.sleep(for: debounce)) != nil else { return }
            // Its own task: a later change cancels the wait, never a request already out.
            Task { await self.sync() }
        }
    }

    func sync() async {
        guard isConnected else { return }
        guard !syncing else { return again = true }
        syncing = true
        isBusy = true
        defer { syncing = false; isBusy = false }
        repeat {
            again = false
            lastAttempt = now()
            let began = connection
            do {
                try await exchange(began)
                if began == connection { problem = nil; needsReconnect = false }
            } catch is CancellationError {
                return
            } catch {
                if began == connection { fail(error) }
                return
            }
        } while again
    }

    /// Pull, then push what the pull shows is missing or out of date. A lead is never sent whole before the
    /// sheet has been read, or a phone's "new" would overwrite what the sheet already says about it.
    private func exchange(_ began: Int) async throws {
        guard let url = secrets.address().flatMap(LedgerAddress.url), let key = secrets.key() else { throw LedgerError.invalidAddress }
        store.startLedger()
        let today = HealthEngine.dateString(now())
        var answer = try await transport.send(.sync(key: key, today: today, inboxHandled: store.data.ledger?.handled ?? []), to: url)
        try Self.complete(answer)
        guard began == connection, let state = store.data.ledger else { return }

        let prepared = LedgerMerge.prepare(store.jobLeads, state: state, answer: answer)
        store.updateLedger { $0 = prepared.state }
        // The plan as the screens see it, with what the pull brought, so a next step an assistant wrote is
        // in this agenda and snapshot, not the next.
        let shown = {
            var plan = self.store.data
            plan.tasks = self.store.linkedTasks.map(\.task)
            plan.financeWorkspace?.jobSwitch?.leads = LedgerMerge.apply(answer, to: self.store.jobLeads, state: prepared.state, at: today).leads
            return plan
        }
        let agenda = prepared.state.agenda {
            LedgerAgenda.items(plan: shown(),
                               cards: cards.workspace.settled(through: store.financeWorkspace.cardsSettledThrough),
                               today: today, includeAmounts: prepared.state.includeAmounts)
        }
        let snapshot = prepared.state.snapshot {
            LedgerSnapshot.rows(plan: shown(), cards: cards.workspace, today: today, areas: HubAreas.current)
        }
        if !prepared.send.isEmpty || agenda != nil || snapshot != nil {
            answer = try await transport.send(.sync(key: key, today: today, leads: prepared.send, agenda: agenda,
                                                    snapshot: snapshot), to: url)
            try Self.complete(answer)
            guard began == connection else { return }
        }
        guard store.applyLedger(answer, today: today, time: ISO8601DateFormatter().string(from: now())) else {
            throw LedgerError.refused("The sheet's rows could not be saved on this phone.")
        }
        if let agenda { store.updateLedger { $0.agendaSent(agenda) } }
        let written = answer.wrote?.snapshotRows
        if let snapshot { store.updateLedger { $0.snapshotSent(snapshot, written: written) } }
        scriptIsOld = store.data.ledger?.scriptIgnoredSnapshot(sent: snapshot, written: written) ?? false
        if snapshot != nil { snapshotWritten = written }
    }

    /// A sync answer has both lists; anything less is not this script's, and never a silent success.
    private static func complete(_ answer: LedgerAnswer) throws {
        guard answer.leads != nil, answer.inbox != nil else { throw LedgerError.unexpectedAnswer }
    }

    private func fail(_ error: any Error) {
        problem = error.localizedDescription
        if error as? LedgerError == .unauthorized { needsReconnect = true }
    }
}
