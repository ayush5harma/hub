import Foundation
import Observation
import HubCore

extension PlanStore {
    /// Keeps a live check's answer on its to-do. `changedAt` moves only when the status or stage
    /// differs from the answer before (TaskLiveCheck.recording). A to-do that is gone, or no longer
    /// has a check, is left alone: the owner may have edited the plan while the check ran. An answer
    /// that would fail validation is refused as a changed page: stored, it would stop every later
    /// save, and the app has no way to remove a live check.
    func recordLiveCheck(_ taskID: String, _ result: TaskLiveCheckResult) throws {
        guard let index = data.tasks.firstIndex(where: { $0.id == taskID }), let check = data.tasks[index].liveCheck,
              check.kind.isSupported else { return }
        let next = check.recording(result)
        do {
            try PlanValidation.validate(liveCheck: next)
        } catch {
            if check.kind == .mpBhulekhOwnerRecord { throw LandRecordError.pageChanged(String(describing: error)) }
            throw RCMSCheckError.pageChanged(String(describing: error))
        }
        data.tasks[index].liveCheck = next
    }
}

/// What the person asked of the typed-code step. The screen turns each into a task of its own, so it
/// ends when the screen closes (JourneyTaskEditor).
enum LandCodeAction: Equatable { case submit, newCode }

/// One to-do screen's live check: whether a check is running and the last failure's words. The
/// answer itself goes into the plan, so it outlives the screen.
///
/// A land-record check can stop part-way: when the phone cannot read the portal's captcha it waits,
/// with the image, for the person to type it (`needsCode`). That wait holds the surveys answered so
/// far in `run` and records nothing until every survey is answered. The typed code and "New code" are
/// run by the screen's own tasks (submitCode, newCode), like Check now, so they end when it closes.
@MainActor @Observable
final class TaskLiveCheckModel {
    /// The captcha shown for the person to type, and what to tell them about the last try.
    struct CodePrompt: Equatable {
        var image: Data
        var timestamp: Int64
        var survey: String
        var message: String?
    }

    /// One survey's owners as read this visit: on screen only, never stored.
    struct SurveyOwners: Equatable {
        var survey: String
        var owners: [LandOwnerRow]
    }

    enum Phase: Equatable {
        case idle, checking
        case failed(String)
        case needsCode(CodePrompt)
    }

    /// The land-record run in progress or waiting for a typed code.
    private struct LandRun {
        let taskID: String
        let query: LandRecordQuery
        let client: any LandRecordChecking
        var outcomes: [LandSurveyOutcome] = []
        /// The challenge on screen, not yet answered.
        var challenge: CaptchaChallenge?
    }

    private(set) var phase: Phase = .idle
    /// What the person has typed in the code field.
    var typedCode = ""
    /// The owners of the last land check made on this screen; empty before one, and after the screen closes.
    private(set) var ownersNow: [SurveyOwners] = []
    @ObservationIgnored private let makeClient: () -> any RCMSStatusChecking
    @ObservationIgnored private let makeLandClient: () -> any LandRecordChecking
    @ObservationIgnored private let readCode: @Sendable (Data) async -> String?
    @ObservationIgnored private var run: LandRun?

    init(makeClient: @escaping () -> any RCMSStatusChecking = TaskLiveCheckModel.defaultClient,
         makeLandClient: @escaping () -> any LandRecordChecking = TaskLiveCheckModel.defaultLandClient,
         readCode: @escaping @Sendable (Data) async -> String? = TaskLiveCheckModel.defaultReader) {
        self.makeClient = makeClient
        self.makeLandClient = makeLandClient
        self.readCode = readCode
    }

    var isChecking: Bool { phase == .checking }
    var codePrompt: CodePrompt? {
        if case .needsCode(let prompt) = phase { return prompt }
        return nil
    }
    var errorMessage: String? {
        switch phase {
        case .failed(let message): message
        case .needsCode(let prompt): prompt.message
        default: nil
        }
    }

