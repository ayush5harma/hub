import Foundation
import XCTest
import HubCore
@testable import Hub

/// The to-do screen's land-record check: the automatic reading of the portal's captcha, one more
/// try, the typed-code phase and its wrong-code loop, a run of several surveys, and cancelling. All
/// names, ids and numbers are invented and no test reaches the portal or Vision.
final class LandRecordCheckModelTests: XCTestCase {
    /// Answers each submission from a script and hands out numbered challenges (the image is the
    /// number as one byte, the timestamp the number).
    private actor FakeLand: LandRecordChecking {
        enum Step: Sendable {
            case wrong
            case listed(share: String = "9/186")
            case notListed
            case fail(LandRecordError)
        }
        private var steps: [Step]
        private let challengeDelay: Duration?
        private(set) var challengeCount = 0
        private(set) var answers: [String] = []
        private(set) var surveys: [String] = []
        init(_ steps: [Step], challengeDelay: Duration? = nil) { self.steps = steps; self.challengeDelay = challengeDelay }

        func challenge() async throws -> CaptchaChallenge {
            if let challengeDelay { try await Task.sleep(for: challengeDelay) }
            challengeCount += 1
            return CaptchaChallenge(image: Data([UInt8(challengeCount)]), timestamp: Int64(challengeCount))
        }

        func check(_ query: LandRecordQuery, survey: LandSurvey, challenge: CaptchaChallenge, answer: String) throws -> LandSurveyOutcome {
            answers.append(answer)
            surveys.append(survey.surveyNo)
            switch steps.removeFirst() {
            case .wrong: throw LandRecordError.wrongCaptcha
            case .fail(let error): throw error
            case .listed(let share):
                let rows = [LandOwnerRow(localName: "", englishName: "TestPersonExample", share: share),
                            LandOwnerRow(localName: "", englishName: "Sample Owner One", share: "20/186")]
                return LandSurveyOutcome(surveyNo: survey.surveyNo, rows: rows, lookFor: query.lookFor,
                                         facts: LandParcelFacts(extent: "0.0917", landUse: "Agriculture"))
            case .notListed:
                return LandSurveyOutcome(surveyNo: survey.surveyNo, rows: [LandOwnerRow(localName: "", englishName: "Sample Owner One")],
                                         lookFor: query.lookFor, facts: nil)
            }
        }
    }

