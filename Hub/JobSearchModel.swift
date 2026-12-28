import Foundation
import Observation
import HubCore

/// What was read from a pasted message, waiting for the owner to tick and add.
struct JobReading: Equatable {
    var found: [JobLead]
    var incomplete: [JobIncompleteLead] = []
    /// Found postings that are already in the list, or twice in the message.
    var alreadyKept = 0
    /// Set when the hub did not read it: why the simpler reader on this phone did.
    var simpler: String?
}

/// Looks for jobs through the owner's hub and has it read pasted messages. Shared, so a search started by
/// opening the page carries on when the page is left.
@MainActor @Observable
final class JobSearchModel {
    static let shared = JobSearchModel()

    enum State: Equatable {
        /// `switchedOff` is a hub that has no job sites configured.
        case idle, searching, notSetUp, tooOld, switchedOff
        case failed(String)
    }

    private(set) var state = State.idle

    @ObservationIgnored private let store: PlanStore
    @ObservationIgnored private let hub: @MainActor () throws -> (any JobHubbing)?
    /// The leads changed and the shared sheet is owed them.
    @ObservationIgnored private let changed: @MainActor () -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var failedAt: Date?

    init(store: PlanStore = .shared, hub: (@MainActor () throws -> (any JobHubbing)?)? = nil,
         changed: (@MainActor () -> Void)? = nil, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.hub = hub ?? Self.savedHub
        self.changed = changed ?? { LedgerModel.shared.scheduleSync() }
        self.now = now
    }

    private static func savedHub() throws -> (any JobHubbing)? {
        guard HubBridgeSettings.isConfigured else { return nil }
        return try HubBridgeSettings.makeClient() as? any JobHubbing
    }

    private var record: JobSwitchWorkspace? { store.financeWorkspace.jobSwitch }
    private var today: String { HealthEngine.dateString(now()) }

    /// For the page opening: at most one answered search in 12 hours, and after a failure not again for
    /// ten minutes unless asked.
    func searchIfDue() async {
        // As the rate check does: fictional data never goes to the owner's real hub by itself.
        guard !DemoSeed.isActive || ProcessInfo.processInfo.arguments.contains("-HubCardsStubBridge") else { return }
        guard let record, JobSearchSchedule.isDue(record.lastSearch, now: now()) else { return }
        if let failedAt, now().timeIntervalSince(failedAt) < 600 { return }
        await search()
    }

    func search() async {
        guard state != .searching, let record, let request = JobSearchRequest(record: record, today: today) else { return }
        state = .searching
        do {
            guard let client = try hub() else { return state = .notSetUp }
            guard try await client.health().types?.contains("job-search") == true else { return state = .tooOld }
            let answer = try await client.jobSearch(request)
            // Not a search, so the list and the time of the last one stay.
            guard !answer.pagesRead.isEmpty else {
                return fail((["No job site could be read."] + answer.remarks.prefix(1)).joined(separator: " "))
            }
            guard store.recordJobSearch(answer.leads, remarks: answer.remarks,
                                        at: ISO8601DateFormatter().string(from: now()), today: today) != nil else {
                return fail("What it found could not be saved on this \(HubDevice.phone).")
            }
            state = .idle
            failedAt = nil
            changed()
        } catch is CancellationError {
            state = .idle
        } catch HubBridgeError.rejected(let why) where why.contains("jobs are off") {
            state = .switchedOff
            failedAt = now()
        } catch HubBridgeError.server(503) {
            fail("The hub is starting or stopping. Try again in a minute.")
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ why: String) {
        state = .failed(why)
        failedAt = now()
    }

    /// Nil when the reading was cancelled. Whatever stops the hub, the phone's own reader still gets a go.
    func read(_ text: String) async -> JobReading? {
        let record = record ?? JobSwitchWorkspace()
        guard let request = JobParseRequest(text: text, record: record, today: today) else { return nil }
        let why: String
        do {
            if let client = try hub() {
                if try await client.health().types?.contains("job-parse") == true {
                    let answer = try await client.jobParse(request)
                    let found = record.newLeads(from: answer.leads, today: today)
                    return JobReading(found: found, incomplete: answer.incomplete, alreadyKept: answer.leads.count - found.count)
                }
                why = "Your hub cannot read jobs yet."
            } else {
                why = "No hub is set up."
            }
        } catch is CancellationError {
            return nil
        } catch {
            why = error.localizedDescription
        }
        let own = JobLeadParser.parse(text, existing: record.leads, today: today)
        return JobReading(found: own.added, simpler: why + " The simpler reader on this \(HubDevice.phone) was used: it reads only LEAD lines.")
    }

    /// Files the ticked leads, with the unlinked ones that have been given a link.
    func add(_ found: [JobLead], completed: [JobFoundLead]) -> Bool {
        guard var record else { return false }
        // The sheet may have brought one of these in while the list was being looked at.
        let kept = Set(record.leads.compactMap { JobLink.key($0.link) })
        let fresh = found.filter { !kept.contains(JobLink.key($0.link) ?? "") }
        record.leads += fresh
        let leads = fresh + record.newLeads(from: completed, today: today)
        guard leads.isEmpty || store.addJobLeads(leads, today: today) else { return false }
        changed()
        return true
    }
}
