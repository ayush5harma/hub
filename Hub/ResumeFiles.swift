import Foundation

/// Where the résumé lives on the phone: the LaTeX source, the PDF built from it, and the facts an AI update may
/// draw on. It sits beside plan.json, so a backup of the data folder carries it and a test run's own folder gets
/// its own copy. The files are written by the résumé store; anything else only reads them through here.
enum ResumeFiles {
    /// Worked out once per launch: the demo's data folder is a new one every time it is asked for.
    static let directory: URL = {
        let base = PlanStore.launchDirectory()
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(HubBuildConfig.dataFolderName, isDirectory: true)
        return base.appendingPathComponent("Resume", isDirectory: true)
    }()

    static var tex: URL { directory.appendingPathComponent("resume.tex") }
    static var pdf: URL { directory.appendingPathComponent("resume.pdf") }
    static var facts: URL { directory.appendingPathComponent("facts.json") }

    /// The LaTeX source of the main résumé, or nil when none has been added yet.
    static func currentTex() -> String? {
        guard let text = try? String(contentsOf: tex, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    /// The owner's list of what the résumé may and may not claim, as stored; nil when there is none.
    static func currentFacts() -> String? {
        guard let text = try? String(contentsOf: facts, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }
}