    /// Hands out one reading per image, in order; nil is an unreadable image.
    private actor Reads {
        private var readings: [String?]
        private(set) var images: [Data] = []
        init(_ readings: [String?]) { self.readings = readings }
        func next(_ image: Data) -> String? {
            images.append(image)
            return readings.isEmpty ? nil : readings.removeFirst()
        }
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor private func store(surveys: [String] = ["123/4"], last: TaskLiveCheckResult? = nil) throws -> PlanStore {
        let folder = try directory()
        let query = LandRecordQuery(villageID: 900001, place: "Fictional village", surveys: surveys.map { LandSurvey(surveyNo: $0) },
                                    lookFor: ["Test Person Example"])
        var plan = PlanData()
        plan.tasks = [JourneyTask(id: "land", stage: .aftercare, title: "Land record", detail: "",
                                  liveCheck: TaskLiveCheck(kind: .mpBhulekhOwnerRecord, reference: query.reference, lastResult: last,
                                                           landRecord: query))]
        try JSONEncoder().encode(plan).write(to: folder.appendingPathComponent("plan.json"))
        return PlanStore(directory: folder)
    }

    @MainActor private func model(_ land: FakeLand, _ reads: Reads) -> TaskLiveCheckModel {
        TaskLiveCheckModel(makeClient: { RCMSStatusClient() }, makeLandClient: { land }, readCode: { await reads.next($0) })
    }

    // MARK: Automatic

    @MainActor func testAReadableCodeCompletesTheCheckWithoutAsking() async throws {
        let store = try store()
        let land = FakeLand([.listed()])
        let reads = Reads(["ABCDE"])
        let model = model(land, reads)
        await model.check(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        let result = try XCTUnwrap(store.data.tasks[0].liveCheck?.lastResult)
        XCTAssertEqual(result.ownerListed, true)
        XCTAssertEqual(result.ownerShare, "123/4: 9/186")
        XCTAssertEqual(result.ownerCount, 2)
        XCTAssertNil(store.data.tasks[0].liveCheck?.changedAt, "the first answer is not a change")
        let answers = await land.answers
        XCTAssertEqual(answers, ["ABCDE"])
        let challenges = await land.challengeCount
        XCTAssertEqual(challenges, 1)
        XCTAssertEqual(model.ownersNow.first?.owners.count, 2, "this visit's owners are on the model for the screen")
        XCTAssertNil(model.errorMessage)
    }

    @MainActor func testTheStoredPlanHoldsNoOtherOwnersName() async throws {
        let store = try store()
        let model = model(FakeLand([.listed()]), Reads(["ABCDE"]))
        await model.check(taskID: "land", store: store)
        let saved = String(decoding: try JSONEncoder().encode(store.data), as: UTF8.self)
        XCTAssertFalse(saved.contains("Sample Owner"), "other owners are never saved")
        XCTAssertFalse(saved.contains("TestPersonExample"), "nor is the matched name; the spellings looked for are the only name")
    }

    @MainActor func testAWrongCodeGetsOneFreshChallengeAndTheSecondTrySucceeds() async throws {
        let store = try store()
        let land = FakeLand([.wrong, .listed()])
        let reads = Reads(["AAAAA", "BBBBB"])
        let model = model(land, reads)
        await model.check(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        let answers = await land.answers
        XCTAssertEqual(answers, ["AAAAA", "BBBBB"])
        let challenges = await land.challengeCount
        XCTAssertEqual(challenges, 2)
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.ownerListed, true)
    }

    @MainActor func testAnUnreadableImageGetsOneFreshChallengeToo() async throws {
        let store = try store()
        let land = FakeLand([.notListed])
        let model = model(land, Reads([nil, "ABCDE"]))
        await model.check(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        let answers = await land.answers
        XCTAssertEqual(answers, ["ABCDE"], "nothing was submitted for the unreadable one")
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.ownerListed, false)
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.detailUnread, true, "the facts call failed on the notListed script")
    }

    // MARK: Typed code

    @MainActor func testTwoUnreadableImagesStopAtTheTypedCodePhaseShowingTheSecondImage() async throws {
        let store = try store(last: TaskLiveCheckResult(checkedAt: "2026-12-01T04:30:00Z", status: "notListed", ownerListed: false))
        let land = FakeLand([.listed()])
        let model = model(land, Reads([nil, nil]))
        await model.check(taskID: "land", store: store)
        let prompt = try XCTUnwrap(model.codePrompt)
        XCTAssertEqual(prompt.image, Data([2]), "the second challenge, still unused")
        XCTAssertEqual(prompt.survey, "123/4")
        XCTAssertNil(prompt.message)
        XCTAssertFalse(model.isChecking, "Check now stays available")
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.checkedAt, "2026-12-01T04:30:00Z", "nothing recorded yet")
        let answers = await land.answers
        XCTAssertEqual(answers, [])

        model.typedCode = " abcde "
        await model.submitCode(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        let typed = await land.answers
        XCTAssertEqual(typed, ["ABCDE"])
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.ownerListed, true)
        XCTAssertEqual(store.data.tasks[0].liveCheck?.changedAt, store.data.tasks[0].liveCheck?.lastResult?.checkedAt, "not listed before, listed now")
        XCTAssertEqual(model.typedCode, "")
    }

    @MainActor func testTwoWrongReadingsEndWithAFreshUnusedChallengeForTheTyping() async throws {
        let store = try store()
        let land = FakeLand([.wrong, .wrong])
        let model = model(land, Reads(["AAAAA", "BBBBB"]))
        await model.check(taskID: "land", store: store)
        let prompt = try XCTUnwrap(model.codePrompt)
        XCTAssertEqual(prompt.image, Data([3]), "both earlier challenges were spent on wrong answers")
        let challenges = await land.challengeCount
        XCTAssertEqual(challenges, 3)
    }

