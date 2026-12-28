import HubCore
import Foundation
import FoundationModels

/// Who answered an AI request. Every answer in the app names it, so a suggestion from Apple's model (no web access,
/// no live prices) is never mistaken for one the hub checked against real pages.
enum HubAIProvider: String, Codable, Sendable, CaseIterable, Equatable {
    /// Claude, run by the owner's own hub (the claude-for-safari bridge, `/app/jobs`).
    case hub
    /// Apple Intelligence on Private Cloud Compute (iOS 27 `PrivateCloudComputeLanguageModel`).
    case privateCloud
    /// Apple Intelligence on this iPhone (`SystemLanguageModel.default`).
    case onDevice

    var label: String {
        switch self {
        case .hub: "Claude via your Hub"
        case .privateCloud: "Apple Intelligence · Private Cloud Compute"
        case .onDevice: "Apple Intelligence · on this \(HubDevice.name)"
        }
    }

    var shortLabel: String {
        switch self {
        case .hub: "Claude"
        case .privateCloud: "Apple Intelligence"
        case .onDevice: "On this \(HubDevice.name)"
        }
    }

    var symbol: String {
        switch self {
        case .hub: "server.rack"
        case .privateCloud: "apple.intelligence"
        case .onDevice: HubDevice.symbol
        }
    }

    /// Apple's models answer from what they know; only the hub reads pages.
    var hasWebAccess: Bool { self == .hub }
}

enum HubAIError: LocalizedError, Equatable {
    /// Nothing can answer; the text says why, in the owner's terms.
    case noProvider(String)
    /// Apple's Private Cloud Compute quota for the app is used up until the date, when known.
    case quotaReached(Date?)
    /// The model answered with something that failed the app's own checks.
    case invalidAnswer(String)

    var errorDescription: String? {
        switch self {
        case .noProvider(let why): why
        case .quotaReached(let date):
            date.map { "Apple Intelligence's cloud limit for Hub is reached until \(HubFormat.date(HealthEngine.dateString($0)))." }
                ?? "Apple Intelligence's cloud limit for Hub is reached for now."
        case .invalidAnswer(let why): "The answer could not be used: \(why)"
        }
    }
}

/// Picks who answers, in the owner's order (26 Nov 2026): the hub when it is set up, reachable and runs the job type;
/// else Apple's Private Cloud Compute model, only in a build that allows it (`privateCloudAllowed`); else Apple's
/// on-device model. Availability is checked at the moment of asking, never cached across launches: Private Cloud
/// Compute can come and go with the network and the quota.
enum HubAIRouter {
    static let privateCloudInfoKey = "HubUsePrivateCloudCompute"

    /// Off unless the app's Info.plist sets `HubUsePrivateCloudCompute` to a Boolean true. Measured 27 Nov 2026: Hub
    /// 3.1 (19) crashed on the owner's iPhone (EXC_BREAKPOINT in `_assertionFailure`, the other frames inside
    /// FoundationModels) when Ask Hub fell back to Apple after the hub returned 503. On a Mac with the same
    /// @Generable types, `PrivateCloudComputeLanguageModel()` reports available but `respond` throws
    /// `LanguageModelError` -1 (`ModelManagerError` 1046, not a `PrivateCloudComputeLanguageModel.Error`), while the
    /// on-device model answers. iOS asserts on that path instead of throwing, so no catch can save it; the SDK names no
    /// entitlement for it. Turn it on only in a build proved to answer through it.
    static var privateCloudAllowed: Bool { privateCloudAllowed(in: Bundle.main.infoDictionary) }

    static func privateCloudAllowed(in info: [String: Any]?) -> Bool {
        info?[privateCloudInfoKey] as? Bool ?? false
    }

    /// Which Apple model goes first, from the switch and what reports available now.
    static func appleChoice(cloudAllowed: Bool, cloudAvailable: Bool, localAvailable: Bool) -> HubAIProvider? {
        if cloudAllowed, cloudAvailable { return .privateCloud }
        return localAvailable ? .onDevice : nil
    }

    /// What `generateWithApple` does after the first model threw.
    enum AppleFailureStep: Equatable {
        /// The cloud quota is used up: say so with its reset date rather than answer from a smaller model unasked.
        case reportQuota
        case retryOnDevice
        case rethrow
    }

