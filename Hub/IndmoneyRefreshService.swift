import HubCore
import AuthenticationServices
import Synchronization
import UIKit

/// The phone side of "Refresh from INDmoney": the system's sign-in sheet around Core's `IndmoneyRefresh`.
/// Nothing here stores or logs anything. The sign-in is a private browser session, so no INDmoney cookie is
/// left behind, and the callback scheme is deliberately not registered in Info.plist: the system hands it
/// to this session only, and no other app or page can open Hub with it.
@MainActor
final class IndmoneyRefreshService: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var waiting: SignInAnswer?

    func refresh(progress: @escaping @Sendable (IndmoneyRefresh.Phase) async -> Void) async -> IndmoneyRefresh.Outcome {
        #if DEBUG
        if IndmoneyStub.isOn {
            return await IndmoneyRefresh(transport: IndmoneyStub(), signIn: IndmoneyStub.signIn).refresh(progress: progress)
        }
        #endif
        // Time to remove the access if the owner leaves the app while it is reading.
        let grace = BackgroundGrace()
        defer { grace.end() }
        return await IndmoneyRefresh(signIn: { url, scheme in try await self.signIn(url: url, scheme: scheme) })
            .refresh(progress: progress)
    }

    private func signIn(url: URL, scheme: String) async throws -> URL {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let answer = SignInAnswer(continuation)
                // @Sendable: the system does not promise the main thread here, and a main-actor closure
                // called elsewhere stops the app in Swift 6.
                let session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { @Sendable callback, error in
                    if let callback {
                        answer.give(.success(callback))
                    } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                        answer.give(.failure(CancellationError()))
                    } else {
                        answer.give(.failure(IndmoneyError.signInFailed))
                    }
                }
                session.prefersEphemeralWebBrowserSession = true
                session.presentationContextProvider = self
                self.session = session
                self.waiting = answer
                if !session.start() { answer.give(.failure(IndmoneyError.signInFailed)) }
            }
        } onCancel: {
            Task { @MainActor in self.closeSignIn() }
        }
    }

    /// Answered here too: Apple's documentation does not say that `cancel` calls the completion handler.
    private func closeSignIn() {
        session?.cancel()
        waiting?.give(.failure(CancellationError()))
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor(windowScene: scenes[0])
    }
}

/// Resumes the sign-in once, whoever answers first.
private final class SignInAnswer: Sendable {
    private let continuation: Mutex<CheckedContinuation<URL, any Error>?>

    init(_ continuation: CheckedContinuation<URL, any Error>) { self.continuation = Mutex(continuation) }

    func give(_ result: Result<URL, any Error>) {
        let waiting = continuation.withLock { held in
            let waiting = held
            held = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}

@MainActor
private final class BackgroundGrace {
    private var task = UIBackgroundTaskIdentifier.invalid

    init() {
        task = UIApplication.shared.beginBackgroundTask(withName: "Remove INDmoney access") { [weak self] in self?.end() }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
