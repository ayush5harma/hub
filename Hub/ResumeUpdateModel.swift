import Foundation
import Observation
import HubCore

/// The state of one "Update with AI" sheet for the résumé: what was asked, the hub's answer and what
/// really changed. Only `keep` writes anything.
@MainActor @Observable
final class ResumeUpdateModel {
    struct Proposal: Equatable {
        var draft: ResumeDraft
        var summary: String
        var warnings: [String]
        /// Worked out here from the two sources, never taken from the hub.
        var changes: [ResumeChange]
        /// False only when the source came back character for character.
        var sourceDiffers: Bool
        /// Nil, as is `preview`, when the hub does not build PDFs.
        var reading: ResumePDF.Reading?
        /// The new PDF under the name it would be shared as, not yet kept.
        var preview: URL?
        /// Set when it was tailored for a job.
        var job: ResumeJob?
        /// An unchanged source with no new PDF has nothing to save: the PDF already kept still matches it.
        var canKeep: Bool { sourceDiffers || draft.pdf != nil }
    }

    var instruction: String
    var leadID: String?
    private(set) var running = false
    private(set) var proposal: Proposal?
    private(set) var problem: ResumeHub.Problem?
    let leads: [JobLead]

    @ObservationIgnored private let store: ResumeStore
    @ObservationIgnored private let hub: @MainActor () throws -> (any ResumeHubbing)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `lead` opens the sheet ready to tailor the résumé for that job.
    init(lead: JobLead? = nil, leads: [JobLead]? = nil, store: ResumeStore = .shared,
         hub: (@MainActor () throws -> (any ResumeHubbing)?)? = nil, now: @escaping () -> Date = Date.init) {
        var open = ResumeJob.openLeads(leads ?? PlanStore.shared.financeWorkspace.jobSwitch?.leads ?? [])
        if let lead, !open.contains(where: { $0.id == lead.id }) { open.insert(lead, at: 0) }
        self.leads = open
        leadID = lead?.id
        instruction = lead == nil ? "" : "Tailor my résumé for this job."
        self.store = store
        self.hub = hub ?? ResumeHub.saved
        self.now = now
    }

    var lead: JobLead? { leads.first { $0.id == leadID } }
    var hasSource: Bool { store.main?.hasTex == true }
    var hasFacts: Bool { store.facts != nil }
    var isCut: Bool { instruction.utf16.count > ResumeUpdateRequest.instructionLimit }
    var canSend: Bool { !running && hasSource && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static let examples = ["Make the summary shorter", "Put the most relevant work first", "Tighten every point to one line"]

    func send() {
        guard canSend, let main = store.main, let source = store.tex(of: main) else { return }
        discard()
        problem = nil
        let lead = lead
        let request: ResumeUpdateRequest
        do {
            request = try ResumeUpdateRequest(tex: source, instruction: instruction, today: HealthEngine.dateString(now()),
                                              facts: store.facts, listing: lead.map(ResumeListing.init(lead:)))
        } catch {
            problem = ResumeHub.Problem(message: error.localizedDescription)
            return
        }
        running = true
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let client = try await ResumeHub.ready(for: "resume-update", hub: hub)
                let result = try await client.resumeUpdate(request)
                try Task.checkCancellation()
                proposal = try propose(result, from: main, source: source, instruction: request.instruction, lead: lead)
            } catch is CancellationError {
                return
            } catch {
                problem = ResumeHub.problem(error)
            }
            running = false
        }
    }

    private func propose(_ result: ResumeUpdateResult, from main: ResumeCopy, source: String, instruction: String,
                         lead: JobLead?) throws -> Proposal {
        let job = lead.map(ResumeJob.init(lead:))
        var reading: ResumePDF.Reading?, preview: URL?
        if let build = result.build {
            guard let read = ResumePDF.read(build.pdf) else {
                throw ResumeHub.Problem(message: "The PDF the hub sent could not be opened.")
            }
            let name = job.map { ResumeFileName.forJob(main.fileName, company: $0.company) } ?? ResumeFileName.safe(main.fileName)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("resume-share/proposal-\(UUID().uuidString)",
                                                                                        isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(name)
            try build.pdf.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            reading = read
            preview = file
        }
        let label = instruction.count > 60 ? instruction.prefix(59).trimmingCharacters(in: .whitespaces) + "…" : instruction
        let draft = ResumeDraft(tex: result.tex, pdf: result.build?.pdf, label: label, instruction: instruction, from: main.id,
                                fileName: main.fileName, made: now())
        return Proposal(draft: draft, summary: result.summary, warnings: result.warnings,
                        changes: ResumeDiff.changes(from: source, to: result.tex), sourceDiffers: source != result.tex,
                        reading: reading, preview: preview, job: job)
    }

    func cancel() {
        task?.cancel()
        task = nil
        running = false
    }

    func discard() {
        if let folder = proposal?.preview?.deletingLastPathComponent() { try? FileManager.default.removeItem(at: folder) }
        proposal = nil
    }

    /// True once the proposal is saved; the sheet then closes.
    func keep(forJobOnly: Bool) -> Bool {
        guard let proposal, proposal.canKeep, !forJobOnly || proposal.job != nil else { return false }
        guard store.keep(proposal.draft, job: forJobOnly ? proposal.job : nil) else {
            problem = store.problem
            return false
        }
        discard()
        return true
    }
}
