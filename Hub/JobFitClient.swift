import Foundation
import HubCore

/// The hub's `resume-fit` job. Its wire types are in Core (JobFitHub).
protocol JobFitHubbing: Sendable {
    func health() async throws -> HubBridgeHealth
    func resumeFit(_ input: JobFitRequest) async throws -> JobFitResponse
}

extension HubBridgeClient: JobFitHubbing {
    /// The hub reads up to ten postings before Claude answers, so it gets the job search's ten minutes.
    func resumeFit(_ input: JobFitRequest) async throws -> JobFitResponse {
        try await runToEnd("resume-fit", input, limit: .seconds(600), as: JobFitResponse.self)
    }
}

#if DEBUG
/// -HubFitStub: a hub that rates jobs; on the demo seed (-HubDemoRich) they are rated against the demo's
/// résumé. -HubFitStubNewResume rewords that résumé, so every rating the seed keeps is from an older one.
/// -HubFitStubDelay <seconds>: each rating takes that long, so what stands still meanwhile can be seen.
struct JobFitStub: JobFitHubbing {
    var delay: Duration = .seconds(max(0.4, UserDefaults.standard.double(forKey: "HubFitStubDelay")))
    var rates = true

    static var isAsked: Bool { ProcessInfo.processInfo.arguments.contains("-HubFitStub") }

    /// A fictional résumé for the model's tests.
    static let resume = #"""
    \documentclass{article}
    \begin{document}
    Fictional Person. Backend engineer, six years.
    Swift services, PostgreSQL, Kubernetes. Invented for tests.
    \end{document}
    """#

    /// Only ever into the demo's own temporary folder, never over a résumé the owner added.
    static let prepareResume: Void = {
        guard isAsked, DemoSeed.isActive, ProcessInfo.processInfo.arguments.contains("-HubFitStubNewResume"),
              let tex = ResumeFiles.currentTex() else { return }
        try? (tex + "\n% reworded").write(to: ResumeFiles.tex, atomically: true, encoding: .utf8)
    }()

    func health() async throws -> HubBridgeHealth {
        HubBridgeHealth(ok: true, types: rates ? ["resume-fit"] : ["assistant"], defaultModel: "sonnet", running: 0, queued: 0)
    }

    func resumeFit(_ input: JobFitRequest) async throws -> JobFitResponse {
        try await Task.sleep(for: delay)
        let scores = ["Fictional Orbit Works": 86, "Stub Harbour Systems": 72, "Placeholder Analytics": 66,
                      "Example Cloudworks": 67, "Sample Ledger Labs": 84, "Stub Meadow Analytics": 40]
        return JobFitResponse(ratings: input.leads.map { lead in
            JobFitRating(id: lead.id, score: scores[lead.company] ?? 58,
                         basis: lead.company == "Stub Meadow Analytics" ? "title" : lead.text == nil ? "listing" : "pasted",
                         matches: ["Stub match: Swift services", "Stub match: PostgreSQL"],
                         gaps: ["Stub gap: no Kafka in the résumé"], summary: "Stub rating, invented for tests.")
        })
    }
}
#endif