    @MainActor func testAWrongTypedCodeShowsTheErrorAndANewImageAndKeepsTheRun() async throws {
        let store = try store()
        let land = FakeLand([.wrong, .listed()])
        let model = model(land, Reads([nil, nil]))
        await model.check(taskID: "land", store: store)
        let first = try XCTUnwrap(model.codePrompt)

        model.typedCode = "ZZZZZ"
        await model.submitCode(taskID: "land", store: store)
        let second = try XCTUnwrap(model.codePrompt, "still waiting for a code")
        XCTAssertNotEqual(second.timestamp, first.timestamp)
        XCTAssertNotEqual(second.image, first.image)
        XCTAssertEqual(model.errorMessage, "That code was not accepted. Here is a new one.")
        XCTAssertEqual(model.typedCode, "", "the field is cleared for the new code")
        XCTAssertNil(store.data.tasks[0].liveCheck?.lastResult)

        model.typedCode = "ABCDE"
        await model.submitCode(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.ownerListed, true)
    }

    @MainActor func testNewCodeFetchesAnotherImageAndClearsTheTyping() async throws {
        let store = try store()
        let land = FakeLand([])
        let model = model(land, Reads([nil, nil]))
        await model.check(taskID: "land", store: store)
        let first = try XCTUnwrap(model.codePrompt)
        model.typedCode = "AB"
        await model.newCode(taskID: "land", store: store)
        let second = try XCTUnwrap(model.codePrompt)
        XCTAssertNotEqual(second.image, first.image)
        XCTAssertNil(second.message)
        XCTAssertEqual(model.typedCode, "")
    }

    @MainActor func testABlankTypedCodeIsNotSubmitted() async throws {
        let store = try store()
        let land = FakeLand([])
        let model = model(land, Reads([nil, nil]))
        await model.check(taskID: "land", store: store)
        model.typedCode = "   "
        await model.submitCode(taskID: "land", store: store)
        XCTAssertNotNil(model.codePrompt)
        let answers = await land.answers
        XCTAssertEqual(answers, [])
    }

    // MARK: Several surveys

    @MainActor func testAPartialRunRecordsNothingUntilEverySurveyIsAnswered() async throws {
        let store = try store(surveys: ["123/4", "123/5"])
        let land = FakeLand([.notListed, .listed(share: "1/2")])
        // First survey reads at once; the second cannot be read twice.
        let model = model(land, Reads(["AAAAA", nil, nil]))
        await model.check(taskID: "land", store: store)
        let prompt = try XCTUnwrap(model.codePrompt)
        XCTAssertEqual(prompt.survey, "123/5")
        XCTAssertNil(store.data.tasks[0].liveCheck?.lastResult, "one survey answered, one waiting: no result yet")

        model.typedCode = "BBBBB"
        await model.submitCode(taskID: "land", store: store)
        let result = try XCTUnwrap(store.data.tasks[0].liveCheck?.lastResult)
        XCTAssertEqual(result.ownerListed, true)
        XCTAssertEqual(result.ownerShare, "123/5: 1/2")
        XCTAssertEqual(result.ownerCount, 3)
        let surveys = await land.surveys
        XCTAssertEqual(surveys, ["123/4", "123/5"])
        XCTAssertEqual(model.ownersNow.map(\.survey), ["123/4", "123/5"])
    }

    @MainActor func testAFailureInTheMiddleOfARunRecordsNothing() async throws {
        let store = try store(surveys: ["123/4", "123/5"])
        let land = FakeLand([.listed(), .fail(.surveyNotFound("123/5"))])
        let model = model(land, Reads(["AAAAA", "BBBBB"]))
        await model.check(taskID: "land", store: store)
        XCTAssertEqual(model.errorMessage, LandRecordError.surveyNotFound("123/5").localizedDescription)
        XCTAssertNil(store.data.tasks[0].liveCheck?.lastResult)
        XCTAssertNil(model.codePrompt)
    }

    @MainActor func testCheckNowWhileWaitingForACodeStartsOver() async throws {
        let store = try store()
        let land = FakeLand([.listed()])
        let model = model(land, Reads([nil, nil, "ABCDE"]))
        await model.check(taskID: "land", store: store)
        XCTAssertNotNil(model.codePrompt)
        await model.check(taskID: "land", store: store)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(store.data.tasks[0].liveCheck?.lastResult?.ownerListed, true)
    }

    // MARK: Cancelling