    /// Asks the page now, unless a check is already running. A cancelled check (the screen closed
    /// mid-way) ends quietly; any other failure is kept for the screen to show.
    func check(taskID: String, store: PlanStore) async {
        guard !isChecking, let check = store.data.tasks.first(where: { $0.id == taskID })?.liveCheck, check.kind.isSupported else {
            return
        }
        if check.kind == .mpBhulekhOwnerRecord {
            await checkLand(taskID: taskID, check: check, store: store)
            return
        }
        let reference = check.reference
        phase = .checking
        do {
            let result = try await makeClient().check(reference: reference)
            try store.recordLiveCheck(taskID, result)
            phase = .idle
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Opening the to-do checks only when the last answer is missing or a day old, so reading the
    /// screen does not call a government server each time. Nothing checks in the background or at launch.
    func checkIfDue(taskID: String, store: PlanStore, now: Date = Date(), allowed: Bool = TaskLiveCheckModel.automaticAllowed) async {
        guard allowed, let check = store.data.tasks.first(where: { $0.id == taskID })?.liveCheck, check.kind.isSupported,
              check.isDue(now: now) else { return }
        await self.check(taskID: taskID, store: store)
    }

    // MARK: Land record

    private func checkLand(taskID: String, check: TaskLiveCheck, store: PlanStore) async {
        guard let query = check.landRecord else {
            phase = .failed(LandRecordError.invalidQuery.localizedDescription)
            return
        }
        typedCode = ""
        ownersNow = []
        phase = .checking
        await advance(LandRun(taskID: taskID, query: query, client: makeLandClient()), store: store)
    }

    /// The typed code for the survey waiting on it. A wrong one brings a fresh image and a sentence
    /// saying so; a right one carries on with the surveys after it.
    func submitCode(taskID: String, store: PlanStore) async {
        guard case .needsCode(let prompt) = phase, var run = self.run, run.taskID == taskID, let challenge = run.challenge else { return }
        let code = typedCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        phase = .checking
        do {
            let survey = run.query.surveys[run.outcomes.count]
            do {
                let outcome = try await run.client.check(run.query, survey: survey, challenge: challenge, answer: code)
                run.outcomes.append(outcome)
                run.challenge = nil
                typedCode = ""
            } catch LandRecordError.wrongCaptcha {
                run.challenge = try await run.client.challenge()
                typedCode = ""
                show(&run, survey: prompt.survey, message: "That code was not accepted. Here is a new one.")
                return
            }
        } catch is CancellationError {
            end()
            return
        } catch {
            fail(error)
            return
        }
        await advance(run, store: store)
    }

    /// Another image for the same survey, when the one shown is hard to read.
    func newCode(taskID: String, store: PlanStore) async {
        guard case .needsCode(let prompt) = phase, var run = self.run, run.taskID == taskID else { return }
        phase = .checking
        do {
            run.challenge = try await run.client.challenge()
            typedCode = ""
            show(&run, survey: prompt.survey, message: nil)
        } catch is CancellationError {
            end()
        } catch {
            fail(error)
        }
    }

    /// Goes through the surveys not yet answered: each gets the automatic reading, and the first that
    /// cannot be read (twice) stops the run at the typed-code phase.
    private func advance(_ start: LandRun, store: PlanStore) async {
        var run = start
        do {
            while run.outcomes.count < run.query.surveys.count {
                let survey = run.query.surveys[run.outcomes.count]
                switch try await automatic(survey, run: run) {
                case .answered(let outcome): run.outcomes.append(outcome)
                case .needsTyping(let challenge):
                    run.challenge = challenge
                    show(&run, survey: survey.surveyNo, message: nil)
                    return
                }
            }
            let result = LandRecordSummary.result(outcomes: run.outcomes, checkedAt: TaskLiveCheck.timestamp(Date()))
            try store.recordLiveCheck(run.taskID, result)
            ownersNow = run.outcomes.map { SurveyOwners(survey: $0.surveyNo, owners: $0.owners) }
            self.run = nil
            phase = .idle
        } catch is CancellationError {
            end()
        } catch {
            fail(error)
        }
    }

    private enum Automatic {
        case answered(LandSurveyOutcome)
        case needsTyping(CaptchaChallenge)
    }

    /// Gets a challenge, reads it and submits; a code the phone cannot read or the portal refuses
    /// gets one fresh challenge and one more try. After that the last unused challenge goes to the
    /// person, or a new one when the last was spent on a wrong answer.
    private func automatic(_ survey: LandSurvey, run: LandRun) async throws -> Automatic {
        var unused: CaptchaChallenge?
        for _ in 0..<2 {
            let challenge = try await run.client.challenge()
            unused = challenge
            guard let code = await readCode(challenge.image) else { continue }
            try Task.checkCancellation()
            do {
                return .answered(try await run.client.check(run.query, survey: survey, challenge: challenge, answer: code))
            } catch LandRecordError.wrongCaptcha {
                unused = nil
            }
        }
        if let unused { return .needsTyping(unused) }
        return .needsTyping(try await run.client.challenge())
    }

    private func show(_ run: inout LandRun, survey: String, message: String?) {
        guard let challenge = run.challenge else { return }
        self.run = run
        phase = .needsCode(CodePrompt(image: challenge.image, timestamp: challenge.timestamp, survey: survey, message: message))
    }

    private func end() {
        run = nil
        phase = .idle
    }

    private func fail(_ error: any Error) {
        run = nil
        phase = .failed(error.localizedDescription)
    }

    /// The fictional demo plan never checks by itself: its seeded answer stays put for screenshots,
    /// and its invented number is never sent anywhere.
    static var automaticAllowed: Bool { !DemoSeed.isActive }

    nonisolated static func defaultClient() -> any RCMSStatusChecking {
        #if DEBUG
        if RCMSStatusStub.isActive { return RCMSStatusStub() }
        #endif
        return RCMSStatusClient()
    }

    nonisolated static func defaultLandClient() -> any LandRecordChecking {
        #if DEBUG
        if LandRecordStub.isActive { return LandRecordStub() }
        #endif
        return BhulekhRecordClient()
    }

    /// Vision's recognition is CPU work of a few hundred milliseconds, so it runs off the main actor.
    nonisolated static func defaultReader(_ image: Data) async -> String? {
        #if DEBUG
        if LandRecordStub.isActive { return LandRecordStub.read(image) }
        #endif
        return await Task.detached(priority: .userInitiated) { CaptchaReader.read(image) }.value
    }
}

/// Display words for live checks.
enum TaskLiveCheckText {
    /// "RCMS: In process · With the presiding officer" for a to-do's row, nil before the first answer.
    static func rowLine(_ task: JourneyTask) -> String? {
        guard let check = task.liveCheck, check.kind.isSupported, let result = check.lastResult else { return nil }
        if check.kind == .mpBhulekhOwnerRecord {
            // "MP Bhulekh: your name is on the record": the sentence continues the source's name.
            let summary = result.plainSummary
            return "\(check.kind.sourceName): \(summary.prefix(1).lowercased())\(summary.dropFirst())"
        }
        return "\(check.kind.sourceName): \(result.plainSummary)"
    }

    /// "just now", "2 hours ago", "yesterday"; an unreadable time is shown as written.
    static func ago(_ iso: String, now: Date) -> String {
        guard let date = TaskLiveCheck.date(iso) else { return iso }
        if abs(now.timeIntervalSince(date)) < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_IN")
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