    /// Any cloud failure but the quota retries on device: the cloud model fails in ways its own error type does not
    /// cover (the `LanguageModelError` above). A cancelled ask is not retried, and an on-device failure has nowhere to go.
    static func step(afterFailureOf first: HubAIProvider, quotaReached: Bool, cancelled: Bool,
                     localAvailable: Bool) -> AppleFailureStep {
        if quotaReached { return .reportQuota }
        guard first == .privateCloud, !cancelled, localAvailable else { return .rethrow }
        return .retryOnDevice
    }

    /// Apple's best model available now: Private Cloud Compute when the build allows it, then on device.
    static func appleModel() -> (model: any LanguageModel, provider: HubAIProvider)? {
        // Not even created unless allowed, so a build with the switch off never touches the cloud model.
        let cloud = privateCloudAllowed ? PrivateCloudComputeLanguageModel() : nil
        let local = SystemLanguageModel.default
        switch appleChoice(cloudAllowed: cloud != nil, cloudAvailable: cloud?.isAvailable ?? false,
                           localAvailable: local.isAvailable) {
        case .privateCloud:
            guard let cloud else { return nil }
            return (cloud, .privateCloud)
        case .onDevice: return (local, .onDevice)
        case .hub, nil: return nil
        }
    }

    /// Why no Apple model can answer, in words the owner can act on.
    static func appleUnavailableReason() -> String {
        switch SystemLanguageModel.default.availability {
        case .available: return "Apple Intelligence is available."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in Settings > Apple Intelligence & Siri, or connect the Hub."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading its model. Try again later, or connect the Hub."
        case .unavailable(.deviceNotEligible):
            return "This device cannot run Apple Intelligence. Connect the Hub to use Claude."
        case .unavailable:
            return "Apple Intelligence is not available right now. Connect the Hub to use Claude."
        }
    }

    /// True when the hub is set up, answers its health check and lists `jobType` among the jobs it runs.
    /// Main actor: the hub settings live in the app's Keychain wrapper, which is main-actor isolated.
    @MainActor static func hubRuns(_ jobType: String, bridge: (any HubBridging)? = nil) async -> Bool {
        guard HubBridgeSettings.isConfigured else { return false }
        do {
            let client = try bridge ?? HubBridgeSettings.makeClient()
            let health = try await client.health()
            return health.ok && (health.types ?? []).contains(jobType)
        } catch {
            return false
        }
    }

    /// The provider that would answer now. `hubJobType` nil means the request never goes to the hub.
    @MainActor static func provider(hubJobType: String?, bridge: (any HubBridging)? = nil) async -> HubAIProvider? {
        if let hubJobType, await hubRuns(hubJobType, bridge: bridge) { return .hub }
        return appleModel()?.provider
    }

    /// Typed generation with Apple's models (Private Cloud Compute first when allowed, then on device). A cloud failure
    /// other than the quota falls back to the on-device model when it is available; a quota error is reported.
    static func generateWithApple<T: Generable>(_ type: T.Type, instructions: String, prompt: String) async throws -> (T, HubAIProvider) {
        guard let first = appleModel() else { throw HubAIError.noProvider(appleUnavailableReason()) }
        do {
            return (try await respond(type, model: first.model, instructions: instructions, prompt: prompt), first.provider)
        } catch {
            var quotaReset: Date?
            var quotaReached = false
            if let cloudError = error as? PrivateCloudComputeLanguageModel.Error, case .quotaLimitReached(let detail) = cloudError {
                quotaReached = true
                quotaReset = detail.resetDate
            }
            let local = SystemLanguageModel.default
            switch step(afterFailureOf: first.provider, quotaReached: quotaReached,
                        cancelled: error is CancellationError || Task.isCancelled, localAvailable: local.isAvailable) {
            case .reportQuota: throw HubAIError.quotaReached(quotaReset)
            case .rethrow: throw error
            case .retryOnDevice:
                return (try await respond(type, model: local, instructions: instructions, prompt: prompt), .onDevice)
            }
        }
    }

    private static func respond<T: Generable>(_ type: T.Type, model: any LanguageModel, instructions: String,
                                              prompt: String) async throws -> T {
        let session = LanguageModelSession(model: model, instructions: instructions)
        return try await session.respond(to: prompt, generating: type).content
    }
}