    @MainActor func testACancelledCheckEndsQuietlyAndRecordsNothing() async throws {
        let store = try store()
        let model = model(FakeLand([.listed()], challengeDelay: .seconds(30)), Reads(["ABCDE"]))
        let running = Task { await model.check(taskID: "land", store: store) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(model.isChecking)
        running.cancel()
        await running.value
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(store.data.tasks[0].liveCheck?.lastResult)
    }

    // MARK: Opening, words

    @MainActor func testOpeningAChecksALandRecordOnlyWhenDue() async throws {
        let now = try XCTUnwrap(TaskLiveCheck.date("2026-12-07T12:00:00Z"))
        let recent = try store(last: TaskLiveCheckResult(checkedAt: "2026-12-07T00:00:00Z", status: "listed", ownerListed: true))
        let land = FakeLand([.listed()])
        await model(land, Reads(["ABCDE"])).checkIfDue(taskID: "land", store: recent, now: now, allowed: true)
        let none = await land.challengeCount
        XCTAssertEqual(none, 0)

        let old = try store(last: TaskLiveCheckResult(checkedAt: "2026-12-06T11:00:00Z", status: "listed", ownerListed: true))
        await model(land, Reads(["ABCDE"])).checkIfDue(taskID: "land", store: old, now: now, allowed: true)
        let one = await land.challengeCount
        XCTAssertEqual(one, 1)
    }

    @MainActor func testTheRowLineSaysWhetherTheNameIsOnTheRecord() throws {
        let listed = try store(last: TaskLiveCheckResult(checkedAt: "2026-12-07T04:30:00Z", status: "listed", ownerListed: true))
        XCTAssertEqual(TaskLiveCheckText.rowLine(listed.data.tasks[0]), "MP Bhulekh: your name is on the record")
        let not = try store(last: TaskLiveCheckResult(checkedAt: "2026-12-07T04:30:00Z", status: "notListed", ownerListed: false))
        XCTAssertEqual(TaskLiveCheckText.rowLine(not.data.tasks[0]), "MP Bhulekh: your name is not on the record yet")
        XCTAssertNil(TaskLiveCheckText.rowLine(try store().data.tasks[0]))
    }

    @MainActor func testAnAnswerThatWouldBreakThePlanIsRefusedAsAChangedPortal() throws {
        let store = try store()
        var bad = TaskLiveCheckResult(checkedAt: "2026-12-07T04:30:00Z", status: "listed", ownerListed: true)
        bad.recordDigest = "not hex"
        XCTAssertThrowsError(try store.recordLiveCheck("land", bad)) { error in
            guard case .pageChanged? = error as? LandRecordError else { return XCTFail("\(error)") }
        }
        XCTAssertNil(store.data.tasks[0].liveCheck?.lastResult)
    }

    /// The UI tests and the screenshots depend on the seed's to-do and the stub's answer agreeing.
    @MainActor func testTheDemoSeedCarriesALandCheckThatTheStubMoves() async throws {
        let plan = try XCTUnwrap(DemoSeed.plan(today: HealthEngine.dateString(Date())))
        let check = try XCTUnwrap(plan.tasks.first { $0.id == "demo-task-land" }?.liveCheck)
        let query = try XCTUnwrap(check.landRecord)
        try PlanValidation.validate(liveCheck: check)
        XCTAssertEqual(check.lastResult?.ownerListed, false)
        let stub = LandRecordStub(delay: .zero)
        let challenge = try await stub.challenge()
        let outcome = try await stub.check(query, survey: query.surveys[0], challenge: challenge, answer: "abcde")
        XCTAssertTrue(outcome.listed, "the stub's owners include the demo name, run together")
        let result = LandRecordSummary.result(outcomes: [outcome], checkedAt: "2026-12-20T04:30:00Z")
        XCTAssertEqual(check.recording(result).changedAt, "2026-12-20T04:30:00Z")
        do {
            _ = try await stub.check(query, survey: query.surveys[0], challenge: challenge, answer: "ZZZZZ")
            XCTFail("only ABCDE is accepted")
        } catch {
            XCTAssertEqual(error as? LandRecordError, .wrongCaptcha)
        }
        XCTAssertTrue(TaskLiveCheckModel.defaultLandClient() is BhulekhRecordClient, "the test host is no demo launch")
    }
}
