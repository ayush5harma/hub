import Foundation
import HubCore

/// The hub's two job jobs. Their wire types are in Core (JobSwitchHub).
protocol JobHubbing: Sendable {
    func health() async throws -> HubBridgeHealth
    func jobSearch(_ input: JobSearchRequest) async throws -> JobSearchResponse
    func jobParse(_ input: JobParseRequest) async throws -> JobParseResponse
}

extension HubBridgeClient: JobHubbing {
    func jobSearch(_ input: JobSearchRequest) async throws -> JobSearchResponse {
        try await runToEnd("job-search", input, limit: .seconds(600), as: JobSearchResponse.self)
    }

    func jobParse(_ input: JobParseRequest) async throws -> JobParseResponse {
        try await runToEnd("job-parse", input, limit: .seconds(240), as: JobParseResponse.self)
    }

    /// Queued counts as alive. Neither job is worth waiting on past the hub's limit for it: it is stopped,
    /// and the owner can simply ask again.
    func runToEnd<Input: Encodable & Sendable, Result: Decodable & Sendable>(
        _ type: String, _ input: Input, limit: Duration, as result: Result.Type
    ) async throws -> Result {
        var client = self
        client.deadline = deadline ?? limit
        do {
            return try await client.runJob(type: type, input: input, cards: 0, as: result, progress: { _ in })
        } catch HubBridgeError.stillRunning(let jobId, let minutes) {
            await purge(jobId)
            throw HubBridgeError.jobFailed("it was still working after \(minutes) minutes, so it was stopped.")
        }
    }
}

#if DEBUG
/// What the stub hub (-HubCardsStubBridge -HubJobStub) finds. Every company and link is invented.
extension HubBridgeStub: JobHubbing {
    func jobSearch(_ input: JobSearchRequest) async throws -> JobSearchResponse {
        try await Task.sleep(for: delay)
        // The demo plan's first lead again, which must not be listed twice.
        return JobSearchResponse(checkedOn: input.today, leads: [
            JobFoundLead(company: "Stub Harbour Systems", role: "Platform Engineer", payText: "36-42 lakh", workMode: "remote",
                         location: "India", link: "https://example.com/stub-jobs/1", source: "example.com",
                         note: "Invented for tests."),
            JobFoundLead(company: "Stub Meadow Analytics", role: "Backend Engineer", workMode: "hybrid",
                         location: "Example City", link: "https://example.com/stub-jobs/2", source: "example.com"),
            JobFoundLead(company: "Example Cloudworks", role: "Platform Engineer", link: "https://example.com/careers/1"),
        ], pagesRead: ["https://example.com/stub-jobs"])
    }

    func jobParse(_ input: JobParseRequest) async throws -> JobParseResponse {
        try await Task.sleep(for: delay)
        return JobParseResponse(leads: [
            JobFoundLead(company: "Stub Pasted Foundry", role: "Staff Engineer", payText: "40 lakh", workMode: "remote",
                         link: "https://example.com/pasted/1", source: "Muse", note: "Invented for tests."),
        ], incomplete: [
            JobIncompleteLead(posting: JobFoundLead(company: "Stub Lantern Labs", role: "Data Engineer", workMode: "office",
                                                    location: "Sample Nagar"), missing: "link"),
        ])
    }
}
#endif
