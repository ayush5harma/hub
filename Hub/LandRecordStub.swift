#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import HubCore

/// -HubLandStub, -HubLandStubManual, and every -HubDemoRich launch: a canned land-record answer, so
/// no request ever reaches the portal and no captcha is read by Vision. The invented owners are run
/// through the same matching and summary code as a real answer. `-HubLandStub` (and the demo) reads
/// the code by itself; `-HubLandStubManual` makes the automatic reading fail, so the typed-code
/// phase appears. Either way the stub accepts only `ABCDE` and answers anything else as a wrong code.
/// `-HubLandStubDelay 4` slows the first call so a UI test can close the screen mid-check.
struct LandRecordStub: LandRecordChecking {
    static let argument = "-HubLandStub"
    static let manualArgument = "-HubLandStubManual"
    static let delayKey = "HubLandStubDelay"
    static let code = "ABCDE"

    var delay: Duration = {
        let seconds = UserDefaults.standard.double(forKey: LandRecordStub.delayKey)
        return seconds > 0 ? .seconds(seconds) : .milliseconds(300)
    }()

    static var isManual: Bool { ProcessInfo.processInfo.arguments.contains(manualArgument) }
    static var isActive: Bool {
        DemoSeed.isActive || isManual || ProcessInfo.processInfo.arguments.contains(argument)
    }

    /// What the phone's own reading says in the stub: the code, or nothing in manual mode.
    static func read(_ image: Data) -> String? { isManual ? nil : code }

    func challenge() async throws -> CaptchaChallenge {
        try await Task.sleep(for: delay)
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        return CaptchaChallenge(image: Self.image(seed: Int(stamp % 997)), timestamp: stamp)
    }

    func check(_ query: LandRecordQuery, survey: LandSurvey, challenge: CaptchaChallenge, answer: String) async throws -> LandSurveyOutcome {
        try await Task.sleep(for: .milliseconds(300))
        guard answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == Self.code else { throw LandRecordError.wrongCaptcha }
        // Invented. The second row is the demo person's name run together, as the real records write it.
        let rows = [
            LandOwnerRow(localName: "", englishName: "TestPersonExample", relation: "Guardian Example", share: "9/186"),
            LandOwnerRow(localName: "", englishName: "Sample Owner One", relation: "Guardian Sample", share: "20/186"),
            LandOwnerRow(localName: "", englishName: "Sample Owner Two", relation: "", share: "157/186"),
        ]
        return LandSurveyOutcome(surveyNo: survey.surveyNo, rows: rows, lookFor: query.lookFor,
                                 facts: LandParcelFacts(extent: "0.0917", landUse: "Agriculture"))
    }

    /// A 200x80 PNG of dark bars on a pale ground, made in code: no resource file, and a different
    /// picture for each seed.
    static func image(seed: Int) -> Data {
        let width = 200, height = 80
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        context.setFillColor(CGColor(red: 0.92, green: 0.95, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 1))
        for index in 0..<5 {
            let barHeight = 30 + (seed * (index + 3)) % 30
            context.fill(CGRect(x: 20 + index * 34, y: 10, width: 14, height: barHeight))
        }
        guard let picture = context.makeImage() else { return Data() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, picture, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}
#endif
