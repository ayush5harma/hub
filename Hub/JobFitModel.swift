import Foundation
import Observation
import HubCore

/// Has the owner's hub rate jobs against the résumé on the phone, one request at a time. Shared, so a request
/// started by opening the page carries on when the page is left.
@MainActor @Observable
final class JobFitModel {
    static let shared = JobFitModel()

    enum State: Equatable {
        case idle
        /// How many jobs are still on the way; `new` ones were not asked for by name.
        case rating(Int, new: Bool)
        case failed(String)
    }

    private(set) var state = State.idle
    /// Jobs being asked about, or waiting their turn because the owner asked.
    private(set) var pending: Set<String> = []
    /// Jobs the owner asked about that came back without a rating.
    private(set) var unanswered: Set<String> = []
    /// The stamp of the résumé on the phone; nil when there is none.
    private(set) var resumeStamp: String?

    @ObservationIgnored private let store: PlanStore
    @ObservationIgnored private let hub: @MainActor () throws -> (any JobFitHubbing)?
    @ObservationIgnored private let resume: @MainActor () -> String?
    @ObservationIgnored private let now: () -> Date
    /// Asked for by the owner and not sent yet; they go before anything else.
    @ObservationIgnored private var queue: [String] = []
    /// What a failed request of the owner's still owes "Try again".
    @ObservationIgnored private var owed: [String] = []
    /// One opening of the page, with what it has had answered and how many it has sent by itself.
    @ObservationIgnored private var visit: UUID?
    @ObservationIgnored private var tried: Set<String> = []
    @ObservationIgnored private var sent = 0
    @ObservationIgnored private var failedAt: Date?
    @ObservationIgnored private var running = false

    init(store: PlanStore = .shared, hub: (@MainActor () throws -> (any JobFitHubbing)?)? = nil,
         resume: (@MainActor () -> String?)? = nil, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.hub = hub ?? Self.savedHub
        self.resume = resume ?? Self.savedResume
        self.now = now
        resumeStamp = self.resume().map(JobFitStamp.of)
    }

    private static func savedHub() throws -> (any JobFitHubbing)? {
        #if DEBUG
        if JobFitStub.isAsked { return JobFitStub() }
        #endif
        guard HubBridgeSettings.isConfigured else { return nil }
        return try HubBridgeSettings.makeClient() as? any JobFitHubbing
    }

    private static func savedResume() -> String? {
        #if DEBUG
        JobFitStub.prepareResume
        #endif
        return ResumeFiles.currentTex()
    }

    /// The résumé may have been added or changed since the page was last looked at.
    func readResume() { resumeStamp = resume().map(JobFitStamp.of) }

    /// For the page opening, and again when jobs are added to it: rates the open jobs that have no rating.
    func rateDue(visit: UUID) async {
        if visit != self.visit {
            self.visit = visit
            tried = []
            sent = 0
        }
        readResume()
        await run()
    }

    /// "Rate again" and "Rate all again": the owner's own ask, so there is no cap and no wait after a failure.
    func rate(_ ids: [String]) async {
        readResume()
        unanswered.subtract(ids)
        for id in ids where !pending.contains(id) {
            queue.append(id)
            pending.insert(id)
        }
        await run()
    }

    /// The owner's ask too, so requests that failed no longer count against the visit's cap: three of them
    /// would otherwise leave the button doing nothing.
    func retry() async {
        failedAt = nil
        sent = 0
        state = .idle
        let ids = owed
        owed = []
        if ids.isEmpty { await run() } else { await rate(ids) }
    }

    private func run() async {
        guard !running else { return }
        running = true
        defer {
            running = false
            if case .rating = state { state = .idle }
        }
        var client: (any JobFitHubbing)?
        while true {
            let asked = !queue.isEmpty
            if !asked {
                // As the job search does: fictional data never goes to the owner's real hub by itself.
                guard !DemoSeed.isActive || ProcessInfo.processInfo.arguments.contains("-HubCardsStubBridge") else { return }
                // The line that says why stays up; opening the page again does not spend tokens at once.
                if let failedAt, now().timeIntervalSince(failedAt) < 600 { return }
            }
            guard let record = store.financeWorkspace.jobSwitch, let tex = resume() else { return drop() }
            let batch: [JobLead]
            if asked {
                let ids = Array(queue.prefix(JobFitDue.batch))
                queue.removeFirst(ids.count)
                batch = ids.compactMap { id in record.leads.first { $0.id == id && JobFitRequest.canSend($0) } }
                pending.subtract(Set(ids).subtracting(batch.map(\.id)))
                if batch.isEmpty { continue }
            } else {
                batch = JobFitDue.next(record.leads, tried: tried, sent: sent)
                if batch.isEmpty { return }
            }
            let ids = batch.map(\.id)
            guard let request = JobFitRequest(resume: tex, leads: batch, profile: record.profile,
                                              today: HealthEngine.dateString(now())) else {
                return fail(JobFitText.tooLong, owing: asked ? ids : [])
            }
            do {
                if client == nil {
                    // Unasked, a missing or older hub is nothing to say: the jobs are simply not rated. The owner
                    // may have asked while the hub was still being looked at, and then it is said.
                    guard let found = try hub() else {
                        return drop(asked || !queue.isEmpty ? "Set up the hub connection first." : nil)
                    }
                    guard try await found.health().types?.contains("resume-fit") == true else {
                        return drop(asked || !queue.isEmpty ? "Your hub cannot rate jobs yet. Update it." : nil)
                    }
                    client = found
                }
                guard let client else { return drop() }
                pending.formUnion(ids)
                state = .rating(asked ? ids.count + queue.count : JobFitDue.remaining(record.leads, tried: tried, sent: sent),
                                new: !asked)
                if !asked { sent += ids.count }
                let answer = try await client.resumeFit(request)
                store.recordJobFits(answer.ratings, asked: ids, resumeStamp: JobFitStamp.of(tex),
                                    today: HealthEngine.dateString(now()))
                tried.formUnion(ids)
                if asked {
                    unanswered.formUnion(Set(ids).subtracting(answer.ratings.filter(\.isUsable).compactMap(\.id)))
                }
                pending.subtract(ids)
                failedAt = nil
            } catch is CancellationError {
                return drop()
            } catch HubBridgeError.server(503) {
                return fail("The hub is starting or stopping. Try again in a minute.", owing: asked ? ids : [])
            } catch {
                return fail(error.localizedDescription, owing: asked ? ids : [])
            }
        }
    }

    /// Ends the run without a request having failed.
    private func drop(_ why: String? = nil) {
        state = why.map(State.failed) ?? .idle
        queue = []
        pending = []
    }

    private func fail(_ why: String, owing ids: [String]) {
        owed = ids + queue
        failedAt = now()
        drop(why)
    }
}

extension PlanStore {
    /// Checked and saved as the job edits are, but with no mark for the shared sheet: it has no column for a rating.
    @discardableResult func recordJobFits(_ ratings: [JobFitRating], asked: [String], resumeStamp: String,
                                          today: String) -> Bool {
        let current = financeWorkspace
        let next = current.recordingJobFits(ratings, asked: asked, resumeStamp: resumeStamp, today: today)
        guard next != current, (try? HubValidation.validate(next)) != nil else { return false }
        var plan = data
        plan.financeWorkspace = next
        data = plan
        return true
    }
}
