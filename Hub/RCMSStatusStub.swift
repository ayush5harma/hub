#if DEBUG
import Foundation
import HubCore

/// -HubRCMSStub, and every -HubDemoRich launch: a canned live status after a short delay, so the
/// progress state is exercised, and no request ever reaches the portal; a demo or UI-test number
/// must never be sent to a government server. Matches the fictional demo seed
/// (scripts/make_demo_rich_seed.py): the same invented case and court, filed 10 days ago, now with
/// a stage. "InProces" and "Submited To PO" are the portal's own words, as measured.
struct RCMSStatusStub: RCMSStatusChecking {
    static let argument = "-HubRCMSStub"
    /// "-HubRCMSStubDelay 4" on the launch line: a UI test needs a check still running when it
    /// closes the screen.
    static let delayKey = "HubRCMSStubDelay"
    var delay: Duration = {
        let seconds = UserDefaults.standard.double(forKey: RCMSStatusStub.delayKey)
        return seconds > 0 ? .seconds(seconds) : .milliseconds(400)
    }()

    static var isActive: Bool {
        DemoSeed.isActive || ProcessInfo.processInfo.arguments.contains(argument)
    }

    func check(reference: String) async throws -> TaskLiveCheckResult {
        try await Task.sleep(for: delay)
        let filed = HealthEngine.calendar.date(byAdding: .day, value: -10, to: Date()).map(HealthEngine.dateString)
        return TaskLiveCheckResult(checkedAt: TaskLiveCheck.timestamp(Date()), status: "InProces", stage: "Submited To PO",
                                   caseNumber: "DEMO-0042/2026", court: "Fictional revenue court, Example tehsil", filedOn: filed)
    }
}
#endif
