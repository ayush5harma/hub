import Foundation
import HubCore

/// The fictional rich seed behind `-HubDemoRich` (DEBUG builds only). The example plan leaves
/// Health, the loan payoff, Evidence, Deal and Journey empty, so a screenshot tour on it never
/// shows those screens with content; the audit patched ExamplePlan.json in a throwaway checkout
/// to get them. This seed is a separate bundled resource, written by
/// scripts/make_demo_rich_seed.py, and it never reaches a saved plan: the store runs from a
/// fresh temporary directory for that launch.
enum DemoSeed {
    static let argument = "-HubDemoRich"
    static let resource = "DemoRichPlan"
    /// The day the seed's dates were written against; keep in step with ANCHOR in the script.
    static let anchor = "2026-11-16"
    /// Starts the demo with the loan rate last checked too long ago, so the reminders and the automatic
    /// lookup can be driven; the seed itself has never checked it, so nothing is due.
    static let rateDueArgument = "-HubDemoRateDue"

    static var isActive: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(argument)
        #else
        false
        #endif
    }

    /// The day the seed's dates are moved to: today, or `HubDemoToday` in the launch environment, so a UI
    /// test can upload a statement written against the seed's own dates.
    static var today: String {
        #if DEBUG
        if let day = ProcessInfo.processInfo.environment["HubDemoToday"], HealthEngine.date(day) != nil { return day }
        #endif
        return HealthEngine.dateString(Date())
    }

    /// A fresh directory per launch, so nothing from an earlier run or the simulator's own plan leaks in.
    static func launchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("plan-demo-\(UUID().uuidString)", isDirectory: true)
    }

    /// The bundled seed with its dates moved to today, or nil if it is missing or fails validation.
    static func plan(today: String) -> PlanData? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let bytes = rebased(text, from: anchor, to: today).data(using: .utf8),
              var plan = try? PlanData.read(bytes).plan else { return nil }
        keepTaxDates(&plan, as: text)
        guard (try? PlanValidation.validate(plan)) != nil else { return nil }
        if ProcessInfo.processInfo.arguments.contains(rateDueArgument), let now = HealthEngine.date(today),
           let checked = HealthEngine.calendar.date(byAdding: .day, value: -40, to: now) {
            plan.homeStatus?.loan?.rateCheckedOn = HealthEngine.dateString(checked)
        }
        return plan
    }

    /// Tax figures count only inside their tax year, so the tax record and the advance tax reminders keep
    /// the dates they were written with: shifted by the launch day they would fall out of the year.
    private static func keepTaxDates(_ plan: inout PlanData, as text: String) {
        guard let written = try? PlanData.read(Data(text.utf8)).plan.financeWorkspace else { return }
        plan.financeWorkspace?.taxYear = written.taxYear
        let reminders = written.roadmap?.events.filter { $0.id.hasPrefix("adv-tax-") } ?? []
        if let events = plan.financeWorkspace?.roadmap?.events {
            plan.financeWorkspace?.roadmap?.events = events.map { event in reminders.first { $0.id == event.id } ?? event }
        }
    }

    /// Moves every quoted yyyy-MM-dd string by the whole days between `anchor` and `today`, so the
    /// sprint day, due dates and "in 9 days" captions read the same on any day the tour runs.
    /// Strings that are not real calendar dates are left alone.
    static func rebased(_ json: String, from anchor: String, to today: String) -> String {
        let calendar = HealthEngine.calendar
        guard let start = HealthEngine.date(anchor), let end = HealthEngine.date(today),
              let shift = calendar.dateComponents([.day], from: start, to: end).day, shift != 0 else { return json }
        // The extended #/.../# form parses with or without bare-slash regex literals enabled
        // (SourceKit flagged the bare form as invalid escapes although the compiler accepted it).
        return json.replacing(#/"(\d{4}-\d{2}-\d{2})"/#) { match in
            let original = String(match.output.1)
            guard let date = HealthEngine.date(original), HealthEngine.dateString(date) == original,
                  let moved = calendar.date(byAdding: .day, value: shift, to: date) else { return "\"\(original)\"" }
            return "\"\(HealthEngine.dateString(moved))\""
        }
    }
}
